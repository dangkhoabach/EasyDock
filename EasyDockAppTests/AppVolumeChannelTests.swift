import CoreAudio
import Foundation
import Testing
@testable import EasyDock

/// Against the real Core Audio, on a quiet tone that `afplay` plays for a
/// few seconds. It is heard, so it runs only when asked to
/// (`TEST_RUNNER_EASYDOCK_PLAY_SOUND=1`), and it needs the System Audio
/// Recording permission, which it asks for the first time.
///
/// The gain a channel is at moves only in its audio callback. That it
/// arrives where it was sent is what shows the callback running on the
/// tone's sound; that it stays put shows the callback at rest.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EASYDOCK_PLAY_SOUND"] == "1"))
struct AppVolumeChannelTests {
    /// A process that plays, and its Core Audio object once it does.
    private final class Tone {
        private let process = Process()
        private let file: URL

        init() throws {
            file = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-tone-\(UUID().uuidString).wav")
            try Self.wave(seconds: 8).write(to: file)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            process.arguments = [file.path]
            try process.run()
        }

        func stop() {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
            try? FileManager.default.removeItem(at: file)
        }

        /// The object of the process, once macOS says it is playing.
        func playingObject() async throws -> AudioObjectID? {
            for _ in 0..<300 {
                var address = AudioObjects.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
                var pid = process.processIdentifier
                var object = AudioObjectID(kAudioObjectUnknown)
                var size = UInt32(MemoryLayout<AudioObjectID>.size)
                AudioObjectGetPropertyData(AudioObjects.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
                if object != kAudioObjectUnknown,
                   AudioObjects.value(UInt32.self, of: object, kAudioProcessPropertyIsRunningOutput) == 1 {
                    return object
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }

        /// A 440 Hz sine at a twentieth of full scale: 16-bit mono WAV.
        private static func wave(seconds: Int) -> Data {
            let rate = 48000, count = rate * seconds
            var data = Data()
            func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + count * 2))
            data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
            append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
            data.append(contentsOf: Array("data".utf8)); append(UInt32(count * 2))
            for index in 0..<count {
                append(Int16(sin(Double(index) * 2 * .pi * 440 / Double(rate)) * 0.05 * 32767))
            }
            return data
        }
    }

    private func granted() async -> Bool {
        if PrivateAPIs.audioCaptureAccess() == .undetermined {
            await withCheckedContinuation { continuation in
                if !PrivateAPIs.requestAudioCapture({ _ in continuation.resume() }) { continuation.resume() }
            }
        }
        return PrivateAPIs.audioCaptureAccess() == .granted
    }

    private func pause(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    @Test func aChannelFollowsItsGainRestsWithAQuietAppAndWakesWithItsNextSound() async throws {
        try #require(await granted(), "needs the System Audio Recording permission")
        let output = try #require(AudioObjects.defaultOutputDevice())
        let tone = try Tone()
        defer { tone.stop() }
        let object = try #require(try await tone.playingObject())

        let channel = try AppVolumeChannel(name: "EasyDock test", processObjects: [object], gain: 0.25, outputDevice: output)
        defer { channel.close() }
        try await pause(500)
        #expect(channel.currentGain == 0.25)
        channel.setGain(0)
        try await pause(300)
        #expect(channel.currentGain == 0)

        // The app goes quiet: at rest the callback does not run, so a new
        // gain waits.
        tone.stop()
        try await pause(300)
        channel.rest()
        channel.setGain(0.5)
        try await pause(500)
        #expect(channel.currentGain == 0)

        // Another process of the app plays: the tap takes it without being
        // built again, and the channel wakes by itself.
        let second = try Tone()
        defer { second.stop() }
        let secondObject = try #require(try await second.playingObject())
        channel.setProcesses([secondObject])
        try await pause(700)
        #expect(channel.currentGain == 0.5)

        channel.close()
        channel.close()
    }

    @Test func aProcessThatDoesNotExistIsAFailureNotASilentChannel() throws {
        let output = try #require(AudioObjects.defaultOutputDevice())
        #expect(throws: AppVolumeChannel.Failure.self) {
            _ = try AppVolumeChannel(name: "EasyDock test", processObjects: [0xFFFF_FFF0], gain: 0.5, outputDevice: output)
        }
    }
}
