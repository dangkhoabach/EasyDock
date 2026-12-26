import AppKit
@preconcurrency import AVFoundation
import EasyDockCore
import Observation
import SwiftUI

/// Reads a code held in front of a camera, in a small window: the Mac's
/// own, or an iPhone through Continuity Camera, whose focus reads small
/// printed codes the fixed-focus FaceTime camera can't.
///
/// The camera runs only while the window is open and a code is being looked
/// for, and stops after a minute without one. Frames are read in memory and
/// never kept.
@MainActor
@Observable
final class CameraScanner: NSObject, NSWindowDelegate {
    static let shared = CameraScanner()
    private static let cameraKey = "codeScanCamera"
    private static let idleLimit: TimeInterval = 60

    enum State: Equatable {
        case starting, denied, noCamera, scanning, paused
        case found([ScanResult])
    }

    var state: State = .starting
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var cameraID: String?

    /// Configured, started and stopped on `queue`, as AVFoundation asks;
    /// the preview layer reads it on the main thread. AVCaptureSession is
    /// made for that.
    @ObservationIgnored nonisolated(unsafe) let session = AVCaptureSession()
    @ObservationIgnored private let queue = DispatchQueue(label: "com.dangkhoabach.easydock.camera")
    @ObservationIgnored private let reader = FrameReader()
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var idleTimer: Timer?

    private override init() {
        super.init()
        reader.onCodes = { codes in Task { @MainActor in CameraScanner.shared.found(codes) } }
    }

    func open() {
        StatusBarController.shared.closePanel()
        let window = self.window ?? makeWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        start()
    }

    /// Asks for the camera the first time, then starts looking.
    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            state = .starting
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { CameraScanner.shared.run() } else { CameraScanner.shared.state = .denied }
                }
            }
        default:
            state = .denied
        }
    }

    func choose(_ id: String) {
        guard id != cameraID else { return }
        UserDefaults.standard.set(id, forKey: Self.cameraKey)
        cameraID = id
        run()
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }

    /// The chosen camera, or an iPhone when there is one, or the Mac's own.
    /// An iPhone is listed as an external camera on recent macOS, so it is
    /// told by `isContinuityCamera`, not by its device type.
    private func run() {
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .builtInWideAngleCamera, .external],
                                                   mediaType: .video, position: .unspecified).devices
        let saved = UserDefaults.standard.string(forKey: Self.cameraKey)
        guard let device = cameras.first(where: { $0.uniqueID == saved })
            ?? cameras.first(where: \.isContinuityCamera) ?? cameras.first
        else {
            state = .noCamera
            return
        }
        cameraID = device.uniqueID
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            state = .noCamera
            return
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(reader, queue: queue)

        let session = self.session
        let reader = self.reader
        queue.async {
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.outputs.forEach(session.removeOutput)
            // More pixels for small codes, where the camera has them.
            session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
            if session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            reader.isLooking = true
            if !session.isRunning { session.startRunning() }
        }
        state = .scanning
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: Self.idleLimit, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard CameraScanner.shared.state == .scanning else { return }
                CameraScanner.shared.stop()
                CameraScanner.shared.state = .paused
            }
        }
    }

    private func found(_ codes: [ScannedCode]) {
        guard state == .scanning else { return }
        stop()
        NSSound(named: "Tink")?.play()
        state = .found(CodeScanController.shared.remember(codes))
    }

    private func stop() {
        idleTimer?.invalidate()
        idleTimer = nil
        let session = self.session
        let reader = self.reader
        queue.async {
            reader.isLooking = false
            if session.isRunning { session.stopRunning() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        stop()
        state = .starting
    }

    func makeWindow() -> NSWindow {
        // The default sizing: with .preferredContentSize, content whose height
        // ends in half a point makes the window resize forever, and AppKit
        // ends the app.
        let window = NSWindow(contentViewController: NSHostingController(rootView: CameraRoot()))
        window.styleMask = [.titled, .closable]
        window.title = String(localized: "Scan with Camera", bundle: AppLocale.bundle)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }
}

/// Reads frames on the camera's queue, about seven a second, and reports
/// the first that has a code. Its state is touched only on that queue.
private final class FrameReader: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onCodes: (@Sendable ([ScannedCode]) -> Void)?
    var isLooking = false
    private var last = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isLooking, Date().timeIntervalSince(last) >= 0.15, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = Date()
        let codes = CodeReader.read(CIImage(cvPixelBuffer: buffer))
        guard !codes.isEmpty else { return }
        isLooking = false
        onCodes?(codes)
    }
}

private struct CameraRoot: View {
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        CameraScanView()
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
    }
}

private struct CameraScanView: View {
    private let scanner = CameraScanner.shared

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                CameraPreview(session: scanner.session)
                    .opacity(scanner.state == .scanning || isFound ? 1 : 0.25)
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, dash: [28, 14]))
                    .frame(width: 200, height: 200)
                    .opacity(scanner.state == .scanning ? 1 : 0)
                status
            }
            .frame(width: 400, height: 300)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if scanner.cameras.count > 1 {
                Picker("Camera", selection: Binding(get: { scanner.cameraID ?? "" }, set: { scanner.choose($0) })) {
                    ForEach(scanner.cameras, id: \.uniqueID) { Text(verbatim: $0.localizedName).tag($0.uniqueID) }
                }
                .frame(width: 400)
            }

            if case .found(let results) = scanner.state {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(results) { CodeCard(result: $0) }
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                Button("Scan Again") { scanner.start() }
                    .mainButton()
            } else {
                Text("Hold the code 20 to 40 cm from the camera. An iPhone used as a camera reads small printed codes best.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(width: 400)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    private var isFound: Bool {
        if case .found = scanner.state { true } else { false }
    }

    @ViewBuilder
    private var status: some View {
        switch scanner.state {
        case .starting:
            ProgressView().controlSize(.large).tint(.white)
        case .denied:
            message("EasyDock isn't allowed to use the camera.") {
                Button("Open Privacy Settings") { scanner.openPrivacySettings() }
            }
        case .noCamera:
            message("No camera found. Connect one, or bring your iPhone near to use it as a camera.") {
                Button("Try Again") { scanner.start() }
            }
        case .paused:
            message("Paused after a minute without a code, to save power.") {
                Button("Resume") { scanner.start() }
            }
        case .scanning, .found:
            EmptyView()
        }
    }

    private func message<Actions: View>(_ text: LocalizedStringKey, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 12) {
            Text(text).multilineTextAlignment(.center).foregroundStyle(.white)
            actions()
        }
        .padding(24)
    }
}

/// The camera's picture, as macOS draws it.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
