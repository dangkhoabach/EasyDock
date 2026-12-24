import Foundation
import GRDB

/// Scheduler bookkeeping kept in `app_settings`: the system-wide
/// (temp/battery) alert active-flags. Same keys as SignalBar.
public struct SchedulerStateStore: Sendable {
    let dbQueue: DatabaseQueue

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    /// True the first time a system-wide condition (temp/battery) crosses its
    /// threshold; stays true until `setAlertFlag` clears it — "alert on
    /// transition only".
    public func alertFlag(_ key: String) throws -> Bool {
        try dbQueue.read { db in try AppSettingsStore.get(db, key: key, default: "0") == "1" }
    }

    public func setAlertFlag(_ key: String, _ active: Bool) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: key, value: active ? "1" : "0") }
    }

    /// How bad a condition with more than two steps was when last looked at;
    /// 0 when never. An alert goes out when it rises.
    public func alertLevel(_ key: String) throws -> Int {
        try dbQueue.read { db in Int(try AppSettingsStore.get(db, key: key, default: "0")) ?? 0 }
    }

    public func setAlertLevel(_ key: String, _ level: Int) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: key, value: String(level)) }
    }
}
