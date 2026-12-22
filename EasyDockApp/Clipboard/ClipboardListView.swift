import AppKit
import EasyDockCore
import SwiftUI

/// The history, searchable, in both the menu bar panel's Clipboard tab and
/// the panel ⌘⇧V opens. ↑↓ select, Return pastes, ⌥Return pastes plain text;
/// a click pastes, ⌥-click as plain text.
struct ClipboardListView: View {
    /// Hides the panel the list is in, before anything is pasted.
    let close: () -> Void

    private let store = ClipboardStore.shared
    @Bindable private var settings = SettingsViewModel.shared
    @State private var query = ""
    @State private var selected = 0
    @State private var keyMonitor: Any?
    @State private var isConfirmingClear = false
    @State private var host = HostWindow()

    private var shown: [ClipboardItem] { ClipboardSearch.filter(store.items, query: query) }

    var body: some View {
        VStack(spacing: 0) {
            NativeSearchField(text: $query, placeholder: "Search what you copied")
                .padding(.horizontal, 15)
                .padding(.vertical, 6)
            content
            Divider()
            footer
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .background(HostWindowReader(host: host))
        .onChange(of: query) { _, _ in selected = 0 }
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
    }

    /// Clearing asks inline: a dialog would take the focus, and the panel
    /// closes when it loses it.
    @ViewBuilder
    private var footer: some View {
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
            .controlSize(.small)
        } else {
            HStack {
                Toggle("Record copies", isOn: $settings.settings.clipboardEnabled)
                    .controlSize(.mini)
                Spacer()
                Text("\(store.items.count) items").foregroundStyle(Theme.muted)
                Button {
                    isConfirmingClear = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(store.items.isEmpty)
                .help("Clear History…")
                .accessibilityLabel("Clear History…")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = store.failure {
            message("exclamationmark.triangle", "The clipboard history can't open its key in the Keychain.", detail: failure)
        } else if store.items.isEmpty {
            message("doc.on.clipboard", settings.settings.clipboardEnabled
                    ? "Copy something and it shows up here."
                    : "Recording is off.")
        } else if shown.isEmpty {
            message("magnifyingglass", "No matches.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            row(item, isSelected: index == selected)
                                .id(item.id)
                                .onTapGesture { choose(item, plainText: NSEvent.modifierFlags.contains(.option)) }
                                .contextMenu { menu(for: item) }
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6)
                }
                .onChange(of: selected) { _, index in
                    if shown.indices.contains(index) { proxy.scrollTo(shown[index].id) }
                }
            }
        }
    }

    private func row(_ item: ClipboardItem, isSelected: Bool) -> some View {
        let look = item.look
        return HStack(spacing: 11) {
            ClipboardTile(item: item, look: look)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if look == .image {
                        Text("Picture, \(item.preview.text)")
                    } else {
                        Text(verbatim: item.preview.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
                .font(look == .code ? .callout.monospaced().weight(.medium) : .callout.weight(.semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(look == .text ? 2 : 1)
                HStack(spacing: 4) {
                    if let name = Self.appName(item.sourceApp) {
                        Text(verbatim: name).lineLimit(1)
                        Text(verbatim: "·")
                    }
                    Text(item.lastUsed, format: .relative(presentation: .named)).lineLimit(1).layoutPriority(1)
                }
                .font(.caption)
                .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.isPinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Theme.accent)
            }
            if isSelected { Keycap(text: "↩") }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        // One element per item for VoiceOver, activated like a click.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(item.isPinned ? Text("Pinned") : Text(verbatim: ""))
    }

    private static func appName(_ bundleID: String?) -> String? {
        bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    @ViewBuilder
    private func menu(for item: ClipboardItem) -> some View {
        Button("Paste") { choose(item, plainText: false) }
        if item.kind == .text {
            Button("Paste as Plain Text") { choose(item, plainText: true) }
        }
        Button("Copy") { store.copy(item) }
        if item.kind == .image {
            Button("Scan QR Code") {
                guard let png = store.png(of: item) else { return }
                close()
                CodeScanController.shared.scan(imageData: png)
            }
        }
        Divider()
        Button(item.isPinned ? "Unpin" : "Pin") { store.togglePin(item) }
        Button("Delete", role: .destructive) { store.delete(item) }
    }

    private func message(_ systemImage: String, _ text: LocalizedStringKey, detail: String? = nil) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(Theme.muted)
            Text(text).multilineTextAlignment(.center)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.muted) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choose(_ item: ClipboardItem, plainText: Bool) {
        store.choose(item, plainText: plainText, close: close)
    }

    /// The arrows and Return work whatever has the focus, the search field
    /// included; other keys go on to it. Only in this list's own window:
    /// a hidden panel keeps its view, so the monitor outlives it, and it
    /// would otherwise take Return from EasyDock's other windows and paste.
    private func installKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = host.window, event.window === window, window.isKeyWindow else { return event }
            let items = shown
            switch Int(event.keyCode) {
            case 125: // down
                selected = min(selected + 1, max(items.count - 1, 0)); return nil
            case 126: // up
                selected = max(selected - 1, 0); return nil
            case 36, 76: // return, enter
                guard items.indices.contains(selected) else { return event }
                choose(items[selected], plainText: event.modifierFlags.contains(.option)); return nil
            default:
                return event
            }
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// What an item looks like: a color as itself, a picture as a small one, and
/// a symbol for the rest.
private struct ClipboardTile: View {
    let item: ClipboardItem
    let look: ClipboardLook

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Group {
            if case .color(let color) = look {
                shape.fill(color.swiftUIColor)
            } else if let data = item.preview.thumbnail, let image = NSImage(data: data) {
                Color.clear.overlay { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(look == .text ? Theme.secondary : Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(look == .text ? Theme.well : Theme.selection)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.muted.opacity(0.25)))
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch look {
        case .image: "photo"
        case .files: "doc"
        case .link: "link"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .text, .color: "text.alignleft"
        }
    }
}

/// The window a SwiftUI view is in, kept weakly.
final class HostWindow {
    weak var window: NSWindow?
}

private struct HostWindowReader: NSViewRepresentable {
    let host: HostWindow

    func makeNSView(context: Context) -> NSView { ReaderView(host: host) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        let host: HostWindow
        init(host: HostWindow) {
            self.host = host
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            host.window = window
        }
    }
}
