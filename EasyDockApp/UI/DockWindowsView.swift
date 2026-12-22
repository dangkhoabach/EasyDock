import EasyDockCore
import SwiftUI

/// The Dock & Windows tab: the Dock click and the apps left out of it.
struct DockWindowsView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let permissions = Permissions.shared
    private let stageManager = StageManager.shared

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Click a Dock icon to minimize the app in front",
                              detail: "Click the icon again to bring every window back.",
                              systemImage: "dock.arrow.down.rectangle", isOn: $viewModel.settings.dockClickEnabled)
                RowPicker("A click on the app in front", selection: $viewModel.settings.dockClickAction) {
                    Text("Minimizes its windows").tag(DockClickPreference.minimize)
                    Text("Hides the app").tag(DockClickPreference.hide)
                }
                .disabled(!viewModel.settings.dockClickEnabled)
                if viewModel.settings.dockClickEnabled && stageManager.isOn {
                    WarningLabel("Stage Manager is on, so Dock clicks are left to macOS: it doesn't let other apps minimize windows. Turn Stage Manager off in Control Center to use this.")
                }
                if viewModel.settings.dockClickEnabled && !permissions.accessibility {
                    NoticeRow("This needs the Accessibility permission.") { permissions.requestAccessibility() }
                }
            } header: {
                Text("Dock")
            }

            Section {
                ExcludedAppsList(bundleIDs: $viewModel.settings.dockClickExcludedApps)
            } header: {
                Text("Apps That Keep the Usual Dock Click")
            }

            Section {
                FeatureToggle(title: "Show every window when switching",
                              detail: "Every window with its picture, not only the apps.",
                              systemImage: "rectangle.on.rectangle", isOn: $viewModel.settings.switcherEnabled)
                RowPicker("Shortcut", selection: $viewModel.settings.switcherShortcut) {
                    Text("⌘Tab, instead of the macOS app switcher").tag(SwitcherShortcut.commandTab)
                    Text("⌥Tab, keeping ⌘Tab as it is").tag(SwitcherShortcut.optionTab)
                }
                .disabled(!viewModel.settings.switcherEnabled)
                RowPicker("Show windows from", selection: $viewModel.settings.switcherScope) {
                    Text("All desktops").tag(SwitcherScope.allDesktops)
                    Text("The current desktop only").tag(SwitcherScope.currentDesktop)
                }
                .disabled(!viewModel.settings.switcherEnabled)
                if viewModel.settings.switcherScope == .currentDesktop {
                    Text("The desktop on each display counts. Full-screen apps and apps with no window open are listed from every desktop.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Toggle("Window pictures", isOn: $viewModel.settings.switcherThumbnails)
                    .disabled(!viewModel.settings.switcherEnabled)
                Text("Hold the modifier and press Tab to step through the windows, most recent first; Shift steps back, Esc cancels, letting go switches. A quick press goes back to the previous window.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                if viewModel.settings.switcherEnabled && !permissions.accessibility {
                    NoticeRow("This needs the Accessibility permission.") { permissions.requestAccessibility() }
                }
                if viewModel.settings.switcherEnabled && viewModel.settings.switcherThumbnails && !permissions.screenRecording {
                    NoticeRow("Window pictures need the Screen Recording permission; until then the switcher shows app icons.") { permissions.requestScreenRecording() }
                }
            } header: {
                Text("Window Switcher")
            }
        }
        .cardForm()
        .page("Dock & Windows")
        .onAppear {
            viewModel.loadIfNeeded()
            stageManager.refresh()
        }
    }
}
