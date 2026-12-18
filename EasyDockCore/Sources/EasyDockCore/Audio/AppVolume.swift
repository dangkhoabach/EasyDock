import Foundation

/// The volume the user chose for one app: where its slider stands, and
/// whether it is muted. Muting keeps the slider's place for when it ends.
public struct AppVolume: Sendable, Equatable {
    /// The slider, 0 to 1. What the app's sound is multiplied by is `gain`.
    public var level: Double
    public var muted: Bool

    public static let full = AppVolume(level: 1, muted: false)

    public init(level: Double, muted: Bool) {
        self.level = min(max(level, 0), 1)
        self.muted = muted
    }

    /// At full volume and not muted there is nothing to do to the app, so
    /// EasyDock leaves its sound alone and keeps no record of it.
    public var isFull: Bool { level >= 1 && !muted }

    public var gain: Float { muted ? 0 : Self.gain(forLevel: level) }

    /// The cube of the slider: loudness is heard in ratios, so equal steps
    /// of the slider have to become ever smaller steps of the gain as it
    /// goes down. Half the slider is about 18 dB quieter, a quarter 36 dB.
    public static func gain(forLevel level: Double) -> Float {
        let level = min(max(level, 0), 1)
        return Float(level * level * level)
    }
}

/// A process macOS lists as an audio client, as the app target read it.
public struct AudioProcess: Sendable, Equatable {
    /// Core Audio's object for the process: what a tap is made of.
    public var objectID: UInt32
    public var pid: Int32
    public var isRunningOutput: Bool

    public init(objectID: UInt32, pid: Int32, isRunningOutput: Bool) {
        self.objectID = objectID
        self.pid = pid
        self.isRunningOutput = isRunningOutput
    }
}

/// An app and every process that plays sound for it.
public struct AudioApp: Sendable, Equatable, Identifiable {
    public var id: String { bundleID }
    public var bundleID: String
    /// The app's own process, for its name and icon.
    public var pid: Int32
    public var processObjects: [UInt32]
    public var isPlaying: Bool

    public init(bundleID: String, pid: Int32, processObjects: [UInt32], isPlaying: Bool) {
        self.bundleID = bundleID
        self.pid = pid
        self.processObjects = processObjects
        self.isPlaying = isPlaying
    }
}

/// Groups audio processes under the app they belong to. Browsers and
/// Electron apps play through helper processes; a slider for "Google Chrome
/// Helper" would be no use to anyone.
public enum AudioAppResolver {
    /// - Parameters:
    ///   - ownBundleID: EasyDock itself, which must never be tapped: it is
    ///     where the tapped sound is played back from.
    ///   - bundleID: the bundle ID of a process that is an app the user
    ///     would recognize, `nil` for helpers and daemons.
    ///   - responsible: the process macOS holds responsible for another,
    ///     which for a helper is its app.
    ///   - parent: the parent process.
    public static func apps(
        processes: [AudioProcess],
        excluding ownBundleID: String,
        bundleID: (Int32) -> String?,
        responsible: (Int32) -> Int32?,
        parent: (Int32) -> Int32?
    ) -> [AudioApp] {
        var apps: [String: AudioApp] = [:]
        for process in processes {
            guard let owner = owner(of: process.pid, bundleID: bundleID, responsible: responsible, parent: parent),
                  owner.bundleID != ownBundleID
            else { continue }
            var app = apps[owner.bundleID] ?? AudioApp(bundleID: owner.bundleID, pid: owner.pid, processObjects: [], isPlaying: false)
            app.processObjects.append(process.objectID)
            app.isPlaying = app.isPlaying || process.isRunningOutput
            // Two copies of one app share a row; the lower PID keeps it steady.
            app.pid = min(app.pid, owner.pid)
            apps[owner.bundleID] = app
        }
        return apps.values
            .map { app in
                var app = app
                app.processObjects.sort()
                return app
            }
            .sorted { $0.bundleID < $1.bundleID }
    }

    /// The process itself when it is an app, else the app responsible for
    /// it, else the nearest app among its ancestors. Processes of the
    /// system that belong to no app have no owner and get no slider.
    static func owner(
        of pid: Int32,
        bundleID: (Int32) -> String?,
        responsible: (Int32) -> Int32?,
        parent: (Int32) -> Int32?
    ) -> (pid: Int32, bundleID: String)? {
        if let id = bundleID(pid) { return (pid, id) }
        if let other = responsible(pid), other != pid, let id = bundleID(other) { return (other, id) }
        var current = pid
        // A chain of helpers is a few processes long; the bound only guards
        // against a loop in what the lookups return.
        for _ in 0..<16 {
            guard let next = parent(current), next > 1, next != current else { return nil }
            if let id = bundleID(next) { return (next, id) }
            current = next
        }
        return nil
    }
}
