import EasyDockCore
import SwiftUI

/// The Clipboard tab of the main window: how the history behaves. The
/// history itself is in the menu bar panel and on its shortcut.
struct ClipboardSettingsView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let store = ClipboardStore.shared
    @State private var isConfirmingClear = false
    @State private var macOSThumbnail = ScreenshotCopier.macOSThumbnail

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Record copies", detail: "What you copy, kept encrypted on this Mac and searchable.",
                              systemImage: "doc.on.clipboard", isOn: $viewModel.settings.clipboardEnabled)
                LabeledContent {
                    Button("Open History") { ClipboardPanelController.shared.open() }
                } label: {
                    Text("\(store.items.count) items")
                }
                if let hotKeys = StatusBarController.shared.hotKeys {
                    HotKeyRecorderView(title: "Open the clipboard history", action: .clipboardPanel, manager: hotKeys)
                }
                Toggle("Paste the chosen item into the app in front", isOn: $viewModel.settings.clipboardPasteDirectly)
                RowPicker("Keep", selection: $viewModel.settings.clipboardMaxItems) {
                    Text("100 items").tag(100)
                    Text("500 items").tag(500)
                    Text("1,000 items").tag(1000)
                }
                RowPicker("For", selection: $viewModel.settings.clipboardMaxDays) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("Ever").tag(0)
                }
                Text("Pinned items are kept whatever these say. Everything is encrypted on this Mac with a key in your Keychain and never leaves it. Images over 10 MB are not kept.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                if let failure = store.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
            } header: {
                Text("History")
            }

            Section {
                Toggle("Copy screenshots to the clipboard", isOn: $viewModel.settings.clipboardCopyScreenshots)
                RowPicker("Thumbnail in the corner", selection: thumbnail) {
                    Text("From macOS").tag(Thumbnail.macOS)
                    Text("From EasyDock").tag(Thumbnail.easyDock)
                    Text("None").tag(Thumbnail.none)
                }
            } header: {
                Text("Screenshots")
            } footer: {
                Text("A screenshot macOS saves as a file is copied as well, ready to paste. While macOS shows its thumbnail, the file isn't saved yet: the copy follows when the thumbnail goes, or at once if you swipe it away. With EasyDock's thumbnail or none, macOS's is turned off and the copy is at once. Click EasyDock's thumbnail to open the screenshot, drag it into another app, or swipe it to the right.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }

            Section {
                ExcludedAppsList(bundleIDs: $viewModel.settings.clipboardExcludedApps)
            } header: {
                Text("Apps Never Recorded")
            } footer: {
                Text("Copies that password managers mark as concealed are never recorded, from any app.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }

            Section {
                if isConfirmingClear {
                    HStack {
                        Text("Delete all \(store.items.count) items, pinned ones too?")
                        Spacer()
                        Button("Cancel") { isConfirmingClear = false }
                        Button("Delete All", role: .destructive) {
                            store.clearHistory()
                            isConfirmingClear = false
                        }
                    }
                } else {
                    Button("Clear History…") { isConfirmingClear = true }
                        .disabled(store.items.isEmpty)
                }
            }
        }
        .cardForm()
        .page("Clipboard")
        .onAppear {
            viewModel.loadIfNeeded()
            macOSThumbnail = ScreenshotCopier.macOSThumbnail
        }
        .onChange(of: viewModel.settings.clipboardMaxItems) { store.refresh() }
        .onChange(of: viewModel.settings.clipboardMaxDays) { store.refresh() }
    }

    private enum Thumbnail { case macOS, easyDock, none }

    /// macOS's thumbnail is its own setting, also in the Options of ⌘⇧5.
    private var thumbnail: Binding<Thumbnail> {
        Binding {
            macOSThumbnail ? .macOS : viewModel.settings.screenshotThumbnail ? .easyDock : .none
        } set: { choice in
            ScreenshotCopier.macOSThumbnail = choice == .macOS
            macOSThumbnail = choice == .macOS
            viewModel.settings.screenshotThumbnail = choice == .easyDock
        }
    }
}
