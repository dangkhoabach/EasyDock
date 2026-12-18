import CoreAudio
import EasyDockCore
import Foundation

/// The path one app's sound takes through EasyDock: a tap that takes the
/// sound of the app's processes off its way to the speakers, and a private
/// device that plays it back at another volume.
///
/// macOS has no setting for the volume of an app. A tap with
/// `mutedWhenTapped` silences what the app sends to the hardware for as
/// long as the tap is read, and only that long: when EasyDock stops, in any
/// way, the app is heard as before. The failure is the app at full volume,
/// never the app silent.
///
/// Used from the main thread; the audio thread sees nothing but `state`.
final class AppVolumeChannel {
    struct Failure: Error {
        let step: String
        let status: OSStatus
    }

    /// What the two threads share: plain memory, since the audio thread may
    /// neither wait for a lock nor allocate. The main thread writes
    /// `target`; the audio thread reads it and owns `current`.
    private struct RenderState {
        var target: Float
        var current: Float
        var step: Float
    }

    let outputDevice: AudioObjectID
    private(set) var processObjects: [UInt32]
    private let state: UnsafeMutablePointer<RenderState>
    private let tapDescription: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    /// The audio thread works in buffers of this many frames, and the
    /// tapped sound is heard two buffers late: 11 ms at 48 kHz.
    private static let bufferFrames: UInt32 = 256

    /// - Parameter startGain: where the gain starts before it moves to
    ///   `gain`: full volume for an app that was playing untouched, or the
    ///   gain of the channel this one replaces.
    init(name: String, processObjects: [UInt32], gain: Float, startGain: Float = 1, outputDevice: AudioObjectID) throws {
        self.outputDevice = outputDevice
        self.processObjects = processObjects
        let sampleRate = AudioObjects.value(Float64.self, of: outputDevice, kAudioDevicePropertyNominalSampleRate) ?? 48000
        state = .allocate(capacity: 1)
        state.initialize(to: RenderState(target: gain, current: startGain, step: AppVolumeRender.rampStep(sampleRate: sampleRate)))
        tapDescription = CATapDescription(stereoMixdownOfProcesses: processObjects)
        tapDescription.uuid = UUID()
        tapDescription.name = name
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .mutedWhenTapped

        guard #available(macOS 14.4, *) else { throw Failure(step: "unsupported", status: kAudioHardwareUnsupportedOperationError) }
        guard let outputUID = AudioObjects.string(of: outputDevice, kAudioDevicePropertyDeviceUID) else {
            throw Failure(step: "output", status: kAudioHardwareBadDeviceError)
        }
        try check(AudioHardwareCreateProcessTap(tapDescription, &tap), "tap")
        // The callback multiplies 32-bit floats, which is what a tap has
        // delivered so far; anything else is left alone rather than guessed at.
        guard let format = AudioObjects.value(AudioStreamBasicDescription.self, of: tap, kAudioTapPropertyFormat),
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32
        else { throw Failure(step: "format", status: kAudioDeviceUnsupportedFormatError) }

        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            // Private: no other app, and no list of devices, shows it.
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            // Started, the device waits for the app's first sound. Nothing
            // runs, and macOS shows no indicator, for an app that is quiet.
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapDescription.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate), "device")
        var frames = Self.bufferFrames
        var bufferAddress = AudioObjects.address(kAudioDevicePropertyBufferFrameSize)
        // A device that refuses this size keeps its own: more delay, nothing else.
        AudioObjectSetPropertyData(aggregate, &bufferAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, nil, Self.renderBlock(state)), "callback")
        try check(AudioDeviceStart(aggregate, procID), "start")
    }

    deinit {
        close()
        // The callback is not called after `close`, but that promise is
        // Core Audio's; the memory is kept a moment longer than it asks.
        nonisolated(unsafe) let state = state
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { state.deallocate() }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw Failure(step: step, status: status) }
    }

    /// The gain at this moment, on its way to the one last set.
    var currentGain: Float { state.pointee.current }

    /// Takes effect within a buffer, as a ramp.
    func setGain(_ gain: Float) {
        state.pointee.target = gain
    }

    /// Gives the running tap a new list of processes, as when a browser
    /// starts another helper. The tap is not built again.
    func setProcesses(_ processObjects: [UInt32]) {
        self.processObjects = processObjects
        guard tap != kAudioObjectUnknown else { return }
        tapDescription.processes = processObjects
        var address = AudioObjects.address(kAudioTapPropertyDescription)
        // The property's value is the description object itself.
        withUnsafePointer(to: tapDescription) { description in
            _ = AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), description)
        }
    }

    /// For an app that went quiet. Once the callback runs it keeps running,
    /// silence in and silence out, with macOS's indicator lit; stopping and
    /// starting puts the device back to waiting for the app's next sound,
    /// which it then catches from the first sample.
    func rest() {
        guard let procID else { return }
        AudioDeviceStop(aggregate, procID)
        AudioDeviceStart(aggregate, procID)
    }

    /// Gives the app back its own way to the speakers. Safe to call twice.
    func close() {
        if let procID {
            AudioDeviceStop(aggregate, procID)
            AudioDeviceDestroyIOProcID(aggregate, procID)
        }
        procID = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// The callback of the audio thread. Made in a function that belongs to
    /// no actor, so the block does not inherit the main actor and trap when
    /// Core Audio calls it; it captures the shared memory and nothing else.
    private static func renderBlock(_ state: UnsafeMutablePointer<RenderState>) -> AudioDeviceIOBlock {
        nonisolated(unsafe) let state = state
        return { _, input, _, output, _ in
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            // The tap's stream comes after the streams of the output
            // device's own inputs, when it has any (a USB headset).
            guard let source = inputs.last, source.mNumberChannels > 0,
                  let samples = source.mData?.assumingMemoryBound(to: Float.self)
            else {
                for buffer in outputs {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                return
            }
            let sourceChannels = Int(source.mNumberChannels)
            let sourceFrames = Int(source.mDataByteSize) / (MemoryLayout<Float>.size * sourceChannels)
            let mixToMono = outputs.count == 1 && outputs[0].mNumberChannels == 1
            let target = state.pointee.target, start = state.pointee.current, step = state.pointee.step
            var end = target
            var firstChannel = 0
            for buffer in outputs {
                let channels = Int(buffer.mNumberChannels)
                guard channels > 0, let data = buffer.mData else { continue }
                let capacity = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                let frames = min(sourceFrames, capacity)
                let destination = data.assumingMemoryBound(to: Float.self)
                end = AppVolumeRender.render(
                    source: samples, sourceChannels: sourceChannels,
                    destination: destination, destinationChannels: channels,
                    firstChannel: firstChannel, mixToMono: mixToMono,
                    frames: frames, gain: start, target: target, step: step
                )
                if frames < capacity {
                    memset(destination + frames * channels, 0, (capacity - frames) * channels * MemoryLayout<Float>.size)
                }
                firstChannel += channels
            }
            state.pointee.current = end
        }
    }
}
