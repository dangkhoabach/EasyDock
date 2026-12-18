import Foundation
import GRDB

/// The volume the user set for each app, by bundle ID, so it is there again
/// the next time the app plays. Only apps away from full volume have a row.
public struct AppVolumeStore: Sendable {
    let dbQueue: DatabaseQueue
    private static let pausedKey = "app_volume_paused"

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    public func all() throws -> [String: AppVolume] {
        try dbQueue.read { db in
            var volumes: [String: AppVolume] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT bundle_id, level, muted FROM app_volumes") {
                volumes[row["bundle_id"]] = AppVolume(level: row["level"], muted: row["muted"])
            }
            return volumes
        }
    }

    /// Full volume removes the row: the app is no longer EasyDock's concern.
    public func set(_ volume: AppVolume, for bundleID: String, now: Date = Date()) throws {
        try dbQueue.write { db in
            if volume.isFull {
                try db.execute(sql: "DELETE FROM app_volumes WHERE bundle_id = ?", arguments: [bundleID])
            } else {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO app_volumes (bundle_id, level, muted, updated_at) VALUES (?, ?, ?, ?)",
                    arguments: [bundleID, volume.level, volume.muted, now.timeIntervalSince1970]
                )
            }
        }
    }

    public func removeAll() throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM app_volumes") }
    }

    /// Paused, every app plays at full volume and the volumes stay stored.
    public func isPaused() throws -> Bool {
        try dbQueue.read { db in try AppSettingsStore.get(db, key: Self.pausedKey, default: "0") == "1" }
    }

    public func setPaused(_ paused: Bool) throws {
        try dbQueue.write { db in try AppSettingsStore.set(db, key: Self.pausedKey, value: paused ? "1" : "0") }
    }
}
