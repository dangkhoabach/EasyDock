/// Decides which apps EasyDock has to take the sound of, and what has to
/// change when the apps, their volumes or the permission do.
///
/// A channel is the whole path for one app: a tap on its processes and the
/// device that plays the tapped sound back at another volume.
public enum AppVolumePlan {
    public struct Channel: Sendable, Equatable {
        public var bundleID: String
        public var processObjects: [UInt32]
        public var gain: Float
        public var isPlaying: Bool

        public init(bundleID: String, processObjects: [UInt32], gain: Float, isPlaying: Bool) {
            self.bundleID = bundleID
            self.processObjects = processObjects
            self.gain = gain
            self.isPlaying = isPlaying
        }
    }

    public enum Action: Sendable, Equatable {
        case create(Channel)
        /// A process joined the app: the running tap takes the new list.
        case setProcesses(bundleID: String, processObjects: [UInt32])
        case setGain(bundleID: String, gain: Float)
        /// The app went quiet: stop reading its sound until it plays again,
        /// so nothing runs, and macOS shows no indicator, for a silent app.
        case rest(bundleID: String)
        case remove(bundleID: String)
    }

    /// One channel for every app that is there and whose volume is not
    /// full. Without the permission, or while the user paused the feature,
    /// there are none: every app then plays as if EasyDock were not there.
    public static func channels(apps: [AudioApp], volumes: [String: AppVolume], permitted: Bool, paused: Bool) -> [Channel] {
        guard permitted, !paused else { return [] }
        return apps.compactMap { app in
            guard let volume = volumes[app.bundleID], !volume.isFull, !app.processObjects.isEmpty else { return nil }
            return Channel(bundleID: app.bundleID, processObjects: app.processObjects, gain: volume.gain, isPlaying: app.isPlaying)
        }
    }

    /// What turns `current` into `desired`. New channels and changes come
    /// first and removals last.
    ///
    /// A process that left an app is not a reason to touch its tap: it
    /// drops out by itself, and writing a shorter list interrupts the sound
    /// of the processes that stay.
    public static func actions(from current: [Channel], to desired: [Channel]) -> [Action] {
        let existing = Dictionary(current.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        var actions: [Action] = []
        for channel in desired {
            guard let old = existing[channel.bundleID] else {
                actions.append(.create(channel))
                continue
            }
            if !Set(channel.processObjects).isSubset(of: old.processObjects) {
                actions.append(.setProcesses(bundleID: channel.bundleID, processObjects: channel.processObjects))
            }
            if channel.gain != old.gain {
                actions.append(.setGain(bundleID: channel.bundleID, gain: channel.gain))
            }
            if old.isPlaying, !channel.isPlaying {
                actions.append(.rest(bundleID: channel.bundleID))
            }
        }
        let wanted = Set(desired.map(\.bundleID))
        for channel in current where !wanted.contains(channel.bundleID) {
            actions.append(.remove(bundleID: channel.bundleID))
        }
        return actions
    }
}
