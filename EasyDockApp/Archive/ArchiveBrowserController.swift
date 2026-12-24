import AppKit
import EasyDockCore
import SwiftUI

/// The windows that show what is inside an archive, one for each archive.
/// While one is open EasyDock has a Dock icon and a menu bar, like any app
/// with a document open; when the last one closes it is a menu bar app again.
@MainActor
final class ArchiveBrowserController: NSObject, NSWindowDelegate {
    static let shared = ArchiveBrowserController()

    private var open: [(key: String, window: NSWindow, model: ArchiveBrowserModel)] = []

    private override init() {
        super.init()
        // Whatever a crash or a forced quit left from the last run.
        try? FileManager.default.removeItem(at: ArchiveBrowserModel.previewRoot)
    }

    var hasWindow: Bool { !open.isEmpty }

    /// One window for each archive; the parts of a set are one archive, and
    /// an archive already open comes forward.
    func open(_ urls: [URL]) {
        for url in urls {
            let key = Self.firstPart(of: url)
            if let known = open.first(where: { $0.key == key }) {
                known.window.makeKeyAndOrderFront(nil)
                continue
            }
            let model = ArchiveBrowserModel(url: url)
            let window = makeWindow(for: model)
            model.onGiveUp = { [weak window] in window?.close() }
            open.append((key, window, model))
            model.load()
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Asks for an archive, from the Tools page.
    func chooseArchive() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "Open", bundle: AppLocale.bundle)
        guard panel.runModal() == .OK else { return }
        open(panel.urls)
    }

    private func makeWindow(for model: ArchiveBrowserModel) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ArchiveBrowserRoot(model: model)))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = model.url.lastPathComponent
        window.representedURL = model.url
        window.contentMinSize = ArchiveBrowserView.minimumSize
        window.setContentSize(NSSize(width: 760, height: 480))
        window.useThemeBackground()
        window.isReleasedWhenClosed = false
        window.delegate = self
        if let last = open.last?.window {
            window.setFrameTopLeftPoint(last.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        } else {
            window.center()
        }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let index = open.firstIndex(where: { $0.window === window }) else { return }
        open[index].model.close()
        open.remove(at: index)
        let mainIsVisible = WindowPresenter.mainWindows(in: NSApp.windows).contains(where: \.isVisible)
        NSApp.setActivationPolicy(WindowPresenter.policy(archiveWindows: hasWindow, mainWindowVisible: mainIsVisible))
    }

    private static func firstPart(of url: URL) -> String {
        let folder = url.deletingLastPathComponent()
        let siblings = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return folder.appendingPathComponent(ArchiveVolumes.resolve(url.lastPathComponent, siblings: siblings).first).standardizedFileURL.path
    }

    // MARK: - Tests

    var models: [ArchiveBrowserModel] { open.map(\.model) }

    func closeAll() {
        for window in open.map(\.window) { window.close() }
    }
}

/// Finder's Services item for looking inside an archive.
extension ServicesProvider {
    @objc func browseFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        MainActor.assumeIsolated { ArchiveBrowserController.shared.open(urls) }
    }
}
