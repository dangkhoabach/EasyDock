import AppKit
import EasyDockCore

/// What the grid of apps shows and what the keys and the pointer do to it,
/// with no window: pages, an open folder, what is typed and what it finds,
/// which tile the arrow keys are on. Every change to the layout is stored
/// as it is made.
@MainActor
final class LauncherModel {
    /// What a slot holds.
    enum Tile: Equatable, Identifiable {
        case app(LauncherApp)
        case folder(LauncherLayout.Folder)

        var id: LauncherLayout.ItemID {
            switch self {
            case .app(let app): .app(app.path)
            case .folder(let folder): .folder(folder.id)
            }
        }

        var name: String {
            switch self {
            case .app(let app): app.name
            case .folder(let folder): folder.name
            }
        }
    }

    let columns: Int
    let rows: Int
    var capacity: Int { columns * rows }

    private(set) var apps: [String: LauncherApp] = [:]
    private(set) var layout: LauncherLayout
    private(set) var page = 0
    /// The folder that is open over the pages.
    private(set) var openFolder: Int?
    private(set) var folderPage = 0
    /// The tile the arrow keys are on, among the ones shown.
    private(set) var selection: Int?
    /// What typing has found; nil when nothing is typed.
    private(set) var results: [LauncherApp]?
    var searchText = "" {
        didSet {
            if searchText != oldValue { search() }
        }
    }

    /// Where layouts are kept; nil keeps them in memory only.
    var store: LauncherStore?
    /// Opens an app. Tests put their own here: none is ever started by one.
    var open: (LauncherApp) -> Void = { _ in }
    /// The grid goes away.
    var onClose: () -> Void = {}
    /// Something shown has changed.
    var onChange: () -> Void = {}
    /// The name a folder starts with.
    var newFolderName = "Untitled"

    private var index = AppSearch([LauncherApp]())

    init(columns: Int = 7, rows: Int = 5) {
        self.columns = columns
        self.rows = rows
        layout = LauncherLayout(capacity: columns * rows)
    }

    // MARK: - The apps and their layout

    /// Takes the layout that was stored, or arranges the apps afresh, and
    /// brings it in line with the apps now on the Mac.
    func load(_ catalog: [LauncherApp], utilitiesFolderName: String) {
        let stored = try? store?.load(capacity: capacity)
        let start = stored?.layout ?? LauncherLayout.initial(catalog, capacity: capacity, utilitiesFolderName: utilitiesFolderName)
        setApps(catalog)
        apply(start.reconciled(with: catalog, bundleIDs: stored?.bundleIDs ?? [:]), always: stored == nil)
    }

    /// A layout from somewhere else takes the place of the one shown: the
    /// arrangement macOS's own grid had, or a fresh one.
    func replace(with layout: LauncherLayout) {
        openFolder = nil
        apply(layout.reconciled(with: Array(apps.values)), always: true)
    }

    /// The apps now on the Mac, found again while the grid is open.
    func update(_ catalog: [LauncherApp]) {
        let known = Dictionary(uniqueKeysWithValues: apps.values.compactMap { app in app.bundleID.map { (app.path, $0) } })
        let changed = Set(catalog.map(\.path)) != Set(apps.keys) || catalog.contains { apps[$0.path]?.name != $0.name }
        setApps(catalog)
        apply(layout.reconciled(with: catalog, bundleIDs: known), always: false)
        if changed { changedContent() }
    }

    var hasStoredLayout: Bool { (try? store?.load(capacity: capacity)) != nil }

    private func setApps(_ catalog: [LauncherApp]) {
        apps = Dictionary(catalog.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func apply(_ new: LauncherLayout, always: Bool = false) {
        guard new != layout || always else { return }
        layout = new
        let ids = Dictionary(uniqueKeysWithValues: apps.values.compactMap { app in app.bundleID.map { (app.path, $0) } })
        try? store?.save(new, bundleIDs: ids)
        changedContent()
    }

    private func changedContent() {
        page = min(page, max(0, layout.pages.count - 1))
        if let id = openFolder {
            if layout.folder(id) == nil {
                openFolder = nil
            } else {
                folderPage = min(folderPage, max(0, layout.pages(ofFolder: id).count - 1))
            }
        }
        index = AppSearch(layout.apps.compactMap { apps[$0] })
        if results != nil { results = found() }
        if let selection, selection >= shownTiles.count { self.selection = shownTiles.isEmpty ? nil : shownTiles.count - 1 }
        onChange()
    }

    // MARK: - What is shown

    var pageCount: Int { layout.pages.count }

    func tiles(onPage page: Int) -> [Tile] {
        guard layout.pages.indices.contains(page) else { return [] }
        return layout.pages[page].compactMap { item in
            switch item {
            case .app(let path): apps[path].map(Tile.app)
            case .folder(let folder): .folder(folder)
            }
        }
    }

    /// The apps of a folder, as many as its small picture and its pages need.
    func apps(inFolder id: Int) -> [LauncherApp] {
        (layout.folder(id)?.apps ?? []).compactMap { apps[$0] }
    }

    var folderPages: [[Tile]] {
        guard let id = openFolder else { return [] }
        return layout.pages(ofFolder: id).map { $0.compactMap { apps[$0].map(Tile.app) } }
    }

    var isSearching: Bool { results != nil }

    /// The tiles the keys move through: what was found, the open folder's
    /// page, or the page.
    var shownTiles: [Tile] {
        if let results { return results.prefix(capacity).map(Tile.app) }
        if openFolder != nil { return folderPages.indices.contains(folderPage) ? folderPages[folderPage] : [] }
        return tiles(onPage: page)
    }

    /// Columns of what is shown: a folder with few apps is narrower.
    var shownColumns: Int {
        guard !isSearching, let id = openFolder else { return columns }
        return Self.folderColumns(for: apps(inFolder: id).count, columns: columns)
    }

    static func folderColumns(for count: Int, columns: Int) -> Int {
        min(columns, max(3, count))
    }

    // MARK: - Typing

    private func search() {
        let typed = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
        results = typed ? found() : nil
        // Return opens the first one found.
        selection = typed && results?.isEmpty == false ? 0 : nil
        onChange()
    }

    private func found() -> [LauncherApp] {
        index.results(for: searchText).compactMap { apps[$0] }
    }

    // MARK: - Keys

    /// Esc: first what is typed goes, then an open folder closes, then the grid.
    func escape() {
        if !searchText.isEmpty {
            searchText = ""
        } else if openFolder != nil {
            closeFolder()
        } else {
            onClose()
        }
    }

    /// Return: the tile the keys are on.
    func activateSelection() {
        let tiles = shownTiles
        guard let selection, tiles.indices.contains(selection) else { return }
        activate(tiles[selection])
    }

    /// A click or Return: an app opens and the grid goes; a folder opens in place.
    func activate(_ tile: Tile) {
        switch tile {
        case .app(let app):
            onClose()
            open(app)
        case .folder(let folder):
            guard !isSearching else { return }
            openFolder = folder.id
            folderPage = 0
            selection = nil
            onChange()
        }
    }

    func closeFolder() {
        guard let id = openFolder else { return }
        openFolder = nil
        folderPage = 0
        // The keys are back on the folder they came from.
        selection = tiles(onPage: page).firstIndex { $0.id == .folder(id) }
        onChange()
    }

    /// An arrow key. At the side of a page it goes on to the next one.
    func moveSelection(right: Int, down: Int) {
        let tiles = shownTiles
        guard !tiles.isEmpty else { return }
        guard let current = selection, tiles.indices.contains(current) else {
            selection = 0
            onChange()
            return
        }
        let grid = LauncherGrid(size: CGSize(width: 1000, height: 1000), columns: shownColumns, rows: rows, top: 0, bottom: 0)
        if let next = grid.slot(from: current, movingBy: right, rowsDown: down, count: tiles.count) {
            selection = next
            onChange()
        } else if right != 0, !isSearching {
            let row = current / shownColumns
            guard turnPage(by: right) else { return }
            let count = shownTiles.count
            selection = min(row * shownColumns + (right > 0 ? 0 : shownColumns - 1), count - 1)
            onChange()
        }
    }

    /// ⌘← and ⌘→, a swipe, a dot. False at the first and the last page.
    @discardableResult
    func turnPage(by step: Int) -> Bool {
        guard !isSearching else { return false }
        if openFolder != nil {
            let target = folderPage + step
            guard folderPages.indices.contains(target) else { return false }
            folderPage = target
        } else {
            let target = page + step
            guard layout.pages.indices.contains(target) else { return false }
            page = target
        }
        selection = nil
        onChange()
        return true
    }

    func showPage(_ target: Int) {
        if openFolder != nil {
            guard folderPages.indices.contains(target), target != folderPage else { return }
            folderPage = target
        } else {
            guard layout.pages.indices.contains(target), target != page else { return }
            page = target
        }
        selection = nil
        onChange()
    }

    /// What a closed grid forgets: the text typed, the open folder and
    /// where the arrow keys were. The page stays.
    func reset() {
        let hook = onChange
        onChange = {}
        searchText = ""
        openFolder = nil
        folderPage = 0
        selection = nil
        onChange = hook
    }

    func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        onChange()
    }

    // MARK: - Rearranging

    /// A dragged tile let go on a page. `drop` counts the page's tiles with
    /// the dragged one left out. A page one past the last is a new page.
    func drop(_ id: LauncherLayout.ItemID, _ drop: LauncherGrid.Drop, onPage target: Int) {
        let others = tiles(onPage: target).filter { $0.id != id }
        switch drop {
        case .at(let index):
            apply(layout.moving(id, toPage: target, index: index))
        case .onto(let index):
            guard case .app(let dragged) = id, others.indices.contains(index) else {
                // A folder doesn't go into a folder: it takes the slot.
                if case .onto(let slot) = drop { apply(layout.moving(id, toPage: target, index: slot)) }
                return
            }
            switch others[index] {
            case .folder(let folder): apply(layout.adding(dragged, toFolder: folder.id))
            case .app(let app): apply(layout.makingFolder(named: newFolderName, of: dragged, onto: app.path))
            }
        }
        if layout.pages.indices.contains(target) { page = target } else { page = max(0, layout.pages.count - 1) }
        onChange()
    }

    /// A dragged app let go inside the open folder, at a slot of the page
    /// of it that is shown.
    func dropInFolder(_ app: String, at slot: Int) {
        guard let id = openFolder else { return }
        apply(layout.adding(app, toFolder: id, at: folderPage * capacity + slot))
    }

    func renameFolder(_ id: Int, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        apply(layout.renamingFolder(id, to: name))
    }
}
