import AudioToolbox
import CoreAudio
import Observation

/// The volume of the output macOS plays to, the one the volume keys set.
/// It needs no permission and is not touched by App Volume's pause.
@MainActor
@Observable
final class MasterVolume {
    static let shared = MasterVolume()

    /// The output's name; nil when there is no output.
    private(set) var deviceName: String?
    /// nil when the output has no volume macOS can set, as with many
    /// displays over HDMI.
    private(set) var level: Float?
    private(set) var muted = false
    private(set) var canMute = false

    @ObservationIgnored private var device: AudioObjectID?
    @ObservationIgnored private var listenedDevices: Set<AudioObjectID> = []
    @ObservationIgnored private var started = false

    private static let volume = AudioObjects.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    private static let mute = AudioObjects.address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)

    private init() {}

    /// Starts following the output; called each time the list is shown.
    func start() {
        guard !started else { return }
        started = true
        var address = AudioObjects.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjects.system, &address, .main, Self.changed())
        // coreaudiod started again: the listeners on the devices are gone.
        address = AudioObjects.address(kAudioHardwarePropertyServiceRestarted)
        AudioObjectAddPropertyListenerBlock(AudioObjects.system, &address, .main) { _, _ in
            Task { @MainActor in
                MasterVolume.shared.listenedDevices = []
                MasterVolume.shared.refresh()
            }
        }
        refresh()
    }

    func setLevel(_ level: Float) {
        guard let device else { return }
        var address = Self.volume
        var value = Float32(min(max(level, 0), 1))
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        // Moving the slider of a muted output is asking to hear it.
        if muted { setMuted(false) }
        refresh()
    }

    func setMuted(_ muted: Bool) {
        guard let device, canMute else { return }
        var address = Self.mute
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        refresh()
    }

    private func refresh() {
        device = AudioObjects.defaultOutputDevice()
        guard let device else {
            (deviceName, level, muted, canMute) = (nil, nil, false, false)
            return
        }
        if listenedDevices.insert(device).inserted {
            for var address in [Self.volume, Self.mute] {
                AudioObjectAddPropertyListenerBlock(device, &address, .main, Self.changed())
            }
        }
        deviceName = AudioObjects.string(of: device, kAudioObjectPropertyName)
        level = Self.isSettable(device, Self.volume)
            ? AudioObjects.value(Float32.self, of: device, Self.volume.mSelector, scope: kAudioDevicePropertyScopeOutput)
            : nil
        canMute = Self.isSettable(device, Self.mute)
        muted = canMute && (AudioObjects.value(UInt32.self, of: device, Self.mute.mSelector, scope: kAudioDevicePropertyScopeOutput) ?? 0) != 0
    }

    private static func isSettable(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address)
            && AudioObjectIsPropertySettable(device, &address, &settable) == noErr
            && settable.boolValue
    }

    /// Made outside the main actor's isolation because Core Audio owns the
    /// call; it hops to the main actor itself.
    private nonisolated static func changed() -> AudioObjectPropertyListenerBlock {
        { _, _ in Task { @MainActor in MasterVolume.shared.refresh() } }
    }
}
