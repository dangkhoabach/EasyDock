import Foundation
import GRDB

/// The grid's layout in the database: a row for each page, folder and app,
/// each knowing what it is in and where. A layout is written whole, in one
/// transaction, so a crash leaves the one before.
public struct LauncherStore: Sendable {
    let dbQueue: DatabaseQueue

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    public struct Stored: Equatable, Sendable {
        public let layout: LauncherLayout
        /// The bundle identifier each app had when stored, by its path: how
        /// an app that has moved is known again.
        public let bundleIDs: [String: String]
    }

    /// nil when no layout has been stored yet.
    public func load(capacity: Int) throws -> Stored? {
        try dbQueue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id, kind, parent_id, name, path, bundle_id FROM launcher_items ORDER BY position, id")
            guard !rows.isEmpty else { return nil }
            var children: [Int64: [Row]] = [:]
            var pageRows: [Row] = []
            for row in rows {
                if (row["kind"] as String) == "page" {
                    pageRows.append(row)
                } else if let parent: Int64 = row["parent_id"] {
                    children[parent, default: []].append(row)
                }
            }
            var bundleIDs: [String: String] = [:]
            func app(_ row: Row) -> String? {
                guard (row["kind"] as String) == "app", let path: String = row["path"] else { return nil }
                if let bundleID: String = row["bundle_id"] { bundleIDs[path] = bundleID }
                return path
            }
            let pages = pageRows.map { page -> [LauncherLayout.Item] in
                (children[page["id"]] ?? []).compactMap { row -> LauncherLayout.Item? in
                    if (row["kind"] as String) == "folder" {
                        let id: Int64 = row["id"]
                        return .folder(LauncherLayout.Folder(id: Int(id), name: row["name"] ?? "", apps: (children[id] ?? []).compactMap(app)))
                    }
                    return app(row).map(LauncherLayout.Item.app)
                }
            }
            return Stored(layout: LauncherLayout(pages: pages, capacity: capacity), bundleIDs: bundleIDs)
        }
    }

    /// `bundleIDs`: of the layout's apps, by path, where known.
    public func save(_ layout: LauncherLayout, bundleIDs: [String: String]) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM launcher_items")
            func insert(kind: String, parent: Int64?, position: Int, name: String? = nil, path: String? = nil) throws -> Int64 {
                try db.execute(sql: "INSERT INTO launcher_items (kind, parent_id, position, name, path, bundle_id) VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: [kind, parent, position, name, path, path.flatMap { bundleIDs[$0] }])
                return db.lastInsertedRowID
            }
            for (pageIndex, page) in layout.pages.enumerated() {
                let pageID = try insert(kind: "page", parent: nil, position: pageIndex)
                for (index, item) in page.enumerated() {
                    switch item {
                    case .app(let path):
                        _ = try insert(kind: "app", parent: pageID, position: index, path: path)
                    case .folder(let folder):
                        let folderID = try insert(kind: "folder", parent: pageID, position: index, name: folder.name)
                        for (inside, path) in folder.apps.enumerated() {
                            _ = try insert(kind: "app", parent: folderID, position: inside, path: path)
                        }
                    }
                }
            }
        }
    }

    /// Back to no layout: the next opening arranges the apps afresh.
    public func removeAll() throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM launcher_items") }
    }
}
