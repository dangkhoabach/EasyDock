import AppKit
import EasyDockCore
import Foundation
import Observation
import SwiftUI

/// Coarse approximation of Windows Task Manager's Status column.
/// `NSRunningApplication` exposes no "Not Responding" signal (that requires
/// pinging the app's main thread/window server, which is a much bigger
/// feature on its own), so this sticks to the 3 states AppKit already knows
/// for free: `isHidden`/`isActive`.
enum AppRunState: String {
    case active, hidden, background

    var label: LocalizedStringKey {
        switch self {
        case .active: "Active"
        case .hidden: "Hidden"
        case .background: "Background"
        }
    }
}

/// A user-facing app (not a raw OS process) and its resource usage — the
/// `ProcessListProvider` pid matched against `NSWorkspace.runningApplications`
/// for a real name/icon, Task-Manager-"Apps"-tab style.
struct AppUsage: Identifiable {
    var id: Int32
    var name: String
    var icon: NSImage?
    var cpuPercent: Double
    var memoryMB: Double
    var memoryPercent: Double
    var status: AppRunState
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
                 cpuPercent: 0, memoryMB: 0, memoryPercent: 0, status: .background, runningApplication: .current)
    }
}

extension SystemStats {
    /// A usual reading's shape, to draw as grey blocks: this Mac's cores and
    /// memory, and the lines most Macs have.
    static let placeholder = SystemStats(
        cpuCores: Array(repeating: 0, count: SystemStatsService.cpuTopology.coreLevels().count),
        cpuTopology: SystemStatsService.cpuTopology,
        ramTotalMB: ProcessInfo.processInfo.physicalMemory >> 20, swapTotalMB: 1, ramAppMB: 1, diskTotalGB: 1000,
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
    /// Every OS process, unmatched against `NSRunningApplication`. Kept
    /// alongside `topApps` rather than replacing it: the app list is the
    /// readable default, but it hides daemons — when `mds_stores` or
    /// `kernel_task` is the one eating the CPU, the app list shows nothing
    /// unusual and the user has no way to find the real culprit.
    var allProcesses: [ProcessUsage] = []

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

    func refresh() async {
        let stats = await statsProvider.snapshot()
        let usages = await processProvider.processUsages()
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
        topApps = topApps(from: usages)
        allProcesses = usages.sorted { $0.cpuPercent > $1.cpuPercent }
        hasLoadedOnce = true
    }

    /// Matches raw process usages against `NSWorkspace.runningApplications`
    /// (only user-facing apps — Dock apps and menu-bar/accessory apps, not
    /// invisible background agents/daemons) so the list reads like Task
    /// Manager's "Apps" tab instead of a wall of unfamiliar process names
    /// like `mds_stores` or `com.apple.WebKit.Networking`. Each app keeps
    /// only its own main process's usage — helper/renderer subprocesses
    /// (e.g. Chrome's per-tab processes) aren't summed in, so a heavy
    /// multi-process app can under-report versus Activity Monitor.
    ///
    /// Returns every matched app (no top-N cap) sorted by CPU descending —
    /// `SystemView` re-sorts/filters this on top per the Table's own sort
    /// order and search text, so the default order here only matters before
    /// the user has touched either.
    private func topApps(from usages: [ProcessUsage]) -> [AppUsage] {
        // `uniquingKeysWith`, not `uniqueKeysWithValues`: the latter traps on
        // a repeated key, and `proc_listpids` racing a fork can hand back the
        // same slot twice. A crash every few months on a duplicate pid is a
        // steep price for a lookup table where either entry will do.
        let usageByPID = Dictionary(usages.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let totalRAMMB = Double(current.ramTotalMB)
        let own = ProcessInfo.processInfo.processIdentifier
        var apps = NSWorkspace.shared.runningApplications.compactMap { app -> AppUsage? in
            // Not EasyDock itself, nor loginwindow, whose end logs the user out.
            guard app.activationPolicy != .prohibited, app.processIdentifier != own,
                  app.bundleIdentifier != "com.apple.loginwindow",
                  let usage = usageByPID[app.processIdentifier]
            else { return nil }
            let status: AppRunState = app.isHidden ? .hidden : (app.isActive ? .active : .background)
            return AppUsage(
                id: app.processIdentifier,
                name: Self.displayName(localizedName: app.localizedName, bundleName: Self.bundleName(app), processName: usage.name),
                icon: app.icon,
                cpuPercent: usage.cpuPercent,
                memoryMB: usage.memoryMB,
                memoryPercent: totalRAMMB > 0 ? usage.memoryMB / totalRAMMB * 100 : 0,
                status: status,
                runningApplication: app
            )
        }
        let names = Self.disambiguated(apps.map { ($0.name, Self.bundleName($0.runningApplication)) })
        for index in apps.indices { apps[index].name = names[index] }
        return apps.sorted { $0.cpuPercent > $1.cpuPercent }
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
