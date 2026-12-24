import AppKit
import EasyDockCore
import Observation
import os
import UniformTypeIdentifiers

/// One archive open in a window: its list, where the user is in it, what is
/// selected, and the one thing running on it at a time.
@MainActor
@Observable
final class ArchiveBrowserModel {
    enum Phase: Equatable {
        case loading
        case failed(String)
        case ready
    }

    enum Activity: Equatable {
        case extracting(Int, String?)
        case testing(Int, String?)
        case previewing
        /// Adding or deleting: the copy is changed, checked and put in place.
        case changing(Int, String?)
    }

    /// What the last action came to, shown until the next one.
    enum Notice: Equatable {
        case intact
        case damaged
        case extracted(Int)
        /// Items that did not come out, by their path in the archive.
        case incomplete([String], damaged: Bool)
        case added(Int)
        case deleted(Int)
        /// Files that couldn't be read and were not added.
        case leftOut([String])
        /// Items still in the archive after a delete, by name.
        case notDeleted([String])
        case failed(String)
    }

    let url: URL
    private(set) var phase = Phase.loading
    private(set) var archive: OpenedArchive?
    /// The folder shown.
    private(set) var folder = ArchiveTree.root
    /// What the table lists, in its order.
    private(set) var rows: [Int] = []
    var selection: Set<Int> = []
    var searchText = "" {
        didSet {
            if searchText != oldValue { rebuild() }
        }
    }
    private(set) var sort = ArchiveSort.name
    private(set) var ascending = true
    private(set) var activity: Activity?
    var notice: Notice?
    struct PasswordPrompt: Equatable {
        /// The one typed before wasn't right.
        let wrong: Bool
    }

    /// Set while 7-Zip waits for a password.
    private(set) var passwordPrompt: PasswordPrompt?

    /// Closes the window: the user gave up on the password that opens it.
    @ObservationIgnored var onGiveUp: (() -> Void)?
    /// Where an archive goes when a changed one takes its place.
    @ObservationIgnored var trash = ArchiveEditor.systemTrash
    /// Shows extracted files in Quick Look; set by the table.
    @ObservationIgnored var showPreview: (([URL]) -> Void)?
    @ObservationIgnored private var history: [Int] = []
    /// The password that last worked, kept in memory while the window is
    /// open and nowhere else.
    @ObservationIgnored private var password: String?
    @ObservationIgnored private var passwordReply: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var stopRunning: (() -> Void)?
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Files taken out to look at, removed when the window closes.
    @ObservationIgnored private let previews: URL
    @ObservationIgnored private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "archive")

    init(url: URL) {
        self.url = url
        previews = Self.previewRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    // MARK: - Opening

    func load() {
        guard loading == nil, archive == nil else { return }
        phase = .loading
        let url = url
        loading = Task {
            let outcome: Outcome<OpenedArchive> = await retrying { password in
                do {
                    return .done(try await ArchiveReader.open(url, password: password))
                } catch {
                    return Outcome(error)
                }
            }
            loading = nil
            switch outcome {
            case .done(let opened):
                archive = opened
                phase = .ready
                rebuild()
            case .cancelled:
                onGiveUp?()
            case .failed(let failure):
                log.error("couldn't list an archive: \(String(describing: failure), privacy: .public)")
                phase = .failed(Self.message(for: failure))
            case .cannotWrite:
                phase = .failed(Self.message(for: .other("")))
            }
        }
    }

    /// The window is closing: nothing keeps running, nothing stays on disk.
    func close() {
        loading?.cancel()
        stop()
        try? FileManager.default.removeItem(at: previews)
    }

    private static func message(for failure: ExtractFailure) -> String {
        if case .other(let message) = failure, message.isEmpty {
            return String(localized: "The archive couldn't be opened.", bundle: AppLocale.bundle)
        }
        return ExtractController.message(for: failure)
    }

    // MARK: - Moving around

    var tree: ArchiveTree? { archive?.tree }
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }
    var canGoBack: Bool { !history.isEmpty }
    var canGoUp: Bool { folder != ArchiveTree.root }

    /// The folders from the archive down to the one shown.
    var breadcrumb: [(id: Int, name: String)] {
        guard let tree else { return [] }
        return tree.path(to: folder).map { ($0, tree.nodes[$0].name) }
    }

    /// A folder is entered; a file is shown in Quick Look, never run.
    func open(_ id: Int) {
        guard let tree, tree.nodes.indices.contains(id) else { return }
        if tree.nodes[id].isFolder {
            show(folder: id)
        } else {
            preview([id])
        }
    }

    func show(folder id: Int) {
        guard let tree, tree.nodes.indices.contains(id), tree.nodes[id].isFolder, id != folder || isSearching else { return }
        if id != folder { history.append(folder) }
        let from = folder
        folder = id
        searchText = ""
        rebuild()
        // Going up leaves the folder just left selected, as Finder does.
        selection = tree.nodes[from].parent == id ? [from] : []
    }

    func goBack() {
        guard let last = history.popLast(), let tree else { return }
        let from = folder
        folder = last
        searchText = ""
        rebuild()
        selection = tree.nodes[from].parent == last ? [from] : []
    }

    func goUp() {
        guard let tree, canGoUp else { return }
        show(folder: tree.nodes[folder].parent)
    }

    func sort(by key: ArchiveSort) {
        if sort == key {
            ascending.toggle()
        } else {
            sort = key
            // Names from A; sizes and dates from the largest and newest.
            ascending = key == .name || key == .kind
        }
        rebuild()
    }

    private func rebuild() {
        guard let tree else {
            rows = []
            return
        }
        let ids = isSearching ? tree.search(searchText, in: folder) : tree.nodes[folder].children
        rows = tree.sorted(ids, by: sort, ascending: ascending)
        if !selection.isEmpty { selection.formIntersection(rows) }
    }

    // MARK: - Extracting

    /// The chosen items into a folder the user picks, then shown in Finder.
    func extractSelection() {
        guard archive != nil, activity == nil, !selection.isEmpty else { return }
        let ids = rows.filter(selection.contains)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Extract Here", bundle: AppLocale.bundle)
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            if let result = await extract(ids, into: destination), !result.items.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(result.items)
            }
        }
    }

    /// The whole archive, the way a double-click extracts it.
    func extractAll() {
        ExtractController.shared.open([url])
    }

    /// Takes `ids` out into `destination`. nil when something else is
    /// running, the user stopped it, or it failed; `notice` says which.
    @discardableResult
    func extract(_ ids: [Int], into destination: URL, as kind: Activity = .extracting(0, nil)) async -> ArchiveExtractor.SelectionResult? {
        guard let archive else { return nil }
        let chosen = archive.chosen(ids)
        guard !chosen.isEmpty else { return nil }
        let outcome = await perform(kind) { [self] in
            await retrying { password in
                do {
                    return Outcome.done(try await ArchiveExtractor.extract(chosen, from: archive, into: destination, progress: { percent, name in
                        Task { @MainActor [weak self] in self?.progress(percent, name) }
                    }, password: password))
                } catch {
                    return Outcome(error)
                }
            }
        }
        switch outcome {
        case .done(let result):
            if !result.missing.isEmpty || result.damaged {
                notice = .incomplete(result.missing, damaged: result.damaged)
            } else if kind != .previewing {
                notice = .extracted(result.items.count)
            }
            return result
        case .cannotWrite:
            notice = .failed(String(localized: "EasyDock can't write to this folder.", bundle: AppLocale.bundle))
        case .failed(let failure):
            log.error("couldn't extract from an archive: \(String(describing: failure), privacy: .public)")
            notice = .failed(ExtractController.message(for: failure))
        case .cancelled, nil:
            break
        }
        return nil
    }

    // MARK: - Looking at files

    /// The files among `ids` in Quick Look, from a folder that is emptied
    /// when the window closes. They keep the archive's quarantine.
    func preview(_ ids: [Int]) {
        guard let tree, activity == nil else { return }
        let files = ids.filter { !tree.nodes[$0].isFolder }
        guard !files.isEmpty else { return }
        Task {
            guard let urls = await takeOut(files), !urls.isEmpty else { return }
            showPreview?(urls)
        }
    }

    /// Opens one file with the app it belongs to. Offered only for kinds
    /// that are read, not run (`ArchiveOpening`).
    func openWithItsApp(_ id: Int) {
        guard let tree, activity == nil, ArchiveOpening.isOffered(for: tree.nodes[id]) else { return }
        Task {
            guard let url = await takeOut([id])?.first else { return }
            NSWorkspace.shared.open(url)
        }
    }

    private func takeOut(_ ids: [Int]) async -> [URL]? {
        // A folder of its own each time: the files keep their names.
        let folder = previews.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            notice = .failed(error.localizedDescription)
            return nil
        }
        return await extract(ids, into: folder, as: .previewing)?.items
    }

    static var previewRoot: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "EasyDock", isDirectory: true)
            .appendingPathComponent("ArchivePreview", isDirectory: true)
    }

    // MARK: - Changing the archive

    /// Why this archive is only read; nil when items can be added to it and
    /// deleted from it.
    var editRefusal: ArchiveEditing.Refusal? { archive?.editRefusal }

    var canChange: Bool { phase == .ready && archive != nil && editRefusal == nil && activity == nil }

    /// Asks, then deletes the selected items.
    func deleteSelection() {
        guard let tree, canChange else { return }
        let ids = tree.withoutNested(rows.filter(selection.contains))
        guard let first = ids.first else { return }
        let bundle = AppLocale.bundle
        let alert = NSAlert()
        alert.messageText = ids.count == 1
            ? String(localized: "Delete “\(tree.nodes[first].name)” from this archive?", bundle: bundle)
            : String(localized: "Delete \(ids.count) items from this archive?", bundle: bundle)
        alert.informativeText = String(localized: "The archive as it is now goes to the Trash.", bundle: bundle)
        alert.addButton(withTitle: String(localized: "Delete", bundle: bundle)).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel", bundle: bundle))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await delete(ids) }
    }

    /// Deletes `ids` without asking.
    func delete(_ ids: [Int]) async {
        guard let archive, canChange else { return }
        let nodes = archive.tree.withoutNested(ids).map { archive.tree.nodes[$0] }
        let selectors = nodes.map(\.selector)
        guard !selectors.isEmpty else { return }
        let trash = trash
        guard await change({ try await ArchiveEditor.delete(selectors, from: archive, trash: trash, progress: $0) }) != nil, let tree else { return }
        // A name with a line break in it can't be given to 7-Zip.
        let still = Set(tree.nodes.map(\.selector))
        let left = nodes.filter { still.contains($0.selector) }.map(\.name)
        notice = left.isEmpty ? .deleted(nodes.count) : .notDeleted(left)
    }

    /// Asks for files and folders to add to the folder shown.
    func addFiles() {
        guard canChange else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add", bundle: AppLocale.bundle)
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    /// From the panel or a drop: asks before something is replaced.
    func add(_ urls: [URL]) {
        guard let tree, canChange else { return }
        let items = addable(urls)
        guard !items.isEmpty else { return }
        let replaced = ArchiveEditing.replaced(by: items.map(\.lastPathComponent), among: tree.nodes[folder].children.map { tree.nodes[$0].name })
        if let first = replaced.first {
            let bundle = AppLocale.bundle
            let alert = NSAlert()
            alert.messageText = replaced.count == 1
                ? String(localized: "“\(first)” is already in this folder. Replace it?", bundle: bundle)
                : String(localized: "\(replaced.count) of these items are already in this folder. Replace them?", bundle: bundle)
            alert.informativeText = String(localized: "The archive as it is now goes to the Trash.", bundle: bundle)
            alert.addButton(withTitle: String(localized: "Replace", bundle: bundle))
            alert.addButton(withTitle: String(localized: "Cancel", bundle: bundle))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task { await add(items, to: folder) }
    }

    /// The archive can't go into itself.
    private func addable(_ urls: [URL]) -> [URL] {
        let own = Set((archive?.parts ?? [url]).map { $0.resolvingSymlinksInPath().path })
        return urls.filter { $0.isFileURL && !own.contains($0.resolvingSymlinksInPath().path) }
    }

    /// Adds `urls` to a folder of the archive without asking; what the
    /// folder holds under the same names is replaced.
    func add(_ urls: [URL], to folderID: Int) async {
        guard let archive, canChange, archive.tree.nodes.indices.contains(folderID), archive.tree.nodes[folderID].isFolder else { return }
        let items = addable(urls)
        guard !items.isEmpty else { return }
        let tree = archive.tree
        let held = tree.nodes[folderID].children.map { tree.nodes[$0] }
        let names = Set(ArchiveEditing.replaced(by: items.map(\.lastPathComponent), among: held.map(\.name)))
        let replacing = held.filter { names.contains($0.name) }.map(\.selector)
        let into = tree.nodes[folderID].selector
        let trash = trash
        guard let result = await change({
            try await ArchiveEditor.add(items, to: into, replacing: replacing, in: archive, trash: trash, progress: $0)
        }) else { return }
        notice = result.leftOut.isEmpty ? .added(items.count) : .leftOut(result.leftOut)
    }

    /// Runs one change and reads the archive again, staying in the folder
    /// shown when it is still there. nil when it failed or was stopped;
    /// `notice` says why.
    private func change(_ body: @escaping @Sendable (@escaping @Sendable (Int, String?) -> Void) async throws -> ArchiveEditor.Result) async -> ArchiveEditor.Result? {
        let url = url
        let outcome: Result<ArchiveEditor.Result, any Error>? = await perform(.changing(0, nil)) { [self] in
            do {
                let result = try await body { percent, name in
                    Task { @MainActor [weak self] in self?.progress(percent, name) }
                }
                let opened = try await ArchiveReader.open(url, password: { nil })
                show(opened)
                return .success(result)
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let result):
            return result
        case .failure(let error):
            log.error("couldn't change an archive: \(String(describing: error), privacy: .public)")
            if let message = Self.message(forChange: error) { notice = .failed(message) }
            return nil
        case nil:
            return nil
        }
    }

    /// The archive as it is after a change, in place of the list read before.
    private func show(_ opened: OpenedArchive) {
        let names = tree.map { old in old.path(to: folder).map { old.nodes[$0].name } } ?? []
        archive = opened
        var place = ArchiveTree.root
        for name in names {
            guard let next = opened.tree.nodes[place].children.first(where: { opened.tree.nodes[$0].isFolder && opened.tree.nodes[$0].name == name }) else { break }
            place = next
        }
        folder = place
        history = []
        selection = []
        rebuild()
    }

    private static func message(forChange error: any Error) -> String? {
        let bundle = AppLocale.bundle
        switch error {
        case ArchiveEditor.Failure.cancelled, is CancellationError:
            return nil
        case ArchiveEditor.Failure.cannotWrite:
            return String(localized: "EasyDock can't write to the folder this archive is in.", bundle: bundle)
        case ArchiveEditor.Failure.damaged:
            return String(localized: "The changed archive didn't pass its check, so the archive was left as it was.", bundle: bundle)
        case ArchiveEditor.Failure.cannotTrash:
            return String(localized: "The archive couldn't be moved to the Trash, so it was left as it was.", bundle: bundle)
        case ArchiveEditor.Failure.clashingNames(let names):
            return String(localized: "More than one item is named \(names.joined(separator: ", ")). Rename one first.", bundle: bundle)
        case ArchiveEditor.Failure.sevenZip(.noSpace):
            return String(localized: "There isn't enough free space on the disk.", bundle: bundle)
        case ArchiveEditor.Failure.sevenZip(.notWritable):
            return String(localized: "7-Zip can read this archive but can't change it.", bundle: bundle)
        case ArchiveEditor.Failure.sevenZip(.other(let message)) where !message.isEmpty:
            return message
        case ArchiveReader.Failure.sevenZip(let failure):
            return ExtractController.message(for: failure)
        default:
            return String(localized: "The archive couldn't be changed.", bundle: bundle)
        }
    }

    // MARK: - Testing

    func test() {
        guard let archive, activity == nil else { return }
        Task {
            let outcome = await perform(.testing(0, nil)) { [self] in
                await retrying { password in
                    do {
                        return Outcome.done(try await ArchiveReader.test(archive, progress: { percent, name in
                            Task { @MainActor [weak self] in self?.progress(percent, name) }
                        }, password: password))
                    } catch {
                        return Outcome(error)
                    }
                }
            }
            switch outcome {
            case .done(let intact): notice = intact ? .intact : .damaged
            case .failed(let failure): notice = .failed(ExtractController.message(for: failure))
            case .cannotWrite, .cancelled, nil: break
            }
        }
    }

    // MARK: - One thing at a time

    func stop() {
        stopRunning?()
        answerPassword(nil)
    }

    private func perform<T: Sendable>(_ kind: Activity, _ body: @escaping @MainActor () async -> T) async -> T? {
        guard activity == nil else { return nil }
        activity = kind
        notice = nil
        let work = Task { await body() }
        stopRunning = { work.cancel() }
        let value = await work.value
        stopRunning = nil
        activity = nil
        return value
    }

    private func progress(_ percent: Int, _ name: String?) {
        switch activity {
        case .extracting: activity = .extracting(percent, name)
        case .testing: activity = .testing(percent, name)
        case .changing: activity = .changing(percent, name)
        default: break
        }
    }

    // MARK: - Passwords

    private enum Outcome<T: Sendable>: Sendable {
        case done(T)
        case cancelled
        case cannotWrite
        case failed(ExtractFailure)

        init(_ error: any Error) {
            switch error {
            case ArchiveReader.Failure.cancelled, ArchiveExtractor.Failure.cancelled, is CancellationError: self = .cancelled
            case ArchiveExtractor.Failure.cannotWrite: self = .cannotWrite
            case ArchiveReader.Failure.sevenZip(let failure), ArchiveExtractor.Failure.sevenZip(let failure): self = .failed(failure)
            default: self = .failed(.other(error.localizedDescription))
            }
        }
    }

    /// One run's dealings with 7-Zip's prompt.
    @MainActor
    private final class Attempt {
        let wrong: Bool
        var usedKnown = false
        var given: String?
        var typed = false
        init(wrong: Bool) { self.wrong = wrong }
    }

    /// Runs `body` until the password is right or the user gives up. The
    /// password that last worked is tried first, without asking.
    private func retrying<T: Sendable>(_ body: @escaping (@escaping @Sendable () async -> String?) async -> Outcome<T>) async -> Outcome<T> {
        var wrong = false
        while true {
            let attempt = Attempt(wrong: wrong)
            let outcome = await body { [weak self] in await self?.givePassword(attempt) }
            guard case .failed(.wrongPassword) = outcome, attempt.given != nil else {
                if case .done = outcome, let given = attempt.given { password = given }
                return outcome
            }
            if attempt.typed {
                wrong = true
            } else {
                password = nil
            }
        }
    }

    private func givePassword(_ attempt: Attempt) async -> String? {
        if !attempt.usedKnown, let password {
            attempt.usedKnown = true
            attempt.given = password
            return password
        }
        passwordPrompt = PasswordPrompt(wrong: attempt.wrong || attempt.typed)
        let given = await withCheckedContinuation { passwordReply = $0 }
        passwordPrompt = nil
        attempt.given = given
        attempt.typed = true
        return given
    }

    /// From the password field; nil gives up.
    func answerPassword(_ password: String?) {
        guard let reply = passwordReply else { return }
        passwordReply = nil
        reply.resume(returning: password)
    }
}

/// Which files the window offers to open with their own app. Looking at a
/// file must never run it, so only kinds that an app reads are offered:
/// pictures, sound, video, PDF, plain text and office documents. Not apps,
/// programs, scripts, installers, shortcuts, settings files or web pages;
/// those can still be extracted, where Finder and Gatekeeper deal with
/// them as with any download. Quick Look shows every kind.
enum ArchiveOpening {
    private static let read: [UTType] = [.image, .audiovisualContent, .pdf, .plainText, .rtf, .delimitedText, .compositeContent,
                                         .presentation, .spreadsheet, .epub]
    private static let never: [UTType] = [.sourceCode, .script, .executable, .application, .bundle, .html, .svg, .webArchive]

    static func isOffered(forFileNamed name: String) -> Bool {
        let ending = (name as NSString).pathExtension
        guard !ending.isEmpty, let type = UTType(filenameExtension: ending), !type.isDynamic else { return false }
        return read.contains { type.conforms(to: $0) } && !never.contains { type.conforms(to: $0) }
    }

    static func isOffered(for node: ArchiveNode) -> Bool {
        !node.isFolder && !node.isLink && isOffered(forFileNamed: node.name)
    }
}
