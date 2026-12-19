import Foundation
import GRDB
import Testing
@testable import EasyDockCore

/// Cleanup moved to CleanAway with 1.12: what is left of it in the database
/// decides who hears about it, and nothing of it is changed.
@Suite struct CleanupMovedNoticeTests {
    private func makeDatabase() throws -> AppDatabase {
        try AppDatabase(inMemory: DatabaseQueue())
    }

    @Test func someoneWhoNeverCleanedHearsNothing() throws {
        let app = try makeDatabase()
        #expect(try CleanupMovedNotice.usage(in: app.dbQueue) == nil)
    }

    @Test func aScheduleThatWasOnIsSaid() throws {
        let app = try makeDatabase()
        try app.dbQueue.write { db in try AppSettingsStore.set(db, key: "cleanup_schedule_enabled", value: "1") }
        #expect(try CleanupMovedNotice.usage(in: app.dbQueue) == .init(scheduleWasOn: true))
    }

    @Test func aCleanInTheHistoryIsEnough() throws {
        let app = try makeDatabase()
        try app.dbQueue.write { db in
            try db.execute(sql: "INSERT INTO cleanup_runs (at, kind, bytes, items, left_items) VALUES (1, 'junk', 10, 'Logs', '')")
        }
        #expect(try CleanupMovedNotice.usage(in: app.dbQueue) == .init(scheduleWasOn: false))
    }

    /// Cleans before 1.10 left no history, only what they moved to the Trash.
    @Test func whatWasMovedToTheTrashIsEnough() throws {
        let app = try makeDatabase()
        try app.dbQueue.write { db in
            try db.execute(sql: "INSERT INTO trash_ledger (trash_path, bytes, moved_at, device, inode) VALUES ('/Users/example/.Trash/Logs', 10, 1, 1, 1)")
        }
        #expect(try CleanupMovedNotice.usage(in: app.dbQueue) == .init(scheduleWasOn: false))
    }

    @Test func dismissedItStaysGone() throws {
        let app = try makeDatabase()
        try app.dbQueue.write { db in try AppSettingsStore.set(db, key: "cleanup_schedule_enabled", value: "1") }
        try CleanupMovedNotice.dismiss(in: app.dbQueue)
        #expect(try CleanupMovedNotice.usage(in: app.dbQueue) == nil)
    }

    /// CleanAway imports these keys from here, so saving EasyDock's settings
    /// must neither rewrite nor remove them.
    @Test func savingSettingsLeavesCleanupsKeysAsTheyWere() throws {
        let app = try makeDatabase()
        let old = ["cleanup_schedule_enabled": "1", "cleanup_frequency": "monthly", "cleanup_target_paths": "/a\n/b",
                   "trash_purge_days": "30", "removed_app_alerts": "0", "last_cleanup_period": "2026-12"]
        try app.dbQueue.write { db in
            for (key, value) in old { try AppSettingsStore.set(db, key: key, value: value) }
        }
        let repo = SettingsRepository(dbQueue: app.dbQueue)
        var settings = try repo.load()
        settings.clipboardMaxItems = 42
        try repo.update(settings)

        let kept = try app.dbQueue.read { db in
            try Dictionary(uniqueKeysWithValues: old.keys.map { ($0, try AppSettingsStore.get(db, key: $0, default: "")) })
        }
        #expect(kept == old)
    }
}
