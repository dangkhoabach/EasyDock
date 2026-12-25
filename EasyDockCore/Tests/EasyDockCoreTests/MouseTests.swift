import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ThreeFingerTouchTests {
    private func hand(_ count: Int, movedBy slide: Double = 0) -> [ThreeFingerTouch.Finger] {
        (0..<count).map { .init(id: $0, x: 0.3 + Double($0) * 0.1, y: 0.5 + slide) }
    }

    /// Feeds frames given as (seconds, fingers) and says how many taps came out.
    private func taps(_ frames: [(TimeInterval, [ThreeFingerTouch.Finger])]) -> Int {
        var touch = ThreeFingerTouch()
        return frames.reduce(0) { $0 + (touch.feed($1.1, at: $1.0) ? 1 : 0) }
    }

    @Test func threeFingersDownAndUpAreATap() {
        #expect(taps([(0, hand(3)), (0.1, hand(3)), (0.15, [])]) == 1)
        // Fingers never land or leave at the same instant.
        #expect(taps([(0, hand(1)), (0.02, hand(2)), (0.04, hand(3)), (0.12, hand(3, movedBy: 0.01)), (0.14, hand(2)), (0.16, [])]) == 1)
    }

    @Test func otherTouchesAreNoTap() {
        #expect(taps([(0, hand(2)), (0.1, [])]) == 0)
        #expect(taps([(0, hand(3)), (0.05, hand(4)), (0.1, [])]) == 0)
        // Resting on the pad.
        #expect(taps([(0, hand(3)), (0.5, [])]) == 0)
        // A quick swipe between desktops.
        #expect(taps([(0, hand(3)), (0.1, hand(3, movedBy: 0.2)), (0.15, [])]) == 0)
        // There and back.
        #expect(taps([(0, hand(3)), (0.1, hand(3, movedBy: 0.2)), (0.15, hand(3)), (0.2, [])]) == 0)
        #expect(taps([(0, [])]) == 0)
    }

    @Test func aHandThatClicksOrScrollsMakesNoTapUntilItHasLeft() {
        var touch = ThreeFingerTouch()
        _ = touch.feed(hand(3), at: 0)
        touch.spoil()
        let first = touch.feed([], at: 0.1)
        #expect(!first)
        // The next hand starts clean, and a click made with no hand on the
        // pad, with a mouse, spoils nothing.
        touch.spoil()
        _ = touch.feed(hand(3), at: 1)
        #expect(touch.fingersDown == 3)
        let second = touch.feed([], at: 1.1)
        #expect(second)
        #expect(touch.fingersDown == 0)
    }

    @Test func eachGestureSaysWhatItListensTo() {
        #expect(MiddleClickGesture.allCases.map(\.includesClick) == [true, true, false])
        #expect(MiddleClickGesture.allCases.map(\.includesTap) == [true, false, true])
    }
}

@Suite struct MouseScrollTests {
    /// What each event, in turn, is taken for.
    private func mouse(_ events: MouseScroll.Event...) -> [Bool] {
        var scroll = MouseScroll()
        return events.map { scroll.isFromMouse($0) }
    }

    private func event(_ device: PointingDevice?, program: Bool = false, continuous: Bool = true, phase: Bool = true, momentum: Bool = false) -> MouseScroll.Event {
        .init(device: device, isFromProgram: program, isContinuous: continuous, hasPhase: phase, isMomentum: momentum)
    }

    @Test func aWheelIsAMouseWhateverItIsCalled() {
        #expect(mouse(event(.mouse, continuous: false, phase: false), event(nil, continuous: false, phase: false)) == [true, true])
        // A wheel smoothed by the mouse itself.
        #expect(mouse(event(nil, phase: false)) == [true])
    }

    @Test func aMagicMouseIsToldFromATrackpadAndItsRollFollows() {
        let roll = event(nil, phase: false, momentum: true)
        #expect(mouse(event(.mouse), roll, event(.trackpad), roll) == [true, true, false, false])
        // With no name to go by, a gesture is taken for a trackpad's.
        #expect(mouse(event(nil), roll) == [false, false])
    }

    @Test func whatAProgramScrollsIsLeftAlone() {
        #expect(mouse(event(nil, program: true, continuous: false, phase: false), event(.mouse, program: true)) == [false, false])
    }
}

@Suite struct NewWindowCommandTests {
    private func item(_ title: String, _ key: String = "", _ modifiers: Int = 0, id: String = "") -> NewWindowCommand.Item {
        .init(title: title, identifier: id, key: key, modifiers: modifiers)
    }

    @Test func commandNWinsWhenItOpensAWindow() {
        #expect(NewWindowCommand.index(in: [item("New Tab", "T"), item("New Window", "N"), item("New Private Window", "N", 1)]) == 1)
        #expect(NewWindowCommand.index(in: [item("New Finder Window", "N"), item("New Folder", "N", 1)]) == 0)
        #expect(NewWindowCommand.index(in: [item("Cửa sổ mới", "n"), item("Cửa sổ riêng tư mới", "N", 1)]) == 0)
        #expect(NewWindowCommand.index(in: [item("Neues Fenster", "N")]) == 0)
        #expect(NewWindowCommand.index(in: [item("新規ウインドウ", "N")]) == 0)
    }

    @Test func anEditorKeepsItsNewWindowOnAnotherKey() {
        #expect(NewWindowCommand.index(in: [item("New Text File", "N"), item("New File…", "N", 6), item("New Window", "N", 1), item("New Window with Profile")]) == 2)
        #expect(NewWindowCommand.index(in: [item("New Private Window", "N", 1), item("New Window", "N", 2)]) == 1)
    }

    @Test func aNewNoteIsNoNewWindowButANewDocumentIs() {
        #expect(NewWindowCommand.index(in: [item("New Note", "N"), item("New Folder", "N", 1)]) == nil)
        #expect(NewWindowCommand.index(in: [item("New", "N", id: "newDocument:"), item("Open…", "O")]) == 0)
        #expect(NewWindowCommand.index(in: []) == nil)
    }
}
