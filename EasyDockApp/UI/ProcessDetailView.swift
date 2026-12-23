import AppKit
import EasyDockCore
import SwiftUI

/// The chosen line of the Processes page in detail, beside the table: its
/// last two minutes, what it uses now, its totals since it started, and
/// where it comes from.
struct ProcessDetailView: View {
    static let width: CGFloat = 272

    /// The app with its helpers, or the process as a group of one; nil
    /// while nothing is chosen.
    let subject: ProcessGroup?
    let icon: NSImage?
    let series: ProcessHistory.Series
    /// The name of the process that started it.
    let parentName: String?
    @State private var details = ProcessDetails()
    @Environment(\.locale) private var locale

    /// Read again when another line is chosen and when it has worked since.
    private struct Moment: Equatable {
        var pid: Int32?
        var startTime: UInt64?
        var count: Int
        var cpuTime: Double
    }

    var body: some View {
        Group {
            if let subject {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        title(subject)
                        charts(subject)
                        now(subject)
                        sinceStart(subject)
                        about(subject)
                    }
                    .padding(14)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "cursorarrow.click").font(.title2).foregroundStyle(Theme.muted)
                    Text("Select a process to see its details.")
                        .font(.callout)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface()
        .task(id: Moment(pid: subject?.leader.pid, startTime: subject?.leader.startTime, count: subject?.members.count ?? 0,
                         cpuTime: subject?.cpuTime ?? 0)) {
            details = subject.map { ProcessListService.details(of: $0.members) } ?? ProcessDetails()
        }
    }

    // MARK: - Parts

    private func title(_ subject: ProcessGroup) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "gearshape.fill").font(.system(size: 22)).foregroundStyle(Theme.muted.opacity(0.7))
                }
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: subject.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(verbatim: "PID \(subject.leader.pid)")
                    if subject.members.count > 1 {
                        Text(verbatim: "·")
                        Text("\(subject.members.count) processes")
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                if subject.isNotResponding { StatusBadge("Not Responding", tone: .critical) }
                if subject.leader.isSuspended { StatusBadge("Suspended", tone: .warning) }
            }
            Spacer(minLength: 0)
        }
    }

    private func charts(_ subject: ProcessGroup) -> some View {
        let format = ProcessFormat(locale: locale)
        return VStack(alignment: .leading, spacing: 10) {
            chart("CPU", value: subject.isMeasured ? format.percent(subject.cpuPercent) : Self.unknown,
                  // A scale for small loads, which most are; a larger one raises it.
                  values: series.cpuPercent, top: 5)
            chart("Memory", value: subject.isMeasured ? SystemFormat(locale: locale).memory(subject.memoryMB) : Self.unknown,
                  values: series.memoryMB, top: (series.memoryMB.max() ?? 0) * 1.25)
        }
    }

    private func chart(_ title: LocalizedStringKey, value: String, values: [Double], top: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            row(title, value)
            TrendChart(values: values, color: Theme.accent, top: max(top, 1))
                .frame(height: 40)
                .background(Theme.well.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private func now(_ subject: ProcessGroup) -> some View {
        let format = ProcessFormat(locale: locale)
        return section("Now") {
            row("Received", subject.networkInBytesPerSecond.map(format.rate))
            row("Sent", subject.networkOutBytesPerSecond.map(format.rate))
            row("Disk", subject.diskBytesPerSecond.map(format.rate))
            row("GPU", subject.gpuPercent.map(format.percent))
            row("Power", subject.powerWatts.map(format.power))
            row("Threads", subject.threads.map { $0.formatted(.number.locale(locale)) })
        }
    }

    private func sinceStart(_ subject: ProcessGroup) -> some View {
        let format = ProcessFormat(locale: locale)
        let started = Date(timeIntervalSince1970: Double(subject.leader.startTime) / 1_000_000)
        return section("Since It Started") {
            row("Started", subject.leader.startTime > 0
                ? started.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale)) : nil)
            row("CPU Time", subject.isMeasured ? ProcessFormat.duration(subject.cpuTime) : nil)
            row("Disk Read", details.diskBytesRead.map(format.bytes))
            row("Disk Written", details.diskBytesWritten.map(format.bytes))
            row("Energy", details.energyJoules.map(format.energy))
        }
    }

    private func about(_ subject: ProcessGroup) -> some View {
        let leader = subject.leader
        return section("About") {
            row("User", leader.userName.isEmpty ? nil : leader.userName)
            row("Parent", leader.parentPID > 0 ? "\(parentName ?? "?") (\(leader.parentPID))" : nil)
            if let isTranslated = details.isTranslated {
                HStack {
                    Text("Kind").foregroundStyle(Theme.muted)
                    Spacer(minLength: 6)
                    (isTranslated ? Text("Intel") : Text("Apple silicon")).fontWeight(.medium).foregroundStyle(Theme.text)
                }
                .accessibilityElement(children: .combine)
            }
            if let path = leader.path, !path.isEmpty {
                block("Path", path, monospaced: false)
            }
            if let arguments = details.arguments, !arguments.isEmpty {
                block("Command", arguments.joined(separator: " "), monospaced: true)
            }
        }
    }

    // MARK: - Pieces

    /// What macOS doesn't tell is a dash, never a zero.
    private static let unknown = "–"

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .font(.callout)
        .padding(.top, 12)
        .overlay(alignment: .top) { Divider() }
    }

    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.muted)
            Spacer(minLength: 6)
            Text(verbatim: value ?? Self.unknown)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(value == nil ? Theme.muted : Theme.text)
        }
        .font(.callout)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// A long text under its name, to select and copy.
    private func block(_ title: LocalizedStringKey, _ text: String, monospaced: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).foregroundStyle(Theme.muted)
            Text(verbatim: text)
                .font(monospaced ? .caption.monospaced() : .caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(monospaced ? 8 : 4)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 2)
    }
}
