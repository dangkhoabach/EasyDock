import Charts
import EasyDockCore
import SwiftUI

/// CPU, memory and temperature over the last hour or day, from the samples
/// the scheduler records once a minute whether or not this tab is open.
struct SystemHistoryView: View {
    let span: TimeInterval

    @State private var samples: [SystemSample] = []
    @State private var end = Date()
    /// Where the pointer is over any of the three charts; all three show it.
    @State private var hovered: Date?

    var body: some View {
        VStack(spacing: 14) {
            if samples.isEmpty {
                Text("The history fills in while EasyDock runs, one point a minute.")
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .cardSurface()
            } else {
                chart("CPU", systemImage: "cpu", unit: "%", color: Theme.accent, fixedTop: 100) { $0.cpuPercent }
                chart("Memory", systemImage: "memorychip", unit: "%", color: Theme.partTwo, fixedTop: 100) { $0.memoryPercent }
                if samples.contains(where: { $0.temperatureCelsius != nil }) {
                    chart("Temperature", systemImage: "thermometer.medium", unit: "°C", color: Theme.warning, fixedTop: nil) { $0.temperatureCelsius }
                }
            }
        }
        // A new point lands once a minute; reading it back is one small query.
        .task(id: span) {
            while !Task.isCancelled {
                load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func load() {
        end = Date()
        guard let database = AppDatabase.shared else { return }
        samples = (try? SystemHistoryStore(dbQueue: database.dbQueue).samples(since: end - span)) ?? []
    }

    private func chart(
        _ title: LocalizedStringKey,
        systemImage: String,
        unit: String,
        color: Color,
        fixedTop: Double?,
        value: @escaping (SystemSample) -> Double?
    ) -> some View {
        let runs = SystemHistoryStore.runs(samples.filter { value($0) != nil })
        let shown = hovered.flatMap { time in samples.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) } }
        let reading = shown.flatMap(value) ?? samples.last.flatMap(value)

        return Card(title: title, systemImage: systemImage) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let shown {
                    Text(shown.time, format: .dateTime.hour().minute())
                }
                if let reading {
                    Text(verbatim: "\(Int(reading.rounded()))\(unit)")
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                }
            }
        } content: {
            Chart {
                ForEach(Array(runs.enumerated()), id: \.offset) { index, run in
                    ForEach(run, id: \.time) { sample in
                        // A minute on its own has no line to draw.
                        if run.count == 1 {
                            PointMark(x: .value("Time", sample.time), y: .value(unit, value(sample) ?? 0))
                                .symbolSize(16)
                        } else {
                            LineMark(x: .value("Time", sample.time), y: .value(unit, value(sample) ?? 0), series: .value("Run", index))
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                }
                if let shown {
                    RuleMark(x: .value("Time", shown.time)).foregroundStyle(Theme.muted.opacity(0.6))
                }
            }
            .foregroundStyle(color)
            .chartXScale(domain: (end - span)...end)
            .chartYScale(domain: 0...(fixedTop ?? max(samples.compactMap(value).max() ?? 0, 1) * 1.1))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel()
                }
            }
            .chartXSelection(value: $hovered)
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(summary(of: samples.compactMap(value), unit: unit))
        }
    }

    /// What VoiceOver reads for a chart: the latest value and the range.
    private func summary(of values: [Double], unit: String) -> Text {
        guard let last = values.last, let low = values.min(), let high = values.max() else { return Text("No data") }
        return Text("Now \(Int(last.rounded()))\(unit), lowest \(Int(low.rounded()))\(unit), highest \(Int(high.rounded()))\(unit)")
    }
}
