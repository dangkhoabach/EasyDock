import AppKit
import CoreWLAN
import EasyDockCore
import Observation
import os
import PDFKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One code read, with what it holds.
struct ScanResult: Identifiable, Equatable {
    let id = UUID()
    let code: ScannedCode
    let content: CodeContent

    init(_ code: ScannedCode) {
        self.code = code
        content = CodeContent(code.payload)
    }
}

/// QR codes and other codes read from the screen (⌃⌥Q), from pictures and
/// PDFs, from the camera and from new screenshots; the last ten read; and
/// what their results do: open, copy, join a network, add a contact.
///
/// Nothing is sent anywhere and nothing read is written to disk: the last
/// codes stay in memory until EasyDock quits.
@MainActor
@Observable
final class CodeScanController {
    static let shared = CodeScanController()
    static let recentLimit = 10

    /// Newest first.
    private(set) var recent: [ScanResult] = []
    @ObservationIgnored private var isCapturing = false
    @ObservationIgnored private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "code-scan")

    private init() {}

    // MARK: - Reading

    /// The shortcut: every display is read, and the codes on them shown in
    /// place. Pressed again while they show, it closes them.
    func scanScreen() {
        if ScreenCodeOverlay.shared.isShown { return ScreenCodeOverlay.shared.close() }
        guard !isCapturing else { return }
        guard CGPreflightScreenCaptureAccess() else {
            Permissions.shared.requestScreenRecording()
            return
        }
        isCapturing = true
        StatusBarController.shared.closePanel()
        Task {
            let start = Date()
            let shots = await ScreenShot.captureAll()
            isCapturing = false
            log.info("read \(shots.count, privacy: .public) displays in \(Int(Date().timeIntervalSince(start) * 1000), privacy: .public) ms")
            guard !shots.isEmpty else { return }
            ScreenCodeOverlay.shared.show(shots)
        }
    }

    /// Images and PDFs from Finder, the Drop Zone or a pasteboard.
    func scan(files urls: [URL]) {
        let names = urls.map(\.lastPathComponent).joined(separator: ", ")
        StatusBarController.shared.closePanel()
        Task {
            let codes = await Task.detached { urls.flatMap(Self.codes(inFile:)) }.value
            present(codes, emptyText: String(localized: "No code found in \(names).", bundle: AppLocale.bundle))
        }
    }

    /// A picture from the clipboard history or the clipboard.
    func scan(imageData data: Data) {
        StatusBarController.shared.closePanel()
        Task {
            let codes = await Task.detached { Self.image(from: data).map(CodeReader.read) ?? [] }.value
            present(codes, emptyText: String(localized: "No code found in this picture.", bundle: AppLocale.bundle))
        }
    }

    /// Image files copied in Finder, or a picture copied from an app.
    func scanClipboard() {
        let pasteboard = NSPasteboard.general
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let readable = files.filter(Self.isReadableFile)
        if !readable.isEmpty { return scan(files: readable) }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else {
            StatusBarController.shared.closePanel()
            return CodeResultPanel.shared.show([], emptyText: String(localized: "The clipboard holds no picture.", bundle: AppLocale.bundle))
        }
        scan(imageData: data)
    }

    nonisolated static func isReadableFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    /// A new screenshot: a notification says what its codes hold, and a
    /// click on it shows them.
    func scanScreenshot(_ data: Data) {
        Task {
            let codes = await Task.detached { Self.image(from: data).map(CodeReader.read) ?? [] }.value
            let results = remember(codes)
            guard let first = results.first else { return }
            let title = results.count == 1
                ? String(localized: "Your screenshot has a code", bundle: AppLocale.bundle)
                : String(localized: "Your screenshot has \(results.count) codes", bundle: AppLocale.bundle)
            await NotificationManager.shared.notify(title: title, body: CodeText.summary(of: first), route: Self.route(for: first))
        }
    }

    /// The route a notification carries to show a result again.
    static func route(for result: ScanResult) -> String { "code:\(result.id.uuidString)" }

    /// Shows the result a notification named, while it is still among the
    /// recent ones. Returns whether the route was one of these.
    func showResult(route: String) -> Bool {
        guard route.hasPrefix("code:") else { return false }
        if let result = recent.first(where: { Self.route(for: $0) == route }) {
            CodeResultPanel.shared.show([result])
        }
        return true
    }

    func showRecent(_ result: ScanResult) {
        StatusBarController.shared.closePanel()
        CodeResultPanel.shared.show([result])
    }

    func clearRecent() {
        recent = []
    }

    /// Keeps the codes among the recent ones, a payload read again moving
    /// to the top instead of appearing twice.
    @discardableResult
    func remember(_ codes: [ScannedCode]) -> [ScanResult] {
        var seen = Set<String>()
        let results = codes.filter { seen.insert($0.payload).inserted }.map(ScanResult.init)
        recent = Array((results + recent.filter { !seen.contains($0.code.payload) }).prefix(Self.recentLimit))
        return results
    }

    private func present(_ codes: [ScannedCode], emptyText: String) {
        CodeResultPanel.shared.show(remember(codes), emptyText: emptyText)
    }

    nonisolated static func image(from data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The first picture of an image file, or the first 20 pages of a PDF
    /// drawn at about 3000 px so their codes have pixels enough.
    nonisolated static func codes(inFile url: URL) -> [ScannedCode] {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: url) else { return [] }
            return (0..<min(document.pageCount, 20)).flatMap { index -> [ScannedCode] in
                guard let page = document.page(at: index) else { return [] }
                let box = page.bounds(for: .mediaBox)
                let scale = 3000 / max(box.width, box.height, 1)
                let picture = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                return picture.cgImage(forProposedRect: nil, context: nil, hints: nil).map(CodeReader.read) ?? []
            }
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return [] }
        return CodeReader.read(image)
    }

    // MARK: - What results do

    /// A password or a key is marked concealed, so clipboard managers,
    /// EasyDock's history included, don't keep it.
    func copy(_ text: String, secret: Bool = false) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if secret { pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardMarkers.concealed)) }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// A contact for Contacts or an event for Calendar, which ask before
    /// adding it. The file goes in the temporary folder.
    func importInto(_ text: String, fileName: String, extension pathExtension: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EasyDock-Codes", isDirectory: true)
        let safeName = fileName.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-").prefix(60)
        let url = folder.appendingPathComponent(String(safeName.isEmpty ? "Code" : safeName)).appendingPathExtension(pathExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
            NSWorkspace.shared.open(url)
        } catch {
            log.error("couldn't write \(pathExtension, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Joins the network with `networksetup`, which needs no administrator
    /// password and, unlike CoreWLAN, no Location permission to find a
    /// network by name. It prints nothing when it joined and a reason when
    /// it didn't, with exit status 0 either way. Nil when joined.
    nonisolated static func join(_ network: WiFiNetwork) async -> String? {
        guard let device = CWWiFiClient.shared().interface()?.interfaceName else {
            return String(localized: "This Mac has no Wi-Fi.", bundle: AppLocale.bundle)
        }
        return await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            process.arguments = ["-setairportnetwork", device, network.ssid] + (network.password.map { [$0] } ?? [])
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do { try process.run() } catch { return error.localizedDescription }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            process.waitUntilExit()
            if output.isEmpty, process.terminationStatus == 0 { return nil }
            return output.isEmpty ? "networksetup: \(process.terminationStatus)" : output
        }.value
    }
}

/// One display as it was captured, with the codes on it.
struct ScreenShot {
    /// In AppKit's global coordinates, points.
    let frame: CGRect
    /// Pixels a point.
    let scale: CGFloat
    let image: CGImage
    var codes: [ScannedCode]

    /// Every display at full resolution without EasyDock's own windows; the
    /// pictures are read in parallel. Screen Recording is needed.
    @MainActor static func captureAll() async -> [ScreenShot] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [] }
        let own = content.applications.filter { $0.processID == getpid() }
        var captured: [(frame: CGRect, scale: CGFloat, image: CGImage)] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.showsCursor = false
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { continue }
            captured.append((screen.frame, screen.backingScaleFactor, image))
        }
        let shots = await withTaskGroup(of: ScreenShot.self) { group in
            for (frame, scale, image) in captured {
                group.addTask { ScreenShot(frame: frame, scale: scale, image: image, codes: CodeReader.read(image)) }
            }
            var shots: [ScreenShot] = []
            for await shot in group { shots.append(shot) }
            return shots
        }
        // Left to right, as the displays are arranged.
        return shots.sorted { ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY) }
    }
}

/// Finder's Services item for pictures and PDFs; the same provider as Quick Convert.
extension ServicesProvider {
    @objc func scanCodes(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        MainActor.assumeIsolated { CodeScanController.shared.scan(files: urls) }
    }
}
