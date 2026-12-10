import AppKit
import CoreServices
import EasyDockCore
import ImageIO
import os
import UniformTypeIdentifiers

/// Puts each screenshot macOS saves as a file on the clipboard too, so it
/// can be pasted without looking for the file, and reads the codes in it,
/// each as the user chose. macOS works as before: its thumbnail in the
/// corner, and the file where the user wants it.
///
/// While that thumbnail shows, macOS has not written the file yet and
/// nothing else can read the picture. The copy follows the file: when the
/// thumbnail goes after a few seconds, or at once when it is swiped away.
/// With macOS's thumbnail turned off, the file is written at once, and
/// EasyDock can show a thumbnail of its own.
@MainActor
final class ScreenshotCopier {
    static let shared = ScreenshotCopier()

    private var stream: FSEventStreamRef?
    /// File numbers already handled: the folder reports a file again when it
    /// is renamed or opened.
    private var seen: Set<UInt64> = []
    private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "clipboard")

    private init() {}

    func start() {
        SettingsViewModel.shared.loadIfNeeded()
        track()
    }

    /// macOS's thumbnail, the switch in the Options of ⌘⇧5. It is on unless
    /// turned off.
    static var macOSThumbnail: Bool {
        get { UserDefaults(suiteName: "com.apple.screencapture")?.object(forKey: "show-thumbnail") as? Bool ?? true }
        set { UserDefaults(suiteName: "com.apple.screencapture")?.set(newValue, forKey: "show-thumbnail") }
    }

    /// Watches while one of the settings is on.
    private func track() {
        withObservationTracking {
            let settings = SettingsViewModel.shared.settings
            setWatching(settings.clipboardCopyScreenshots || settings.codeScanScreenshots || settings.screenshotThumbnail)
        } onChange: {
            Task { @MainActor in ScreenshotCopier.shared.track() }
        }
    }

    /// The folder is read when watching starts: `location-screenshot` on
    /// newer versions of macOS, `location` on earlier ones.
    private func setWatching(_ watching: Bool) {
        guard watching != (stream != nil) else { return }
        guard watching else {
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
            return
        }
        let preferences = UserDefaults(suiteName: "com.apple.screencapture")
        let folder = ScreenshotFiles.folder(
            location: preferences?.string(forKey: "location-screenshot") ?? preferences?.string(forKey: "location")
        ).path
        // macOS asks before an app reads the Desktop. Listing it here has it
        // ask while the user is at the switch, not at the next screenshot.
        _ = try? FileManager.default.contentsOfDirectory(atPath: folder)
        let callback: FSEventStreamCallback = { _, _, count, paths, _, _ in
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            // The stream delivers on the main queue.
            MainActor.assumeIsolated { list.prefix(count).forEach(ScreenshotCopier.shared.handle) }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, nil, [folder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
        log.info("watching for screenshots")
    }

    /// Copied as PNG, like a screenshot macOS sends to the clipboard itself.
    /// A file that can't be read yet is tried again at its next change.
    private func handle(_ path: String) {
        guard let number = ScreenshotFiles.newScreenshot(at: path), !seen.contains(number),
              let data = FileManager.default.contents(atPath: path),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete
        else { return }
        seen.insert(number)
        let settings = SettingsViewModel.shared.settings
        if settings.codeScanScreenshots { CodeScanController.shared.scanScreenshot(data) }
        if settings.screenshotThumbnail, !Self.macOSThumbnail, let image = NSImage(data: data) {
            ScreenshotThumbnail.shared.show(URL(fileURLWithPath: path), image: image)
        }
        guard settings.clipboardCopyScreenshots,
              let png = CGImageSourceGetType(source) as String? == UTType.png.identifier
                  ? data : CGImageSourceCreateImageAtIndex(source, 0, nil).flatMap(PasteboardWatcher.pngData)
        else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        log.info("copied a screenshot of \(png.count, privacy: .public) bytes")
    }
}
