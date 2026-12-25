import AppKit
import EasyDockCore
import Observation
import os

/// Turns a mouse's scrolling around and leaves the trackpad's alone. macOS
/// shows the direction on both the Mouse and the Trackpad page of System
/// Settings, but it is one setting.
@MainActor
final class MouseScrollController {
    static let shared = MouseScrollController()

    nonisolated private let scroll = OSAllocatedUnfairLock(initialState: MouseScroll())
    private var tap: EventTap?

    func start() {
        SettingsViewModel.shared.loadIfNeeded()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MouseScrollController.shared.tap?.revive() }
        }
        trackSettings()
    }

    private func trackSettings() {
        withObservationTracking {
            if SettingsViewModel.shared.settings.mouseScrollReversed && Permissions.shared.accessibility {
                guard tap == nil else { return }
                tap = EventTap([.scrollWheel], at: .cgSessionEventTap, options: .defaultTap) { [self] type, event in
                    guard type == .scrollWheel else { return }
                    let from = Self.describe(event)
                    if scroll.withLock({ $0.isFromMouse(from) }) { Self.turnAround(event) }
                }
            } else {
                tap?.stop()
                tap = nil
            }
        } onChange: {
            Task { @MainActor in MouseScrollController.shared.trackSettings() }
        }
    }

    nonisolated private static func describe(_ event: CGEvent) -> MouseScroll.Event {
        MouseScroll.Event(device: PrivateAPIs.device(of: event),
                          isFromProgram: event.getIntegerValueField(.eventSourceUnixProcessID) != 0,
                          isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                          hasPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0,
                          isMomentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0)
    }

    /// Both ways, as macOS's own setting does. Setting the lines makes macOS
    /// work out the points and the fractions again, more coarsely, so all
    /// are read first and those two are written last.
    nonisolated static func turnAround(_ event: CGEvent) {
        let lines: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2]
        let points: [CGEventField] = [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2]
        let fractions: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2]
        let lineValues = lines.map(event.getIntegerValueField)
        let pointValues = points.map(event.getDoubleValueField)
        let fractionValues = fractions.map(event.getDoubleValueField)
        for (field, value) in zip(lines, lineValues) { event.setIntegerValueField(field, value: -value) }
        for (field, value) in zip(points, pointValues) { event.setDoubleValueField(field, value: -value) }
        for (field, value) in zip(fractions, fractionValues) { event.setDoubleValueField(field, value: -value) }
    }
}
