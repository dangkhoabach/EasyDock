import AppKit
import EasyDockCore
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The files of the folder shown. A real `NSTableView`: an archive can hold
/// a hundred thousand items, and Finder takes files dragged out of it as
/// promises that are extracted when dropped.
struct ArchiveTable: NSViewRepresentable {
    let model: ArchiveBrowserModel
    // Read here so SwiftUI calls `updateNSView` when one changes.
    let rows: [Int]
    let selection: Set<Int>
    let sort: ArchiveSort
    let ascending: Bool
    /// While searching, each name is followed by the folder it is in.
    let showsFolder: Bool
    @Environment(\.locale) private var locale

    enum Column: String, CaseIterable {
        case name, size, packedSize, modified

        var width: CGFloat {
            switch self {
            case .name: 180
            case .size, .packedSize: 84
            case .modified: 158
            }
        }

        var title: String.LocalizationValue {
            switch self {
            case .name: "Name"
            case .size: "Size"
            case .packedSize: "Packed"
            case .modified: "Modified"
            }
        }

        var sort: ArchiveSort {
            switch self {
            case .name: .name
            case .size: .size
            case .packedSize: .packedSize
            case .modified: .modified
            }
        }
    }

    static let rowHeight: CGFloat = 30

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ArchiveTableView()
        table.coordinator = context.coordinator
        table.style = .fullWidth
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = ArchiveHeaderView(frame: NSRect(x: 0, y: 0, width: 0, height: 28))
        // With scroll bars always shown, AppKit fills the corner above the
        // scroller with a grey of its own, which stands out on a dark card.
        table.cornerView = nil
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.headerCell = ArchiveHeaderCell(textCell: "")
            tableColumn.width = column.width
            tableColumn.minWidth = column == .name ? 160 : column.width
            tableColumn.maxWidth = column == .name ? 10_000 : column.width
            tableColumn.resizingMask = column == .name ? .autoresizingMask : []
            table.addTableColumn(tableColumn)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.registerForDraggedTypes([.fileURL])
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        context.coordinator.table = table
        model.showPreview = { [weak coordinator = context.coordinator] urls in coordinator?.showPreview(urls) }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        // The name takes what the other columns leave, at every width.
        scroll.contentView.postsFrameChangedNotifications = true
        context.coordinator.watchWidth(of: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(rows: rows, selection: selection, sort: sort, ascending: ascending, showsFolder: showsFolder, locale: locale)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSFilePromiseProviderDelegate,
                             @preconcurrency QLPreviewPanelDataSource {
        let model: ArchiveBrowserModel
        weak var table: ArchiveTableView?
        private var rows: [Int] = []
        private var rowOf: [Int: Int] = [:]
        private var showsFolder = false
        private var locale = Locale.current
        private var sort = ArchiveSort.name
        private var ascending = true
        private var isSyncing = false
        private var icons: [String: NSImage] = [:]
        private var previewItems: [URL] = []
        private var drag: DragExtraction?

        init(model: ArchiveBrowserModel) {
            self.model = model
        }

        func watchWidth(of clip: NSClipView) {
            NotificationCenter.default.addObserver(self, selector: #selector(widthChanged), name: NSView.frameDidChangeNotification, object: clip)
        }

        @objc private func widthChanged() {
            table?.sizeToFit()
        }

        func update(rows: [Int], selection: Set<Int>, sort: ArchiveSort, ascending: Bool, showsFolder: Bool, locale: Locale) {
            guard let table else { return }
            let languageChanged = locale != self.locale
            self.locale = locale
            if languageChanged || sort != self.sort || ascending != self.ascending {
                self.sort = sort
                self.ascending = ascending
                for (column, tableColumn) in zip(Column.allCases, table.tableColumns) {
                    guard let cell = tableColumn.headerCell as? ArchiveHeaderCell else { continue }
                    cell.stringValue = String(localized: column.title, bundle: AppLocale.bundle)
                    cell.alignment = column == .name ? .left : .right
                    cell.ascending = column.sort == sort ? ascending : nil
                }
                table.headerView?.needsDisplay = true
            }
            if rows != self.rows || showsFolder != self.showsFolder || languageChanged {
                self.rows = rows
                self.showsFolder = showsFolder
                rowOf = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1, $0) })
                isSyncing = true
                table.reloadData()
                isSyncing = false
                table.scrollRowToVisible(0)
            }
            let wanted = IndexSet(selection.compactMap { rowOf[$0] })
            if wanted != table.selectedRowIndexes {
                isSyncing = true
                table.selectRowIndexes(wanted, byExtendingSelection: false)
                isSyncing = false
                if let first = wanted.first { table.scrollRowToVisible(first) }
            }
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let identifier = NSUserInterfaceItemIdentifier("row")
            if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? ArchiveRowView { return reused }
            let view = ArchiveRowView()
            view.identifier = identifier
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = Column(rawValue: tableColumn.identifier.rawValue), let tree = model.tree,
                  rows.indices.contains(row) else { return nil }
            let node = tree.nodes[rows[row]]
            if column == .name {
                let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? ArchiveNameCell ?? ArchiveNameCell(identifier: tableColumn.identifier)
                var folder: String?
                if showsFolder {
                    let above = tree.path(to: node.parent).map { tree.nodes[$0].name }.joined(separator: "/")
                    folder = above.isEmpty ? nil : above
                }
                cell.show(name: node.name, folder: folder, icon: icon(for: node), isEncrypted: node.isEncrypted && !node.isFolder)
                return cell
            }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? ArchiveFigureCell ?? ArchiveFigureCell(identifier: tableColumn.identifier)
            switch column {
            case .size: cell.show(bytes(node.size))
            case .packedSize: cell.show(node.isFolder && node.packedSize == 0 ? "" : bytes(node.packedSize))
            case .modified: cell.show(node.modifiedWallSeconds.map(date) ?? "")
            case .name: break
            }
            return cell
        }

        private func bytes(_ count: UInt64) -> String {
            Int64(clamping: count).formatted(.byteCount(style: .file).locale(locale))
        }

        private func date(_ wallSeconds: Int64) -> String {
            ArchiveEntry.date(wallSeconds: wallSeconds, in: .current)
                .formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(locale))
        }

        /// By kind of file, as Finder shows it; one picture for each ending.
        private func icon(for node: ArchiveNode) -> NSImage {
            let key = node.isFolder ? "/" : (node.name as NSString).pathExtension.lowercased()
            if let known = icons[key] { return known }
            let type = node.isFolder ? UTType.folder : UTType(filenameExtension: key) ?? .data
            let image = NSWorkspace.shared.icon(for: type)
            icons[key] = image
            return image
        }

        // MARK: Selection and sorting

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            let chosen = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil })
            if chosen != model.selection { model.selection = chosen }
        }

        func tableView(_ tableView: NSTableView, mouseDownInHeaderOf tableColumn: NSTableColumn) {
            guard let column = Column(rawValue: tableColumn.identifier.rawValue) else { return }
            model.sort(by: column.sort)
        }

        // MARK: Opening

        /// The rows an action is for: the one clicked when it is outside
        /// the selection, as in Finder; otherwise the selection.
        private func targets() -> [Int] {
            guard let table else { return [] }
            let clicked = table.clickedRow
            let indexes = clicked >= 0 && !table.selectedRowIndexes.contains(clicked) ? IndexSet(integer: clicked) : table.selectedRowIndexes
            return indexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        }

        @objc func openClicked() {
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            model.open(rows[table.clickedRow])
        }

        func openSelection() {
            let chosen = targets()
            guard let tree = model.tree, let first = chosen.first else { return }
            if chosen.count == 1, tree.nodes[first].isFolder {
                model.show(folder: first)
            } else {
                model.preview(chosen)
            }
        }

        func previewSelection() {
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
                QLPreviewPanel.shared().orderOut(nil)
            } else {
                model.preview(targets())
            }
        }

        // MARK: Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let chosen = targets()
            let bundle = AppLocale.bundle
            guard let tree = model.tree, let first = chosen.first else {
                // On the empty part of the list.
                if model.canChange {
                    let item = NSMenuItem(title: String(localized: "Add Files…", bundle: bundle), action: #selector(menuAdd), keyEquivalent: "")
                    item.target = self
                    menu.addItem(item)
                }
                return
            }
            func add(_ title: String, _ action: Selector, enabled: Bool = true) {
                let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
                item.target = self
                item.representedObject = chosen
                menu.addItem(item)
            }
            if chosen.count == 1, tree.nodes[first].isFolder {
                add(String(localized: "Open", bundle: bundle), #selector(menuOpen))
            } else {
                let files = chosen.filter { !tree.nodes[$0].isFolder }
                add(String(localized: "Quick Look", bundle: bundle), #selector(menuPreview), enabled: !files.isEmpty && model.activity == nil)
                if chosen.count == 1, ArchiveOpening.isOffered(for: tree.nodes[first]) {
                    add(String(localized: "Open with Its App", bundle: bundle), #selector(menuOpenOutside), enabled: model.activity == nil)
                }
            }
            menu.addItem(.separator())
            add(String(localized: "Extract…", bundle: bundle), #selector(menuExtract), enabled: model.activity == nil)
            add(String(localized: "Copy Name", bundle: bundle), #selector(menuCopyName))
            if model.editRefusal == nil {
                menu.addItem(.separator())
                add(String(localized: "Delete", bundle: bundle), #selector(menuDelete), enabled: model.canChange)
            }
        }

        @objc private func menuAdd(_ sender: Any?) {
            model.addFiles()
        }

        @objc private func menuDelete(_ sender: Any?) {
            model.selection = Set(chosen(sender))
            model.deleteSelection()
        }

        private func chosen(_ sender: Any?) -> [Int] {
            (sender as? NSMenuItem)?.representedObject as? [Int] ?? []
        }

        @objc private func menuOpen(_ sender: Any?) {
            if let first = chosen(sender).first { model.open(first) }
        }

        @objc private func menuPreview(_ sender: Any?) {
            model.preview(chosen(sender))
        }

        @objc private func menuOpenOutside(_ sender: Any?) {
            if let first = chosen(sender).first { model.openWithItsApp(first) }
        }

        @objc private func menuExtract(_ sender: Any?) {
            model.selection = Set(chosen(sender))
            model.extractSelection()
        }

        @objc private func menuCopyName(_ sender: Any?) {
            guard let tree = model.tree else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(chosen(sender).map { tree.nodes[$0].name }.joined(separator: "\n"), forType: .string)
        }

        // MARK: Quick Look

        func showPreview(_ urls: [URL]) {
            previewItems = urls
            guard let panel = QLPreviewPanel.shared() else { return }
            table?.window?.makeFirstResponder(table)
            if panel.isVisible {
                panel.reloadData()
            } else {
                panel.makeKeyAndOrderFront(nil)
            }
        }

        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewItems.count }

        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
            previewItems.indices.contains(index) ? previewItems[index] as NSURL : nil
        }

        // MARK: Dropping in

        private static let fileURLs: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            // What is dragged out of an archive window isn't taken back in.
            guard info.draggingSource == nil, model.canChange,
                  info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: Self.fileURLs) else { return [] }
            // Into the folder shown, whichever row the pointer is over.
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: Self.fileURLs) as? [URL],
                  !urls.isEmpty else { return false }
            // Once the drop is over: a question may come first.
            DispatchQueue.main.async { [model] in model.add(urls) }
            return true
        }

        // MARK: Dragging out

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard let tree = model.tree, rows.indices.contains(row), model.activity == nil else { return nil }
            let node = tree.nodes[rows[row]]
            let type = node.isFolder ? UTType.folder : UTType(filenameExtension: (node.name as NSString).pathExtension) ?? .data
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = rows[row]
            return provider
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                       forRowIndexes rowIndexes: IndexSet) {
            drag = DragExtraction(model: model, ids: rowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil })
        }

        nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            let id = filePromiseProvider.userInfo as? Int
            return MainActor.assumeIsolated {
                guard let id, let tree = model.tree, tree.nodes.indices.contains(id) else { return "" }
                return tree.nodes[id].name
            }
        }

        /// Asked on the main queue, where the model lives.
        nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { .main }

        /// Everything dragged is extracted in one run, into the folder it
        /// was dropped on; each promise then takes its own item.
        nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                                             completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
            let id = filePromiseProvider.userInfo as? Int
            MainActor.assumeIsolated {
                guard let id, let drag else {
                    completionHandler(CocoaError(.fileWriteUnknown))
                    return
                }
                Task { @MainActor in
                    let made = await drag.items(into: url.deletingLastPathComponent())[id]
                    guard let made else {
                        completionHandler(CocoaError(.fileWriteUnknown))
                        return
                    }
                    // Finder chose the name; nothing is ever written over.
                    if made.path != url.path, !FileManager.default.fileExists(atPath: url.path) {
                        try? FileManager.default.moveItem(at: made, to: url)
                    }
                    completionHandler(nil)
                }
            }
        }
    }
}

/// One drag out of the window: a single extraction, however many items.
@MainActor
private final class DragExtraction {
    private let model: ArchiveBrowserModel
    private let ids: [Int]
    private var work: Task<[Int: URL], Never>?

    init(model: ArchiveBrowserModel, ids: [Int]) {
        self.model = model
        self.ids = ids
    }

    func items(into folder: URL) async -> [Int: URL] {
        if work == nil {
            work = Task { [model, ids] in
                guard let tree = model.tree, let result = await model.extract(ids, into: folder) else { return [:] }
                let placed = Dictionary(result.placed.map { ($0.path, $0.url) }, uniquingKeysWith: { first, _ in first })
                var made: [Int: URL] = [:]
                for id in ids {
                    made[id] = placed[tree.outputPath(of: id)]
                }
                return made
            }
        }
        return await work?.value ?? [:]
    }
}

// MARK: - Views

/// The table itself: keys as in Finder, and Quick Look's panel.
final class ArchiveTableView: NSTableView {
    weak var coordinator: ArchiveTable.Coordinator?

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 49: coordinator?.previewSelection()                              // space
        case 36, 76: coordinator?.openSelection()                             // return, enter
        case 125 where command: coordinator?.openSelection()                  // ⌘↓
        case 126 where command: coordinator?.model.goUp()                     // ⌘↑
        case 33 where command, 51 where !command: coordinator?.model.goBack() // ⌘[, delete
        case 51 where command: coordinator?.model.deleteSelection()           // ⌘delete
        default: super.keyDown(with: event)
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    // AppKit calls the two below on the main thread, which their
    // declarations don't say.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = coordinator }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil }
    }
}

/// Only the names and a line under them: no band of its own behind the
/// header, which sits on the card like the rest of the table.
private final class ArchiveHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        guard let tableView else { return }
        for (index, column) in tableView.tableColumns.enumerated() {
            column.headerCell.draw(withFrame: headerRect(ofColumn: index), in: self)
        }
        NSColor(Theme.border).setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}

/// The selection in EasyDock's own color, with the text left as it is.
private final class ArchiveRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(Theme.selection).setFill()
        bounds.fill()
    }
}

/// A column's name in the small bold type of EasyDock's tables, with an
/// arrow on the one the list is sorted by.
private final class ArchiveHeaderCell: NSTableHeaderCell {
    /// nil when the list isn't sorted by this column.
    var ascending: Bool?

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let color = NSColor(ascending == nil ? Theme.muted : Theme.accent)
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        let arrow = ascending.map { $0 ? " ↑" : " ↓" } ?? ""
        let text = NSAttributedString(string: stringValue + arrow, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        let inset: CGFloat = 12
        let x = alignment == .right ? cellFrame.maxX - inset - size.width : cellFrame.minX + inset
        text.draw(at: NSPoint(x: max(x, cellFrame.minX + 2), y: cellFrame.midY - size.height / 2))
    }

    override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView) {
        drawInterior(withFrame: cellFrame, in: controlView)
    }
}

/// The icon, the name, a lock on a file that needs the password, and
/// while searching the folder the item is in.
private final class ArchiveNameCell: NSTableCellView {
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let folder = NSTextField(labelWithString: "")
    private let lock = NSImageView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.font = .systemFont(ofSize: NSFont.systemFontSize(for: .regular) - 1)
        name.textColor = NSColor(Theme.text)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folder.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        folder.textColor = NSColor(Theme.muted)
        folder.lineBreakMode = .byTruncatingHead
        folder.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        folder.setContentHuggingPriority(.defaultLow, for: .horizontal)
        lock.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: String(localized: "Needs the password", bundle: AppLocale.bundle))
        lock.contentTintColor = NSColor(Theme.muted)
        lock.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        let stack = NSStackView(views: [icon, name, lock, folder])
        stack.orientation = .horizontal
        stack.spacing = 7
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        imageView = icon
        textField = name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(name text: String, folder path: String?, icon image: NSImage, isEncrypted: Bool) {
        name.stringValue = text
        icon.image = image
        lock.isHidden = !isEncrypted
        folder.stringValue = path ?? ""
        folder.isHidden = path == nil
    }
}

/// A size or a date, set against the right edge in even digits.
private final class ArchiveFigureCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .regular) - 1, weight: .regular)
        label.textColor = NSColor(Theme.muted)
        label.alignment = .right
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ text: String) {
        label.stringValue = text
    }
}
