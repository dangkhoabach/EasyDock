import AppKit
import EasyDockCore
import Testing
@testable import EasyDock

@MainActor
@Suite struct CameraScannerTests {
    /// Showing what was read makes the window taller, by a height that may
    /// end in half a point. The window has to settle on a size: when it goes
    /// back and forth between two, AppKit ends the app. No camera is used.
    @Test func theWindowSettlesAroundEveryKindOfCode() async throws {
        let scanner = CameraScanner.shared
        let window = scanner.makeWindow()
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { window.close() }

        var resizes = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated { resizes += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        for payload in ["https://example.com/a", "hello", "tel:+1-202-555-0123", "otpauth://totp/Example:me?secret=JBSWY3DPEHPK3PXP&issuer=Example"] {
            scanner.state = .paused
            try await Task.sleep(for: .milliseconds(200))
            let before = window.frame.height
            resizes = 0
            scanner.state = .found([ScanResult(ScannedCode(payload: payload, symbology: "QR", bounds: .zero))])
            try await Task.sleep(for: .milliseconds(300))
            #expect(window.frame.height > before, "\(payload)")
            #expect(resizes < 5, "\(payload)")
        }
    }
}
