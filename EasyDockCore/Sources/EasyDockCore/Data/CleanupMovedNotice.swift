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
    /// clean in its history and no schedule turned on.
    public static func usage(in dbQueue: DatabaseQueue) throws -> Usage? {
        try dbQueue.read { db in
            guard try AppSettingsStore.get(db, key: dismissedKey, default: "0") != "1" else { return nil }
            let scheduleWasOn = try AppSettingsStore.get(db, key: "cleanup_schedule_enabled", default: "0") == "1"
            let cleaned = try db.tableExists("cleanup_runs")
                && (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM cleanup_runs") ?? 0) > 0
            return scheduleWasOn || cleaned ? Usage(scheduleWasOn: scheduleWasOn) : nil
        }
    }

    public static func dismiss(in dbQueue: DatabaseQueue) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: dismissedKey, value: "1") }
    }
}
