import EasyDockCore
import SwiftUI

/// The in-app language for a window that isn't part of a SwiftUI scene.
struct ArchiveBrowserRoot: View {
    let model: ArchiveBrowserModel
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ArchiveBrowserView(model: model)
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
            .onAppear { WindowPresenter.openWindow = openWindow }
    }
}

/// What is inside one archive: where the user is, the files there, and
/// what can be done with them. Nothing is extracted until asked.
struct ArchiveBrowserView: View {
    @Bindable var model: ArchiveBrowserModel
    @State private var showsInfo = false
    @Environment(\.locale) private var locale

    static let minimumSize = NSSize(width: 560, height: 360)

    var body: some View {
        VStack(spacing: 0) {
            controls
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.border))
                .padding(.horizontal, 14)
            ArchiveStatusBar(model: model)
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .tint(Theme.control)
    }

    // MARK: - Controls

    private var isReady: Bool { model.phase == .ready && model.passwordPrompt == nil }

    private var controls: some View {
        HStack(spacing: 8) {
            Button {
                model.goBack()
            } label: {
                Image(systemName: "chevron.left").frame(width: 14, height: 16)
            }
            .disabled(!model.canGoBack)
            .help(Text("Back"))
            .accessibilityLabel(Text("Back"))
            Button {
                model.goUp()
            } label: {
                Image(systemName: "arrow.up").frame(width: 14, height: 16)
            }
            .disabled(!model.canGoUp)
            .help(Text("Enclosing Folder"))
            .accessibilityLabel(Text("Enclosing Folder"))

            ArchivePathBar(model: model)
                .frame(maxWidth: .infinity, alignment: .leading)

            NativeSearchField(text: $model.searchText, placeholder: "Search")
                .frame(width: 140)
            Button("Extract…") { model.extractSelection() }
                .mainButton()
                .disabled(model.selection.isEmpty || model.activity != nil)
                .help(Text("Extract the selected items to a folder you choose"))
            Menu {
                Button("Extract All") { model.extractAll() }
                Button("Test Archive") { model.test() }
                    .disabled(model.activity != nil)
                Divider()
                Button("Add Files…") { model.addFiles() }
                    .disabled(!model.canChange)
                Button("Delete") { model.deleteSelection() }
                    .disabled(!model.canChange || model.selection.isEmpty)
                if let refusal = model.editRefusal {
                    // Why the two above can't be chosen.
                    Text(Self.reason(for: refusal))
                }
                Divider()
                Button("Archive Info") { showsInfo = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("More"))
            .accessibilityLabel(Text("More"))
            .popover(isPresented: $showsInfo, arrowEdge: .bottom) {
                if let archive = model.archive {
                    ArchiveInfoView(archive: archive, name: model.url.lastPathComponent)
                        .environment(\.locale, locale)
                }
            }
        }
        .disabled(!isReady)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    static func reason(for refusal: ArchiveEditing.Refusal) -> LocalizedStringKey {
        switch refusal {
        case .format: "Only ZIP, 7z and TAR archives can be changed."
        case .split: "An archive in several parts can't be changed."
        case .encrypted: "An archive with a password can't be changed."
        case .oldNames: "This ZIP keeps its names in an older Windows encoding and can't be changed."
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let prompt = model.passwordPrompt {
            ArchivePasswordForm(model: model, wrong: prompt.wrong)
        } else {
            switch model.phase {
            case .loading:
                SkeletonRows(count: 9, icon: 18)
            case .failed(let message):
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(Theme.warning)
                    Text(verbatim: message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.text)
                }
                .padding(24)
            case .ready:
                ArchiveTable(model: model, rows: model.rows, selection: model.selection, sort: model.sort,
                             ascending: model.ascending, showsFolder: model.isSearching)
                    .overlay {
                        if model.rows.isEmpty {
                            Text(emptyText)
                                .foregroundStyle(Theme.muted)
                                .padding(24)
                        }
                    }
            }
        }
    }

    private var emptyText: LocalizedStringKey {
        if model.isSearching { return "Nothing here matches your search." }
        return model.canGoUp ? "This folder is empty." : "The archive is empty."
    }
}

/// The folders from the archive down to the one shown; a click goes there.
private struct ArchivePathBar: View {
    let model: ArchiveBrowserModel

    var body: some View {
        // The last folder is the one that matters when the row is short.
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if model.breadcrumb.isEmpty {
                        crumb(model.url.lastPathComponent, id: ArchiveTree.root, isLast: true)
                    } else {
                        // Inside a folder the archive is a symbol: the room goes to where the user is.
                        Button {
                            model.show(folder: ArchiveTree.root)
                        } label: {
                            Image(systemName: "doc.zipper").foregroundStyle(Theme.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: model.url.lastPathComponent))
                        .accessibilityLabel(Text(verbatim: model.url.lastPathComponent))
                        .id(ArchiveTree.root)
                    }
                    ForEach(model.breadcrumb, id: \.id) { part in
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                        crumb(part.name, id: part.id, isLast: part.id == model.folder)
                    }
                }
                .padding(.horizontal, 2)
            }
            .onChange(of: model.folder) { _, folder in
                proxy.scrollTo(folder, anchor: .trailing)
            }
            .onAppear { proxy.scrollTo(model.folder, anchor: .trailing) }
        }
    }

    private func crumb(_ name: String, id: Int, isLast: Bool) -> some View {
        Button {
            model.show(folder: id)
        } label: {
            Text(verbatim: name)
                .font(.callout.weight(isLast ? .semibold : .regular))
                .foregroundStyle(isLast ? Theme.text : Theme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: isLast ? 220 : 130)
                .fixedSize()
        }
        .buttonStyle(.plain)
        .id(id)
    }
}

/// How much there is, what is selected, and whatever is running or was
/// just done.
private struct ArchiveStatusBar: View {
    @Bindable var model: ArchiveBrowserModel
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 10) {
            if let activity = model.activity {
                running(activity)
            } else if let notice = model.notice {
                said(notice)
            } else {
                summary
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(.horizontal, 18)
        .frame(height: 34)
    }

    private var summary: Text {
        guard let tree = model.tree, model.phase == .ready else { return Text(verbatim: "") }
        let chosen = model.selection
        let nodes = (chosen.isEmpty ? model.rows : model.rows.filter(chosen.contains)).map { tree.nodes[$0] }
        let size = Int64(clamping: nodes.reduce(UInt64(0)) { $0 &+ $1.size }).formatted(.byteCount(style: .file).locale(locale))
        return chosen.isEmpty ? Text("\(nodes.count) items, \(size)") : Text("\(nodes.count) of \(model.rows.count) selected, \(size)")
    }

    @ViewBuilder
    private func running(_ activity: ArchiveBrowserModel.Activity) -> some View {
        switch activity {
        case .extracting(let percent, let name):
            progress("Extracting…", percent: percent, name: name)
        case .testing(let percent, let name):
            progress("Testing…", percent: percent, name: name)
        case .previewing:
            ProgressView().controlSize(.small)
            Text("Getting the file ready…").foregroundStyle(Theme.muted)
        case .changing(let percent, let name):
            progress("Saving changes…", percent: percent, name: name)
        }
        Button("Stop") { model.stop() }
            .controlSize(.small)
    }

    @ViewBuilder
    private func progress(_ title: LocalizedStringKey, percent: Int, name: String?) -> some View {
        Text(title).foregroundStyle(Theme.text)
        ProgressView(value: Double(percent), total: 100)
            .tint(Theme.accent)
            .frame(width: 120)
        if let name {
            Text(verbatim: name)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func said(_ notice: ArchiveBrowserModel.Notice) -> some View {
        switch notice {
        case .intact:
            line("Every file in this archive is intact.", systemImage: "checkmark.circle.fill", color: Theme.good)
        case .damaged:
            line("Some files in this archive are damaged.", systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
        case .extracted(let count):
            line("Extracted \(count) items.", systemImage: "checkmark.circle.fill", color: Theme.good)
        case .incomplete(let missing, let damaged):
            if let first = missing.first {
                line(missing.count == 1 ? "Couldn't extract \(first)." : "Couldn't extract \(first) and \(missing.count - 1) more.",
                     systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
                    .help(Text(verbatim: missing.joined(separator: "\n")))
            } else if damaged {
                line("Some files are damaged and may not open.", systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
            }
        case .added(let count):
            line("Added \(count) items. The archive as it was is in the Trash.", systemImage: "checkmark.circle.fill", color: Theme.good)
        case .deleted(let count):
            line("Deleted \(count) items. The archive as it was is in the Trash.", systemImage: "checkmark.circle.fill", color: Theme.good)
        case .leftOut(let names):
            if let first = names.first {
                line(names.count == 1 ? "Couldn't read \(first), so it wasn't added." : "Couldn't read \(first) and \(names.count - 1) more, so they weren't added.",
                     systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
                    .help(Text(verbatim: names.joined(separator: "\n")))
            }
        case .notDeleted(let names):
            if let first = names.first {
                line(names.count == 1 ? "Couldn't delete \(first)." : "Couldn't delete \(first) and \(names.count - 1) more.",
                     systemImage: "exclamationmark.triangle.fill", color: Theme.warning)
                    .help(Text(verbatim: names.joined(separator: "\n")))
            }
        case .failed(let message):
            Label {
                Text(verbatim: message).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail)
            } icon: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.critical)
            }
            .help(Text(verbatim: message))
        }
        Button {
            model.notice = nil
        } label: {
            Image(systemName: "xmark").font(.caption2.weight(.bold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.muted)
        .help(Text("Dismiss"))
        .accessibilityLabel(Text("Dismiss"))
    }

    private func line(_ text: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        Label {
            Text(text).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
    }
}

/// Asked in the window, in place of the list; the password is kept only
/// while the window is open.
private struct ArchivePasswordForm: View {
    let model: ArchiveBrowserModel
    let wrong: Bool
    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.title)
                .foregroundStyle(Theme.accent)
            Text(wrong ? "The password is wrong. Try again." : "This archive needs a password.")
                .foregroundStyle(wrong ? Theme.critical : Theme.text)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
                .frame(width: 240)
            HStack {
                Button("Cancel") { model.answerPassword(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Open", action: submit)
                    .mainButton()
                    .disabled(password.isEmpty)
            }
        }
        .padding(24)
        .onAppear { focused = true }
    }

    private func submit() {
        guard !password.isEmpty else { return }
        model.answerPassword(password)
    }
}

/// What 7-Zip says about the archive itself.
struct ArchiveInfoView: View {
    let archive: OpenedArchive
    let name: String
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: name)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                if let type = archive.info.type { row("Format", type.uppercased()) }
                row("Files", root.fileCount.formatted(.number.locale(locale)))
                row("Size when extracted", bytes(root.size))
                if let size = archive.info.physicalSize { row("Size of the archive", bytes(size)) }
                if archive.parts.count > 1 { row("Parts", archive.parts.count.formatted(.number.locale(locale))) }
                if let method = archive.info.method, !method.isEmpty { row("Method", method) }
                if archive.info.isSolid == true { row("Solid", String(localized: "Yes", bundle: AppLocale.bundle)) }
                if root.isEncrypted { row("Password", String(localized: "Needed for some or all files", bundle: AppLocale.bundle)) }
            }
            .font(.callout)
            if let comment = archive.info.comment, !comment.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Comment").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    ScrollView {
                        Text(verbatim: comment)
                            .font(.callout)
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
            }
            if !archive.info.warnings.isEmpty {
                WarningLabel("7-Zip read this archive with warnings. Some details may be missing.")
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }

    private var root: ArchiveNode { archive.tree.nodes[ArchiveTree.root] }

    private func bytes(_ count: UInt64) -> String {
        Int64(clamping: count).formatted(.byteCount(style: .file).locale(locale))
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Theme.muted)
            Text(verbatim: value).foregroundStyle(Theme.text).monospacedDigit()
        }
    }
}
