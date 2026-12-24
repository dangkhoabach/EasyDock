import Foundation
import GRDB

/// Opens (or creates) the app's SQLite database and keeps it migrated.
public struct AppDatabase: Sendable {
    public let dbQueue: DatabaseQueue

    public init(path: String) throws {
        var configuration = Configuration()
        // Deleted rows are overwritten rather than left in free pages: a
        // clipboard item the user deleted stays sealed under a key that
        // still exists.
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = ON") }
        dbQueue = try DatabaseQueue(path: path, configuration: configuration)
        try Self.migrator.migrate(dbQueue)
    }

    /// In-memory database for tests and previews.
    public init(inMemory: DatabaseQueue) throws {
        dbQueue = inMemory
        try Self.migrator.migrate(dbQueue)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_appSettings") { db in
            try db.execute(sql: """
                CREATE TABLE app_settings (
                    key TEXT PRIMARY KEY NOT NULL,
                    value TEXT NOT NULL
                )
                """)
        }
        migrator.registerMigration("v2_clipboardItems") { db in
            try db.execute(sql: """
                CREATE TABLE clipboard_items (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    kind TEXT NOT NULL,
                    last_used REAL NOT NULL,
                    source_app TEXT,
                    pinned INTEGER NOT NULL DEFAULT 0,
                    byte_count INTEGER NOT NULL,
                    identity TEXT NOT NULL UNIQUE,
                    preview BLOB NOT NULL,
                    content BLOB NOT NULL
                );
                CREATE INDEX clipboard_items_order ON clipboard_items (pinned, last_used);
                """)
        }
        migrator.registerMigration("v3_systemSamples") { db in
            try db.execute(sql: """
                CREATE TABLE system_samples (
                    time REAL PRIMARY KEY NOT NULL,
                    cpu REAL NOT NULL,
                    memory REAL NOT NULL,
                    temperature REAL
                )
                """)
        }
        migrator.registerMigration("v4_cleanup") { db in
            try db.execute(sql: """
                CREATE TABLE trash_ledger (
                    trash_path TEXT PRIMARY KEY NOT NULL,
                    bytes INTEGER NOT NULL,
                    moved_at REAL NOT NULL,
                    device INTEGER NOT NULL,
                    inode INTEGER NOT NULL
                );
                CREATE INDEX trash_ledger_moved_at ON trash_ledger (moved_at);
                CREATE TABLE known_apps (
                    bundle_id TEXT PRIMARY KEY NOT NULL,
                    footprint TEXT NOT NULL,
                    removal_noticed INTEGER NOT NULL DEFAULT 0
                );
                """)
        }
        migrator.registerMigration("v5_cleanupRuns") { db in
            try db.execute(sql: """
                CREATE TABLE cleanup_runs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    at REAL NOT NULL,
                    kind TEXT NOT NULL,
                    bytes INTEGER NOT NULL,
                    items TEXT NOT NULL,
                    left_items TEXT NOT NULL
                )
                """)
        }
        migrator.registerMigration("v6_appVolumes") { db in
            try db.execute(sql: """
                CREATE TABLE app_volumes (
                    bundle_id TEXT PRIMARY KEY NOT NULL,
                    level REAL NOT NULL,
                    muted INTEGER NOT NULL,
                    updated_at REAL NOT NULL
                )
                """)
        }
        migrator.registerMigration("v7_launcher") { db in
            try db.execute(sql: """
                CREATE TABLE launcher_items (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    kind TEXT NOT NULL,
                    parent_id INTEGER,
                    position INTEGER NOT NULL,
                    name TEXT,
                    path TEXT,
                    bundle_id TEXT
                )
                """)
        }
        return migrator
    }
}
