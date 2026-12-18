/// The arithmetic of the audio callback: copy what an app played into the
/// output, quieter. Kept here, away from Core Audio, so it can be tested;
/// `@inlinable` so the callback pays for no call across modules.
///
/// Nothing in it allocates, locks or calls into the runtime, which is what
/// code on the audio thread has to promise.
public enum AppVolumeRender {
    /// The change of gain per frame that takes 20 ms from silence to full
    /// volume. A gain that jumps is heard as a click.
    public static func rampStep(sampleRate: Double) -> Float {
        Float(1 / (0.02 * max(sampleRate, 8000)))
    }

    /// Writes `frames` frames of one output buffer from the interleaved
    /// samples of the tap, while the gain moves from `gain` toward `target`
    /// by `step` a frame. Returns the gain after the last frame.
    ///
    /// - Parameters:
    ///   - firstChannel: which channel of the output this buffer starts
    ///     with. A device with one buffer per channel calls this once per
    ///     buffer, each time from the same `gain`.
    ///   - mixToMono: the output has a single channel in all, as a
    ///     Bluetooth headset has while its microphone is in use: it gets
    ///     the mean of the source's channels instead of the left one.
    @inlinable
    public static func render(
        source: UnsafePointer<Float>,
        sourceChannels: Int,
        destination: UnsafeMutablePointer<Float>,
        destinationChannels: Int,
        firstChannel: Int,
        mixToMono: Bool,
        frames: Int,
        gain: Float,
        target: Float,
        step: Float
    ) -> Float {
        var gain = gain
        guard sourceChannels > 0, destinationChannels > 0 else { return target }
        for frame in 0..<frames {
            if gain < target {
                gain = min(target, gain + step)
            } else if gain > target {
                gain = max(target, gain - step)
            }
            let sourceBase = frame * sourceChannels
            let destinationBase = frame * destinationChannels
            if mixToMono {
                var sum: Float = 0
                for channel in 0..<sourceChannels { sum += source[sourceBase + channel] }
                destination[destinationBase] = sum / Float(sourceChannels) * gain
                continue
            }
            for channel in 0..<destinationChannels {
                let outputChannel = firstChannel + channel
                if outputChannel < sourceChannels {
                    destination[destinationBase + channel] = source[sourceBase + outputChannel] * gain
                } else if sourceChannels == 1, outputChannel < 2 {
                    // A mono source goes to both front speakers.
                    destination[destinationBase + channel] = source[sourceBase] * gain
                } else {
                    // The tap is a stereo mix: the other speakers of a
                    // surround output stay silent.
                    destination[destinationBase + channel] = 0
                }
            }
        }
        return gain
    }
}
