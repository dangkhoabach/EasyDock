/// What a scroll came from, as far as macOS says.
public enum PointingDevice: Sendable, Equatable {
    case mouse
    case trackpad
}

/// Tells the scrolling of a mouse from a trackpad's, so that only the
/// mouse's is turned around.
public struct MouseScroll: Sendable {
    /// One scroll event.
    public struct Event: Sendable {
        /// The device macOS names, nil when it names none.
        public var device: PointingDevice?
        /// Sent by a program instead of a device: a browser extension's
        /// keys, a remote desktop. It already goes the way it was meant to.
        public var isFromProgram: Bool
        /// Moves by points, as a finger does, and not by the notches of a wheel.
        public var isContinuous: Bool
        /// Part of a gesture, with a beginning and an end.
        public var hasPhase: Bool
        /// Still rolling after the fingers left.
        public var isMomentum: Bool

        public init(device: PointingDevice?, isFromProgram: Bool, isContinuous: Bool, hasPhase: Bool, isMomentum: Bool) {
            self.device = device
            self.isFromProgram = isFromProgram
            self.isContinuous = isContinuous
            self.hasPhase = hasPhase
            self.isMomentum = isMomentum
        }
    }

    private var gestureIsMouse = false

    public init() {}

    public mutating func isFromMouse(_ event: Event) -> Bool {
        guard !event.isFromProgram else { return false }
        // The roll goes the way the fingers sent it, whatever it says about itself.
        if event.isMomentum { return gestureIsMouse }
        // Only a wheel moves by notches; of the devices with a gesture, a
        // Magic Mouse is told from a trackpad by its name alone.
        let isMouse = !event.isContinuous || (event.device.map { $0 == .mouse } ?? !event.hasPhase)
        if event.hasPhase { gestureIsMouse = isMouse }
        return isMouse
    }
}
