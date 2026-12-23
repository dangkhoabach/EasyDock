import AppKit
import EasyDockCore
import SwiftUI

private enum AppSortKey {
    case name, status, cpu, memory
}

/// How this Mac is doing, the most telling first: the processor and the
/// memory, then heat, network and space, then the busiest apps and the
/// batteries. "All calm", or what needs a look, stands beside the title. The
/// same cards show the last hour or day as charts.
struct SystemView: View {
    private enum Mode: Hashable {
        case live, hour, day
    }

    @Bindable private var viewModel = SystemViewModel.shared
    @State private var mode: Mode = .live
    @State private var processSortKey: AppSortKey = .cpu
    @State private var processSortAscending = false
    @State private var width: CGFloat = 0
    @Environment(\.locale) private var locale
    @State private var isSampling = false

    private var stats: SystemStats { viewModel.current }
    private var format: SystemFormat { SystemFormat(locale: locale) }

    private static let gap: CGFloat = 14
    private static let outerPadding: CGFloat = 22
    private static let statusColumnWidth: CGFloat = 84
    private static let meterColumnWidth: CGFloat = 100
    private static let cpuColumnWidth: CGFloat = 56
    private static let memoryColumnWidth: CGFloat = 72
    /// The first few in the chosen order; the Processes page has them all.
    private static let appRowCount = 8

    /// Three cards to a row, two, or one, by the width the page has.
    private enum Columns { case one, two, three }
    private var columns: Columns { width < 640 ? .one : width < 900 ? .two : .three }

    var body: some View {
        ScrollView {
            Group {
                switch mode {
                case .live: live
                case .hour: SystemHistoryView(span: 3600)
                case .day: SystemHistoryView(span: SystemHistoryStore.keptFor)
                }
            }
            .padding(.horizontal, Self.outerPadding)
            .padding(.top, 4)
            .padding(.bottom, Self.outerPadding)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { sample(!NSApp.isHidden) }
        .onDisappear { sample(false) }
        // The closed window is only ordered out, so this page never
        // disappears; without this it went on sampling for nobody.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.delegate is HideInsteadOfCloseDelegate else { return }
            sample(window.occlusionState.contains(.visible))
        }
        .page("System", badge: badge)
        .toolbar {
            ToolbarGap()
            ToolbarItem(placement: .primaryAction) {
                ToolbarTabs(label: "Show", tabs: [(Mode.live, "Live"), (.hour, "1 Hour"), (.day, "24 Hours")], selection: $mode)
            }
        }
    }

    private func sample(_ isSeen: Bool) {
        guard isSeen != isSampling else { return }
        isSampling = isSeen
        isSeen ? viewModel.start() : viewModel.stop()
    }

    /// The worst of what needs a look, by name.
    private var badge: StatusBadge? {
        guard viewModel.hasLoadedOnce else { return nil }
        var badge = worstBadge
        badge.isCompact = width < 760
        return badge
    }

    private var worstBadge: StatusBadge {
        guard let worst = stats.issues.first else { return StatusBadge("All calm", tone: .good) }
        let tone = Tone(worst.severity)
        switch worst.kind {
        case .temperature: return StatusBadge("Too hot", tone: tone)
        case .memory: return StatusBadge("Memory running short", tone: tone)
        case .storage: return StatusBadge("Storage almost full", tone: tone)
        case .battery: return StatusBadge("Battery low", tone: tone)
        }
    }

    // MARK: - Live

    @ViewBuilder
    private var live: some View {
        let processor = ProcessorCard(stats: stats, history: viewModel.cpuHistory, format: format)
        let memory = MemoryCard(stats: stats, format: format) { ProcessesView.show(sortedBy: .memory) }
        let temperature = TemperatureCard(stats: stats, history: viewModel.tempHistory, format: format, busiest: busiest) { ProcessesView.show(sortedBy: .cpu) }
        let network = NetworkCard(stats: stats, downloads: viewModel.downloadHistory, format: format)
        let storage = StorageCard(stats: stats, format: format)

        Group {
            switch columns {
            case .three:
                VStack(spacing: Self.gap) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        processor
                        memory.frame(width: span(4))
                    }
                    HStack(alignment: .top, spacing: Self.gap) {
                        temperature
                        network
                        storage.frame(width: span(4))
                    }
                    HStack(alignment: .top, spacing: Self.gap) {
                        processesCard
                        batteriesAndUptime.frame(width: span(5))
                    }
                }
            case .two:
                VStack(spacing: Self.gap) {
                    processor
                    HStack(alignment: .top, spacing: Self.gap) {
                        memory
                        storage
                    }
                    HStack(alignment: .top, spacing: Self.gap) {
                        temperature
                        network
                    }
                    processesCard
                    batteriesAndUptime
                }
            case .one:
                VStack(spacing: Self.gap) {
                    processor
                    memory
                    storage
                    temperature
                    network
                    processesCard
                    batteriesAndUptime
                }
            }
        }
        // The cards at once, their figures as grey blocks until the first reading.
        .redacted(reason: viewModel.hasLoadedOnce ? [] : .placeholder)
    }

    /// The width of `count` of twelve columns, gaps included.
    private func span(_ count: CGFloat) -> CGFloat {
        let column = (width - 2 * Self.outerPadding - 11 * Self.gap) / 12
        return max(0, count * column + (count - 1) * Self.gap)
    }

    private var batteriesAndUptime: some View {
        VStack(spacing: Self.gap) {
            if BatteriesCard.hasContent(stats) {
                BatteriesCard(stats: stats).fixedSize(horizontal: false, vertical: true)
            }
            UptimeCard(seconds: stats.uptimeSecs).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var busiest: String {
        viewModel.topApps.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(3)
            .map { "\($0.name) \(Int($0.cpuPercent.rounded()))%" }.joined(separator: ", ")
    }

    // MARK: - Apps

    /// The busiest apps by name and icon, each with what its helpers use
    /// counted in. Every process, with more figures and a search, is on the
    /// Processes page.
    ///
    /// Drawn rows, not a `Table`: that brings its own scroll view, which
    /// fights the page's, and takes the right-click before a row's menu.
    /// The order lives here because the list is replaced every two seconds.
    private var processesCard: some View {
        Card(title: "Running Apps", systemImage: "list.bullet") {
            Button("All Processes") { showMainWindowTab(.processes) }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(Theme.accent)
                // One grey block while loading, not a word in two tones.
                .opacity(viewModel.hasLoadedOnce ? 1 : 0)
                .overlay { if !viewModel.hasLoadedOnce { SkeletonBlock(height: 14) } }
        } content: {
            VStack(spacing: 0) {
                processesHeaderRow
                Divider()
                appRows
            }
        }
    }

    /// Bars against the largest value there is, and at least a quarter of the
    /// processor, so an idle Mac doesn't show full bars.
    private func meterFraction(cpu: Double, memoryMB: Double) -> Double {
        if processSortKey == .memory {
            return memoryMB / max(viewModel.topApps.map(\.memoryMB).max() ?? 0, 1)
        }
        return cpu / max(viewModel.topApps.first?.cpuPercent ?? 0, 25)
    }

    @ViewBuilder
    private var appRows: some View {
        let apps = Array(sortedApps.prefix(Self.appRowCount))
        if apps.isEmpty {
            Text("No apps found.")
                .font(.callout)
                .foregroundStyle(Theme.muted)
                .padding(.vertical, 8)
        } else {
            ForEach(apps) { app in
                processRow(app)
                if app.id != apps.last?.id { Divider() }
            }
        }
    }

    /// The running application itself is kept, not its pid, so the answer
    /// reaches the app that was asked about even if it has quit meanwhile.
    private func confirmQuit(_ app: AppUsage, force: Bool) {
        let bundle = AppLocale.bundle
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = force
            ? String(localized: "Force quit “\(app.name)”?", bundle: bundle)
            : String(localized: "Quit “\(app.name)”?", bundle: bundle)
        alert.informativeText = force
            ? String(localized: "It stops at once, and anything it hasn't saved is lost.", bundle: bundle)
            : String(localized: "It is asked to quit, and may save its work first.", bundle: bundle)
        alert.addButton(withTitle: force ? String(localized: "Force Quit", bundle: bundle) : String(localized: "Quit", bundle: bundle))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: bundle))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        force ? app.runningApplication.forceTerminate() : app.runningApplication.terminate()
    }

    private var processesHeaderRow: some View {
        HStack(spacing: 8) {
            processSortButton("App", key: .name)
                .frame(maxWidth: .infinity, alignment: .leading)
            processSortButton("Status", key: .status)
                .frame(width: Self.statusColumnWidth, alignment: .leading)
            Spacer().frame(width: Self.meterColumnWidth)
            processSortButton("CPU", key: .cpu)
                .frame(width: Self.cpuColumnWidth, alignment: .trailing)
            processSortButton("Memory", key: .memory)
                .frame(width: Self.memoryColumnWidth, alignment: .trailing)
        }
        .padding(.bottom, 6)
    }

    private func processSortButton(_ title: LocalizedStringKey, key: AppSortKey) -> some View {
        Button {
            if processSortKey == key {
                processSortAscending.toggle()
            } else {
                processSortKey = key
                processSortAscending = false
            }
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if processSortKey == key {
                    Image(systemName: processSortAscending ? "chevron.up" : "chevron.down")
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
    }

    /// The bar goes by what the list is sorted by, the processor otherwise.
    private func figures(cpu: Double, memoryMB: Double) -> some View {
        HStack(spacing: 8) {
            Meter(fraction: meterFraction(cpu: cpu, memoryMB: memoryMB)).frame(width: Self.meterColumnWidth)
            Text("\(cpu, specifier: "%.1f")%")
                .foregroundStyle(Theme.secondary)
                .frame(width: Self.cpuColumnWidth, alignment: .trailing)
            Text(verbatim: format.memory(memoryMB))
                .foregroundStyle(Theme.muted)
                .frame(width: Self.memoryColumnWidth, alignment: .trailing)
        }
    }

    private func processRow(_ app: AppUsage) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(verbatim: app.name).fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(app.status.label)
                .foregroundStyle(Theme.muted)
                .frame(width: Self.statusColumnWidth, alignment: .leading)
            figures(cpu: app.cpuPercent, memoryMB: app.memoryMB)
                .help(Text("\(app.memoryPercent, specifier: "%.1f")% of the memory"))
        }
        .monospacedDigit()
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Quit…") { confirmQuit(app, force: false) }
            Button("Force Quit…", role: .destructive) { confirmQuit(app, force: true) }
        }
    }

    private var sortedApps: [AppUsage] {
        viewModel.topApps.sorted { a, b in
            let ascending: Bool
            switch processSortKey {
            case .name: ascending = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .status: ascending = a.status.rawValue < b.status.rawValue
            case .cpu: ascending = a.cpuPercent < b.cpuPercent
            case .memory: ascending = a.memoryMB < b.memoryMB
            }
            return processSortAscending ? ascending : !ascending
        }
    }
}
