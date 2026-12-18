import AppKit
import CoreAudio
import EasyDockCore
import Observation
import os

/// A volume of its own for each app: which apps play, what the user set for
/// them, and the channels that make it so.
///
/// Apps at full volume are not touched at all. An app set lower, or muted,
/// gets an `AppVolumeChannel` for as long as it is open; the channel does
/// nothing while the app is quiet.
@MainActor
@Observable
final class AppVolumeEngine {
    static let shared = AppVolumeEngine()

    /// One app in the list.
    struct Row: Identifiable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
        let icon: NSImage?
        var volume: AppVolume
        let isPlaying: Bool
        /// Open, as far as sound goes: it has a process macOS knows as an
        /// audio client. A closed app is listed while it has a volume stored.
        let isRunning: Bool
        /// macOS refused the channel on this output, so the app plays at
        /// full volume whatever its slider says.
        let failed: Bool
    }

    /// Taps exist since macOS 14.2; 14.4 is the oldest version this was
    /// written against.
    static var isSupported: Bool {
        if #available(macOS 14.4, *) { true } else { false }
    }

    private(set) var rows: [Row] = []
    private(set) var isPaused = false

    @ObservationIgnored private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "app-volume")
    @ObservationIgnored private var store: AppVolumeStore?
    @ObservationIgnored private var volumes: [String: AppVolume] = [:]
    @ObservationIgnored private var channels: [String: AppVolumeChannel] = [:]
    /// What the channels were last told, to compare the next plan with.
    @ObservationIgnored private var current: [AppVolumePlan.Channel] = []
    /// Channels of apps back at full volume, passing the sound through
    /// unchanged for a moment: a slider dragged around 100% then meets the
    /// same channel again instead of a second tap on the same app.
    @ObservationIgnored private var closing: [String: AppVolumeChannel] = [:]
    @ObservationIgnored private var failedAt: [String: Date] = [:]
    @ObservationIgnored private var output: Output?
    @ObservationIgnored private var listenedProcesses: Set<AudioObjectID> = []
    @ObservationIgnored private var listenedDevices: Set<AudioObjectID> = []
    @ObservationIgnored private var needsReconcile = false
    /// Apps that played or were adjusted while the list was on screen: they
    /// keep their row until it is closed, rather than vanish under the pointer.
    @ObservationIgnored private var kept: Set<String> = []
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var appInfo: [String: (name: String, icon: NSImage?)] = [:]

    /// The output the channels play to. A change of either part makes them
    /// stale: a new default device, or the same one at another rate, as
    /// when Bluetooth headphones switch to their call mode.
    private struct Output: Equatable {
        var device: AudioObjectID
        var sampleRate: Float64
    }

    private init() {}

    // MARK: - Start and stop

    func start() {
        guard Self.isSupported else { return }
        if let db = AppDatabase.shared {
            let store = AppVolumeStore(dbQueue: db.dbQueue)
            self.store = store
            volumes = (try? store.all()) ?? [:]
            isPaused = (try? store.isPaused()) ?? false
        }
        listenToSystem()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            // The devices of before the sleep may be gone or changed.
            MainActor.assumeIsolated { AppVolumeEngine.shared.rebuild() }
        }
        trackPermission()
        reconcile()
    }

    /// Before EasyDock quits: every app is brought back to its own volume
    /// over a ramp, so quitting is not heard as a jump.
    func shutdown() {
        let open = Array(channels.values) + Array(closing.values)
        guard !open.isEmpty else { return }
        open.forEach { $0.setGain(1) }
        Thread.sleep(forTimeInterval: 0.03)
        open.forEach { $0.close() }
        channels = [:]
        closing = [:]
        current = []
    }

    // MARK: - What the user does

    /// - Parameter commit: false while a slider is being dragged, so only
    ///   the place it is let go of is written to the database.
    func setVolume(_ volume: AppVolume, for bundleID: String, commit: Bool = true) {
        volumes[bundleID] = volume.isFull ? nil : volume
        kept.insert(bundleID)
        if commit { try? store?.set(volume, for: bundleID) }
        // A drag changes nothing but the gain of a channel that is there.
        if !volume.isFull, let channel = channels[bundleID],
           let index = current.firstIndex(where: { $0.bundleID == bundleID }),
           let row = rows.firstIndex(where: { $0.bundleID == bundleID }) {
            channel.setGain(volume.gain)
            current[index].gain = volume.gain
            rows[row].volume = volume
            return
        }
        reconcile()
    }

    func resetAll() {
        volumes = [:]
        try? store?.removeAll()
        reconcile()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        try? store?.setPaused(paused)
        reconcile()
    }

    /// The list is on screen: it follows what plays second by second.
    func viewAppeared() {
        viewers += 1
        reconcile()
    }

    func viewDisappeared() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            kept = []
            reconcile()
        }
    }

    // MARK: - Reconciling

    private func setNeedsReconcile() {
        guard !needsReconcile else { return }
        needsReconcile = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated { AppVolumeEngine.shared.reconcile() }
        }
    }

    /// Closes every channel and builds the ones needed again.
    private func rebuild() {
        output = nil
        failedAt = [:]
        reconcile()
    }

    private func reconcile() {
        needsReconcile = false
        guard Self.isSupported else { return }
        let processes = AudioObjects.processes()
        // Objects that are gone took their listeners with them, and their
        // IDs are handed out again.
        listenedProcesses.formIntersection(processes.map(\.objectID))
        for process in processes where listenedProcesses.insert(process.objectID).inserted {
            listen(to: process.objectID, kAudioProcessPropertyIsRunning)
        }
        let apps = AudioAppResolver.apps(
            processes: processes,
            excluding: Bundle.main.bundleIdentifier ?? "",
            bundleID: AudioObjects.appBundleID,
            responsible: PrivateAPIs.responsibleProcess,
            parent: AudioObjects.parent
        )

        let output = AudioObjects.defaultOutputDevice().map { device in
            Output(device: device, sampleRate: AudioObjects.value(Float64.self, of: device, kAudioDevicePropertyNominalSampleRate) ?? 0)
        }
        // On another output the old channels still play to the old one.
        // Their replacements are made first, starting from the gain the old
        // ones are at, so a muted app is not heard in between.
        var replaced: [String: AppVolumeChannel] = [:]
        if output != self.output {
            self.output = output
            replaced = channels
            channels = [:]
            current = []
            closing.values.forEach { $0.close() }
            closing = [:]
            failedAt = [:]
            if let output, listenedDevices.insert(output.device).inserted {
                listen(to: output.device, kAudioDevicePropertyNominalSampleRate)
            }
        }

        let permitted = Permissions.shared.systemAudio == .granted && output != nil
        let now = Date()
        let desired = AppVolumePlan.channels(apps: apps, volumes: volumes, permitted: permitted, paused: isPaused)
            // A channel macOS refused is not asked for again at once.
            .filter { failedAt[$0.bundleID].map { now.timeIntervalSince($0) > 5 } ?? true }
        for action in AppVolumePlan.actions(from: current, to: desired) {
            apply(action, startGain: { replaced[$0]?.currentGain ?? 1 })
        }
        replaced.values.forEach { $0.close() }
        current = desired.filter { channels[$0.bundleID] != nil }

        rows = makeRows(apps: apps)
        updatePolling()
    }

    private func apply(_ action: AppVolumePlan.Action, startGain: (String) -> Float) {
        switch action {
        case .create(let wanted):
            if let channel = closing.removeValue(forKey: wanted.bundleID) {
                if !Set(wanted.processObjects).isSubset(of: channel.processObjects) { channel.setProcesses(wanted.processObjects) }
                channel.setGain(wanted.gain)
                channels[wanted.bundleID] = channel
                return
            }
            guard let output else { return }
            do {
                channels[wanted.bundleID] = try AppVolumeChannel(
                    name: "EasyDock (\(wanted.bundleID))", processObjects: wanted.processObjects,
                    gain: wanted.gain, startGain: startGain(wanted.bundleID), outputDevice: output.device
                )
                failedAt[wanted.bundleID] = nil
            } catch {
                failedAt[wanted.bundleID] = Date()
                log.error("No channel for \(wanted.bundleID, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        case .setProcesses(let bundleID, let processObjects):
            channels[bundleID]?.setProcesses(processObjects)
        case .setGain(let bundleID, let gain):
            channels[bundleID]?.setGain(gain)
        case .rest(let bundleID):
            channels[bundleID]?.rest()
        case .remove(let bundleID):
            guard let channel = channels.removeValue(forKey: bundleID) else { return }
            channel.setGain(1)
            closing[bundleID] = channel
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated {
                    let engine = AppVolumeEngine.shared
                    guard engine.closing[bundleID] === channel else { return }
                    engine.closing[bundleID] = nil
                    channel.close()
                }
            }
        }
    }

    // MARK: - Rows

    private func makeRows(apps: [AudioApp]) -> [Row] {
        var rows: [Row] = []
        for app in apps {
            let running = NSRunningApplication(processIdentifier: app.pid)
            if viewers > 0, app.isPlaying { kept.insert(app.bundleID) }
            // An agent in the menu bar that is not playing would only fill
            // the list; an app with windows is there to be set in advance.
            guard app.isPlaying || volumes[app.bundleID] != nil || kept.contains(app.bundleID)
                || running?.activationPolicy == .regular
            else { continue }
            let info = info(for: app.bundleID, running: running)
            rows.append(Row(
                bundleID: app.bundleID, name: info.name, icon: info.icon,
                volume: volumes[app.bundleID] ?? .full, isPlaying: app.isPlaying, isRunning: true,
                failed: failedAt[app.bundleID] != nil
            ))
        }
        let open = Set(apps.map(\.bundleID))
        for (bundleID, volume) in volumes where !open.contains(bundleID) {
            let info = info(for: bundleID, running: nil)
            rows.append(Row(bundleID: bundleID, name: info.name, icon: info.icon, volume: volume, isPlaying: false, isRunning: false, failed: false))
        }
        // By name within open and closed, not by what plays: a list that
        // reorders with every sound cannot be aimed at.
        return rows.sorted {
            $0.isRunning != $1.isRunning
                ? $0.isRunning
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func info(for bundleID: String, running: NSRunningApplication?) -> (name: String, icon: NSImage?) {
        if let known = appInfo[bundleID] { return known }
        let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let info = (
            name: SystemViewModel.displayName(
                localizedName: running?.localizedName,
                bundleName: url?.deletingPathExtension().lastPathComponent,
                processName: bundleID
            ),
            icon: running?.icon ?? url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        )
        // An app that is not installed any more is looked up again next time.
        if url != nil { appInfo[bundleID] = info }
        return info
    }

    // MARK: - Following changes

    /// The block of every listener: whatever changed, the answer is to
    /// look again. Made outside the main actor's isolation because Core
    /// Audio owns the call; it hops to the main actor itself.
    private nonisolated static func changed() -> AudioObjectPropertyListenerBlock {
        { _, _ in Task { @MainActor in AppVolumeEngine.shared.setNeedsReconcile() } }
    }

    private func listenToSystem() {
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjects.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjects.system, &address, .main, Self.changed())
        }
        // coreaudiod started again: every tap and device of before is gone.
        var address = AudioObjects.address(kAudioHardwarePropertyServiceRestarted)
        AudioObjectAddPropertyListenerBlock(AudioObjects.system, &address, .main) { _, _ in
            Task { @MainActor in
                AppVolumeEngine.shared.listenedProcesses = []
                AppVolumeEngine.shared.listenedDevices = []
                AppVolumeEngine.shared.rebuild()
            }
        }
    }

    /// A listener ends with its object, so none is ever removed; the sets
    /// of objects listened to only keep one from being added twice.
    private func listen(to object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var address = AudioObjects.address(selector)
        AudioObjectAddPropertyListenerBlock(object, &address, .main, Self.changed())
    }

    /// The listeners tell of every start and stop. The timer is for the
    /// list on screen, and a net under them while something plays through a
    /// channel: an app that went quiet unnoticed would keep its channel
    /// running, and macOS's indicator lit.
    private func updatePolling() {
        let needed = viewers > 0 || current.contains(where: \.isPlaying)
        if needed, poll == nil {
            poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { AppVolumeEngine.shared.reconcile() }
            }
            poll?.tolerance = 0.3
        } else if !needed {
            poll?.invalidate()
            poll = nil
        }
    }

    private func trackPermission() {
        withObservationTracking {
            _ = Permissions.shared.systemAudio
        } onChange: {
            Task { @MainActor in
                AppVolumeEngine.shared.reconcile()
                AppVolumeEngine.shared.trackPermission()
            }
        }
    }
}
