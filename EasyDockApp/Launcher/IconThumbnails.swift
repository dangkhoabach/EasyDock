import AppKit
import CryptoKit
import EasyDockCore

/// The apps' icons, drawn once at the size the grid shows them and kept.
///
/// Asking macOS for an icon and drawing it takes up to 80 ms the first
/// time, two seconds for a hundred apps: too long to do when the grid
/// opens. So each is drawn once into a file in the Caches folder, named
/// after the app's path, its date, the size and the icon style of the Mac,
/// and read back from there.
/// In memory they stay while the grid is open; closed, only what the first
/// page needs is kept, so the grid can appear at once.
@MainActor
final class IconThumbnails {
    static let shared = IconThumbnails()

    private var images: [String: CGImage] = [:]
    private var pixels = 0
    private var look = ""
    private let folder: URL
    private var loading: Task<Void, Never>?

    init(folder: URL? = nil) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.folder = folder ?? caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "EasyDock", isDirectory: true)
            .appendingPathComponent("LauncherIcons", isDirectory: true)
    }

    /// The icon of an app if it is at hand; nil until `prepare` has got to it.
    func image(for path: String) -> CGImage? { images[path] }

    var count: Int { images.count }

    /// An icon from somewhere else than an app on disk: a test's own.
    func insert(_ image: CGImage, for path: String) {
        images[path] = image
    }

    /// Gets the icons of `paths`, first to last, at `pixels` square, and
    /// calls `each` on the main actor as groups of them arrive. A size or
    /// an icon style other than the last one's drops what was kept.
    func prepare(_ paths: [String], pixels: Int, each: (@MainActor ([String]) -> Void)? = nil) async {
        let look = Self.systemLook
        if pixels != self.pixels || look != self.look {
            images.removeAll()
            self.pixels = pixels
            self.look = look
        }
        let wanted = paths.filter { images[$0] == nil }
        guard !wanted.isEmpty else { return }
        let folder = folder
        for start in stride(from: 0, to: wanted.count, by: 12) {
            if Task.isCancelled { return }
            let group = Array(wanted[start..<min(start + 12, wanted.count)])
            let made = await Task.detached(priority: .userInitiated) {
                group.map { ($0, Self.icon(of: $0, pixels: pixels, look: look, in: folder)) }
            }.value
            guard pixels == self.pixels, look == self.look else { return }
            for (path, image) in made { images[path] = image }
            each?(group)
        }
    }

    /// Lets go of every icon but those of `paths`.
    func keep(only paths: [String]) {
        let kept = Set(paths)
        images = images.filter { kept.contains($0.key) }
    }

    /// Removes the files of apps that are gone or have changed since.
    func prune(keeping paths: [String]) {
        let pixels = pixels
        let look = look
        let folder = folder
        guard pixels > 0 else { return }
        Task.detached(priority: .background) {
            let wanted = Set(paths.map { Self.file(for: $0, pixels: pixels, look: look) })
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    // MARK: - One icon

    /// The icon style chosen in System Settings, as far as macOS tells:
    /// default, dark, clear or tinted, and light or dark for the styles
    /// that follow it. macOS draws an app's icon in that style whatever
    /// EasyDock's own theme is, so an icon drawn in one is not shown once
    /// the Mac has another. Empty on a macOS without icon styles.
    nonisolated static var systemLook: String {
        let settings = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
        return settings.keys.filter { $0.hasPrefix("AppleIconAppearance") || $0 == "AppleInterfaceStyle" }.sorted()
            .map { "\($0)=\(settings[$0] ?? "")" }.joined(separator: ";")
    }

    /// The file's name says which app, which version of it, what size and
    /// which icon style: an app that is updated gets a new file.
    nonisolated static func file(for path: String, pixels: Int, look: String) -> String {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let digest = SHA256.hash(data: Data("\(path)|\(Int(modified))|\(pixels)|\(look)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined() + ".png"
    }

    nonisolated static func icon(of path: String, pixels: Int, look: String, in folder: URL) -> CGImage? {
        let file = folder.appendingPathComponent(file(for: path, pixels: pixels, look: look))
        // Asked first: opening a file that isn't there puts an error in the log.
        if FileManager.default.fileExists(atPath: file.path), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return image
        }
        // Of the app itself: asked for a link to it, as Safari is in
        // /Applications, macOS draws an alias arrow on the icon.
        let app = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let image = draw(NSWorkspace.shared.icon(forFile: app), pixels: pixels) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return image
    }

    nonisolated static func draw(_ icon: NSImage, pixels: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let image = icon.cgImage(forProposedRect: &rect, context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }
}
