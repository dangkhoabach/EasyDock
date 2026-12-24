import AppKit
import ApplicationServices
import EasyDockCore
import Observation
import ScreenCaptureKit

/// The privacy grants EasyDock's features need. They are given in System
/// Settings while EasyDock is in the background, so they are read again each
/// time the app becomes active, and every two seconds while one of the two
/// that every user needs is missing — otherwise a feature allowed from System
/// Settings stayed off until EasyDock was next brought forward.
@MainActor
@Observable
final class Permissions {
    static let shared = Permissions()

    /// How far EasyDock may control other apps. From macOS 27.3 the user
    /// can allow it for some apps only.
    private(set) var control = Permissions.controlGrant()
    /// Dock clicks, window switching, snapping and pasting from the
    /// clipboard history: they act on whichever app is in front, so only a
    /// grant for the whole Mac counts.
    var accessibility: Bool { control.turnsWindowFeaturesOn }
    /// Window thumbnails in the switcher.
    private(set) var screenRecording = CGPreflightScreenCaptureAccess()

    /// Reading the sound of other apps, which only App Volume needs. Not
    /// part of `allGranted`: nobody who leaves that feature alone should be
    /// told a permission is missing. `nil` when macOS no longer says.
    private(set) var systemAudio = PrivateAPIs.audioCaptureAccess()

    var allGranted: Bool { accessibility && screenRecording }

    private var poll: Timer?

    private init() {
        updatePolling()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { Permissions.shared.refresh() }
        }
    }

    func refresh() {
        let control = Permissions.controlGrant(), screenRecording = CGPreflightScreenCaptureAccess()
        if control != self.control { self.control = control }
        if screenRecording != self.screenRecording { self.screenRecording = screenRecording }
        let systemAudio = PrivateAPIs.audioCaptureAccess()
        if systemAudio != self.systemAudio { self.systemAudio = systemAudio }
        updatePolling()
    }

    private func updatePolling() {
        if allGranted {
            poll?.invalidate()
            poll = nil
        } else if poll == nil {
            poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated { Permissions.shared.refresh() }
            }
            poll?.tolerance = 1
        }
    }

    /// What macOS says now. `AXIsProcessTrusted` is true as soon as one app
    /// is allowed, so from 27.3 the whole Mac is asked about as well.
    static func controlGrant() -> ControlGrant {
        let trusted = AXIsProcessTrusted()
        guard trusted, let wholeMac = wholeMacOptions else { return ControlGrant(trusted: trusted, trustedForAllApps: nil) }
        return ControlGrant(trusted: true, trustedForAllApps: AXIsProcessTrustedWithOptions(wholeMac as CFDictionary))
    }

    /// The options that ask about every app, which macOS 27.3 added: nil on
    /// an older macOS. Looked up by name while running, so this builds with
    /// an older SDK too.
    private static let wholeMacOptions: [String: Any]? = {
        func constant(_ name: String) -> String? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?.assumingMemoryBound(to: CFString?.self).pointee as String?
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let allApps = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [key: allApps]
    }()

    /// Up to macOS 27.2 the request shows a prompt and lists EasyDock under
    /// Accessibility, where it has to be switched on; macOS shows the prompt
    /// only once, so the pane is opened as well. From 27.3 macOS shows
    /// nothing: the request only puts EasyDock under Recently Requested in
    /// the menu of the pane's + button, and only when the pane loads after
    /// it, so the pane opens a moment later.
    func requestAccessibility() {
        // The value of `kAXTrustedCheckOptionPrompt`, a C global that Swift 6
        // refuses to read outside a single isolation domain.
        var options: [String: Any] = ["AXTrustedCheckOptionPrompt": true]
        options.merge(Self.wholeMacOptions ?? [:]) { first, _ in first }
        guard !AXIsProcessTrustedWithOptions(options as CFDictionary) else { return refresh() }
        let delay = ControlPermission.settingsDelay(on: ProcessInfo.processInfo.operatingSystemVersion)
        Task {
            try? await Task.sleep(for: .seconds(delay))
            openPrivacyPane("Privacy_Accessibility")
        }
    }

    /// On macOS 27 `CGRequestScreenCaptureAccess` alone did not add EasyDock
    /// to the Screen Recording list; asking ScreenCaptureKit for the shareable
    /// content does, so the pane opens only after that call returns.
    func requestScreenRecording() {
        guard !CGRequestScreenCaptureAccess() else { return refresh() }
        Task {
            _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            openPrivacyPane("Privacy_ScreenCapture")
        }
    }

    /// macOS asks once. After a refusal the switch is in System Settings,
    /// under Screen & System Audio Recording, and a change made there
    /// reaches EasyDock only when it is opened again.
    func requestSystemAudio() {
        let asked = systemAudio == .undetermined && PrivateAPIs.requestAudioCapture { _ in
            Task { @MainActor in Permissions.shared.refresh() }
        }
        if !asked { openPrivacyPane("Privacy_ScreenCapture") }
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
