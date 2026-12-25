import EasyDockCore
import SwiftUI

/// The Dock & Windows tab: the Dock click, the apps left out of it, the grid
/// of all apps and the window switcher.
struct DockWindowsView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let permissions = Permissions.shared
    private let stageManager = StageManager.shared
    /// How bringing over the old arrangement went; nil before it is tried.
    @State private var imported: Bool?
    @State private var confirmsAfresh = false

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
                    ControlPermissionNotice()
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
                FeatureToggle(title: "Show all apps in a full-screen grid",
                              detail: "Pages of apps and folders over the desktop. Type to search.",
                              systemImage: "square.grid.3x3", isOn: $viewModel.settings.launcherEnabled)
                if let hotKeys = StatusBarController.shared.hotKeys {
                    HotKeyRecorderView(title: "Show or hide All Apps", action: .launcher, manager: hotKeys)
                        .disabled(!viewModel.settings.launcherEnabled)
                }
                if PrivateAPIs.canReadTrackpads {
                    Toggle("Open with a pinch of thumb and three fingers (experimental)", isOn: $viewModel.settings.launcherPinch)
                        .disabled(!viewModel.settings.launcherEnabled)
                    if viewModel.settings.launcherPinch {
                        Text("Spreading them closes the grid. For this EasyDock reads where the fingers are on the trackpad, through a part of macOS that Apple doesn't document, and keeps none of it. macOS answers the same pinch with its own Apps: turn off Apps and Show Desktop in System Settings, under Trackpad, More Gestures, or both will open.")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                HStack(spacing: 10) {
                    if LauncherController.shared.canImportOldArrangement {
                        Button("Use the Arrangement macOS Had") { imported = LauncherController.shared.importOldArrangement() }
                    }
                    Button("Arrange Afresh…") { confirmsAfresh = true }
                    Spacer()
                }
                .disabled(!viewModel.settings.launcherEnabled)
                if let icon = LauncherController.dockIcon {
                    HStack(spacing: 10) {
                        Button("Show the Dock Icon in Finder") { NSWorkspace.shared.activateFileViewerSelecting([icon]) }
                        Spacer()
                    }
                    Text("To open All Apps from the Dock, drag its icon from the Finder window into the Dock. EasyDock doesn't change the Dock itself.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                if let imported {
                    Text(imported ? "The apps are arranged as macOS had them." : "The arrangement macOS had couldn't be read.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Text("Drag an app to move it, onto another app to make a folder, or to the side of the screen for the next page. Esc, or a click beside the apps, closes the grid. It also opens from the menu bar panel.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("All Apps")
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
                    ControlPermissionNotice()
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
        .alert("Arrange the apps afresh?", isPresented: $confirmsAfresh) {
            Button("Arrange Afresh", role: .destructive) {
                LauncherController.shared.arrangeAfresh()
                imported = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The pages and folders you made in All Apps are replaced. No app is removed.")
        }
        .onAppear {
            viewModel.loadIfNeeded()
            stageManager.refresh()
        }
        .onChange(of: viewModel.settings.launcherPinch) { LauncherController.shared.followPinchSwitch() }
        .onChange(of: viewModel.settings.launcherEnabled) { LauncherController.shared.followPinchSwitch() }
    }
}
