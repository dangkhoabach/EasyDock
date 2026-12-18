import Testing
@testable import EasyDockCore

@Suite struct AppVolumeRenderTests {
    /// Renders an interleaved source into one interleaved buffer.
    private func render(
        _ source: [Float], sourceChannels: Int, destinationChannels: Int, firstChannel: Int = 0, mixToMono: Bool = false,
        gain: Float, target: Float, step: Float
    ) -> (output: [Float], gain: Float) {
        let frames = source.count / sourceChannels
        var output = [Float](repeating: 9, count: frames * destinationChannels)
        let last = source.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { out in
                AppVolumeRender.render(
                    source: input.baseAddress!, sourceChannels: sourceChannels,
                    destination: out.baseAddress!, destinationChannels: destinationChannels,
                    firstChannel: firstChannel, mixToMono: mixToMono,
                    frames: frames, gain: gain, target: target, step: step
                )
            }
        }
        return (output, last)
    }

    @Test func aSteadyGainScalesEverySample() {
        let result = render([1, -1, 0.5, -0.5], sourceChannels: 2, destinationChannels: 2, gain: 0.5, target: 0.5, step: 0.1)
        #expect(result.output == [0.5, -0.5, 0.25, -0.25])
        #expect(result.gain == 0.5)
    }

    @Test func fullGainCopiesTheSourceUnchanged() {
        let source: [Float] = [0.1, -0.2, 0.3, -0.4]
        #expect(render(source, sourceChannels: 2, destinationChannels: 2, gain: 1, target: 1, step: 0.1).output == source)
    }

    @Test func theGainMovesOneStepAFrameAndStopsAtTheTarget() {
        let source = [Float](repeating: 1, count: 6)
        let down = render(source, sourceChannels: 1, destinationChannels: 1, gain: 1, target: 0.5, step: 0.25)
        #expect(down.output == [0.75, 0.5, 0.5, 0.5, 0.5, 0.5])
        #expect(down.gain == 0.5)
        let up = render(source, sourceChannels: 1, destinationChannels: 1, gain: 0, target: 1, step: 0.4)
        #expect(up.output[0] == 0.4)
        #expect(up.output[1] == 0.8)
        #expect(up.output[2] == 1)
        #expect(up.gain == 1)
    }

    @Test func aRampThatDoesNotFinishCarriesOnFromWhereItStopped() {
        let source = [Float](repeating: 1, count: 2)
        let first = render(source, sourceChannels: 1, destinationChannels: 1, gain: 1, target: 0, step: 0.25)
        #expect(first.gain == 0.5)
        let second = render(source, sourceChannels: 1, destinationChannels: 1, gain: first.gain, target: 0, step: 0.25)
        #expect(second.output == [0.25, 0])
    }

    @Test func mutingEndsInSilence() {
        let source = [Float](repeating: 1, count: 8)
        let result = render(source, sourceChannels: 1, destinationChannels: 1, gain: 1, target: 0, step: 0.5)
        #expect(result.output.suffix(6).allSatisfy { $0 == 0 })
    }

    @Test func speakersBeyondTheStereoMixStaySilent() {
        let result = render([0.5, -0.5], sourceChannels: 2, destinationChannels: 4, gain: 1, target: 1, step: 0.1)
        #expect(result.output == [0.5, -0.5, 0, 0])
    }

    @Test func oneBufferPerChannelTakesItsOwnChannel() {
        let source: [Float] = [0.5, -0.5, 0.25, -0.25]
        let left = render(source, sourceChannels: 2, destinationChannels: 1, firstChannel: 0, gain: 1, target: 1, step: 0.1)
        let right = render(source, sourceChannels: 2, destinationChannels: 1, firstChannel: 1, gain: 1, target: 1, step: 0.1)
        #expect(left.output == [0.5, 0.25])
        #expect(right.output == [-0.5, -0.25])
    }

    @Test func aMonoOutputGetsTheMeanOfBothChannels() {
        let result = render([1, 0, 0.5, 0.5], sourceChannels: 2, destinationChannels: 1, mixToMono: true, gain: 0.5, target: 0.5, step: 0.1)
        #expect(result.output == [0.25, 0.25])
    }

    @Test func aMonoSourceGoesToBothFrontSpeakers() {
        let result = render([0.5, 0.25], sourceChannels: 1, destinationChannels: 3, gain: 1, target: 1, step: 0.1)
        #expect(result.output == [0.5, 0.5, 0, 0.25, 0.25, 0])
    }

    @Test func theRampTakesTwentyMilliseconds() {
        let step = AppVolumeRender.rampStep(sampleRate: 48000)
        #expect(abs(1 / step - 960) < 0.5)
        #expect(AppVolumeRender.rampStep(sampleRate: 0) > 0)
    }
}
