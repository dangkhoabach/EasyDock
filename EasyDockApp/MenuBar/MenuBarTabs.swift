import AppKit
import EasyDockCore
import SwiftUI

// The panel's tabs. They read the same view models as the main window's
// pages, so both always show the same numbers;
// `StatusBarController` keeps `SystemViewModel` sampling only while the
// panel is open.

// MARK: - Overview

struct OverviewTab: View {
    private let model = SystemViewModel.shared
    @Environment(\.locale) private var locale
    private var format: SystemFormat { SystemFormat(locale: locale) }
    private var stats: SystemStats { model.current }

    var body: some View {
        // Scrolls only when the devices make it taller than the panel,
        // which keeps the header and footer in place.
        ScrollView {
            content.placeholder(while: !model.hasLoadedOnce)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            metric("CPU", systemImage: "cpu", value: "\(Int(stats.cpuPercent.rounded()))%",
                   percent: stats.cpuPercent, history: model.cpuHistory)
            if stats.cpuCores.count > 1 { coreStrip }
            metric("Memory", systemImage: "memorychip",
                   value: "\(format.gigabytes(stats.ramUsedMB, unit: false)) / \(format.gigabytes(stats.ramTotalMB))",
                   percent: ramPercent, history: model.ramHistory, issue: stats.issue(.memory))
            sensorRow
            ForEach(stats.drives.filter { ($0.condition ?? .good) != .good }) { drive in
                HStack(spacing: 6) {
                    Image(systemName: drive.isInternal ? "internaldrive" : "externaldrive").foregroundStyle(Theme.muted)
                    (drive.name.isEmpty ? Text("Drive") : Text(verbatim: drive.name)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    if let condition = drive.condition { StatusBadge(condition.label, tone: condition.tone) }
                }
                .font(.caption)
            }
            if !stats.peripheralBatteries.isEmpty { devices }
            Divider()
            AppList(title: "Busiest apps", apps: Array(model.topApps.prefix(3)), sort: .cpu)
        }
        .padding(14)
    }

    /// Under the readings, without a title of its own: one device fits in
    /// the panel as it is, and more scroll.
    private var devices: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(stats.peripheralBatteries) { PeripheralBatteryRow(device: $0) }
        }
        .font(.caption)
    }

    private var ramPercent: Double {
        stats.ramTotalMB > 0 ? Double(stats.ramUsedMB) / Double(stats.ramTotalMB) * 100 : 0
    }

    private func metric(_ title: LocalizedStringKey, systemImage: String, value: String, percent: Double, history: [Double],
                        issue: SystemIssue? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                PanelHeading(title, systemImage: systemImage)
                Spacer()
                Text(value).font(.caption.weight(.semibold)).monospacedDigit()
            }
            Meter(fraction: percent / 100, color: issue.map { Tone($0.severity).color } ?? Theme.fill)
            TrendChart(values: history, color: Theme.accent).frame(height: 26)
        }
    }

    /// One thin bar per logical core; efficiency cores at reduced opacity so
    /// the two clusters stay apart at this size.
    private var coreStrip: some View {
        let levels = stats.cpuTopology.coreLevels()
        let slowest = stats.cpuTopology.levels.map(\.index).max()
        let labelled = levels.count == stats.cpuCores.count && stats.cpuTopology.hasClusters
        return HStack(spacing: 4) {
            ForEach(Array(stats.cpuCores.enumerated()), id: \.offset) { index, percent in
                let isEfficiency = labelled && levels[index].index == slowest
                Rectangle()
                    .fill(Theme.track)
                    .frame(height: 22)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Theme.fill.opacity(isEfficiency ? 0.6 : 1))
                            .frame(height: max(2, 22 * min(max(percent, 0), 100) / 100))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private var sensorRow: some View {
        HStack(spacing: 12) {
            if let temp = stats.cpuTempCelsius {
                Label("\(Int(temp.rounded()))°C", systemImage: "thermometer.medium")
                    .foregroundStyle(temp >= 85 ? Theme.critical : temp >= 70 ? Theme.warning : Theme.muted)
            }
            if let battery = stats.batteryPercent {
                Label("\(Int(battery.rounded()))%",
                      systemImage: stats.batteryCharging == true ? "battery.100.bolt" : "battery.100")
                    .foregroundStyle(stats.issue(.battery).map { Tone($0.severity).color } ?? Theme.muted)
            }
            if stats.diskTotalGB > 0 {
                Label("\(Int((stats.diskUsedGB / stats.diskTotalGB * 100).rounded()))%", systemImage: "internaldrive")
                    .foregroundStyle(stats.issue(.storage).map { Tone($0.severity).color } ?? Theme.muted)
            }
            Spacer()
            if stats.networkConnected {
                Label(formatKbps(stats.networkDownloadKbps), systemImage: "arrow.down")
                Label(formatKbps(stats.networkUploadKbps), systemImage: "arrow.up")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(Theme.muted)
        .labelStyle(CompactLabelStyle())
    }

    private func formatKbps(_ kbps: Double) -> String {
        let speed = format.speed(kbps)
        return "\(speed.value) \(speed.unit)"
    }
}

// MARK: - System

struct SystemTab: View {
    private let model = SystemViewModel.shared
    @State private var sort = AppList.Sort.cpu

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Sort by", selection: $sort) {
                Text("CPU").tag(AppList.Sort.cpu)
                Text("Memory").tag(AppList.Sort.memory)
            }
            .segmented()
            .labelsHidden()
            ScrollView {
                AppList(title: nil, apps: Array(sorted.prefix(12)), sort: sort)
                    .placeholder(while: !model.hasLoadedOnce)
            }
            Button("Open Processes") { showMainWindowTab(.processes) }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(14)
    }

    private var sorted: [AppUsage] {
        switch sort {
        case .cpu: model.topApps.sorted { $0.cpuPercent > $1.cpuPercent }
        case .memory: model.topApps.sorted { $0.memoryMB > $1.memoryMB }
        }
    }
}

/// Apps with their load and a Quit button; the context menu adds Force Quit.
/// Both ask first, inline: the rows re-sort every two seconds, so the one
/// under the pointer can change between aiming and clicking, and a dialog
/// would close the panel.
struct AppList: View {
    enum Sort { case cpu, memory }

    let title: LocalizedStringKey?
    let apps: [AppUsage]
    let sort: Sort
    /// The app being asked about, and whether it is a force quit. Kept by
    /// process, so the question follows the app when the rows move.
    @State private var pending: (pid: pid_t, force: Bool)?
    @Environment(\.locale) private var locale
    private var format: SystemFormat { SystemFormat(locale: locale) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            ForEach(apps) { app in
                HStack(spacing: 8) {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(app.name).lineLimit(1)
                    Spacer()
                    if let pending, pending.pid == app.id {
                        Button("Cancel") { self.pending = nil }
                        Button(pending.force ? "Force Quit" : "Quit", role: .destructive) {
                            pending.force ? app.runningApplication.forceTerminate() : app.runningApplication.terminate()
                            self.pending = nil
                        }
                    } else {
                        Text(sort == .cpu ? "\(format.decimal(app.cpuPercent, digits: 1))%" : format.memory(app.memoryMB))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                        Button {
                            pending = (app.id, false)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Quit \(app.name)")
                        .accessibilityLabel("Quit \(app.name)")
                    }
                }
                .controlSize(.small)
                .contextMenu {
                    Button("Quit…") { pending = (app.id, false) }
                    Button("Force Quit…") { pending = (app.id, true) }
                }
            }
        }
    }
}

// MARK: - Tools

struct ToolsTab: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AlwaysOnTopSection()
                Divider()
                ColorPickerSection()
                Divider()
                CodeScanSection()
                Divider()
                DropZoneSection()
                Divider()
                KeepAwakeSection()
            }
            .padding(14)
        }
    }
}

/// Pins the window in front, and lists the pinned ones with a way to unpin each.
private struct AlwaysOnTopSection: View {
    private let alwaysOnTop = AlwaysOnTopController.shared
    private let permissions = Permissions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PanelHeading("Always on Top", systemImage: "pin")
                Spacer()
                Button("Pin Window in Front") { alwaysOnTop.toggleFrontWindow() }
                    .controlSize(.small)
                    .disabled(!alwaysOnTop.hasPermissions || alwaysOnTop.pins.count >= AlwaysOnTop.limit)
            }
            if !alwaysOnTop.hasPermissions {
                Button {
                    showMainWindowTab(.tools)
                } label: {
                    Label("Needs Accessibility and Screen Recording", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.warning)
            } else if alwaysOnTop.pins.isEmpty {
                Text("Press \(shortcut) to keep the window you're using above the others.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            ForEach(alwaysOnTop.pins) { pin in
                HStack(spacing: 8) {
                    if let icon = NSRunningApplication(processIdentifier: pin.pid)?.icon {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(verbatim: pin.title).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        alwaysOnTop.unpin(pin.windowID)
                    } label: {
                        Image(systemName: "pin.slash")
                    }
                    .buttonStyle(.borderless)
                    .help("Unpin")
                    .accessibilityLabel("Unpin \(pin.title)")
                }
                .controlSize(.small)
            }
        }
    }

    private var shortcut: String {
        (StatusBarController.shared.hotKeys?.hotKey(for: .pinWindow) ?? HotKeyAction.pinWindow.defaultHotKey).displayString
    }
}

/// Reads the screen, the camera or a copied picture, makes a code, and lists
/// the last codes read.
private struct CodeScanSection: View {
    private let scanner = CodeScanController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PanelHeading("QR Codes", systemImage: "qrcode.viewfinder")
                Spacer()
                Button("Scan Screen") { scanner.scanScreen() }
                    .controlSize(.small)
            }
            HStack(spacing: 6) {
                Button { CameraScanner.shared.open() } label: { Label("Camera", systemImage: "camera") }
                Button { scanner.scanClipboard() } label: { Label("Copied Picture", systemImage: "doc.on.clipboard") }
                Button { QRMaker.shared.open() } label: { Label("Make", systemImage: "qrcode") }
            }
            .controlSize(.small)
            if scanner.recent.isEmpty {
                Text("Press \(shortcut) to read the codes on your screen.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else {
                ForEach(scanner.recent) { result in
                    Button {
                        scanner.showRecent(result)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: CodeText.symbol(of: result.content, symbology: result.code.symbology))
                                .frame(width: 18)
                                .foregroundStyle(Theme.muted)
                            Text(verbatim: CodeText.summary(of: result)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
                HStack {
                    Text("Kept until EasyDock quits.").font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Clear") { scanner.clearRecent() }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }
        }
    }

    private var shortcut: String {
        (StatusBarController.shared.hotKeys?.hotKey(for: .scanCode) ?? HotKeyAction.scanCode.defaultHotKey).displayString
    }
}

/// Shows or hides the Drop Zone, with the ways to open it while dragging.
private struct DropZoneSection: View {
    private let dropZone = DropZoneController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                PanelHeading("Drop Zone", systemImage: "tray.and.arrow.down")
                Spacer()
                Button(dropZone.isShown ? "Hide" : "Show") {
                    StatusBarController.shared.closePanel()
                    dropZone.toggle()
                }
                .controlSize(.small)
            }
            Text("Shake a file as you drag it, drag it onto the notch, or press \(shortcut).")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
    }

    private var shortcut: String {
        (StatusBarController.shared.hotKeys?.hotKey(for: .dropZone) ?? HotKeyAction.dropZone.defaultHotKey).displayString
    }
}

/// The switch, what keeps the Mac awake and for how long, and a button per
/// duration that starts a session of that length.
private struct KeepAwakeSection: View {
    private let keepAwake = KeepAwakeController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PanelHeading("Keep Awake", systemImage: "cup.and.saucer")
                Spacer()
                Toggle("Keep Awake", isOn: Binding(
                    get: { keepAwake.session != nil },
                    set: { $0 ? keepAwake.toggleSession() : keepAwake.stopSession() }
                ))
                .controlSize(.mini)
                .labelsHidden()
            }
            status
                .font(.caption)
                .foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                ForEach(KeepAwakePolicy.durations, id: \.self) { minutes in
                    Button {
                        keepAwake.startSession(minutes: minutes)
                    } label: {
                        Text(LocalizedStringKey(KeepAwakeDurationText.short(minutes)))
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(Theme.card, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.border))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(LocalizedStringKey(KeepAwakeDurationText.title(minutes)))
                    .accessibilityLabel(LocalizedStringKey(KeepAwakeDurationText.title(minutes)))
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if let session = keepAwake.session {
            if let endsAt = session.endsAt {
                Text("On for \(Text(timerInterval: Date()...max(endsAt, Date()), countsDown: true).monospacedDigit()) more")
            } else {
                Text("On until you turn it off")
            }
        } else if case .app(let bundleID) = keepAwake.reason {
            Text("On while \(appName(bundleID)) is open")
        } else {
            Text("Off: the Mac sleeps as usual")
        }
    }

    private func appName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }
}

/// A button that opens the magnifier, and the pinned and recent colors: a
/// click copies one in the chosen format; a right-click copies it in any
/// format, pins it, adds it to a palette or removes it.
private struct ColorPickerSection: View {
    private let colorPicker = ColorPickerController.shared
    private let settings = SettingsViewModel.shared
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PanelHeading("Color Picker", systemImage: "eyedropper")
                Spacer()
                Button("Pick Color") { colorPicker.pick() }
                    .controlSize(.small)
                    .help("Hold Shift as you click to pick several colors in a row")
            }
            if colorPicker.history.isEmpty {
                Text("Colors you pick show here.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 8), count: 10), alignment: .leading, spacing: 8) {
                    ForEach(colorPicker.history.all, id: \.self) { color in
                        swatch(color, pinned: colorPicker.history.pinned.contains(color))
                    }
                }
                Text(copied.map { "Copied \($0)" } ?? "Click a color to copy it, right-click for more")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func swatch(_ color: PickedColor, pinned: Bool) -> some View {
        Button {
            colorPicker.copy(color)
            copied = color.string(settings.settings.colorPickerFormat)
        } label: {
            Circle()
                .fill(Color(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255))
                .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                .overlay(alignment: .bottomTrailing) {
                    if pinned {
                        Image(systemName: "pin.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.white, .black.opacity(0.6))
                            .offset(x: 3, y: 3)
                    }
                }
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(color.hex)
        .accessibilityLabel(pinned ? Text("\(color.hex), pinned") : Text(verbatim: color.hex))
        .contextMenu {
            ForEach(ColorFormat.allCases, id: \.self) { format in
                Button(color.string(format)) {
                    colorPicker.copy(color, as: format)
                    copied = color.string(format)
                }
            }
            Divider()
            if pinned {
                Button("Unpin") { colorPicker.unpin(color) }
            } else {
                Button("Pin") { colorPicker.pin(color) }
            }
            Menu("Add to Palette") {
                ForEach(colorPicker.palettes) { palette in
                    Button(palette.name) { colorPicker.add(color, to: palette.id) }
                        .disabled(palette.colors.contains(color))
                }
                if !colorPicker.palettes.isEmpty { Divider() }
                Button("New Palette") { colorPicker.addPalette(with: color) }
            }
            Button("Remove", role: .destructive) { colorPicker.remove(color) }
        }
    }
}

// MARK: - Shared pieces

/// The name of a section of a tab.
private struct PanelHeading: View {
    let title: LocalizedStringKey
    let systemImage: String

    init(_ title: LocalizedStringKey, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(Theme.accent).frame(width: 16)
            Text(title).foregroundStyle(Theme.secondary)
        }
        .font(.callout.weight(.semibold))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Icon and value with a tight gap, for rows of small readings.
private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}
