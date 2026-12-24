import Darwin
import EasyDockCore
import Foundation

/// Adds to an archive and deletes from it.
///
/// 7-Zip never works on the archive itself. A copy is made in a hidden
/// folder beside it (on APFS a clone: made at once, taking no room),
/// changed there in a sandbox that can write nowhere else, and then read
/// through against its checksums. Only a copy that passes takes the
/// archive's name, and the archive as it was goes to the Trash. A stop or a
/// failure before that leaves the archive untouched.
enum ArchiveEditor {
    enum Failure: Error, Equatable {
        case sevenZip(ArchiveEditing.Failure)
        /// Items from different folders with the same name.
        case clashingNames([String])
        /// EasyDock can't write beside the archive.
        case cannotWrite
        /// The changed copy didn't pass its check; it was thrown away.
        case damaged
        /// The archive couldn't be moved to the Trash, so it was kept.
        case cannotTrash
        case cancelled
    }

    struct Result: Sendable {
        /// Files 7-Zip couldn't read, left out, as paths inside the archive.
        let leftOut: [String]
    }

    /// Moves a file to the Trash and says where it went.
    typealias Trash = @Sendable (URL) throws -> URL?

    static let systemTrash: Trash = { url in
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    /// Deletes the items named by `selectors`, as 7-Zip lists them; a
    /// folder goes with all it holds.
    static func delete(_ selectors: [String], from archive: OpenedArchive, trash: Trash = systemTrash,
                       progress: @escaping @Sendable (Int, String?) -> Void) async throws(Failure) -> Result {
        try await change(archive, runs: 1, trash: trash, progress: progress) { work in
            try await work.delete(selectors)
            return []
        }
    }

    /// Adds `items` to `folder`, named as 7-Zip lists it; "" is the top of
    /// the archive. `replacing`: what the folder already holds under the
    /// same names, deleted first, so a folder is replaced, not merged.
    static func add(_ items: [URL], to folder: String, replacing: [String], in archive: OpenedArchive, trash: Trash = systemTrash,
                    progress: @escaping @Sendable (Int, String?) -> Void) async throws(Failure) -> Result {
        let clashes = CompressNaming.clashingNames(items.map(\.path))
        guard clashes.isEmpty else { throw .clashingNames(clashes) }
        guard let folders = ArchiveEditing.components(ofFolder: folder) else { throw .sevenZip(.other("")) }
        return try await change(archive, runs: replacing.isEmpty ? 1 : 2, trash: trash, progress: progress) { work in
            if !replacing.isEmpty { try await work.delete(replacing) }
            return try await work.add(items, to: folders)
        }
    }

    // MARK: - The copy

    /// The copy being changed and the hidden folder it is in.
    private struct Work {
        let folder: String
        let copy: String
        let format: CompressFormat
        /// How many 7-Zip runs change the copy; the check is one more.
        let runs: Int
        let progress: @Sendable (Int, String?) -> Void
        private let done = Counter()

        init(folder: String, copy: String, format: CompressFormat, runs: Int, progress: @escaping @Sendable (Int, String?) -> Void) {
            self.folder = folder
            self.copy = copy
            self.format = format
            self.runs = runs
            self.progress = progress
        }

        /// Each run's own percentage, as its share of all of them.
        private func share() -> @Sendable (Int, String?) -> Void {
            let index = done.next()
            let total = runs + 1
            let progress = progress
            return { percent, name in progress((index * 100 + min(max(percent, 0), 100)) / total, name) }
        }

        private func run(_ arguments: [String], readableTrees: [String] = [], directory: String? = nil) async throws -> String {
            let process = SevenZipProcess(arguments: arguments, readable: [], readableTrees: readableTrees, writable: folder, directory: directory)
            let (status, errors) = try await process.run(progress: share())
            if let failure = SevenZip.editFailure(status: status, stderr: errors) { throw Failure.sevenZip(failure) }
            return errors
        }

        private func withList<T>(_ text: String, _ body: (String) async throws -> T) async throws -> T {
            let list = folder + "/.names"
            try Data(text.utf8).write(to: URL(fileURLWithPath: list))
            defer { unlink(list) }
            return try await body(list)
        }

        func delete(_ selectors: [String]) async throws {
            try await withList(ArchiveEditing.deleteList(selectors)) { list in
                _ = try await run(SevenZip.deleteArguments(format: format, archive: copy, listFile: list))
            }
        }

        /// The items are first put, as clones where the disk can make them,
        /// into folders named like the ones they go into: 7-Zip gives a file
        /// the path it has under the folder it runs in. Returns the files it
        /// couldn't read.
        func add(_ items: [URL], to folders: [String]) async throws -> [String] {
            let stage = folder + "/.stage"
            defer { try? FileManager.default.removeItem(atPath: stage) }
            let into = ([stage] + folders).joined(separator: "/")
            try FileManager.default.createDirectory(atPath: into, withIntermediateDirectories: true)
            var staged: [String] = []
            for item in items {
                try Task.checkCancellation()
                let path = into + "/" + item.lastPathComponent
                try FileManager.default.copyItem(atPath: item.path, toPath: path)
                staged.append(path)
            }
            let inside = folders.joined(separator: "/")
            let names = items.map { (folders + [$0.lastPathComponent]).joined(separator: "/") }
            let threads = SevenZip.compressThreads(format: format, physicalMemory: ProcessInfo.processInfo.physicalMemory,
                                                   cores: ProcessInfo.processInfo.activeProcessorCount)
            let errors = try await withList(ArchiveSelection.listFile(names)) { list in
                try await run(SevenZip.addArguments(format: format, threads: threads, archive: copy, listFile: list),
                              readableTrees: [stage], directory: stage)
            }
            // Names that macOS keeps with separate accent marks, made NFC as
            // in an archive EasyDock makes.
            let renames = format.canRename ? ArchiveEditing.nfcRenames(ArchiveCompressor.survey(staged).entries, in: inside) : []
            if !renames.isEmpty {
                let lines = renames.flatMap { [$0.from, $0.to] }.joined(separator: "\n") + "\n"
                try await withList(lines) { list in
                    let arguments = SevenZip.renameArguments(format: format, encrypted: false, archive: copy, listFile: list)
                    let (status, errors) = try await SevenZipProcess(arguments: arguments, readable: [], writable: folder).run()
                    if let failure = SevenZip.editFailure(status: status, stderr: errors) { throw Failure.sevenZip(failure) }
                }
            }
            return SevenZip.unreadableFiles(in: errors).map { $0.precomposedStringWithCanonicalMapping }
        }

        /// Every item of the copy against its checksum.
        func check() async throws {
            let threads = SevenZip.threads(physicalMemory: ProcessInfo.processInfo.physicalMemory, cores: ProcessInfo.processInfo.activeProcessorCount)
            let process = SevenZipProcess(arguments: SevenZip.testArguments(type: format.sevenZipType, archive: copy, threads: threads),
                                          readable: [copy], writable: nil)
            let (status, errors) = try await process.run(progress: share())
            if SevenZip.failure(status: status, stderr: errors) != nil { throw Failure.damaged }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value - 1
        }
    }

    private static func change(_ archive: OpenedArchive, runs: Int, trash: Trash, progress: @escaping @Sendable (Int, String?) -> Void,
                               _ steps: (Work) async throws -> [String]) async throws(Failure) -> Result {
        guard let format = ArchiveEditing.writer(for: archive.format), archive.editRefusal == nil else { throw .sevenZip(.notWritable) }
        // A link to the archive keeps pointing at it: the file is changed.
        let original = URL(fileURLWithPath: ArchiveExtractor.realPath(archive.first.path))
        let beside = original.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: beside.path) else { throw .cannotWrite }
        let temporary = beside.appendingPathComponent(".EasyDock-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        } catch {
            throw .cannotWrite
        }
        do {
            let copy = temporary.appendingPathComponent(original.lastPathComponent)
            try FileManager.default.copyItem(at: original, to: copy)
            let work = Work(folder: temporary.path, copy: copy.path, format: format, runs: runs, progress: progress)
            let leftOut = try await steps(work)
            try await work.check()
            try Task.checkCancellation()
            keepAttributes(of: original, on: copy)
            try replace(original, with: copy, trash: trash)
            try? FileManager.default.removeItem(at: temporary)
            return Result(leftOut: leftOut)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            if let failure = error as? Failure { throw failure }
            if error is CancellationError { throw .cancelled }
            if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == NSFileWriteOutOfSpaceError { throw .sevenZip(.noSpace) }
            throw .sevenZip(.other(error.localizedDescription))
        }
    }

    /// 7-Zip writes a new file: it would lose the mark Gatekeeper checks
    /// what comes out of a downloaded archive by, and who may read it.
    private static func keepAttributes(of original: URL, on copy: URL) {
        if let quarantine = ArchiveExtractor.quarantine(of: original) {
            _ = quarantine.withUnsafeBytes { setxattr(copy.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0) }
        }
        if let mode = (try? FileManager.default.attributesOfItem(atPath: original.path))?[.posixPermissions] {
            try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: copy.path)
        }
    }

    /// The archive to the Trash, the copy to its name. If the copy can't be
    /// moved, the archive comes back.
    private static func replace(_ original: URL, with copy: URL, trash: Trash) throws {
        let trashed: URL?
        do {
            trashed = try trash(original)
        } catch {
            throw Failure.cannotTrash
        }
        do {
            try FileManager.default.moveItem(at: copy, to: original)
        } catch {
            if let trashed { try? FileManager.default.moveItem(at: trashed, to: original) }
            throw error
        }
    }
}
