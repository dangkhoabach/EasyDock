import SwiftUI

/// The menu bar panel: header, tab bar, the selected tab, and a footer with
/// the app-level actions. A fixed size, so switching tabs never makes the
/// panel jump under the pointer.
struct MenuBarPanelView: View {
    static let size = CGSize(width: 380, height: 586)

    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        // The panel is not part of a SwiftUI scene, so the in-app language is
        // applied here rather than inherited.
        MenuBarPanelContent()
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
            .toggleStyle(AccentSwitch())
            .frame(width: Self.size.width, height: Self.size.height)
            // Over the panel's own blur, so the desktop still shows a little.
            .background(Theme.sidebar.opacity(0.88))
    }
}

private struct MenuBarPanelContent: View {
    @Bindable private var navigation = MenuBarNavigation.shared
    private let preferences = MenuBarPreferences.shared
    @Bindable private var settings = SettingsViewModel.shared
    private let permissions = Permissions.shared
    private let keepAwake = KeepAwakeController.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            quickToggles
            tabBar
            Group {
                switch navigation.tab {
                case .overview: OverviewTab()
                case .clipboard: ClipboardTab()
                case .system: SystemTab()
                case .tools: ToolsTab()
                case .volume: AppVolumeTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack {
            Text(verbatim: "EasyDock").font(.title3.bold()).foregroundStyle(Theme.text)
            Spacer()
            if !permissions.allGranted {
                Button {
                    WindowPresenter.showSettings()
                } label: {
                    Label("Permissions needed", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.warning)
                .help("Open Settings › Permissions")
            } else if let readings {
                Text(verbatim: readings).font(.callout).monospacedDigit().foregroundStyle(Theme.muted)
            }
            if settings.settings.launcherEnabled {
                Button {
                    StatusBarController.shared.closePanel()
                    LauncherController.shared.show()
                } label: {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.text)
                .help("All Apps")
                .accessibilityLabel("All Apps")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
    }

    /// "CPU 29% · 51 °C", once there is a reading.
    private var readings: String? {
        let model = SystemViewModel.shared
        guard model.hasLoadedOnce else { return nil }
        let temperature = model.current.cpuTempCelsius.map { " · \(Int($0.rounded())) °C" } ?? ""
        return "CPU \(Int(model.current.cpuPercent.rounded()))%\(temperature)"
    }

    /// One switch per feature that exists so far; each later feature adds its own.
    private var quickToggles: some View {
        HStack(spacing: 8) {
            QuickToggle(
                title: "Dock",
                systemImage: "dock.arrow.down.rectangle",
                isOn: settings.settings.dockClickEnabled,
                needsAttention: !permissions.accessibility || StageManager.shared.isOn,
                help: StageManager.shared.isOn
                    ? "Off while Stage Manager is on: macOS doesn't let other apps minimize windows."
                    : "Click a Dock icon to minimize the app in front"
            ) {
                settings.settings.dockClickEnabled.toggle()
            }
            QuickToggle(
                title: settings.settings.switcherShortcut == .commandTab ? "⌘Tab" : "⌥Tab",
                systemImage: "rectangle.on.rectangle",
                isOn: settings.settings.switcherEnabled,
                needsAttention: !permissions.accessibility,
                help: "Show every window when switching"
            ) {
                settings.settings.switcherEnabled.toggle()
            }
            QuickToggle(
                title: "Clipboard",
                systemImage: "doc.on.clipboard",
                isOn: settings.settings.clipboardEnabled,
                needsAttention: ClipboardStore.shared.failure != nil,
                help: "Record copies in the clipboard history"
            ) {
                settings.settings.clipboardEnabled.toggle()
            }
            QuickToggle(
                title: "Awake",
                systemImage: "cup.and.saucer",
                isOn: keepAwake.session != nil,
                needsAttention: false,
                help: "Keep the Mac awake"
            ) {
                keepAwake.toggleSession()
            }
        }
        .padding(.horizontal, 15)
        .padding(.bottom, 12)
    }

    private var tabBar: some View {
        TabRow {
            ForEach(Array(preferences.tabOrder.enumerated()), id: \.element) { index, tab in
                let selected = navigation.tab == tab
                Button {
                    navigation.tab = tab
                } label: {
                    Text(tab.title)
                        .font(.callout.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 2)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .foregroundStyle(selected ? Theme.text : Theme.muted)
                        .background(selected ? Theme.accent.opacity(0.24) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .glassSurface()
        .padding(.horizontal, 15)
        .padding(.bottom, 6)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton("Show EasyDock", systemImage: "macwindow") { WindowPresenter.showMainWindow() }
            footerButton("Settings…", systemImage: "gearshape") { WindowPresenter.showSettings() }
            footerButton("Check for Updates…", systemImage: "arrow.triangle.2.circlepath") { AppUpdater.checkForUpdates() }
            Spacer()
            footerButton("Quit EasyDock", systemImage: "power") { UserQuit.quit() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func footerButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.secondary)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Tabs as wide as their names plus the same room for each. With equal widths
/// a long name touched the ends of its capsule while a short one had room to spare.
private struct TabRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(
            width: proposal.width ?? sizes.map(\.width).reduce(0, +),
            height: sizes.map(\.height).max() ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let room = (bounds.width - widths.reduce(0, +)) / CGFloat(max(subviews.count, 1))
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width + room, height: bounds.height))
            x += width + room
        }
    }
}

/// A feature's on/off switch in the panel: filled while on, with a warning
/// sign while something keeps it from working (a missing permission, Stage
/// Manager); the tooltip says which.
private struct QuickToggle: View {
    let title: LocalizedStringKey
    let systemImage: String
    let isOn: Bool
    let needsAttention: Bool
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 16, weight: .medium)).frame(height: 18)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .foregroundStyle(isOn ? Theme.onFill : Theme.text)
            .background(isOn ? Theme.fill : Theme.card, in: shape)
            .overlay(shape.strokeBorder(isOn ? .clear : Theme.border))
            .overlay(alignment: .topTrailing) {
                if isOn && needsAttention {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.onFill)
                        .padding(7)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
    }
}

/// Opens a tab of the main window from the panel.
@MainActor
func showMainWindowTab(_ section: SidebarSection) {
    WindowPresenter.showMainWindow()
    AppNavigationState.shared.sidebarSelection = section
}

// MARK: - Tabs

private struct ClipboardTab: View {
    var body: some View {
        ClipboardListView { StatusBarController.shared.closePanel() }
    }
}
