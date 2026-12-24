import Foundation
import GRDB

/// The arrangement macOS's own app grid kept, up to macOS 15, in a SQLite
/// file of the Dock's: read so that a user's pages and folders can be
/// taken over. Always read from a copy; the file itself is never opened.
///
/// Its tables: `items(rowid, type, parent_id, ordering)` is the tree, with
/// type 1 a root, 3 a page, 2 a folder, 4 an app; a folder has pages of its
/// own. `apps(item_id, title, bundleid, bookmark)` and
/// `groups(item_id, title)` name them, and `dbinfo` holds the root's id
/// under "launchpad_root".
public enum LegacyLayout {
    public struct App: Equatable, Sendable {
        public let title: String
        public let bundleID: String?
        /// A Foundation bookmark of the app's bundle.
        public let bookmark: Data?

        public init(title: String, bundleID: String?, bookmark: Data? = nil) {
            self.title = title
            self.bundleID = bundleID
            self.bookmark = bookmark
        }
    }

    public enum Item: Equatable, Sendable {
        case app(App)
        case folder(name: String, apps: [App])
    }

    public struct Arrangement: Equatable, Sendable {
        public var pages: [[Item]]
        /// Rows of a kind this doesn't know, or with no place in the tree.
        public var skipped: Int

        public init(pages: [[Item]], skipped: Int = 0) {
            self.pages = pages
            self.skipped = skipped
        }

        public var appCount: Int {
            pages.joined().reduce(0) { count, item in
                switch item {
                case .app: count + 1
                case .folder(_, let apps): count + apps.count
                }
            }
        }
    }

    private enum Kind: Int {
        case root = 1, folder = 2, page = 3, app = 4
    }

    /// Reads a copy of the file. Throws when it isn't that file.
    public static func read(copyAt path: String) throws -> Arrangement {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: path, configuration: configuration)
        return try queue.read { db in
            var children: [Int64: [(id: Int64, kind: Int)]] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT rowid, type, parent_id FROM items ORDER BY ordering, rowid") {
                children[row["parent_id"] ?? 0, default: []].append((row["rowid"], row["type"] ?? 0))
            }
            var apps: [Int64: App] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT item_id, title, bundleid, bookmark FROM apps") {
                apps[row["item_id"]] = App(title: row["title"] ?? "", bundleID: row["bundleid"], bookmark: row["bookmark"])
            }
            var names: [Int64: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT item_id, title FROM groups") {
                names[row["item_id"]] = row["title"] ?? ""
            }
            let stored = try String.fetchOne(db, sql: "SELECT value FROM dbinfo WHERE key = 'launchpad_root'").flatMap(Int64.init)
            let firstRoot = try Int64.fetchOne(db, sql: "SELECT rowid FROM items WHERE type = 1 ORDER BY rowid LIMIT 1")
            guard let root = stored ?? firstRoot else { return Arrangement(pages: []) }

            var used = 1
            func appsOf(page: Int64) -> [App] {
                (children[page] ?? []).compactMap { child in
                    guard child.kind == Kind.app.rawValue, let app = apps[child.id] else { return nil }
                    used += 1
                    return app
                }
            }
            var pages: [[Item]] = []
            for page in children[root] ?? [] where page.kind == Kind.page.rawValue {
                used += 1
                var items: [Item] = []
                for child in children[page.id] ?? [] {
                    if child.kind == Kind.app.rawValue, let app = apps[child.id] {
                        used += 1
                        items.append(.app(app))
                    } else if child.kind == Kind.folder.rawValue {
                        used += 1
                        var inside: [App] = []
                        for folderPage in children[child.id] ?? [] where folderPage.kind == Kind.page.rawValue {
                            used += 1
                            inside += appsOf(page: folderPage.id)
                        }
                        items.append(.folder(name: names[child.id] ?? "", apps: inside))
                    }
                }
                pages.append(items)
            }
            let total = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM items") ?? 0
            return Arrangement(pages: pages, skipped: max(0, total - used))
        }
    }

    /// The old arrangement as a layout of the apps now on the Mac. An app
    /// is matched by its bundle identifier when only one app has it, then
    /// by the path its bookmark leads to (`resolve`). An app that is gone
    /// is left out; an app the old grid didn't have comes at the end.
    public static func layout(from arrangement: Arrangement, catalog: [LauncherApp], capacity: Int,
                              resolve: (Data) -> String?) -> LauncherLayout {
        var byBundleID: [String: [LauncherApp]] = [:]
        var byPath: [String: LauncherApp] = [:]
        for app in catalog {
            if let bundleID = app.bundleID { byBundleID[bundleID, default: []].append(app) }
            byPath[app.resolvedPath] = app
            byPath[app.path] = app
        }
        func match(_ app: App) -> String? {
            if let bundleID = app.bundleID, let found = byBundleID[bundleID], found.count == 1 { return found[0].path }
            guard let bookmark = app.bookmark, let path = resolve(bookmark) else { return nil }
            return byPath[path]?.path
        }
        var folderID = 0
        let pages = arrangement.pages.map { page in
            page.compactMap { item -> LauncherLayout.Item? in
                switch item {
                case .app(let app):
                    return match(app).map(LauncherLayout.Item.app)
                case .folder(let name, let apps):
                    folderID += 1
                    return .folder(LauncherLayout.Folder(id: folderID, name: name, apps: apps.compactMap(match)))
                }
            }
        }
        return LauncherLayout(pages: pages, capacity: capacity).reconciled(with: catalog)
    }
}
