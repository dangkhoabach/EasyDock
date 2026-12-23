import AppKit
import EasyDockCore
import SwiftUI

private enum ProcessSortKey {
    case name, status, cpu, memory
}

/// How this Mac is doing, the most telling first: the processor and the
/// memory, then heat, network and space, then the apps behind it and the
/// batteries. "All calm", or what needs a look, stands beside the title. The
/// same cards show the last hour or day as charts.
struct SystemView: View {
    private enum Mode: Hashable {
        case live, hour, day
    }

    @Bindable private var viewModel = SystemViewModel.shared
    @State private var mode: Mode = .live
    @State private var processSearchText = ""
    @State private var processSortKey: ProcessSortKey = .cpu
    @State private var processSortAscending = false
    @State private var showsAllProcesses = false
    /// The list shows the busiest few until asked for all of them; a Mac
    /// runs 60 or so apps, and listing every one made the page 2,000 pt long.
    @State private var showsEveryRow = false
    @State private var width: CGFloat = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSampling = false

    private var stats: SystemStats { viewModel.current }
    private var format: SystemFormat { SystemFormat(locale: locale) }

    private static let gap: CGFloat = 14
    private static let outerPadding: CGFloat = 22
    private static let statusColumnWidth: CGFloat = 84
    private static let meterColumnWidth: CGFloat = 100
    private static let cpuColumnWidth: CGFloat = 56
    private static let memoryColumnWidth: CGFloat = 72
    private static let collapsedRowCount = 8
    private static let processesID = "processes"

    /// Three cards to a row, two, or one, by the width the page has.
    private enum Columns { case one, two, three }
    private var columns: Columns { width < 640 ? .one : width < 900 ? .two : .three }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    switch mode {
                    case .live: live(proxy)
                    case .hour: SystemHistoryView(span: 3600)
                    case .day: SystemHistoryView(span: SystemHistoryStore.keptFor)
                    }
                }
                .padding(.horizontal, Self.outerPadding)
                .padding(.top, 4)
                .padding(.bottom, Self.outerPadding)
            }
            // The filter sits in the toolbar but acts on the list at the
            // foot of the live page: typing brings the list into view.
            .onChange(of: processSearchText) { old, new in
                guard old.isEmpty, !new.isEmpty else { return }
                mode = .live
                // A turn later, when the list is back on the page.
                Task { scrollToProcesses(proxy) }
            }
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
                if #available(macOS 26, *) { modePicker } else { modePicker.glassSurface() }
            }
            // Without it, the glass of the two becomes one.
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            // A real window-toolbar search field, which gets the system's own
            // material there.
            ToolbarItem(placement: .primaryAction) {
                NativeSearchField(text: $processSearchText, placeholder: "Filter apps")
                    .frame(minWidth: 160)
            }
        }
    }

    /// Like the tabs of the menu bar panel. In a toolbar the system's segments
    /// are all as wide as the longest name, which then sits against the end of
    /// the glass, and they take no extra width.
    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([(Mode.live, "Live"), (.hour, "1 Hour"), (.day, "24 Hours")] as [(Mode, LocalizedStringKey)], id: \.0) { value, title in
                Button {
                    mode = value
                } label: {
                    Text(title)
                        .fontWeight(.medium)
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .foregroundStyle(mode == value ? Theme.text : Theme.muted)
                        .background(mode == value ? Theme.accent.opacity(0.24) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == value ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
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

    private func scrollToProcesses(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.processesID, anchor: .top) }
    }

    // MARK: - Live

    @ViewBuilder
    private func live(_ proxy: ScrollViewProxy) -> some View {
        let processor = ProcessorCard(stats: stats, history: viewModel.cpuHistory, format: format)
        let memory = MemoryCard(stats: stats, format: format) { show(.memory, proxy) }
        let temperature = TemperatureCard(stats: stats, history: viewModel.tempHistory, format: format, busiest: busiest) { show(.cpu, proxy) }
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

    /// The list with the apps behind a warning on top.
    private func show(_ key: ProcessSortKey, _ proxy: ScrollViewProxy) {
        processSortKey = key
        processSortAscending = false
        showsAllProcesses = false
        scrollToProcesses(proxy)
    }

    // MARK: - Apps and processes

    /// The apps by name and icon, or every process: the app list hides
    /// daemons, so a runaway `mds_stores` shows only in the second. The first
    /// few in the chosen order until "Show All"; a filter shows every match.
    ///
    /// Drawn rows, not a `Table`: that brings its own scroll view, which
    /// fights the page's, and takes the right-click before a row's menu.
    /// The order and the filter live here because the lists are replaced
    /// every two seconds.
    private var processesCard: some View {
        Card(title: showsAllProcesses ? "All Processes" : "Running Apps", systemImage: "list.bullet") {
            Picker("Show", selection: $showsAllProcesses) {
                Text("Apps").tag(false)
                Text("All Processes").tag(true)
            }
            .segmented()
            .labelsHidden()
            .fixedSize()
            // One grey block while loading: redacted, its two names are a white
            // bar and a black one.
            .opacity(viewModel.hasLoadedOnce ? 1 : 0)
            .overlay { if !viewModel.hasLoadedOnce { SkeletonBlock(height: 24) } }
        } content: {
            VStack(spacing: 0) {
                processesHeaderRow
                Divider()
                if showsAllProcesses {
                    allProcessRows
                } else {
                    appRows
                }
            }
            let total = showsAllProcesses ? filteredSortedProcesses.count : filteredSortedApps.count
            if processSearchText.isEmpty, total > Self.collapsedRowCount {
                Button {
                    showsEveryRow.toggle()
                } label: {
                    showsEveryRow ? Text("Show Fewer") : Text("Show All (\(total))")
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
        .id(Self.processesID)
    }

    /// Bars against the largest value there is, and at least a quarter of the
    /// processor, so an idle Mac doesn't show full bars.
    private func meterFraction(cpu: Double, memoryMB: Double) -> Double {
        if processSortKey == .memory {
            let most = showsAllProcesses ? viewModel.allProcesses.map(\.memoryMB).max() : viewModel.topApps.map(\.memoryMB).max()
            return memoryMB / max(most ?? 0, 1)
        }
        let most = showsAllProcesses ? viewModel.allProcesses.first?.cpuPercent : viewModel.topApps.first?.cpuPercent
        return cpu / max(most ?? 0, 25)
    }

    @ViewBuilder
    private var appRows: some View {
        let apps = visibleRows(filteredSortedApps)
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

    @ViewBuilder
    private var allProcessRows: some View {
        let processes = visibleRows(filteredSortedProcesses)
        if processes.isEmpty {
            Text("No processes found.")
                .font(.callout)
                .foregroundStyle(Theme.muted)
                .padding(.vertical, 8)
        } else {
            ForEach(processes) { process in
                rawProcessRow(process)
                if process.id != processes.last?.id { Divider() }
            }
        }
    }

    /// The first rows in the chosen order until the list is opened in full;
    /// a filter shows every match.
    private func visibleRows<Row>(_ rows: [Row]) -> [Row] {
        showsEveryRow || !processSearchText.isEmpty ? rows : Array(rows.prefix(Self.collapsedRowCount))
    }

    /// No icon, and "pid N" in place of the Status column. Quit and Force
    /// Quit ask first and only reach the user's own processes: macOS refuses
    /// a signal to one owned by root or another user, and `loginwindow` and
    /// EasyDock itself are left out, since ending the first logs the user out.
    private func rawProcessRow(_ process: ProcessUsage) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: process.name)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("pid \(process.pid)")
                .foregroundStyle(Theme.muted)
                .frame(width: Self.statusColumnWidth, alignment: .leading)
            figures(cpu: process.cpuPercent, memoryMB: process.memoryMB)
        }
        .monospacedDigit()
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            let protected = process.pid <= 1 || process.pid == getpid() || process.name == "loginwindow"
            Button("Quit…") { confirmSignal(SIGTERM, to: process) }.disabled(protected)
            Button("Force Quit…", role: .destructive) { confirmSignal(SIGKILL, to: process) }.disabled(protected)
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

    private func confirmSignal(_ signal: Int32, to process: ProcessUsage) {
        guard process.pid > 1, process.pid != getpid(), process.name != "loginwindow" else { return }
        // Which process this is, read before asking: the row can be two
        // seconds old, and the user can take their time to answer.
        // A different name means the pid already belongs to another process.
        let started = ProcessListService.processName(for: process.pid) == process.name
            ? ProcessListService.startTime(of: process.pid) : nil
        let alert = NSAlert()
        // Signal 0 only asks whether a signal would be allowed.
        guard kill(process.pid, 0) == 0 else {
            alert.messageText = String(localized: "“\(process.name)” can't be quit from EasyDock", bundle: AppLocale.bundle)
            alert.informativeText = String(localized: "It belongs to macOS or to another user.", bundle: AppLocale.bundle)
            alert.runModal()
            return
        }
        alert.alertStyle = .warning
        alert.messageText = signal == SIGKILL
            ? String(localized: "Force quit “\(process.name)” (pid \(process.pid))?", bundle: AppLocale.bundle)
            : String(localized: "Quit “\(process.name)” (pid \(process.pid))?", bundle: AppLocale.bundle)
        alert.informativeText = signal == SIGKILL
            ? String(localized: "It stops at once, and anything it hasn't saved is lost.", bundle: AppLocale.bundle)
            : String(localized: "It is asked to quit, and may save its work first.", bundle: AppLocale.bundle)
        alert.addButton(withTitle: signal == SIGKILL ? String(localized: "Force Quit", bundle: AppLocale.bundle) : String(localized: "Quit", bundle: AppLocale.bundle))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: AppLocale.bundle))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Gone, or its pid already given to another process: nothing is sent.
        guard let started, ProcessListService.startTime(of: process.pid) == started else { return }
        kill(process.pid, signal)
    }

    private var filteredSortedProcesses: [ProcessUsage] {
        let filtered = processSearchText.isEmpty
            ? viewModel.allProcesses
            : viewModel.allProcesses.filter { $0.name.localizedCaseInsensitiveContains(processSearchText) }
        return filtered.sorted { a, b in
            let ascending: Bool
            switch processSortKey {
            case .name: ascending = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .status: ascending = a.pid < b.pid
            case .cpu: ascending = a.cpuPercent < b.cpuPercent
            case .memory: ascending = a.memoryMB < b.memoryMB
            }
            return processSortAscending ? ascending : !ascending
        }
    }

    private var processesHeaderRow: some View {
        HStack(spacing: 8) {
            processSortButton(showsAllProcesses ? "Process" : "App", key: .name)
                .frame(maxWidth: .infinity, alignment: .leading)
            processSortButton(showsAllProcesses ? "PID" : "Status", key: .status)
                .frame(width: Self.statusColumnWidth, alignment: .leading)
            Spacer().frame(width: Self.meterColumnWidth)
            processSortButton("CPU", key: .cpu)
                .frame(width: Self.cpuColumnWidth, alignment: .trailing)
            processSortButton("Memory", key: .memory)
                .frame(width: Self.memoryColumnWidth, alignment: .trailing)
        }
        .padding(.bottom, 6)
    }

    private func processSortButton(_ title: LocalizedStringKey, key: ProcessSortKey) -> some View {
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

    private var filteredSortedApps: [AppUsage] {
        let filtered = processSearchText.isEmpty
            ? viewModel.topApps
            : viewModel.topApps.filter { $0.name.localizedCaseInsensitiveContains(processSearchText) }
        return filtered.sorted { a, b in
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
