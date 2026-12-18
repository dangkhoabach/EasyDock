import AppKit
import CoreAudio
import EasyDockCore

/// Reads of Core Audio's objects, each returning `nil` or nothing when the
/// object or the property is not there.
enum AudioObjects {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// A property that is a plain value: a number, an ID, a format.
    static func value<T: BitwiseCopyable>(
        _ type: T.Type, of object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> T? {
        var address = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeTemporaryAllocation(of: T.self, capacity: 1) { buffer in
            guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!) == noErr,
                  size == UInt32(MemoryLayout<T>.size)
            else { return nil }
            return buffer[0]
        }
    }

    static func string(of object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func list(
        of object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func defaultOutputDevice() -> AudioObjectID? {
        value(AudioObjectID.self, of: system, kAudioHardwarePropertyDefaultOutputDevice).flatMap {
            $0 == kAudioObjectUnknown ? nil : $0
        }
    }

    /// Every process macOS has as an audio client, playing or not. Reading
    /// the list needs no permission.
    static func processes() -> [AudioProcess] {
        list(of: system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
            guard let pid = value(pid_t.self, of: object, kAudioProcessPropertyPID) else { return nil }
            let running = value(UInt32.self, of: object, kAudioProcessPropertyIsRunningOutput) ?? 0
            return AudioProcess(objectID: object, pid: pid, isRunningOutput: running != 0)
        }
    }

    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// The bundle ID of a process that is an app with a face of its own, in
    /// the Dock or the menu bar. Helpers and agents are background-only and
    /// are found through the app they belong to.
    static func appBundleID(of pid: pid_t) -> String? {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited else { return nil }
        return app.bundleIdentifier
    }
}
