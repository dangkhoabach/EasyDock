import Foundation
import Testing
@testable import EasyDockCore

@Suite struct PinchRecognizerTests {
    /// Fingers in a ring `radius` from `middle`, as a hand sets them down.
    private func hand(_ fingers: Int = 4, radius: Double, middle: (x: Double, y: Double) = (0.5, 0.5)) -> [PinchRecognizer.Finger] {
        (0..<fingers).map { index in
            let angle = Double(index) / Double(fingers) * 2 * .pi + 0.4
            return .init(x: middle.x + cos(angle) * radius / PinchRecognizer.aspect, y: middle.y + sin(angle) * radius)
        }
    }

    /// The gestures told while the hand goes from one radius to another in
    /// `seconds`, a hundred frames a second.
    private func gestures(_ recognizer: inout PinchRecognizer, fingers: Int = 4, from: Double, to: Double, seconds: Double, startingAt start: Double = 0,
                          moving: (x: Double, y: Double) = (0, 0)) -> [PinchRecognizer.Gesture] {
        let frames = max(2, Int(seconds * 100))
        return (0..<frames).compactMap { frame in
            let part = Double(frame) / Double(frames - 1)
            let middle = (x: 0.5 + moving.x * part, y: 0.5 + moving.y * part)
            return recognizer.feed(hand(fingers, radius: from + (to - from) * part, middle: middle), at: start + part * seconds)
        }
    }

    @Test func fingersComingTogetherAreAPinchAndGoingApartASpread() {
        var recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.25, to: 0.1, seconds: 0.3) == [.pinch])
        recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.1, to: 0.25, seconds: 0.3) == [.spread])
        // A thumb and four fingers count as well.
        recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, fingers: 5, from: 0.25, to: 0.1, seconds: 0.3) == [.pinch])
    }

    @Test func aSwipeATapAndAHandAtRestAreNothing() {
        var recognizer = PinchRecognizer()
        // Four fingers across the pad, and up it, closing a little as a hand does.
        #expect(gestures(&recognizer, from: 0.2, to: 0.17, seconds: 0.3, moving: (0.3, 0)).isEmpty)
        recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.2, to: 0.18, seconds: 0.3, moving: (0, 0.35)).isEmpty)
        // Down and up again in one place.
        recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.2, to: 0.2, seconds: 0.08).isEmpty)
        // Lying there, never quite still.
        recognizer = PinchRecognizer()
        for frame in 0..<1000 {
            #expect(recognizer.feed(hand(radius: 0.2 + sin(Double(frame)) * 0.004), at: Double(frame) / 100) == nil)
        }
    }

    @Test func fewerThanFourFingersAreNothing() {
        // Two fingers zoom a picture, three drag a window or look a word up.
        for fingers in 1...3 {
            var recognizer = PinchRecognizer()
            #expect(gestures(&recognizer, fingers: fingers, from: 0.25, to: 0.05, seconds: 0.3).isEmpty)
            #expect(gestures(&recognizer, fingers: fingers, from: 0.05, to: 0.3, seconds: 0.3, startingAt: 1).isEmpty)
        }
        var recognizer = PinchRecognizer()
        #expect(recognizer.feed([], at: 0) == nil)
    }

    @Test func aHandThatDriftsSlowlyIsNothing() {
        var recognizer = PinchRecognizer()
        // The same way a pinch goes, over ten seconds.
        #expect(gestures(&recognizer, from: 0.25, to: 0.1, seconds: 10).isEmpty)
    }

    @Test func oneGestureIsToldOnceUntilTheHandLeaves() {
        var recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.25, to: 0.1, seconds: 0.3) == [.pinch])
        // Still down, and going apart again: the same gesture, not a new one.
        #expect(gestures(&recognizer, from: 0.1, to: 0.3, seconds: 0.3, startingAt: 0.3).isEmpty)
        // The fingers leave one by one.
        #expect(recognizer.feed(hand(3, radius: 0.3), at: 0.61) == nil)
        #expect(recognizer.feed(hand(1, radius: 0.3), at: 0.62) == nil)
        #expect(recognizer.feed([], at: 0.63) == nil)
        #expect(gestures(&recognizer, from: 0.1, to: 0.25, seconds: 0.3, startingAt: 2) == [.spread])
    }

    @Test func twoFingersReadAsOneForAMomentDoNotEndThePinch() {
        var recognizer = PinchRecognizer()
        #expect(gestures(&recognizer, from: 0.25, to: 0.2, seconds: 0.1).isEmpty)
        // Three for a few frames, then four again, closer.
        for frame in 0..<3 {
            #expect(recognizer.feed(hand(3, radius: 0.19), at: 0.1 + Double(frame) / 100) == nil)
        }
        #expect(gestures(&recognizer, from: 0.18, to: 0.1, seconds: 0.1, startingAt: 0.13) == [.pinch])
    }

    @Test func aFifthFingerComingDownStartsTheMeasureAfresh() {
        var recognizer = PinchRecognizer()
        #expect(recognizer.feed(hand(4, radius: 0.12), at: 0) == nil)
        // The palm lands far from the four: farther apart on average, and no spread.
        var five = hand(4, radius: 0.12)
        five.append(.init(x: 0.95, y: 0.05))
        #expect(recognizer.feed(five, at: 0.01) == nil)
        #expect(recognizer.feed(five, at: 0.02) == nil)
    }
}
