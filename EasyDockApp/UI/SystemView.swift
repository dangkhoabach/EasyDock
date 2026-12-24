import AppKit
import EasyDockCore
import SwiftUI

/// How this Mac is doing, the most telling first: the processor and the
/// memory, then heat, network and space, then the batteries. "All calm", or what needs a look, stands beside the title. The
/// same cards show the last hour or day as charts.
struct SystemView: View {
    private enum Mode: Hashable {
        case live, hour, day
    }

    @Bindable private var viewModel = SystemViewModel.shared
    @State private var mode: Mode = .live
    @State private var width: CGFloat = 0
    @Environment(\.locale) private var locale
    @State private var isSampling = false

    private var stats: SystemStats { viewModel.current }
    private var format: SystemFormat { SystemFormat(locale: locale) }

    private static let gap: CGFloat = 14
    private static let outerPadding: CGFloat = 22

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
        case .drive: return StatusBadge(worst.severity == .critical ? "Back up a drive now" : "A drive is worth a look", tone: tone)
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
                    batteriesAndUptime(uptimeWidth: span(4))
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
                    batteriesAndUptime()
                }
            case .one:
                VStack(spacing: Self.gap) {
                    processor
                    memory
                    storage
                    temperature
                    network
                    if BatteriesCard.hasContent(stats) { BatteriesCard(stats: stats) }
                    UptimeCard(seconds: stats.uptimeSecs)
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

    /// Side by side, the Uptime card `uptimeWidth` wide or half the row; it
    /// has the row alone on a Mac with no battery to show.
    private func batteriesAndUptime(uptimeWidth: CGFloat? = nil) -> some View {
        HStack(alignment: .top, spacing: Self.gap) {
            if BatteriesCard.hasContent(stats) {
                BatteriesCard(stats: stats)
                UptimeCard(seconds: stats.uptimeSecs).frame(width: uptimeWidth)
            } else {
                UptimeCard(seconds: stats.uptimeSecs)
            }
        }
    }

    private var busiest: String {
        viewModel.topApps.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(3)
            .map { "\($0.name) \(Int($0.cpuPercent.rounded()))%" }.joined(separator: ", ")
    }
}
