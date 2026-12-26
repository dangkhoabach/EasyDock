import AppKit
import EasyDockCore
import SwiftUI
import UniformTypeIdentifiers

/// Makes a QR code of a link or some text, so a phone can scan it from the
/// screen: the quickest way to send a link from the Mac to a phone. It
/// starts with what is on the clipboard.
@MainActor
final class QRMaker: NSObject, NSWindowDelegate {
    static let shared = QRMaker()
    private var window: NSWindow?

    func open() {
        StatusBarController.shared.closePanel()
        let copied = NSPasteboard.general.string(forType: .string).flatMap { $0.utf8.count <= QRCodeImage.maxBytes ? $0 : nil } ?? ""
        window?.close()
        // The default sizing, for the reason given in CameraScanner.makeWindow().
        let window = NSWindow(contentViewController: NSHostingController(rootView: QRMakerRoot(initialText: copied)))
        window.styleMask = [.titled, .closable]
        window.useThemeBackground()
        window.title = String(localized: "Make a QR Code", bundle: AppLocale.bundle)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// PNG for browsers and chat apps, TIFF for older Mac apps.
    func copy(_ image: CGImage) {
        let item = NSPasteboardItem()
        if let png = PasteboardWatcher.pngData(of: image) { item.setData(png, forType: .png) }
        if let tiff = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)).tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    func save(_ image: CGImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = String(localized: "QR Code", bundle: AppLocale.bundle) + ".png"
        guard panel.runModal() == .OK, let url = panel.url,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}

private struct QRMakerRoot: View {
    let initialText: String
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        QRMakerView(text: initialText)
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
    }
}

private struct QRMakerView: View {
    @State var text: String
    @State private var copied = false

    private var image: CGImage? { QRCodeImage.make(text, minimumSide: 600) }
    private var bytes: Int { text.utf8.count }

    var body: some View {
        VStack(spacing: 12) {
            TextField("A link or some text", text: $text, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
                .onChange(of: text) { copied = false }
            ZStack {
                Color.white
                if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text(bytes > QRCodeImage.maxBytes ? "Too long for a QR code." : "Type or paste what the code should hold.")
                        .foregroundStyle(Theme.muted)
                        .padding()
                }
            }
            .frame(width: 320, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            Text("\(bytes) of \(QRCodeImage.maxBytes) bytes")
                .font(.caption)
                .foregroundStyle(bytes > QRCodeImage.maxBytes ? Theme.critical : Theme.muted)
            HStack {
                Button("Save…") { image.map(QRMaker.shared.save) }
                Spacer()
                Button {
                    image.map(QRMaker.shared.copy)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Image", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .mainButton()
            }
            .disabled(image == nil)
        }
        .padding(16)
        .frame(width: 352)
        // The window grows with the text field instead of squeezing it.
        .fixedSize(horizontal: false, vertical: true)
    }
}
