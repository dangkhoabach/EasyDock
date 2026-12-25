import CoreGraphics
import Foundation

/// A tap on the Mac's input that can change what it sees. Every click or
/// scroll waits for such a tap, so it runs on a thread that does nothing
/// else: however busy EasyDock's windows are, the hand never feels it.
final class EventTap: @unchecked Sendable {
    /// Called on the tap's thread. The event goes on its way changed.
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Void

    private let handler: Handler
    nonisolated(unsafe) private let loop: CFRunLoop
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// Nil when macOS refuses, as it does without the Accessibility
    /// permission. `onMainThread` is only for a tap that listens: nothing
    /// waits for that one.
    init?(_ types: [CGEventType], at location: CGEventTapLocation, options: CGEventTapOptions, onMainThread: Bool = false, handler: @escaping Handler) {
        self.handler = handler
        loop = onMainThread ? CFRunLoopGetMain() : Self.inputLoop
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: options, eventsOfInterest: mask,
                                           callback: eventTapCallback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.port = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        self.source = source
        CFRunLoopAddSource(loop, source, .commonModes)
        CFRunLoopWakeUp(loop)
    }

    /// macOS turns off a tap it finds slow, and now and then one that slept
    /// with the Mac.
    func revive() {
        if let port, !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
    }

    /// The tap is taken down on its own thread, after any event it is still
    /// busy with; until then this object has to stay.
    func stop() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            if let source { CFRunLoopRemoveSource(loop, source, .commonModes) }
            CFMachPortInvalidate(port)
            self.port = nil
            source = nil
        }
        CFRunLoopWakeUp(loop)
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
        }
        handler(type, event)
    }

    nonisolated(unsafe) private static let inputLoop: CFRunLoop = {
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var loop: CFRunLoop?
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            // A run loop with nothing in it returns at once.
            RunLoop.current.add(NSMachPort(), forMode: .common)
            ready.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "EasyDock input"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return loop!
    }()
}

private let eventTapCallback: CGEventTapCallBack = { _, type, event, tap in
    if let tap { Unmanaged<EventTap>.fromOpaque(tap).takeUnretainedValue().handle(type, event) }
    return Unmanaged.passUnretained(event)
}
