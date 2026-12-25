import Foundation

/// How three fingers on the trackpad make a middle click.
public enum MiddleClickGesture: String, Sendable, CaseIterable {
    case clickOrTap
    /// Pressing the trackpad down.
    case click
    /// Touching it lightly.
    case tap

    public var includesClick: Bool { self != .tap }
    public var includesTap: Bool { self != .click }
}

/// Counts the fingers on a trackpad, and tells a tap of three of them from
/// everything else a hand does there. It is given where the fingers are,
/// frame by frame, and keeps where each came down only until the hand has
/// left the pad.
public struct ThreeFingerTouch: Sendable {
    /// A finger on the pad: 0…1 across it and 0…1 up it.
    public struct Finger: Sendable, Equatable {
        public var id: Int
        public var x: Double
        public var y: Double

        public init(id: Int, x: Double, y: Double) {
            self.id = id
            self.x = x
            self.y = y
        }
    }

    /// From the first finger down to the last one up.
    static let maxDuration: TimeInterval = 0.35
    /// How far a finger may slide, as a part of the pad's height: a swipe
    /// between desktops goes several times as far.
    static let maxTravel = 0.06

    /// The fingers on the pad now.
    public private(set) var fingersDown = 0
    private var startedAt: TimeInterval?
    private var spots: [Int: Finger] = [:]
    private var hadThree = false
    private var spoilt = false

    public init() {}

    /// The fingers touching the pad at `time`, in seconds. True once, as the
    /// last finger of a three-finger tap leaves.
    public mutating func feed(_ fingers: [Finger], at time: TimeInterval) -> Bool {
        fingersDown = fingers.count
        guard !fingers.isEmpty else {
            defer { self = ThreeFingerTouch() }
            guard let startedAt else { return false }
            return hadThree && !spoilt && time - startedAt <= Self.maxDuration
        }
        if startedAt == nil { startedAt = time }
        for finger in fingers {
            if let spot = spots[finger.id] {
                if hypot((finger.x - spot.x) * PinchRecognizer.aspect, finger.y - spot.y) > Self.maxTravel { spoilt = true }
            } else {
                spots[finger.id] = finger
            }
        }
        // Three fingers, the same three: a fourth, or one that lifts and
        // comes down again, is some other gesture.
        if spots.count > 3 { spoilt = true }
        if fingers.count == 3 { hadThree = true }
        return false
    }

    /// The pad was pressed down, or something scrolled: whatever the hand
    /// does until it leaves is no tap.
    public mutating func spoil() {
        if startedAt != nil { spoilt = true }
    }
}
