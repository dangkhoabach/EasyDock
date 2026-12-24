import Foundation

/// Where every app is in the grid: pages of apps and folders, a folder
/// holding apps.
///
/// Every change gives a new layout, and every layout is sound: an app is in
/// it once, no page holds more than its slots, no page and no folder is
/// empty. There is no way to make one that isn't, so one that isn't is
/// never stored.
public struct LauncherLayout: Equatable, Sendable {
    public struct Folder: Equatable, Sendable, Identifiable {
        public let id: Int
        public var name: String
        /// Paths, in order. Shown a page of slots at a time.
        public var apps: [String]

        public init(id: Int, name: String, apps: [String]) {
            self.id = id
            self.name = name
            self.apps = apps
        }
    }

    public enum Item: Equatable, Sendable {
        /// By its path.
        case app(String)
        case folder(Folder)

        public var id: ItemID {
            switch self {
            case .app(let path): .app(path)
            case .folder(let folder): .folder(folder.id)
            }
        }
    }

    public enum ItemID: Hashable, Sendable {
        case app(String)
        case folder(Int)
    }

    public private(set) var pages: [[Item]]
    /// Slots on a page: columns times rows.
    public let capacity: Int

    public init(pages: [[Item]] = [], capacity: Int) {
        self.pages = pages
        self.capacity = max(1, capacity)
        normalize()
    }

    // MARK: - Reading

    /// Every app, in the order of the grid, a folder's apps where it stands.
    public var apps: [String] {
        pages.flatMap { page in
            page.flatMap { item -> [String] in
                switch item {
                case .app(let path): [path]
                case .folder(let folder): folder.apps
                }
            }
        }
    }

    public var folders: [Folder] {
        pages.flatMap { page in
            page.compactMap { if case .folder(let folder) = $0 { folder } else { nil } }
        }
    }

    public func folder(_ id: Int) -> Folder? {
        folders.first { $0.id == id }
    }

    /// The page and slot of an app or a folder that stands on a page.
    public func position(of id: ItemID) -> (page: Int, index: Int)? {
        for (page, items) in pages.enumerated() {
            if let index = items.firstIndex(where: { $0.id == id }) { return (page, index) }
        }
        return nil
    }

    /// The folder an app is in; nil when it stands on a page or isn't there.
    public func folder(holding app: String) -> Folder? {
        folders.first { $0.apps.contains(app) }
    }

    /// A folder's apps a page at a time.
    public func pages(ofFolder id: Int) -> [[String]] {
        guard let apps = folder(id)?.apps else { return [] }
        return stride(from: 0, to: apps.count, by: capacity).map { Array(apps[$0..<min($0 + capacity, apps.count)]) }
    }

    // MARK: - Changing

    /// Puts an app or a folder at a slot of a page, the others making room.
    /// An app in a folder comes out of it. `page` one past the last makes a
    /// new page. A page that is full sends its last item on to the next.
    public func moving(_ id: ItemID, toPage page: Int, index: Int) -> LauncherLayout {
        var layout = self
        guard let item = layout.take(id), page >= 0 else { return self }
        let page = min(page, layout.pages.count)
        if page == layout.pages.count { layout.pages.append([]) }
        layout.pages[page].insert(item, at: min(max(index, 0), layout.pages[page].count))
        layout.normalize()
        return layout
    }

    /// Dropping `app` on `target`, an app on a page: a folder of the two
    /// stands where `target` stood.
    public func makingFolder(named name: String, of app: String, onto target: String) -> LauncherLayout {
        var layout = self
        guard app != target, layout.take(.app(app)) != nil, let place = layout.position(of: .app(target)) else { return self }
        let id = (folders.map(\.id).max() ?? 0) + 1
        layout.pages[place.page][place.index] = .folder(Folder(id: id, name: name, apps: [target, app]))
        layout.normalize()
        return layout
    }

    /// Puts an app at the end of a folder, or at `index` in it. An app
    /// already in the folder moves within it.
    public func adding(_ app: String, toFolder id: Int, at index: Int? = nil) -> LauncherLayout {
        var layout = self
        guard folder(id) != nil, layout.take(.app(app)) != nil, let place = layout.position(of: .folder(id)),
              case .folder(var folder) = layout.pages[place.page][place.index] else { return self }
        folder.apps.insert(app, at: min(max(index ?? folder.apps.count, 0), folder.apps.count))
        layout.pages[place.page][place.index] = .folder(folder)
        layout.normalize()
        return layout
    }

    public func renamingFolder(_ id: Int, to name: String) -> LauncherLayout {
        var layout = self
        guard let place = position(of: .folder(id)), case .folder(var folder) = pages[place.page][place.index] else { return self }
        folder.name = name
        layout.pages[place.page][place.index] = .folder(folder)
        return layout
    }

    /// Apps that are no longer on the Mac leave; a folder left empty goes
    /// with them.
    public func removing(_ apps: Set<String>) -> LauncherLayout {
        guard !apps.isEmpty else { return self }
        var layout = self
        layout.pages = pages.map { page in
            page.compactMap { item -> Item? in
                switch item {
                case .app(let path): return apps.contains(path) ? nil : item
                case .folder(var folder):
                    folder.apps.removeAll(where: apps.contains)
                    return .folder(folder)
                }
            }
        }
        layout.normalize()
        return layout
    }

    /// Newly installed apps: after the last item of the last page, on a new
    /// page when that one is full.
    public func appending(_ apps: [String]) -> LauncherLayout {
        let held = Set(self.apps)
        var seen = Set<String>()
        let new = apps.filter { !held.contains($0) && seen.insert($0).inserted }
        guard !new.isEmpty else { return self }
        var layout = self
        if layout.pages.isEmpty { layout.pages.append([]) }
        layout.pages[layout.pages.count - 1] += new.map(Item.app)
        layout.normalize()
        return layout
    }

    /// The same app at another path: it keeps its place.
    public func replacing(_ old: String, with new: String) -> LauncherLayout {
        guard old != new, !apps.contains(new) else { return self }
        var layout = self
        layout.pages = pages.map { page in
            page.map { item -> Item in
                switch item {
                case .app(let path): return path == old ? .app(new) : item
                case .folder(var folder):
                    folder.apps = folder.apps.map { $0 == old ? new : $0 }
                    return .folder(folder)
                }
            }
        }
        return layout
    }

    /// The layout brought in line with the apps now on the Mac: an app that
    /// moved keeps its place when its bundle identifier says which one it
    /// is, apps that are gone leave, new ones come at the end by name.
    /// `bundleIDs`: what the layout's own apps were known by when stored.
    public func reconciled(with catalog: [LauncherApp], bundleIDs: [String: String] = [:]) -> LauncherLayout {
        let present = Set(catalog.map(\.path))
        var layout = self
        var held = Set(apps)
        for gone in apps where !present.contains(gone) {
            guard let bundleID = bundleIDs[gone] else { continue }
            let candidates = catalog.filter { $0.bundleID == bundleID && !held.contains($0.path) }
            if candidates.count == 1, let found = candidates.first {
                layout = layout.replacing(gone, with: found.path)
                held.insert(found.path)
            }
        }
        layout = layout.removing(Set(layout.apps).subtracting(present))
        let placed = Set(layout.apps)
        let new = catalog.filter { !placed.contains($0.path) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return layout.appending(new.map(\.path))
    }

    /// The order a grid starts in when there is none to take over: macOS's
    /// own apps, a folder with the ones from Utilities, then the rest; each
    /// by name.
    public static func initial(_ catalog: [LauncherApp], capacity: Int, utilitiesFolderName: String) -> LauncherLayout {
        func sorted(_ origin: LauncherApp.Origin) -> [String] {
            catalog.filter { $0.origin == origin }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map(\.path)
        }
        var items = sorted(.system).map(Item.app)
        let utilities = sorted(.utilities)
        if !utilities.isEmpty { items.append(.folder(Folder(id: 1, name: utilitiesFolderName, apps: utilities))) }
        items += sorted(.other).map(Item.app)
        return LauncherLayout(pages: [items], capacity: capacity)
    }

    // MARK: - Keeping it sound

    /// Takes an item out of wherever it is, leaving the rest as it stands.
    private mutating func take(_ id: ItemID) -> Item? {
        if let place = position(of: id) {
            return pages[place.page].remove(at: place.index)
        }
        guard case .app(let path) = id else { return nil }
        for (page, items) in pages.enumerated() {
            for (index, item) in items.enumerated() {
                guard case .folder(var folder) = item, let inside = folder.apps.firstIndex(of: path) else { continue }
                folder.apps.remove(at: inside)
                pages[page][index] = .folder(folder)
                return .app(path)
            }
        }
        return nil
    }

    private mutating func normalize() {
        var seenApps = Set<String>()
        var seenFolders = Set<Int>()
        pages = pages.map { page in
            page.compactMap { item -> Item? in
                switch item {
                case .app(let path):
                    return seenApps.insert(path).inserted ? item : nil
                case .folder(var folder):
                    folder.apps = folder.apps.filter { seenApps.insert($0).inserted }
                    guard !folder.apps.isEmpty, seenFolders.insert(folder.id).inserted else { return nil }
                    return .folder(folder)
                }
            }
        }
        // What a page can't hold goes to the front of the next one.
        var page = 0
        while page < pages.count {
            if pages[page].count > capacity {
                let over = Array(pages[page][capacity...])
                pages[page].removeSubrange(capacity...)
                if page + 1 == pages.count { pages.append([]) }
                pages[page + 1].insert(contentsOf: over, at: 0)
            }
            page += 1
        }
        pages.removeAll(where: \.isEmpty)
    }
}
