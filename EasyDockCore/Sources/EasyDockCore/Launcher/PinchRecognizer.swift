import Foundation

/// Tells a pinch of a thumb and three fingers, and the spread that undoes
/// it, from everything else a hand does on a trackpad. It is given where the
/// fingers are, frame by frame, and keeps only how far apart they were when
/// the hand came down.
public struct PinchRecognizer: Sendable {
    public enum Gesture: Sendable, Equatable {
        /// The fingers came together.
        case pinch
        /// The fingers went apart.
        case spread
    }

    /// A finger on the pad: 0…1 across it and 0…1 up it.
    public struct Finger: Sendable, Equatable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// A pad is about half again as wide as it is high, and a distance
    /// across it counts for that much more.
    static let aspect = 1.5
    /// How much closer the fingers have to come, and how much farther apart.
    static let pinchRatio = 0.7
    static let spreadRatio = 1.4
    /// A gesture is made in one go. A hand that rests on the pad and drifts
    /// is measured afresh after this long.
    static let window: TimeInterval = 1.5

    private var start: (apart: Double, fingers: Int, time: TimeInterval)?
    private var told = false

    public init() {}

    /// The fingers touching the pad at `time`, in seconds. A gesture is
    /// told once, and the next one only after the hand has left the pad.
    public mutating func feed(_ fingers: [Finger], at time: TimeInterval) -> Gesture? {
        guard fingers.count >= 4 else {
            // Two fingers that meet are read as one for a moment, so three
            // still are the same hand. Fewer, and it has left.
            if fingers.count < 3 {
                start = nil
                told = false
            }
            return nil
        }
        guard !told else { return nil }
        let apart = Self.apart(fingers)
        guard let start, start.fingers == fingers.count, time - start.time <= Self.window, start.apart > 0 else {
            self.start = (apart, fingers.count, time)
            return nil
        }
        let ratio = apart / start.apart
        guard ratio <= Self.pinchRatio || ratio >= Self.spreadRatio else { return nil }
        told = true
        return ratio < 1 ? .pinch : .spread
    }

    /// How far the fingers are from their middle, on average. Moving the
    /// whole hand, as a swipe does, leaves it as it was.
    static func apart(_ fingers: [Finger]) -> Double {
        let count = Double(fingers.count)
        let middleX = fingers.reduce(0) { $0 + $1.x } / count
        let middleY = fingers.reduce(0) { $0 + $1.y } / count
        return fingers.reduce(0) { $0 + hypot(($1.x - middleX) * aspect, $1.y - middleY) } / count
    }
}
