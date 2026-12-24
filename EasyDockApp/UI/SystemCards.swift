import Charts
import EasyDockCore
import SwiftUI

// The cards of the System page's live view.

/// Numbers in the app's language: `String(format:)` always wrote "13.8 GB",
/// so Vietnamese mixed two decimal marks.
struct SystemFormat {
    let locale: Locale

    func decimal(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    func gigabytes(_ megabytes: UInt64, unit: Bool = true) -> String {
        decimal(Double(megabytes) / 1024, digits: 1) + (unit ? " GB" : "")
    }

    /// "850 MB" or "2.1 GB".
    func memory(_ megabytes: Double) -> String {
        megabytes >= 1024 ? "\(decimal(megabytes / 1024, digits: 1)) GB" : "\(decimal(megabytes, digits: 0)) MB"
    }

    func wholeGigabytes(_ bytes: UInt64) -> String {
        decimal(Double(bytes) / 1_073_741_824, digits: 0)
    }

    /// The figure and its unit apart, for `BigFigure`.
    func speed(_ kbps: Double) -> (value: String, unit: String) {
        kbps >= 1024 ? (decimal(kbps / 1024, digits: 1), "MB/s") : (decimal(kbps, digits: 0), "KB/s")
    }
}

/// A small label and its value on one line.
private struct ReadingRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Theme.muted)
            Spacer(minLength: 6)
            Text(verbatim: value).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.text)
        }
        .font(.callout)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The last two minutes of a reading, as a line over a tinted area.
struct TrendChart: View {
    let values: [Double]
    let color: Color
    /// The top of the scale; a reading above it raises it.
    var top: Double = 100

    var body: some View {
        // Nothing to draw from one reading, but the room is taken: the card
        // keeps its height when the line comes in.
        let shown = values.count > 1 ? values : []
        // Monotone: Catmull-Rom curves overshoot between samples and
        // drew peaks that were never measured.
        Chart(Array(shown.enumerated()), id: \.offset) { sample in
            AreaMark(x: .value("Tick", sample.offset), y: .value("Value", sample.element))
                .interpolationMethod(.monotone)
                .foregroundStyle(color.opacity(0.18))
            LineMark(x: .value("Tick", sample.offset), y: .value("Value", sample.element))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(color)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXScale(domain: 0...max(shown.count - 1, 1))
        .chartYScale(domain: 0...max(top, shown.max() ?? 0))
        // The figure above already says the current value.
        .accessibilityHidden(true)
    }
}

// MARK: - Processor

/// The load as a whole and of every core: a column each, the efficiency
/// cores paler and apart from the performance ones, so background work on
/// the first looks different from a spike on the second. Graphics and swap
/// sit under the figure.
struct ProcessorCard: View {
    let stats: SystemStats
    let history: [Double]
    let format: SystemFormat

    var body: some View {
        Card(title: "Processor", systemImage: "cpu") {
            if let name = Self.chipName { Text(verbatim: name).lineLimit(1) }
        } content: {
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    BigFigure(value: "\(Int(stats.cpuPercent.rounded()))", unit: "%")
                    Text(verbatim: stats.cpuTopology.summary)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    TrendChart(values: history, color: Theme.accent)
                        .frame(minHeight: 32, maxHeight: .infinity)
                    if let gpuName = stats.gpuName {
                        VStack(alignment: .leading, spacing: 6) {
                            ReadingRow(label: "Graphics", value: stats.gpuPercent.map { "\(Int($0.rounded()))%" } ?? "—")
                            // On Apple silicon it has the chip's own name.
                            if gpuName != Self.chipName {
                                Text(verbatim: gpuName).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            if let gpuPercent = stats.gpuPercent { Meter(fraction: gpuPercent / 100) }
                        }
                    }
                    if stats.swapTotalMB > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            ReadingRow(label: "Swap", value: "\(format.gigabytes(stats.swapUsedMB, unit: false)) / \(format.gigabytes(stats.swapTotalMB))")
                            Meter(fraction: Double(stats.swapUsedMB) / Double(stats.swapTotalMB), color: Theme.partTwo)
                        }
                    }
                }
                .frame(width: 150)
                if stats.cpuCores.count > 1 { CoreColumns(stats: stats) }
            }
            .frame(minHeight: 214)
        }
    }

    nonisolated static let chipName: String? = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }()
}

/// One column per logical core, as many as this Mac has: one row for up to
/// 12, rows of equal length past that.
private struct CoreColumns: View {
    let stats: SystemStats

    private struct Core: Identifiable {
        let id: Int
        let label: String
        let percent: Double
        let isEfficiency: Bool
        /// Whether a new cluster starts here.
        let startsCluster: Bool
    }

    /// Falls back to bare numbers when the topology and the readings
    /// disagree on the count, rather than mislabel every column.
    private var rows: [[Core]] {
        let labels = stats.cpuTopology.coreLabels()
        let levels = stats.cpuTopology.coreLevels()
        let slowest = stats.cpuTopology.levels.map(\.index).max()
        let matches = labels.count == stats.cpuCores.count && stats.cpuTopology.hasClusters
        let cores = stats.cpuCores.enumerated().map { index, percent in
            Core(id: index,
                 label: matches ? labels[index] : "\(index + 1)",
                 percent: percent,
                 isEfficiency: matches && levels[index].index == slowest,
                 startsCluster: matches && index > 0 && levels[index].index != levels[index - 1].index)
        }
        let rowCount = (cores.count + 11) / 12
        let length = (cores.count + rowCount - 1) / rowCount
        return stride(from: 0, to: cores.count, by: length).map { Array(cores[$0..<min($0 + length, cores.count)]) }
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(spacing: 8) {
                    ForEach(row) { core in
                        if core.startsCluster && core.id != row.first?.id { Color.clear.frame(width: 4, height: 1) }
                        column(core)
                    }
                }
            }
        }
    }

    private func column(_ core: Core) -> some View {
        VStack(spacing: 7) {
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    Rectangle().fill(Theme.well)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.fill.opacity(core.isEfficiency ? 0.6 : 1))
                        .frame(height: geometry.size.height * min(max(core.percent, 0), 100) / 100)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .frame(minHeight: 56)
            Text(verbatim: core.label)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: core.label))
        .accessibilityValue(Text(verbatim: "\(Int(core.percent.rounded()))%"))
    }
}

// MARK: - Memory

/// What the used memory is made of, as Activity Monitor splits it, as a
/// ring. The badge goes by memory pressure, not by the share used: a healthy
/// Mac keeps its memory full.
struct MemoryCard: View {
    let stats: SystemStats
    let format: SystemFormat
    let showHeaviest: () -> Void

    private var parts: [(label: LocalizedStringKey, megabytes: UInt64, color: Color)] {
        [
            ("App", stats.ramAppMB, Theme.partOne),
            ("Wired", stats.ramWiredMB, Theme.partTwo),
            ("Compressed", stats.ramCompressedMB, Theme.partThree),
            ("Cached", min(stats.ramCachedMB, stats.ramTotalMB - min(stats.ramUsedMB, stats.ramTotalMB)), Theme.muted.opacity(0.55)),
        ]
    }

    var body: some View {
        Card(title: "Memory", systemImage: "memorychip") {
            switch stats.memoryPressureLevel {
            case 4: StatusBadge("Critically short", tone: .critical)
            case 2: StatusBadge("Running short", tone: .warning)
            default: StatusBadge("Plenty left", tone: .good)
            }
        } content: {
            ring
                .frame(height: 158)
                .frame(maxWidth: .infinity)
            if stats.ramAppMB > 0 {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach([0, 2], id: \.self) { start in
                        GridRow {
                            legend(parts[start])
                            legend(parts[start + 1])
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            if stats.issue(.memory) != nil {
                Button("Show the Heaviest Apps", action: showHeaviest).glassButton()
            }
        }
    }

    private var ring: some View {
        let total = Double(max(stats.ramTotalMB, 1))
        // Without the breakdown, the ring still shows what is used.
        let shown = stats.ramAppMB > 0 ? parts.map { (Double($0.megabytes) / total, $0.color) } : [(Double(stats.ramUsedMB) / total, Theme.partOne)]
        return ZStack {
            Circle().stroke(Theme.track, lineWidth: 14)
            ForEach(shown.indices, id: \.self) { index in
                let start = shown[..<index].reduce(0) { $0 + $1.0 }
                // A gap of the card's color between two parts.
                Circle()
                    .trim(from: start, to: max(start, min(start + shown[index].0, 1) - 0.008))
                    .stroke(shown[index].1, lineWidth: 14)
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(verbatim: format.gigabytes(stats.ramUsedMB, unit: false))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                Text("of \(format.decimal(Double(stats.ramTotalMB) / 1024, digits: 0)) GB")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(7)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ part: (label: LocalizedStringKey, megabytes: UInt64, color: Color)) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(part.color).frame(width: 9, height: 9)
            Text(part.label).foregroundStyle(Theme.secondary)
            Text(verbatim: format.gigabytes(part.megabytes, unit: false)).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .font(.caption)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Temperature

struct TemperatureCard: View {
    let stats: SystemStats
    let history: [Double]
    let format: SystemFormat
    let busiest: String
    let showBusiest: () -> Void
    @State private var isShowingSensors = false

    var body: some View {
        Card(title: "Temperature", systemImage: "thermometer.medium") {
            if let issue = stats.issue(.temperature) {
                StatusBadge("Too hot", tone: Tone(issue.severity))
            }
        } content: {
            if let celsius = stats.cpuTempCelsius {
                BigFigure(value: "\(Int(celsius.rounded()))", unit: "°C")
            } else {
                Text("Not available").foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                // One reading per kind of sensor: the hottest one is often
                // not the processor.
                HStack(spacing: 12) {
                    ForEach(TemperatureReading.Category.allCases.filter { $0 != .cpu }, id: \.self) { category in
                        if let celsius = stats.temperatures.hottest(category) {
                            HStack(spacing: 4) {
                                Text(label(category))
                                Text(verbatim: "\(Int(celsius.rounded()))°").monospacedDigit().foregroundStyle(Theme.secondary)
                            }
                            .fixedSize()
                        }
                    }
                }
                HStack(spacing: 4) {
                    // `Text` around the label, not the bare key: interpolating
                    // one key into another yields its debug description.
                    Text("Thermal state: \(Text(thermalStateLabel))")
                    Spacer(minLength: 4)
                    if stats.temperatures.count > 1 {
                        Button("\(stats.temperatures.count) sensors") { isShowingSensors.toggle() }
                            .buttonStyle(.link)
                            .popover(isPresented: $isShowingSensors, arrowEdge: .bottom) { sensors }
                    }
                }
                // Not beside the title: two fans are cut off there in three columns.
                if let fans { fans.monospacedDigit() }
            }
            .font(.caption)
            .foregroundStyle(Theme.muted)
            // macOS slows the Mac down from .serious on: say what is heating it.
            if stats.issue(.temperature) != nil {
                Text(busiest.isEmpty ? "macOS is slowing the Mac down to cool it." : "macOS is slowing the Mac down to cool it. Using the most CPU: \(busiest).")
                    .font(.callout)
                    .foregroundStyle(Theme.warning)
                Button("Show the Busiest Apps", action: showBusiest).glassButton()
            }
        } chart: {
            TrendChart(values: history, color: Theme.warning).frame(height: 58)
        }
    }

    /// The hottest eight: Apple silicon reports more than 50.
    private var sensors: some View {
        VStack(spacing: 5) {
            ForEach(stats.temperatures.prefix(8)) { reading in
                HStack {
                    Text(reading.name).lineLimit(1)
                    Spacer(minLength: 24)
                    Text(verbatim: "\(Int(reading.celsius.rounded()))°C").monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
        }
        .font(.callout)
        .padding(14)
        .frame(minWidth: 240)
    }

    /// "Fans off" when they stand still, rather than "Fan 1 0 RPM", which
    /// read as ten.
    private var fans: Text? {
        let fans = stats.fanRPMs
        guard !fans.isEmpty else { return nil }
        if fans.allSatisfy({ $0 < 1 }) { return fans.count > 1 ? Text("Fans off") : Text("Fan off") }
        let speeds = fans.map { format.decimal($0, digits: 0) }.joined(separator: " · ")
        return fans.count > 1 ? Text("Fans \(speeds) RPM") : Text("Fan \(speeds) RPM")
    }

    private func label(_ category: TemperatureReading.Category) -> LocalizedStringKey {
        switch category {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .battery: "Battery"
        case .system: "System"
        }
    }

    private var thermalStateLabel: LocalizedStringKey {
        switch ProcessInfo.ThermalState(rawValue: stats.thermalStateRawValue) {
        // "Normal", not Apple's own "Nominal", which its header defines as
        // "within normal limits".
        case .nominal: "Normal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        default: "Unknown"
        }
    }
}

// MARK: - Network

struct NetworkCard: View {
    let stats: SystemStats
    let downloads: [Double]
    let format: SystemFormat

    var body: some View {
        Card(title: "Network", systemImage: stats.networkConnected ? (stats.networkType == "Wi-Fi" ? "wifi" : "network") : "wifi.slash") {
            if stats.networkConnected {
                Text(verbatim: [stats.networkType, stats.networkName].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
            } else {
                StatusBadge("Disconnected", tone: .critical)
            }
        } content: {
            if stats.networkConnected {
                HStack(alignment: .top, spacing: 26) {
                    figure(stats.networkDownloadKbps, "down")
                    figure(stats.networkUploadKbps, "up")
                }
                if let ip = stats.networkLocalIP {
                    Text("Local IP: \(ip)").font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
                }
            } else {
                Text("Not available").foregroundStyle(Theme.muted)
            }
        } chart: {
            // At least 200 KB/s to the top, so an idle line stays low.
            TrendChart(values: downloads, color: Theme.accent, top: 200).frame(height: 58)
        }
    }

    private func figure(_ kbps: Double, _ label: LocalizedStringKey) -> some View {
        let speed = format.speed(kbps)
        return VStack(alignment: .leading, spacing: 0) {
            BigFigure(value: speed.value, unit: speed.unit)
            Text(label).font(.callout).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Storage

/// The space left, which is what counts: 77% used with 100 GB free is fine.
/// Other volumes follow under the startup disk.
struct StorageCard: View {
    let stats: SystemStats
    let format: SystemFormat
    @State private var cleanAwayURL = CleanAway.installedURL

    var body: some View {
        let level = stats.issue(.storage)?.severity
        Card(title: "Storage", systemImage: "internaldrive") {
            if let level { StatusBadge("Almost full", tone: Tone(level)) }
        } content: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                BigFigure(value: format.wholeGigabytes(stats.diskFreeBytes), unit: "GB")
                Text("free").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            Meter(fraction: stats.diskTotalGB > 0 ? stats.diskUsedGB / stats.diskTotalGB : 0, color: color(stats.bootSpaceLevel), height: 14)
            Text("\(format.decimal(stats.diskUsedGB, digits: 0)) of \(format.decimal(stats.diskTotalGB, digits: 0)) GB used")
                .font(.callout)
                .foregroundStyle(Theme.muted)
            ForEach(stats.volumes.filter { $0.path != "/" }) { volume in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive").foregroundStyle(Theme.muted)
                        Text(verbatim: volume.name).foregroundStyle(Theme.secondary)
                        if volume.spaceLevel != .plenty {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(color(volume.spaceLevel))
                                .accessibilityLabel("Almost full")
                        }
                        Spacer(minLength: 6)
                        Text("\(format.wholeGigabytes(volume.freeBytes)) GB free").foregroundStyle(Theme.muted)
                    }
                    .font(.caption)
                    .lineLimit(1)
                    Meter(fraction: volume.usedPercent / 100, color: color(volume.spaceLevel), height: 5)
                }
            }
            if !stats.drives.isEmpty {
                Divider()
                ForEach(stats.drives) { DriveRow(drive: $0, format: format) }
            }
            if level != nil {
                Button {
                    CleanAway.openOrDownload(cleanAwayURL)
                } label: {
                    Label(cleanAwayURL == nil ? "Get CleanAway" : "Open CleanAway", systemImage: "wand.and.sparkles")
                }
                .glassButton()
            }
        }
        .onAppear { cleanAwayURL = CleanAway.installedURL }
    }

    private func color(_ level: VolumeUsage.SpaceLevel) -> Color {
        switch level {
        case .plenty: Theme.fill
        case .low: Theme.warning
        case .critical: Theme.critical
        }
    }
}

// MARK: - Batteries

/// The Mac's own battery with its health, then the devices that report one.
struct BatteriesCard: View {
    let stats: SystemStats

    static func hasContent(_ stats: SystemStats) -> Bool {
        stats.batteryPercent != nil || !stats.peripheralBatteries.isEmpty
    }

    var body: some View {
        Card(title: "Batteries", systemImage: "battery.75percent") {
            if stats.issue(.battery) != nil { StatusBadge("Low", tone: .warning) }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if let percent = stats.batteryPercent { mac(percent) }
                ForEach(stats.peripheralBatteries) { PeripheralBatteryRow(device: $0, showsMeter: true) }
            }
        }
    }

    private func mac(_ percent: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "laptopcomputer").foregroundStyle(Theme.muted).frame(width: 18)
                Text("This Mac").fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 8)
                BatteryMeter(percent: Int(percent.rounded()), isLow: percent <= 20 && stats.batteryCharging != true)
            }
            VStack(alignment: .leading, spacing: 2) {
                state
                if let health = stats.batteryHealth { healthRows(health) }
            }
            .font(.caption)
            .foregroundStyle(Theme.muted)
            .padding(.leading, 26)
        }
        .accessibilityElement(children: .combine)
    }

    private var state: some View {
        HStack(spacing: 4) {
            stats.batteryCharging == true ? Text("Charging") : Text("On battery")
            if let minutes = stats.batteryHealth?.minutesRemaining {
                let time = String(format: "%d:%02d", minutes / 60, minutes % 60)
                Text(verbatim: "·")
                stats.batteryCharging == true ? Text("\(time) until full") : Text("\(time) remaining")
            }
        }
    }

    /// The same lines System Information puts under "Health Information",
    /// in its order and wording.
    private func healthRows(_ health: BatteryHealth) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            if let capacity = health.maxCapacityPercent {
                GridRow {
                    Text("Maximum Capacity")
                    Text(verbatim: "\(capacity)%").foregroundStyle(Theme.secondary)
                }
            }
            if let cycles = health.cycleCount {
                GridRow {
                    Text("Cycle Count")
                    Text(verbatim: "\(cycles)").foregroundStyle(Theme.secondary)
                }
            }
            GridRow {
                Text("Condition")
                switch health.condition {
                case .normal: Text("Normal").foregroundStyle(Theme.secondary)
                case .serviceRecommended: Text("Service Recommended").foregroundStyle(Theme.warning)
                }
            }
        }
    }
}

/// A battery's level as a bar and a number, in red with a symbol once low.
struct BatteryMeter: View {
    let percent: Int
    let isLow: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isLow {
                Image(systemName: "battery.25percent").foregroundStyle(Theme.critical).accessibilityLabel("Low")
            }
            Meter(fraction: Double(percent) / 100, color: isLow ? Theme.critical : Theme.good).frame(width: 90)
            Text(verbatim: "\(percent)%")
                .monospacedDigit()
                .foregroundStyle(isLow ? Theme.critical : Theme.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .fixedSize()
    }
}

// MARK: - Uptime

struct UptimeCard: View {
    let seconds: UInt64
    @Environment(\.locale) private var locale

    var body: some View {
        Card(title: "Uptime", systemImage: "clock") {
            Text(verbatim: duration).fontWeight(.semibold).foregroundStyle(Theme.text)
        } content: {
            Text("Since \(since)").font(.callout).foregroundStyle(Theme.muted)
        }
    }

    private var duration: String {
        let days = seconds / 86400, hours = seconds % 86400 / 3600, minutes = seconds % 3600 / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    /// Derived from the uptime: the stats report only how long.
    private var since: String {
        Date().addingTimeInterval(-Double(seconds)).formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }
}
