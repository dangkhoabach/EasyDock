import AppKit
import EasyDockCore
import Observation
import os

/// Three fingers on the trackpad make a middle click: a press is turned
/// into one, so it can also be held and dragged, and a light tap sends one.
///
/// macOS tells which fingers are on the trackpad through its gesture events,
/// which this only listens to; no finger's place is kept once it has left.
@MainActor
final class MiddleClickController {
    static let shared = MiddleClickController()

    /// The fingers are written on the main thread, a press reads them on the
    /// input thread.
    struct State {
        var touch = ThreeFingerTouch()
        var gesture = MiddleClickGesture.clickOrTap
        /// The app in front keeps its own three fingers.
        var isExcluded = false
        /// macOS presses the button itself for its three-finger drag, and
        /// that press looks like any other.
        var threeFingerDrag = false
        /// The button is down as the middle one, and has to come up as it.
        var isPressing = false
    }

    nonisolated private let state = OSAllocatedUnfairLock(initialState: State())
    private var touches: EventTap?
    private var clicks: EventTap?

    func start() {
        SettingsViewModel.shared.loadIfNeeded()
        let center = NSWorkspace.shared.notificationCenter
        // The switch between apps is also when a change made in System
        // Settings is noticed.
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MiddleClickController.shared.followSurroundings() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                MiddleClickController.shared.touches?.revive()
                MiddleClickController.shared.clicks?.revive()
            }
        }
        trackSettings()
    }

    private func trackSettings() {
        withObservationTracking {
            let settings = SettingsViewModel.shared.settings
            let gesture = settings.middleClickGesture
            state.withLock { $0.gesture = gesture }
            followSurroundings()
            settings.middleClickEnabled && Permissions.shared.accessibility ? install() : remove()
        } onChange: {
            Task { @MainActor in MiddleClickController.shared.trackSettings() }
        }
    }

    private func followSurroundings() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let isExcluded = front.map(SettingsViewModel.shared.settings.middleClickExcludedApps.contains) ?? false
        let threeFingerDrag = TrackpadPreferences.threeFingerDrag
        state.withLock {
            $0.isExcluded = isExcluded
            $0.threeFingerDrag = threeFingerDrag
        }
    }

    private func install() {
        guard clicks == nil else { return }
        // Ahead of every tap of the session, so that the Dock click and the
        // other listeners see the middle button and not the left one.
        clicks = EventTap([.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp],
                          at: .cghidEventTap, options: .defaultTap) { [self] type, event in clicked(type, event) }
        touches = EventTap([.gesture], at: .cgSessionEventTap, options: .listenOnly, onMainThread: true) { [self] type, event in touched(type, event) }
    }

    private func remove() {
        clicks?.stop()
        touches?.stop()
        clicks = nil
        touches = nil
        state.withLock { $0.touch = ThreeFingerTouch() }
    }

    // MARK: - Events

    /// How late a tap may be told and still be sent: after that the pointer
    /// may be over something else.
    nonisolated private static let maxDelay: TimeInterval = 0.3

    /// On the main thread: on any other, AppKit finds no fingers in the event.
    nonisolated private func touched(_ type: CGEventType, _ event: CGEvent) {
        // While the tap was off a hand may have left unseen.
        guard type == .gesture else { return state.withLock { $0.touch = ThreeFingerTouch() } }
        guard let fingers = TrackpadTouches.fingers(in: event) else { return }
        // When the fingers were there, in nanoseconds, not when this was told.
        let time = TimeInterval(event.timestamp) / 1_000_000_000
        let tapped = state.withLock { state in
            state.touch.feed(fingers, at: time) && state.gesture.includesTap && !state.isExcluded
        }
        if tapped, ProcessInfo.processInfo.systemUptime - time <= Self.maxDelay { Self.sendMiddleClick() }
    }

    /// On the input thread.
    nonisolated private func clicked(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .leftMouseDown, .rightMouseDown:
            // Which device pressed is asked only when it can matter.
            let couldBe = state.withLock { state in
                state.touch.spoil()
                return state.touch.fingersDown == 3 && state.gesture.includesClick && !state.isExcluded && !state.threeFingerDrag
            }
            let isMiddle = couldBe && PrivateAPIs.device(of: event) != .mouse
            state.withLock { $0.isPressing = isMiddle }
            if isMiddle { Self.makeMiddle(event, .otherMouseDown) }
        case .leftMouseDragged, .rightMouseDragged:
            if state.withLock({ $0.isPressing }) { Self.makeMiddle(event, .otherMouseDragged) }
        case .leftMouseUp, .rightMouseUp:
            let wasPressing = state.withLock { state in
                defer { state.isPressing = false }
                return state.isPressing
            }
            if wasPressing { Self.makeMiddle(event, .otherMouseUp) }
        default:
            break
        }
    }

    nonisolated static func makeMiddle(_ event: CGEvent, _ type: CGEventType) {
        event.type = type
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.center.rawValue))
    }

    /// At the pointer, with the keys that are held: ⌘ and ⇧ change what a
    /// browser does with it.
    nonisolated private static func sendMiddleClick() {
        guard let here = CGEvent(source: nil)?.location else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: here, mouseButton: .center)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
    }
}

extension CGEventType {
    /// What macOS sends while fingers are on a trackpad. CoreGraphics has no
    /// name for it, AppKit does.
    static let gesture = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue))!
}

enum TrackpadTouches {
    /// The fingers on the trackpad, read on the main thread, without a palm or a thumb that only
    /// rests there. Nil when the event says nothing about fingers: while two
    /// of them scroll, events with none come in between, and the hand is
    /// still there. When it leaves, its fingers are named once more, as ended.
    static func fingers(in event: CGEvent) -> [ThreeFingerTouch.Finger]? {
        guard let event = NSEvent(cgEvent: event), event.type == .gesture else { return nil }
        let touches = event.allTouches()
        guard !touches.isEmpty else { return nil }
        return touches.filter { !$0.phase.isDisjoint(with: .touching) && !$0.isResting }.map {
            .init(id: $0.identity.hash, x: $0.normalizedPosition.x, y: $0.normalizedPosition.y)
        }
    }
}

/// What System Settings has for the trackpad where it meets the middle click.
enum TrackpadPreferences {
    static var threeFingerDrag: Bool { value("TrackpadThreeFingerDrag") != 0 }
    /// "Tap with Three Fingers" for looking up a word.
    static var threeFingerTapLooksUp: Bool { value("TrackpadThreeFingerTapGesture") != 0 }
    /// One setting for the mouse and the trackpad alike.
    static var naturalScrolling: Bool { UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true }

    private static func value(_ key: String) -> Int {
        // System Settings writes the same choice for the built-in trackpad
        // and for a wireless one.
        let domain = "com.apple.AppleMultitouchTrackpad" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain) as? Int ?? 0
    }
}
