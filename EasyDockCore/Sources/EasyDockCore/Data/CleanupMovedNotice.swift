import Foundation
import GRDB

/// Whether to say, once, that Cleanup moved to CleanAway: only to someone who
/// used it, since a schedule they set stopped with the update, and what
/// EasyDock moved to the Trash now stays there until they empty it.
public enum CleanupMovedNotice {
    static let dismissedKey = "cleanup_moved_notice_dismissed"

    /// What the notice says, read from what EasyDock 1.11 and earlier left in
    /// the database.
    public struct Usage: Sendable, Equatable {
        /// A scheduled cleanup was on, and no longer runs.
        public let scheduleWasOn: Bool
    }

    /// Nil when the notice was dismissed, or Cleanup was never used: no
    /// clean in its history, nothing it moved to the Trash on record and no
    /// schedule turned on. The Trash records count on their own: cleans
    /// before 1.10 left no history, only those records.
    public static func usage(in dbQueue: DatabaseQueue) throws -> Usage? {
        try dbQueue.read { db in
            guard try AppSettingsStore.get(db, key: dismissedKey, default: "0") != "1" else { return nil }
            let scheduleWasOn = try AppSettingsStore.get(db, key: "cleanup_schedule_enabled", default: "0") == "1"
            let used = try hasRows(db, "cleanup_runs") || hasRows(db, "trash_ledger")
            return scheduleWasOn || used ? Usage(scheduleWasOn: scheduleWasOn) : nil
        }
    }

    private static func hasRows(_ db: Database, _ table: String) throws -> Bool {
        try db.tableExists(table) && (try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM \(table))") ?? false)
    }

    public static func dismiss(in dbQueue: DatabaseQueue) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: dismissedKey, value: "1") }
    }
}
