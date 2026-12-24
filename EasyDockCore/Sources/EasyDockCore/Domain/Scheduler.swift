import Foundation
import GRDB

/// One background cycle: records the System tab's history and raises the
/// system temperature/battery alerts on state transitions, and once an hour
/// looks at the health of the drives.
///
/// The app calls `tick()` on a fixed interval and again on wake; this type
/// owns no loop of its own.
public actor Scheduler {
    public static let tickIntervalSecs: UInt64 = 15
    /// A drive's health record changes over days, not seconds.
    public static let driveCheckIntervalSecs: TimeInterval = 3600

    private let settingsRepo: SettingsRepository
    private let stateStore: SchedulerStateStore
    private let historyStore: SystemHistoryStore
    private var averager = SystemSampleAverager()
    private let notifier: NotificationSending
    private let alertText: AlertTextLocalizing
    private let statsProvider: SystemStatsProvider?
    private let driveProvider: DriveHealthProviding?
    private var lastDriveCheck: Date?
    /// Guards `tick()` against re-entering while a previous run is suspended
    /// — see the comment on `tick()` itself.
    private var tickInFlight = false

    public init(
        dbQueue: DatabaseQueue,
        notifier: NotificationSending,
        statsProvider: SystemStatsProvider? = nil,
        driveProvider: DriveHealthProviding? = nil,
        alertText: AlertTextLocalizing = EnglishAlertText()
    ) {
        self.settingsRepo = SettingsRepository(dbQueue: dbQueue)
        self.stateStore = SchedulerStateStore(dbQueue: dbQueue)
        self.historyStore = SystemHistoryStore(dbQueue: dbQueue)
        self.notifier = notifier
        self.statsProvider = statsProvider
        self.driveProvider = driveProvider
        self.alertText = alertText
    }

    /// Runs one cycle immediately — used both by the app's periodic loop and
    /// by its `NSWorkspace.didWakeNotification` handler (Core has no AppKit
    /// dependency, so it can't observe that notification itself).
    public func tick(now: Date = Date()) async {
        // Actors are reentrant, and this method suspends — on taking a stats
        // snapshot, on posting a notification. The app also calls it a second
        // time from `NSWorkspace.didWakeNotification`, which is exactly when
        // the periodic loop is likely to be mid-tick.
        //
        // Both runs would then clear the same check-then-set gates before
        // either closed them: `alertFlag()` before `setAlertFlag`, and the
        // user got a duplicate temperature alert. One guard here covers every
        // such gate inside the cycle, rather than one flag per gate.
        //
        // Skipping is the right answer for a wake-up tick: its job is to stop
        // the loop waiting out the rest of an interval, and a tick already
        // running has that covered.
        guard !tickInFlight else { return }
        tickInFlight = true
        defer { tickInFlight = false }

        // One light reading a tick serves both: it costs a few system calls
        // and no process spawns.
        if let stats = await statsProvider?.snapshotLight() {
            recordHistory(stats, at: now)
            await checkSystemAlerts(stats)
        }
        if let driveProvider, lastDriveCheck.map({ now.timeIntervalSince($0) >= Self.driveCheckIntervalSecs }) ?? true {
            lastDriveCheck = now
            await checkDrives(await driveProvider.drives())
        }
    }

    // MARK: - History

    private func recordHistory(_ stats: SystemStats, at now: Date) {
        guard let sample = averager.add(stats, at: now) else { return }
        try? historyStore.append(sample)
    }

    // MARK: - System alerts

    private func checkSystemAlerts(_ stats: SystemStats) async {
        guard let settings = try? settingsRepo.load() else { return }
        guard settings.systemTempAlertThresholdCelsius > 0 || settings.batteryLowAlertThresholdPercent > 0 else { return }

        if settings.systemTempAlertThresholdCelsius > 0, let temp = stats.cpuTempCelsius {
            let isHot = temp >= Double(settings.systemTempAlertThresholdCelsius)
            let wasActive = (try? stateStore.alertFlag("system_temp_alert_active")) ?? false
            if isHot && !wasActive {
                await notify(.systemHot(celsius: Int(temp), thresholdCelsius: settings.systemTempAlertThresholdCelsius), route: "/system")
                try? stateStore.setAlertFlag("system_temp_alert_active", true)
            } else if !isHot && wasActive {
                try? stateStore.setAlertFlag("system_temp_alert_active", false)
            }
        }

        if settings.batteryLowAlertThresholdPercent > 0, let percent = stats.batteryPercent {
            let charging = stats.batteryCharging ?? false
            let isLow = !charging && percent <= Double(settings.batteryLowAlertThresholdPercent)
            let wasActive = (try? stateStore.alertFlag("system_battery_alert_active")) ?? false
            if isLow && !wasActive {
                await notify(.batteryLow(percent: Int(percent)), route: "/system")
                try? stateStore.setAlertFlag("system_battery_alert_active", true)
            } else if (!isLow || charging) && wasActive {
                try? stateStore.setAlertFlag("system_battery_alert_active", false)
            }
        }
    }

    // MARK: - Drive health

    /// One alert each time a drive's condition gets worse. The last
    /// condition is kept for each drive, also when alerts are off, so
    /// turning them on later doesn't announce old news. A drive that reads
    /// better again is only noted: the next step down is news once more.
    private func checkDrives(_ drives: [DriveHealth]) async {
        let alerts = (try? settingsRepo.load())?.driveHealthAlerts ?? false
        for drive in drives {
            guard let condition = drive.condition else { continue }
            let key = "drive_alert_level_\(drive.id)"
            let last = (try? stateStore.alertLevel(key)) ?? 0
            guard condition.rawValue != last else { continue }
            if condition.rawValue > last, alerts {
                await notify(.driveHealth(name: drive.name, condition: condition), route: "/system")
            }
            try? stateStore.setAlertLevel(key, condition.rawValue)
        }
    }

    /// The single funnel every alert goes through. There is no in-app switch
    /// for notifications: whether one is shown is macOS's permission, asked
    /// for when the user turns on a feature that sends them.
    private func notify(_ message: AlertMessage, route: String?) async {
        let (title, body) = alertText.text(for: message)
        await notifier.notify(title: title, body: body, route: route)
    }
}
