import AudioToolbox
import CoreAudio
import Foundation
import Testing
@testable import EasyDock

/// Against the real output. It moves the volume of this Mac for a moment
/// and puts it back, so it runs only when asked to
/// (`TEST_RUNNER_EASYDOCK_CHANGE_VOLUME=1`).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EASYDOCK_CHANGE_VOLUME"] == "1"))
struct MasterVolumeTests {
    private static let volume = AudioObjects.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    private static let mute = AudioObjects.address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)

    /// What another app, or the volume keys, would do.
    private func set<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, to value: T, on device: AudioObjectID) {
        var address = address
        var value = value
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    private func read<T: BitwiseCopyable>(_ type: T.Type, _ address: AudioObjectPropertyAddress, on device: AudioObjectID) -> T? {
        AudioObjects.value(type, of: device, address.mSelector, scope: address.mScope)
    }

    /// Lets the listeners' hops to the main actor run.
    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func followsTheOutputAndSetsIt() async throws {
        let device = try #require(AudioObjects.defaultOutputDevice())
        let master = MasterVolume.shared
        master.start()
        try #require(master.level != nil, "the output has no volume macOS can set")
        let level = try #require(read(Float32.self, Self.volume, on: device))
        let muted = read(UInt32.self, Self.mute, on: device)
        defer {
            set(Self.volume, to: level, on: device)
            if let muted { set(Self.mute, to: muted, on: device) }
        }
        #expect(master.deviceName == AudioObjects.string(of: device, kAudioObjectPropertyName))
        #expect(abs(master.level! - level) < 0.01)

        // Changed from outside: the row follows.
        let other: Float32 = level > 0.5 ? 0.25 : 0.75
        set(Self.volume, to: other, on: device)
        try await until { abs((master.level ?? 0) - other) < 0.02 }
        #expect(abs((master.level ?? 0) - other) < 0.02)

        // Changed from the row: the output follows.
        master.setLevel(0.5)
        #expect(abs((read(Float32.self, Self.volume, on: device) ?? 0) - 0.5) < 0.02)

        guard master.canMute else { return }
        set(Self.mute, to: UInt32(1), on: device)
        try await until { master.muted }
        #expect(master.muted)
        // Moving the slider of a muted output unmutes it.
        master.setLevel(0.4)
        #expect(read(UInt32.self, Self.mute, on: device) == 0)
        #expect(!master.muted)
    }
}
