import AppKit
import EasyDockCore
import SwiftUI

/// Every process on the Mac and what it uses, after Windows Task Manager:
/// the apps with their helpers as one line each ("Apps"), or every process
/// on a line of its own ("All Processes"). A click on a column sorts by it,
/// the tint of a cell says how much of the whole it holds, and the selected
/// line can be quit, force quit, suspended or resumed.
struct ProcessesView: View {
    enum Mode: String {
        case apps, all
    }

    static let modeKey = "processes.mode"
    static let sortKeyKey = "processes.sortKey"
    static let sortAscendingKey = "processes.sortAscending"

    /// Opens the page with the heaviest by `key` on top.
    @MainActor
    static func show(sortedBy key: ProcessSortKey) {
        UserDefaults.standard.set(key.rawValue, forKey: sortKeyKey)
        UserDefaults.standard.set(false, forKey: sortAscendingKey)
        showMainWindowTab(.processes)
    }

    /// What is on the page while it is paused.
    private struct Reading {
        var groups: [ProcessGroup]
        var processes: [ProcessUsage]
        var stats: SystemStats
    }

    private let model = SystemViewModel.shared
    @AppStorage(ProcessesView.modeKey) private var mode = Mode.apps
    @AppStorage(ProcessesView.sortKeyKey) private var sortKey = ProcessSortKey.cpu
    @AppStorage(ProcessesView.sortAscendingKey) private var sortAscending = false
    /// The kinds whose lines are folded away, by their numbers.
    @AppStorage("processes.collapsed") private var collapsedKinds = ""
    @State private var expanded: Set<Int32> = []
    @State private var selection: String?
    @State private var searchText = ""
    @State private var paused: Reading?
    @State private var width: CGFloat = 0
    @State private var rowWidth: CGFloat = 0
    @State private var isSeen = false
    @State private var isSampling = false
    @FocusState private var tableFocused: Bool
    @Environment(\.locale) private var locale

    private static let outerPadding: CGFloat = 22

    private var reading: Reading {
        paused ?? Reading(groups: model.groups, processes: model.processes, stats: model.current)
    }

    private var sort: ProcessSort { ProcessSort(sortKey, ascending: sortAscending) }

    private var collapsed: Set<ProcessGroup.Kind> {
        Set(collapsedKinds.split(separator: ",").compactMap { Int($0).flatMap(ProcessGroup.Kind.init) })
    }

    private func rows(of reading: Reading) -> [ProcessTableRow] {
        switch mode {
        case .apps: ProcessTable.grouped(reading.groups, sort: sort, filter: searchText, expanded: expanded, collapsed: collapsed)
        case .all: ProcessTable.flat(reading.processes, sort: sort, filter: searchText)
        }
    }

    var body: some View {
        let reading = reading
        let rows = rows(of: reading)
        VStack(spacing: 10) {
            table(rows, reading)
            footer(rows, reading)
        }
        .padding(.horizontal, Self.outerPadding)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { see(!NSApp.isHidden) }
        .onDisappear { see(false) }
        // The closed window is only ordered out, so this page never
        // disappears; without this it went on sampling for nobody.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow, window.delegate is HideInsteadOfCloseDelegate else { return }
            see(window.occlusionState.contains(.visible))
        }
        .page("Processes", badge: paused == nil ? nil : StatusBadge("Paused", tone: .neutral))
        .toolbar {
            ToolbarGap()
            ToolbarItem(placement: .primaryAction) {
                ToolbarTabs(label: "Show", tabs: [(Mode.apps, "Apps"), (.all, "All Processes")], selection: $mode)
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    pause(paused == nil)
                } label: {
                    Image(systemName: paused == nil ? "pause.fill" : "play.fill")
                }
                .help(paused == nil ? Text("Pause Updates") : Text("Resume Updates"))
                .accessibilityLabel(paused == nil ? Text("Pause Updates") : Text("Resume Updates"))
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                NativeSearchField(text: $searchText, placeholder: "Filter processes")
                    .frame(minWidth: 160)
            }
        }
    }

    // MARK: - Sampling

    private func see(_ seen: Bool) {
        isSeen = seen
        sample(seen && paused == nil)
    }

    /// The figures of the system's processes are read only for this page,
    /// and only while it is seen and not paused.
    private func sample(_ wanted: Bool) {
        guard wanted != isSampling else { return }
        isSampling = wanted
        model.includeSystemProcesses(wanted)
        wanted ? model.start() : model.stop()
    }

    /// Paused, the page keeps what it shows, also while the menu bar panel
    /// goes on reading.
    private func pause(_ pause: Bool) {
        paused = pause ? reading : nil
        sample(isSeen && !pause)
    }

    // MARK: - Table

    private func table(_ rows: [ProcessTableRow], _ reading: Reading) -> some View {
        let columns = ProcessColumn.fitting(width - 2 * Self.outerPadding)
        let memoryTotalMB = Double(reading.stats.ramTotalMB)
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ProcessHeaderRow(columns: columns, sort: sort, totals: totals(of: reading)) { key in
                    if sortKey == key {
                        sortAscending.toggle()
                    } else {
                        sortKey = key
                        // Names from A, figures from the largest.
                        sortAscending = key == .name || key == .user || key == .pid
                    }
                }
                // As wide as the lines: a scroll bar that is always shown takes
                // its room from them, not from the header.
                .frame(width: rowWidth > 0 ? rowWidth : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                if !model.hasLoadedOnce {
                    SkeletonRows(count: 16, icon: 18)
                } else if rows.isEmpty {
                    Text("No processes found.")
                        .font(.callout)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        // Lazy: a Mac runs 800 processes, and a screen shows 25.
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                line(row, columns: columns, memoryTotalMB: memoryTotalMB)
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    }
                    // The keys go to the list once a line was clicked. Read
                    // as key presses on the list itself, held ones too: move
                    // commands set on the card around it never arrived.
                    .focusable()
                    .focusEffectDisabled()
                    .focused($tableFocused)
                    .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                        move(press.key, in: rows)
                        if let selection { proxy.scrollTo(selection) }
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        guard selection != nil else { return .ignored }
                        selection = nil
                        return .handled
                    }
                }
            }
            .cardSurface()
        }
    }

    private func totals(of reading: Reading) -> ProcessTotals? {
        guard model.hasLoadedOnce else { return nil }
        let stats = reading.stats
        return ProcessTotals(
            cpuPercent: stats.cpuPercent,
            memoryPercent: stats.ramTotalMB > 0 ? Double(stats.ramUsedMB) / Double(stats.ramTotalMB) * 100 : 0,
            diskBytesPerSecond: reading.processes.reduce(0) { $0 + ($1.diskBytesPerSecond ?? 0) }
        )
    }

    private func line(_ row: ProcessTableRow, columns: [ProcessColumn], memoryTotalMB: Double) -> some View {
        let target = target(of: row)
        return ProcessRowView(row: row, columns: columns, isSelected: row.id == selection, icon: icon(of: row),
                              isFolded: isFolded(row), memoryTotalMB: memoryTotalMB) { toggle(row) }
            // A title has its own click, which folds its lines away.
            .onTapGesture {
                guard target != nil else { return }
                selection = row.id
                tableFocused = true
            }
            .contextMenu { if let target { menu(for: target) } }
            .id(row.id)
    }

    private func icon(of row: ProcessTableRow) -> NSImage? {
        switch row.content {
        case .section: nil
        case let .group(group, _): application(of: group.id)?.icon ?? ProcessIcons.icon(forPath: group.leader.path)
        case let .process(usage, _): ProcessIcons.icon(forPath: usage.path)
        }
    }

    private func isFolded(_ row: ProcessTableRow) -> Bool {
        if case let .section(kind, _) = row.content { collapsed.contains(kind) } else { false }
    }

    /// The app to ask the polite way; a background program is not one, and
    /// gets a signal.
    private func application(of pid: Int32) -> NSRunningApplication? {
        model.applications[pid].flatMap { $0.activationPolicy == .prohibited ? nil : $0 }
    }

    private func target(of row: ProcessTableRow) -> ProcessControl.Target? {
        switch row.content {
        case .section: nil
        case let .group(group, _): .init(name: group.name, processes: group.members, application: application(of: group.id))
        case let .process(usage, _): .init(name: usage.name, processes: [usage], application: application(of: usage.pid))
        }
    }

    /// A group opens to its processes, a kind folds its lines away.
    private func toggle(_ row: ProcessTableRow) {
        switch row.content {
        case let .section(kind, _):
            var kinds = collapsed
            if kinds.remove(kind) == nil { kinds.insert(kind) }
            collapsedKinds = kinds.map { String($0.rawValue) }.sorted().joined(separator: ",")
        case let .group(group, _):
            guard group.members.count > 1 else { return }
            if expanded.remove(group.id) == nil { expanded.insert(group.id) }
        case .process:
            break
        }
    }

    // MARK: - Keyboard

    /// ↑ and ↓ go through the lines; → opens the selected group, ← closes it
    /// or goes from a process to its group.
    private func move(_ key: KeyEquivalent, in rows: [ProcessTableRow]) {
        let lines = rows.filter { if case .section = $0.content { false } else { true } }
        guard !lines.isEmpty else { return }
        let index = lines.firstIndex { $0.id == selection }
        switch key {
        case .downArrow:
            selection = lines[min((index ?? -1) + 1, lines.count - 1)].id
        case .upArrow:
            selection = lines[max((index ?? lines.count) - 1, 0)].id
        case .rightArrow:
            guard let index, case let .group(group, isExpanded) = lines[index].content, !isExpanded else { return }
            expanded.insert(group.id)
        case .leftArrow:
            guard let index else { return }
            switch lines[index].content {
            case let .group(group, isExpanded) where isExpanded:
                expanded.remove(group.id)
            case .process(_, isChild: true):
                let parent = lines[..<index].last { if case .group = $0.content { true } else { false } }
                if let parent { selection = parent.id }
            default:
                break
            }
        default:
            break
        }
    }

    // MARK: - Actions

    private func perform(_ action: ProcessControl.Action, on target: ProcessControl.Target) {
        ProcessControl.perform(action, on: target)
        guard paused == nil else { return }
        // Its effect at once, not at the next round.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            await model.refresh()
        }
    }

    @ViewBuilder
    private func menu(for target: ProcessControl.Target) -> some View {
        let allowed = ProcessControl.canControl(target)
        Button("Quit…") { perform(.quit, on: target) }.disabled(!allowed)
        Button("Force Quit…", role: .destructive) { perform(.forceQuit, on: target) }.disabled(!allowed)
        if target.isSuspended {
            Button("Resume") { perform(.resume, on: target) }.disabled(!allowed)
        } else {
            Button("Suspend…") { perform(.suspend, on: target) }.disabled(!allowed)
        }
        if let leader = target.leader {
            Divider()
            if let path = leader.path {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
            Button("Copy Name") { copy(target.name) }
            Button("Copy PID") { copy(String(leader.pid)) }
            if let path = leader.path {
                Button("Copy Path") { copy(path) }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// What is selected and what can be done with it; how many processes
    /// there are while nothing is.
    private func footer(_ rows: [ProcessTableRow], _ reading: Reading) -> some View {
        let target = selection.flatMap { id in rows.first { $0.id == id } }.flatMap(target)
        let allowed = target.map(ProcessControl.canControl) ?? false
        return HStack(spacing: 8) {
            if let target, let leader = target.leader {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: target.name).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Group {
                        if allowed {
                            Text(verbatim: leader.path ?? "pid \(leader.pid)")
                        } else if leader.belongsToUser {
                            Text("EasyDock leaves this one alone: ending it would end EasyDock or log you out.")
                        } else {
                            Text("It belongs to macOS or to another user.")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                .truncationMode(.middle)
            } else if model.hasLoadedOnce {
                Text("\(reading.processes.count) processes").foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Group {
                if target?.isSuspended == true {
                    Button("Resume") { target.map { perform(.resume, on: $0) } }
                } else {
                    Button("Suspend") { target.map { perform(.suspend, on: $0) } }
                }
                Button("Force Quit") { target.map { perform(.forceQuit, on: $0) } }
                Button("Quit") { target.map { perform(.quit, on: $0) } }
            }
            .disabled(!allowed)
            .fixedSize()
        }
        .font(.callout)
        .frame(height: 34)
        .padding(.horizontal, 4)
    }
}
