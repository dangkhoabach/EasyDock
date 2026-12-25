import AppKit
import EasyDockCore
import os

/// Watches the trackpads for a pinch of a thumb and three fingers, which
/// opened the grid macOS had, and for the spread that closed it. macOS gives
/// an app no documented way to see a gesture made while another app is in
/// front, so this reads the fingers themselves. It does so only while its
/// switch in Settings is on, and keeps nothing of what it reads but how far
/// apart the fingers were when the hand came down.
@MainActor
final class TrackpadPinch {
    static let shared = TrackpadPinch()

    var onGesture: (PinchRecognizer.Gesture) -> Void = { _ in }
    private var trackpads: [AnyObject] = []
    private var wake: NSObjectProtocol?
    fileprivate nonisolated static let recognizer = OSAllocatedUnfairLock(initialState: PinchRecognizer())

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn {
                start()
                // A trackpad stops telling after a sleep, and one may have
                // been connected or taken away meanwhile.
                wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.stop()
                        self?.start()
                    }
                }
            } else {
                stop()
                wake.map(NSWorkspace.shared.notificationCenter.removeObserver)
                wake = nil
            }
        }
    }

    private func start() {
        Self.recognizer.withLock { $0 = PinchRecognizer() }
        trackpads = PrivateAPIs.startTrackpads(frame)
    }

    private func stop() {
        PrivateAPIs.stopTrackpads(trackpads, frame)
        trackpads = []
    }
}

/// Called on a thread of the trackpad's, some hundred times a second while
/// anything touches it, and not at all otherwise.
private let frame: PrivateAPIs.TrackpadFrame = { _, touches, count, time, _ in
    let fingers = count >= 3 ? touches.map { PrivateAPIs.fingersDown($0, count: Int(count)) } ?? [] : []
    if let gesture = TrackpadPinch.recognizer.withLock({ $0.feed(fingers, at: time) }) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // A frame may still be on its way when the switch goes off.
                if TrackpadPinch.shared.isOn { TrackpadPinch.shared.onGesture(gesture) }
            }
        }
    }
    return 0
}
