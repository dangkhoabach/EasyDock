import AppKit
import EasyDockCore
import Foundation
import Observation

/// A user-facing app and what it uses, the processes that work for it
/// counted in: its `ProcessGroup` with the name and icon of the running
/// application that leads it.
struct AppUsage: Identifiable {
    var id: Int32
    var name: String
    var icon: NSImage?
    var cpuPercent: Double
    var memoryMB: Double
    /// Kept for "Quit"/"Force Quit" row actions — `terminate()`/
    /// `forceTerminate()` need the live `NSRunningApplication`, not just its
    /// pid (the app isn't sandboxed, so no extra entitlement is needed to
    /// quit another user-facing app the same way Activity Monitor does).
    var runningApplication: NSRunningApplication
}

extension AppUsage {
    /// Rows to draw as grey blocks, with names of different lengths.
    @MainActor static let placeholders = (0..<12).map { index in
        AppUsage(id: Int32(-1 - index), name: String(repeating: "n", count: 8 + index * 5 % 9), icon: NSApp.applicationIconImage,
                 cpuPercent: 0, memoryMB: 0, runningApplication: .current)
    }
}

extension SystemStats {
    /// A usual reading's shape, to draw as grey blocks: this Mac's cores and
    /// memory, and the lines most Macs have.
    static let placeholder = SystemStats(
        cpuCores: Array(repeating: 0, count: SystemStatsService.cpuTopology.coreLevels().count),
        cpuTopology: SystemStatsService.cpuTopology,
        ramTotalMB: ProcessInfo.processInfo.physicalMemory >> 20, swapTotalMB: 1, ramAppMB: 1, diskTotalGB: 1000,
        // A drive in good health: a made-up one must never raise a warning.
        drives: [DriveHealth(id: "", name: "nnnnnnnnnnnnnnnn", isInternal: true, log: NVMeHealthLog(Data(count: NVMeHealthLog.byteCount)))],
        gpuName: ProcessorCard.chipName, gpuPercent: 0,
        networkConnected: true, networkType: "Wi-Fi", networkLocalIP: "192.168.1.10",
        cpuTempCelsius: 40,
        temperatures: [.gpu, .battery, .system].map { TemperatureReading(name: "", celsius: 40, category: $0) }
    )
}

/// Drives the System pane: polls `SystemStatsProvider` every 2s
/// and keeps a rolling 1-minute window per metric for the sparklines —
/// same `Task.sleep`-loop shape as `MenuBarStatsViewModel`.
@MainActor
@Observable
final class SystemViewModel {
    private static let refreshIntervalSecs: UInt64 = 2
    /// 60 samples at 2s is a two-minute window. The previous 30 (one minute)
    /// was short enough that a spike scrolled off the sparkline before the
    /// user finished reading the number that prompted them to look.
    private static let historyLimit = 60

    static let shared = SystemViewModel(statsProvider: SystemStatsService(), processProvider: ProcessListService())

    private let statsProvider: SystemStatsProvider
    private let processProvider: ProcessListProvider
    private var loopTask: Task<Void, Never>?

    var current = SystemStats.placeholder
    var cpuHistory: [Double] = []
    var ramHistory: [Double] = []
    var downloadHistory: [Double] = []
    var uploadHistory: [Double] = []
    var tempHistory: [Double] = []
    var topApps = AppUsage.placeholders
    /// Every process there is, for the Processes page; the system's own
    /// come unmeasured unless that page asked for them.
    var processes: [ProcessUsage] = []
    /// The same processes, each app with its helpers as one.
    var groups: [ProcessGroup] = []
    /// The running application behind a group's leader, for its icon and a
    /// polite Quit; background programs, which get a signal, are left out.
    /// Replaced with `groups`, which is what a view watches.
    @ObservationIgnored private(set) var applications: [pid_t: NSRunningApplication] = [:]
    /// The last two minutes of every process, for the one the Processes page
    /// shows in detail.
    @ObservationIgnored private(set) var processHistory = ProcessHistory(limit: historyLimit)

    /// False until there is a reading to show. `current` and `topApps` hold
    /// made-up values until then, which a view draws only redacted, as grey
    /// blocks.
    var hasLoadedOnce = false
    /// The load and the network speeds are differences between two readings,
    /// so the first reading has 0 for all of them and is never shown.
    private var hasBaseline = false

    init(statsProvider: SystemStatsProvider, processProvider: ProcessListProvider) {
        self.statsProvider = statsProvider
        self.processProvider = processProvider
    }

    /// The System tab and the menu bar panel can both be open; sampling
    /// stops only when the last of them closes.
    private var users = 0

    func start() {
        users += 1
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: self.hasLoadedOnce ? .seconds(Self.refreshIntervalSecs) : .milliseconds(250))
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        loopTask?.cancel()
        loopTask = nil
    }

    /// How many open pages show the processes in full: the system's with
    /// their figures, and the network and graphics use of every one. That
    /// costs a run of `ps` every round and a helper that counts the traffic,
    /// so nothing else asks for it.
    private var fullProcessUsers = 0

    func readProcessesInFull(_ inFull: Bool) {
        fullProcessUsers = max(0, fullProcessUsers + (inFull ? 1 : -1))
    }

    func refresh() async {
        let stats = await statsProvider.snapshot()
        let usages = await processProvider.processUsages(inFull: fullProcessUsers > 0)
        guard hasBaseline else {
            hasBaseline = true
            return
        }
        current = stats
        appendClamped(&cpuHistory, stats.cpuPercent)
        let ramPercent = stats.ramTotalMB > 0 ? Double(stats.ramUsedMB) / Double(stats.ramTotalMB) * 100 : 0
        appendClamped(&ramHistory, ramPercent)
        appendClamped(&downloadHistory, stats.networkDownloadKbps)
        appendClamped(&uploadHistory, stats.networkUploadKbps)
        if let temp = stats.cpuTempCelsius {
            appendClamped(&tempHistory, temp)
        }
        show(usages)
        hasLoadedOnce = true
    }

    /// Gathers the processes under the apps macOS says are running. An app
    /// with windows leads a group of its own; a menu bar app does so unless
    /// it works for another app. The list of apps (`topApps`) has them all,
    /// each with what its whole group uses.
    private func show(_ usages: [ProcessUsage]) {
        // One pass: the kind of each app is read once and sorts it both ways.
        var apps: [NSRunningApplication] = []
        var windowed: Set<pid_t> = []
        for app in NSWorkspace.shared.runningApplications {
            let policy = app.activationPolicy
            if policy != .prohibited { apps.append(app) }
            if policy == .regular { windowed.insert(app.processIdentifier) }
        }
        // Only an app with windows gets events to leave waiting.
        let stuck = windowed.filter { PrivateAPIs.isNotResponding(pid: $0) == true }
        var usages = usages
        if !stuck.isEmpty {
            for index in usages.indices where stuck.contains(usages[index].pid) { usages[index].isNotResponding = true }
        }
        processHistory.record(usages)
        // `uniquingKeysWith`, not `uniqueKeysWithValues`: the latter traps on
        // a repeated key, and the list can name a pid twice while an app
        // starts.
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        var names: [pid_t: String] = [:]
        let usageByPID = Dictionary(usages.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let named = apps.filter { usageByPID[$0.processIdentifier] != nil }
        let shown = Self.disambiguated(named.map { app in
            let processName = usageByPID[app.processIdentifier]?.name ?? ""
            return (Self.displayName(localizedName: app.localizedName, bundleName: Self.bundleName(app), processName: processName),
                    Self.bundleName(app))
        })
        for (app, name) in zip(named, shown) { names[app.processIdentifier] = name }

        let groups = ProcessGroup.groups(of: usages, apps: windowed, names: names)
        let own = ProcessInfo.processInfo.processIdentifier

        applications = byPID
        processes = usages
        self.groups = groups
        topApps = groups.compactMap { group -> AppUsage? in
            // Not EasyDock itself, nor loginwindow, whose end logs the user out.
            guard let app = byPID[group.id], group.id != own,
                  app.bundleIdentifier != "com.apple.loginwindow"
            else { return nil }
            return AppUsage(
                id: group.id, name: group.name, icon: app.icon, cpuPercent: group.cpuPercent, memoryMB: group.memoryMB,
                runningApplication: app
            )
        }
        .sorted { $0.cpuPercent > $1.cpuPercent }
    }

    private static func bundleName(_ app: NSRunningApplication) -> String? {
        app.bundleURL?.deletingPathExtension().lastPathComponent
    }

    /// `localizedName` can hold nothing visible: MediaRemoteUIService's is a
    /// lone left-to-right mark, which left a row with an icon and no name.
    static func displayName(localizedName: String?, bundleName: String?, processName: String) -> String {
        [localizedName, bundleName].compactMap { $0 }.first(where: hasVisibleText) ?? processName
    }

    /// Two apps can share a name (Siri.app and Siri AI.app are both "Siri"):
    /// each of them whose bundle is named otherwise shows that name instead.
    /// Copies of one bundle keep the shared name, being the same app.
    static func disambiguated(_ apps: [(name: String, bundleName: String?)]) -> [String] {
        let counts = Dictionary(apps.map { ($0.name, 1) }, uniquingKeysWith: +)
        return apps.map { app in
            guard counts[app.name, default: 0] > 1, let bundleName = app.bundleName,
                  bundleName != app.name, hasVisibleText(bundleName)
            else { return app.name }
            return bundleName
        }
    }

    private static func hasVisibleText(_ text: String) -> Bool {
        text.unicodeScalars.contains { !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint }
    }

    private func appendClamped(_ array: inout [Double], _ value: Double) {
        array.append(value)
        if array.count > Self.historyLimit {
            array.removeFirst(array.count - Self.historyLimit)
        }
    }
}
