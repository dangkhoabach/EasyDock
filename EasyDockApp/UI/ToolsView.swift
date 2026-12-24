import EasyDockCore
import SwiftUI

/// The Tools tab: Always on Top, Color Picker with its palettes and the
/// contrast check, QR codes, Drop Zone, Extract, Keep Awake and the apps that
/// keep the Mac awake, then the apps quit once unused.
struct ToolsView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let colorPicker = ColorPickerController.shared
    private let permissions = Permissions.shared

    var body: some View {
        Form {
            Section { ToolLauncher() }

            Section {
                if let hotKeys = StatusBarController.shared.hotKeys {
                    HotKeyRecorderView(title: "Pin or unpin the window in front", action: .pinWindow, manager: hotKeys)
                }
                Text("macOS doesn't let an app put another app's window above the one you are using, so EasyDock shows a live copy of a pinned window above the others while you work in another window. Click the copy to use the window. With Stage Manager on, the copy shows the window as it was when you left it. A pinned window stays on its own desktop; up to three at a time, until EasyDock quits.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                if !permissions.accessibility {
                    ControlPermissionNotice()
                }
                if !permissions.screenRecording {
                    NoticeRow("The live copy needs the Screen Recording permission.") { permissions.requestScreenRecording() }
                }
            } header: {
                Text("Always on Top")
            }

            colorPickerSection
            PalettesSection()
            ContrastSection()
            CodeScanSection()

            Section {
                Toggle("Shake a file while dragging it", isOn: $viewModel.settings.dropZoneShake)
                Toggle("Drag a file onto the notch", isOn: $viewModel.settings.dropZoneTopEdge)
                Text("On a display without a notch, the middle of its top edge works the same way.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                if let hotKeys = StatusBarController.shared.hotKeys {
                    HotKeyRecorderView(title: "Show or hide the Drop Zone", action: .dropZone, manager: hotKeys)
                }
                Text("A shelf above every window that holds files, pictures, links and text while you go to where they belong. Drag an item out to copy it, or hold Command to move it, as with any app's files in Finder; a moved item leaves the shelf. Files stay where they are until then, and the shelf empties when EasyDock quits.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Drop Zone")
            }

            ExtractSection()
            CompressSection()

            Section {
                RowPicker("A session lasts", selection: $viewModel.settings.keepAwakeMinutes) {
                    ForEach(KeepAwakePolicy.durations, id: \.self) { minutes in
                        Text(LocalizedStringKey(KeepAwakeDurationText.title(minutes))).tag(minutes)
                    }
                }
                Toggle("Let the display sleep", isOn: $viewModel.settings.keepAwakeAllowDisplaySleep)
                Text("Only the Mac stays awake: the display still turns off and locks on its usual schedule.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                RowPicker("Stop on battery at", selection: $viewModel.settings.keepAwakeBatteryMinimumPercent) {
                    Text("Never").tag(0)
                    ForEach([10, 20, 30, 50], id: \.self) { percent in
                        Text(verbatim: "\(percent)%").tag(percent)
                    }
                }
                if let hotKeys = StatusBarController.shared.hotKeys {
                    HotKeyRecorderView(title: "Turn Keep Awake on or off", action: .keepAwake, manager: hotKeys)
                }
                Text("Start a session from the menu bar panel's Tools tab, the icon's right-click menu or the shortcut. A session ends when you quit EasyDock, log out or restart the Mac; when EasyDock starts again on its own, as after an update, the session carries on. With the lid closed on battery and no external display, the Mac still sleeps.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Keep Awake")
            }

            Section {
                ExcludedAppsList(bundleIDs: $viewModel.settings.keepAwakeApps)
                Text("While one of these apps is open, the Mac stays awake, with or without a session.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Apps That Keep the Mac Awake")
            }

            Section {
                IdleQuitList(rules: $viewModel.settings.quitIdleApps)
                Text("When one of these apps hasn't been the app in front for its set time, EasyDock quits it the normal way, as the Dock does: an app with unsaved work asks you first, and EasyDock never forces it. The app in front is never quit.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } header: {
                Text("Quit Unused Apps")
            }
        }
        .cardForm()
        .page("Tools")
        .onAppear {
            viewModel.loadIfNeeded()
            permissions.refresh()
        }
    }

    private var colorPickerSection: some View {
        Section {
            RowPicker("Copy as", selection: $viewModel.settings.colorPickerFormat) {
                ForEach(ColorFormat.allCases, id: \.self) { format in
                    Text(verbatim: format.label).tag(format)
                }
            }
            if let hotKeys = StatusBarController.shared.hotKeys {
                HotKeyRecorderView(title: "Pick a color", action: .pickColor, manager: hotKeys)
            }
            Text("The color under the pointer is converted to sRGB, the color space of the web and of most code, so the value matches what the screen shows. Hold Shift as you click to keep picking, one color after another. Esc cancels.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
            if !colorPicker.history.recent.isEmpty {
                HStack {
                    Spacer()
                    Button("Clear Recent Colors") { colorPicker.clearRecent() }
                }
            }
        } header: {
            Text("Color Picker")
        }
    }
}

/// The tools that start from here, one click each; how they behave is below.
private struct ToolLauncher: View {
    private let dropZone = DropZoneController.shared
    private let keepAwake = KeepAwakeController.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { tiles }
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 3), spacing: 8) { tiles }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var tiles: some View {
        tile("Pick Color", "eyedropper") { ColorPickerController.shared.pick() }
        tile("Scan Screen", "qrcode.viewfinder") { CodeScanController.shared.scanScreen() }
        tile("Make a QR Code…", "qrcode") { QRMaker.shared.open() }
        tile("Drop Zone", "tray.and.arrow.down", isOn: dropZone.isShown) { dropZone.toggle() }
        tile("Keep Awake", "cup.and.saucer", isOn: keepAwake.session != nil) { keepAwake.toggleSession() }
    }

    /// `isOn` for a tool that stays on, nil for one that runs once.
    private func tile(_ title: LocalizedStringKey, _ systemImage: String, isOn: Bool? = nil, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let filled = isOn == true
        return Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(filled ? Theme.onFill : Theme.accent)
                    .frame(height: 22)
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(filled ? Theme.onFill : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 6)
            // Room for the longest name at full size: with less, the tiles go
            // into three columns rather than shrink their names.
            .frame(minWidth: 120, maxWidth: .infinity)
            .frame(height: 74)
            .background(filled ? Theme.fill : Theme.selection, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn.map { $0 ? Text("On") : Text("Off") } ?? Text(verbatim: ""))
    }
}

/// QR codes: the shortcut that reads the screen, the camera, making a code,
/// and codes found in new screenshots.
private struct CodeScanSection: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let permissions = Permissions.shared

    var body: some View {
        Section {
            if let hotKeys = StatusBarController.shared.hotKeys {
                HotKeyRecorderView(title: "Scan a QR code on screen", action: .scanCode, manager: hotKeys)
            }
            Text("Reads every QR code and barcode on your displays at once. One code shows its result beside it; several get a number each to pick. When none is found, drag around a code to read it enlarged. Links never open by themselves, Wi-Fi codes can join the network, and bank transfer codes (VietQR) show the bank, account and amount to copy.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
            if !permissions.screenRecording {
                NoticeRow("Reading the screen needs the Screen Recording permission.") { permissions.requestScreenRecording() }
            }
            HStack {
                Button("Scan with Camera…") { CameraScanner.shared.open() }
                Button("Make a QR Code…") { QRMaker.shared.open() }
            }
            Toggle("Find codes in new screenshots", isOn: $viewModel.settings.codeScanScreenshots)
                .onChange(of: viewModel.settings.codeScanScreenshots) { _, isOn in
                    // Asked when the user turns it on, so the prompt has a reason.
                    if isOn { Task { await NotificationManager.shared.requestAuthorization() } }
                }
            Text("A notification says what a code in a screenshot holds; click it to see the result. Pictures and PDFs can be read from Finder's Services menu, the Drop Zone and the clipboard history. The last ten codes stay in the menu bar panel until EasyDock quits.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        } header: {
            Text("QR Codes")
        }
    }
}

/// Extract: which app opens archives, and whether they go to the Trash.
private struct ExtractSection: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    @State private var isDefault = ArchiveDefaults.areEasyDock

    var body: some View {
        Section {
            LabeledContent {
                Button("Open Them with EasyDock") {
                    Task {
                        await ArchiveDefaults.makeEasyDock()
                        isDefault = ArchiveDefaults.areEasyDock
                    }
                }
                .disabled(isDefault)
            } label: {
                Text(isDefault ? "EasyDock opens RAR, 7z and other archives." : "Another app opens RAR or 7z files now.")
            }
            RowPicker("A double-click on an archive", selection: $viewModel.settings.archiveOpenAction) {
                Text("Extracts it").tag(ArchiveOpenAction.extract)
                Text("Shows what is inside").tag(ArchiveOpenAction.browse)
            }
            LabeledContent {
                Button("Open Archive…") { ArchiveBrowserController.shared.chooseArchive() }
            } label: {
                Text("Look inside an archive without extracting it.")
            }
            Toggle("Move an archive to the Trash after extracting it", isOn: $viewModel.settings.extractTrashArchives)
            Text("Double-click an archive, or right-click it in Finder and choose Services › Extract with EasyDock, or right-click it on the Drop Zone. Its contents go next to it, in a folder named after it when there is more than one item, and nothing is replaced. Hold ⌥ while opening an archive to do the other of the two: look inside, where files can be seen with Quick Look, dragged to Finder or extracted to a folder you choose. A password is asked for when one is needed and is never kept. RAR, 7z, ZIP, TAR, GZ, BZ2, XZ, ZST, CAB, ISO, ARJ and LZH, whole or split into parts, are unpacked by 7-Zip in a sandbox that can only read the archive and write next to it.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        } header: {
            Text("Extract")
        }
        .onAppear { isDefault = ArchiveDefaults.areEasyDock }
    }
}

/// Compress: how to reach it; its choices are in its own window.
private struct CompressSection: View {
    var body: some View {
        Section {
            Text("Right-click files or folders in Finder and choose Services › Compress with EasyDock, or right-click them on the Drop Zone. Choose ZIP, 7z, TAR.GZ, TAR.XZ, TAR.BZ2 or TAR, how small to make it, a password and parts. The archive goes next to them and replaces nothing. Its names read right on Windows, and Finder's .DS_Store and ._ files are left out. 7-Zip runs in a sandbox that can only read what you chose.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        } header: {
            Text("Compress")
        }
    }
}

/// The names of Keep Awake's durations, as String Catalog keys: `Text` takes
/// them as `LocalizedStringKey`, the right-click menu through `String(localized:)`.
enum KeepAwakeDurationText {
    static func title(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Until turned off"
        case 15: "15 minutes"
        case 30: "30 minutes"
        case 60: "1 hour"
        case 120: "2 hours"
        default: "4 hours"
        }
    }

    /// For the panel's row of buttons.
    static func short(_ minutes: Int) -> String {
        switch minutes {
        case 0: "∞"
        case 15: "15 min"
        case 30: "30 min"
        case 60: "1 h"
        case 120: "2 h"
        default: "4 h"
        }
    }
}
