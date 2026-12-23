import AppKit
import EasyDockCore
import SwiftUI

/// The columns after the name. A narrow window drops the ones that say
/// least first, so the name keeps its room.
enum ProcessColumn: String, CaseIterable, Identifiable {
    case pid, user, threads, cpuTime, cpu, memory, disk, network, gpu, power

    var id: Self { self }

    static let nameMinWidth: CGFloat = 220
    static let rowHeight: CGFloat = 30
    static let headerHeight: CGFloat = 48

    var width: CGFloat {
        switch self {
        case .pid: 64
        case .user: 112
        case .threads: 70
        case .cpuTime: 100
        case .cpu: 72
        case .memory, .disk, .network: 90
        case .gpu: 64
        case .power: 78
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .pid: "PID"
        case .user: "User"
        case .threads: "Threads"
        case .cpuTime: "CPU Time"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .network: "Network"
        case .gpu: "GPU"
        case .power: "Power"
        }
    }

    var sortKey: ProcessSortKey {
        switch self {
        case .pid: .pid
        case .user: .user
        case .threads: .threads
        case .cpuTime: .cpuTime
        case .cpu: .cpu
        case .memory: .memory
        case .disk: .disk
        case .network: .network
        case .gpu: .gpu
        case .power: .power
        }
    }

    /// The columns the user left on that fit the width, in their order. The
    /// name gives up some of its room while the details stand beside the
    /// table, and the load is the last column to go.
    static func fitting(_ width: CGFloat, hidden: Set<ProcessColumn> = [], nameWidth: CGFloat = nameMinWidth) -> [ProcessColumn] {
        var columns = allCases.filter { !hidden.contains($0) }
        for dropped in [ProcessColumn.user, .threads, .cpuTime, .pid, .power, .gpu, .network, .disk, .memory] {
            guard nameWidth + columns.reduce(0, { $0 + $1.width }) > width else { break }
            columns.removeAll { $0 == dropped }
        }
        return columns
    }
}

/// What the whole Mac uses, written large over the tinted columns as in
/// Windows Task Manager.
struct ProcessTotals {
    var cpuPercent: Double
    var memoryPercent: Double
    var diskBytesPerSecond: Double
    var networkBytesPerSecond: Double
    /// nil on a Mac whose graphics processor doesn't say.
    var gpuPercent: Double?
}

/// Figures of the Processes page in words, the same in a line and in the
/// details.
struct ProcessFormat {
    let locale: Locale
    private var format: SystemFormat { SystemFormat(locale: locale) }

    /// "850 KB/s" or "2.1 MB/s".
    func rate(_ bytesPerSecond: Double) -> String {
        let speed = format.speed(bytesPerSecond / 1024)
        return "\(speed.value) \(speed.unit)"
    }

    func percent(_ value: Double) -> String {
        "\(format.decimal(value, digits: 1))%"
    }

    /// "350 mW" or "4.2 W".
    func power(_ watts: Double) -> String {
        watts >= 1 ? "\(format.decimal(watts, digits: 1)) W" : "\(format.decimal(watts * 1000, digits: 0)) mW"
    }

    /// "12 mWh" or "1.4 Wh".
    func energy(_ joules: Double) -> String {
        let wattHours = joules / 3600
        return wattHours >= 1 ? "\(format.decimal(wattHours, digits: 1)) Wh" : "\(format.decimal(wattHours * 1000, digits: 0)) mWh"
    }

    func bytes(_ count: UInt64) -> String {
        format.memory(Double(count) / 1_048_576)
    }

    /// "0:04:37", hours unbounded, as Task Manager writes processor time.
    static func duration(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0))
        return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
    }
}

/// The names of the columns; a click sorts by one, a second turns the order.
struct ProcessHeaderRow: View {
    let columns: [ProcessColumn]
    let sort: ProcessSort
    /// nil until the first reading.
    let totals: ProcessTotals?
    let onSort: (ProcessSortKey) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 0) {
            title("Name", key: .name, total: nil, alignment: .leading)
                .padding(.leading, 14)
                .frame(maxWidth: .infinity, alignment: .bottomLeading)
            ForEach(columns) { column in
                title(column.title, key: column.sortKey, total: total(of: column), alignment: column == .user ? .leading : .trailing)
                    .padding(.horizontal, 10)
                    .frame(width: column.width, alignment: column == .user ? .bottomLeading : .bottomTrailing)
            }
        }
        .padding(.bottom, 7)
        .frame(height: ProcessColumn.headerHeight, alignment: .bottom)
    }

    private func total(of column: ProcessColumn) -> String? {
        guard let totals else { return nil }
        let format = ProcessFormat(locale: locale)
        switch column {
        case .cpu: return "\(Int(totals.cpuPercent.rounded()))%"
        case .memory: return "\(Int(totals.memoryPercent.rounded()))%"
        case .disk: return format.rate(totals.diskBytesPerSecond)
        case .network: return format.rate(totals.networkBytesPerSecond)
        case .gpu: return totals.gpuPercent.map { "\(Int($0.rounded()))%" }
        default: return nil
        }
    }

    private func title(_ title: LocalizedStringKey, key: ProcessSortKey, total: String?, alignment: HorizontalAlignment) -> some View {
        Button {
            onSort(key)
        } label: {
            VStack(alignment: alignment, spacing: 1) {
                if let total {
                    Text(verbatim: total)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                }
                HStack(spacing: 2) {
                    Text(title)
                    if sort.key == key {
                        Image(systemName: sort.ascending ? "chevron.up" : "chevron.down").imageScale(.small)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(sort.key == key ? Theme.accent : Theme.muted)
            }
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(sort.key == key ? .isSelected : [])
    }
}

/// One line of the table: the title of a kind, an app with its helpers, or
/// a process.
struct ProcessRowView: View {
    let row: ProcessTableRow
    let columns: [ProcessColumn]
    let isSelected: Bool
    /// nil for a program that belongs to no app, which gets a quiet symbol.
    let icon: NSImage?
    /// Whether a kind's lines are folded away; only its title asks.
    var isFolded = false
    /// The Mac's memory, which the tint of the Memory column goes by.
    let memoryTotalMB: Double
    /// Opens or closes a group or a kind.
    let toggle: () -> Void
    @State private var isHovered = false
    @Environment(\.locale) private var locale

    var body: some View {
        switch row.content {
        case let .section(kind, count):
            section(kind, count: count)
        case let .group(group, isExpanded):
            line(group, name: group.name, isLeader: true, isChild: false, memberCount: group.members.count, isExpanded: isExpanded)
        case let .process(usage, isChild):
            line(ProcessGroup(usage), name: usage.name, isLeader: false, isChild: isChild, memberCount: 1, isExpanded: false)
        }
    }

    // MARK: - Lines

    private func section(_ kind: ProcessGroup.Kind, count: Int) -> some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .frame(width: 14)
                Text(Self.title(of: kind)).fontWeight(.semibold).foregroundStyle(Theme.text)
                Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .frame(height: ProcessColumn.rowHeight + 4, alignment: .bottom)
            .padding(.bottom, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
    }

    static func title(of kind: ProcessGroup.Kind) -> LocalizedStringKey {
        switch kind {
        case .app: "Apps"
        case .background: "Background Processes"
        case .system: "System Processes"
        }
    }

    /// `figures` is the group, or the process as a group of one: the same
    /// sums either way.
    private func line(_ figures: ProcessGroup, name: String, isLeader: Bool, isChild: Bool, memberCount: Int,
                      isExpanded: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                if isLeader {
                    // A group of one has nothing to open, and keeps the room.
                    Button(action: toggle) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.muted)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 14, height: ProcessColumn.rowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(memberCount > 1 ? 1 : 0)
                    .disabled(memberCount <= 1)
                    .accessibilityLabel(isExpanded ? Text("Collapse") : Text("Expand"))
                } else if isChild {
                    Spacer().frame(width: 30)
                }
                Group {
                    if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "gearshape.fill").font(.system(size: isChild ? 10 : 12)).foregroundStyle(Theme.muted.opacity(0.7))
                    }
                }
                .frame(width: isChild ? 15 : 18, height: isChild ? 15 : 18)
                .accessibilityHidden(true)
                Text(verbatim: name)
                    .fontWeight(isLeader ? .medium : .regular)
                    .foregroundStyle(isChild ? Theme.secondary : Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if memberCount > 1 {
                    Text(verbatim: "\(memberCount)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Theme.well, in: Capsule())
                        .help(Text("\(memberCount) processes"))
                }
                if figures.isNotResponding {
                    state("Not Responding", systemImage: "exclamationmark.circle.fill", color: Theme.critical)
                }
                if figures.leader.isSuspended {
                    state("Suspended", systemImage: "pause.circle.fill", color: Theme.warning)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, isLeader ? 8 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(columns) { cell($0, figures) }
        }
        .font(.callout)
        .frame(height: ProcessColumn.rowHeight)
        // In a rectangle: a bare color takes the rounded shape of the card
        // near its edges.
        .background(isSelected ? Theme.selection : isHovered ? Theme.muted.opacity(0.08) : .clear, in: Rectangle())
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// In words where there is room after the name, as a symbol where
    /// there isn't: the name is what a narrow table keeps.
    private func state(_ title: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(title).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
            Image(systemName: systemImage).font(.caption).help(Text(title)).accessibilityLabel(Text(title))
        }
        .foregroundStyle(color)
    }

    // MARK: - Cells

    /// What macOS doesn't tell is a dash, never a zero.
    private static let unknown = "–"

    @ViewBuilder
    private func cell(_ column: ProcessColumn, _ figures: ProcessGroup) -> some View {
        let format = ProcessFormat(locale: locale)
        switch column {
        case .pid:
            plain(String(figures.leader.pid), column)
        case .user:
            Text(verbatim: figures.leader.userName)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(width: column.width, alignment: .leading)
        case .threads:
            plain(figures.threads.map { $0.formatted(.number.locale(locale)) } ?? Self.unknown, column)
        case .cpuTime:
            plain(figures.isMeasured ? ProcessFormat.duration(figures.cpuTime) : Self.unknown, column)
        case .cpu:
            heat(figures.isMeasured ? format.percent(figures.cpuPercent) : nil, column,
                 share: figures.cpuPercent / 100, isIdle: figures.cpuPercent < 0.05)
        case .memory:
            heat(figures.isMeasured ? SystemFormat(locale: locale).memory(figures.memoryMB) : nil, column,
                 share: memoryTotalMB > 0 ? figures.memoryMB / memoryTotalMB : 0, isIdle: false)
        case .disk:
            // 50 MB a second is a disk kept busy.
            heat(figures.diskBytesPerSecond.map(format.rate), column,
                 share: (figures.diskBytesPerSecond ?? 0) / 52_428_800, isIdle: (figures.diskBytesPerSecond ?? 0) < 512)
        case .network:
            // 100 megabits a second, a fast home line in full use.
            heat(figures.networkBytesPerSecond.map(format.rate), column,
                 share: (figures.networkBytesPerSecond ?? 0) / 12_500_000, isIdle: (figures.networkBytesPerSecond ?? 0) < 512)
        case .gpu:
            heat(figures.gpuPercent.map(format.percent), column,
                 share: (figures.gpuPercent ?? 0) / 100, isIdle: (figures.gpuPercent ?? 0) < 0.05)
        case .power:
            // Two cores flat out take about 8 W.
            heat(figures.powerWatts.map(format.power), column,
                 share: (figures.powerWatts ?? 0) / 8, isIdle: (figures.powerWatts ?? 0) < 0.0005)
        }
    }

    private func plain(_ text: String, _ column: ProcessColumn) -> some View {
        Text(verbatim: text)
            .monospacedDigit()
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(width: column.width, alignment: .trailing)
    }

    /// The cell tinted by its share of the whole, a little even for nothing
    /// so the column reads as one band; the square root keeps the small
    /// shares, which are most of them, apart.
    private func heat(_ text: String?, _ column: ProcessColumn, share: Double, isIdle: Bool) -> some View {
        Text(verbatim: text ?? Self.unknown)
            .monospacedDigit()
            .foregroundStyle(text == nil || isIdle ? Theme.muted : Theme.text)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(width: column.width - 1, height: ProcessColumn.rowHeight - 1, alignment: .trailing)
            .background(Theme.fill.opacity(text == nil ? 0.03 : 0.06 + 0.44 * min(max(share, 0), 1).squareRoot()), in: Rectangle())
            .padding(.leading, 1)
            .padding(.bottom, 1)
    }
}

/// The icon of the app a process belongs to, by where its file is; none for
/// a program outside any app, as most of the system's are.
@MainActor
enum ProcessIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(forPath path: String?) -> NSImage? {
        guard let path, let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.upperBound].dropLast())
        if let known = cache[bundle] { return known }
        let icon = NSWorkspace.shared.icon(forFile: bundle)
        cache[bundle] = icon
        return icon
    }
}
