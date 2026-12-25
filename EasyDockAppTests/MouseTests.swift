import AppKit
import EasyDockCore
import Testing
@testable import EasyDock

@MainActor
@Suite struct MouseTests {
    /// What an app is told, not only the fields of the event.
    @Test func aWheelTurnedAroundScrollsTheOtherWayByAsMuch() throws {
        for unit in [CGScrollEventUnit.line, .pixel] {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0))
            let before = try #require(NSEvent(cgEvent: event))
            let was = (before.scrollingDeltaY, before.scrollingDeltaX, before.deltaY, before.hasPreciseScrollingDeltas)
            #expect(was.0 != 0 && was.1 != 0)
            MouseScrollController.turnAround(event)
            let after = try #require(NSEvent(cgEvent: event))
            #expect(after.scrollingDeltaY == -was.0)
            #expect(after.scrollingDeltaX == -was.1)
            #expect(after.deltaY == -was.2)
            #expect(after.hasPreciseScrollingDeltas == was.3)
        }
    }

    /// A slow notch is less than a line: the fraction must not be lost.
    @Test func theFractionOfALineSurvives() throws {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0.1)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 1)
        let fraction = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        MouseScrollController.turnAround(event)
        #expect(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == -fraction)
        #expect(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) == -1)
    }

    @Test func aPressBecomesTheMiddleButtonWhereItWasWithItsKeys() throws {
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: CGPoint(x: 40, y: 60), mouseButton: .left))
        event.flags = .maskCommand
        MiddleClickController.makeMiddle(event, .otherMouseDown)
        let seen = try #require(NSEvent(cgEvent: event))
        #expect(seen.type == .otherMouseDown && seen.buttonNumber == 2)
        #expect(seen.modifierFlags.contains(.command))
        #expect(event.location == CGPoint(x: 40, y: 60))
    }

    @Test func anEventAProgramMadeNamesNoDevice() throws {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        #expect(PrivateAPIs.device(of: event) == nil)
        #expect(TrackpadTouches.fingers(in: event) == nil)
    }

    /// The real panel, off the screen: the middle button closes the tile
    /// under it, and the left one still picks.
    @Test func theMiddleButtonReachesTheTileUnderItAndTheLeftOneStillPicks() throws {
        let state = SwitcherState.shared
        defer { state.items = [] }
        state.items = (1...3).map { SwitcherItem(kind: .window(UInt32($0)), pid: 1, title: "Window \($0)", isOnActiveSpace: true) }
        var closed: [Int] = []
        let panel = SwitcherPanel(onPick: { _ in }, onClose: { closed.append($0) })
        let size = NSSize(width: 3 * SwitcherPanel.tileSize.width + 2 * SwitcherPanel.spacing + 2 * SwitcherPanel.padding,
                          height: SwitcherPanel.tileSize.height + 2 * SwitcherPanel.padding)
        panel.setContentSize(size)
        panel.contentView?.layoutSubtreeIfNeeded()
        let second = NSPoint(x: SwitcherPanel.padding + 1.5 * SwitcherPanel.tileSize.width + SwitcherPanel.spacing, y: size.height / 2)

        func send(_ type: NSEvent.EventType, _ button: CGMouseButton) throws -> NSView? {
            let raw = try #require(NSEvent.mouseEvent(with: type, location: second, modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber,
                                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)?.cgEvent)
            raw.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
            let event = try #require(NSEvent(cgEvent: raw))
            NSApp.postEvent(event, atStart: true)
            _ = NSApp.nextEvent(matching: .any, until: .now, inMode: .default, dequeue: true)
            let view = panel.contentView?.hitTest(second)
            if type == .otherMouseUp { view?.otherMouseUp(with: event) }
            return view
        }
        let left = try send(.leftMouseDown, .left)
        #expect(left != nil && !(left is MiddleClickArea.Area))
        #expect(try send(.otherMouseDown, .center) is MiddleClickArea.Area)
        _ = try send(.otherMouseUp, .center)
        #expect(closed == [1])
    }
}
