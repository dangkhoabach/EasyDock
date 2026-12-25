import EasyDockCore
import SwiftUI

/// The Mouse & Trackpad tab: the middle click with three fingers, the
/// direction of a mouse's wheel, and what a middle click does on the Dock
/// and in the window switcher.
struct MouseTrackpadView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let permissions = Permissions.shared
    /// What System Settings has, read again each time EasyDock comes forward.
    @State private var threeFingerDrag = TrackpadPreferences.threeFingerDrag
    @State private var threeFingerTapLooksUp = TrackpadPreferences.threeFingerTapLooksUp
    @State private var naturalScrolling = TrackpadPreferences.naturalScrolling

    var body: some View {
        let settings = viewModel.settings
        Form {
            if !permissions.accessibility, settings.middleClickEnabled || settings.mouseScrollReversed || settings.dockMiddleClickEnabled {
                Section { ControlPermissionNotice() }
            }

            Section {
                FeatureToggle(title: "Middle click with three fingers",
                              detail: "Opens a link in a new tab, closes a tab, turns the view in 3D and design apps.",
                              systemImage: "hand.tap", isOn: $viewModel.settings.middleClickEnabled)
                RowPicker("Middle click by", selection: $viewModel.settings.middleClickGesture) {
                    Text("Pressing or tapping").tag(MiddleClickGesture.clickOrTap)
                    Text("Pressing the trackpad down").tag(MiddleClickGesture.click)
                    Text("Tapping lightly").tag(MiddleClickGesture.tap)
                }
                .disabled(!settings.middleClickEnabled)
                if settings.middleClickEnabled {
                    if threeFingerDrag && settings.middleClickGesture.includesClick {
                        WarningLabel("Three finger drag is on in System Settings, so pressing with three fingers is left to it. Only tapping makes a middle click.")
                    }
                    if threeFingerTapLooksUp && settings.middleClickGesture.includesTap {
                        WarningLabel("macOS looks up words with the same tap, so both will happen. In System Settings, under Trackpad, set Look up & data detectors to something else.")
                    }
                }
                Text("Press and hold with three fingers to drag with the middle button. EasyDock counts the fingers on the trackpad and keeps none of it.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Middle Click")
            }

            Section {
                ExcludedAppsList(bundleIDs: $viewModel.settings.middleClickExcludedApps)
            } header: {
                Text("Apps That Keep Their Own Three Fingers")
            }

            Section {
                FeatureToggle(title: "Scroll the other way with a mouse",
                              detail: "The trackpad keeps the direction macOS is set to.",
                              systemImage: "arrow.up.arrow.down", isOn: $viewModel.settings.mouseScrollReversed)
                Text(scrollDirections)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Mouse Scrolling")
            }

            Section {
                FeatureToggle(title: "Middle click a Dock icon for a new window",
                              detail: "An app that isn't open is opened.",
                              systemImage: "macwindow.badge.plus", isOn: $viewModel.settings.dockMiddleClickEnabled)
                FeatureToggle(title: "Middle click a window in the switcher to close it",
                              detail: "The switcher stays open for the next one.",
                              systemImage: "xmark.rectangle", isOn: $viewModel.settings.switcherMiddleClickCloses)
                    .disabled(!settings.switcherEnabled)
                Text("With a mouse's wheel button or with three fingers. An app that has no command for a new window only comes to the front.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Dock and Window Switcher")
            }
        }
        .cardForm()
        .page("Mouse & Trackpad")
        .onAppear {
            viewModel.loadIfNeeded()
            readSystemSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in readSystemSettings() }
    }

    /// Which way each device goes now, since "the other way" depends on a
    /// setting of macOS that may be either.
    private var scrollDirections: LocalizedStringKey {
        switch (naturalScrolling, viewModel.settings.mouseScrollReversed) {
        case (true, true): "Now: the trackpad scrolls naturally, a mouse the traditional way."
        case (true, false): "Now: both scroll naturally, as macOS is set to."
        case (false, true): "Now: the trackpad scrolls the traditional way, a mouse naturally."
        case (false, false): "Now: both scroll the traditional way, as macOS is set to."
        }
    }

    private func readSystemSettings() {
        threeFingerDrag = TrackpadPreferences.threeFingerDrag
        threeFingerTapLooksUp = TrackpadPreferences.threeFingerTapLooksUp
        naturalScrolling = TrackpadPreferences.naturalScrolling
    }
}
