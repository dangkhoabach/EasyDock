import Testing
@testable import EasyDockCore

@Suite struct AppVolumePlanTests {
    private let music = AudioApp(bundleID: "com.example.music", pid: 200, processObjects: [20], isPlaying: true)
    private let browser = AudioApp(bundleID: "com.example.browser", pid: 100, processObjects: [10, 11], isPlaying: false)
    private let quiet = AppVolume(level: 0.5, muted: false)

    private func channel(_ id: String, _ objects: [UInt32], gain: Float = 0.125, playing: Bool = true) -> AppVolumePlan.Channel {
        AppVolumePlan.Channel(bundleID: id, processObjects: objects, gain: gain, isPlaying: playing)
    }

    // MARK: - Which channels

    @Test func onlyAppsAwayFromFullVolumeGetAChannel() {
        let channels = AppVolumePlan.channels(
            apps: [music, browser],
            volumes: ["com.example.music": quiet, "com.example.browser": .full],
            permitted: true, paused: false
        )
        #expect(channels == [channel("com.example.music", [20])])
    }

    @Test func aMutedAppGetsAChannelWithNoGain() {
        let channels = AppVolumePlan.channels(
            apps: [browser], volumes: ["com.example.browser": AppVolume(level: 1, muted: true)], permitted: true, paused: false
        )
        #expect(channels == [channel("com.example.browser", [10, 11], gain: 0, playing: false)])
    }

    @Test func withoutThePermissionNothingIsTapped() {
        #expect(AppVolumePlan.channels(apps: [music], volumes: ["com.example.music": quiet], permitted: false, paused: false).isEmpty)
    }

    @Test func pausedNothingIsTapped() {
        #expect(AppVolumePlan.channels(apps: [music], volumes: ["com.example.music": quiet], permitted: true, paused: true).isEmpty)
    }

    @Test func aStoredVolumeForAnAppThatIsNotThereMakesNoChannel() {
        #expect(AppVolumePlan.channels(apps: [], volumes: ["com.example.music": quiet], permitted: true, paused: false).isEmpty)
    }

    // MARK: - What to change

    @Test func aNewChannelIsCreated() {
        let wanted = channel("com.example.music", [20])
        #expect(AppVolumePlan.actions(from: [], to: [wanted]) == [.create(wanted)])
    }

    @Test func nothingChangesWhenNothingDid() {
        let same = channel("com.example.music", [20])
        #expect(AppVolumePlan.actions(from: [same], to: [same]).isEmpty)
    }

    @Test func aChannelNoLongerWantedIsRemoved() {
        #expect(AppVolumePlan.actions(from: [channel("com.example.music", [20])], to: []) == [.remove(bundleID: "com.example.music")])
    }

    @Test func aNewGainIsSetOnTheRunningChannel() {
        let actions = AppVolumePlan.actions(from: [channel("com.example.music", [20])], to: [channel("com.example.music", [20], gain: 0.5)])
        #expect(actions == [.setGain(bundleID: "com.example.music", gain: 0.5)])
    }

    @Test func aNewProcessIsAddedToTheRunningTap() {
        let actions = AppVolumePlan.actions(from: [channel("com.example.browser", [10])], to: [channel("com.example.browser", [10, 11])])
        #expect(actions == [.setProcesses(bundleID: "com.example.browser", processObjects: [10, 11])])
    }

    @Test func aProcessThatLeftDoesNotTouchTheTap() {
        #expect(AppVolumePlan.actions(from: [channel("com.example.browser", [10, 11])], to: [channel("com.example.browser", [10])]).isEmpty)
    }

    @Test func aProcessThatWasReplacedGivesTheTapTheLiveList() {
        let actions = AppVolumePlan.actions(from: [channel("com.example.browser", [10, 11])], to: [channel("com.example.browser", [10, 12])])
        #expect(actions == [.setProcesses(bundleID: "com.example.browser", processObjects: [10, 12])])
    }

    @Test func anAppThatWentQuietRests() {
        let actions = AppVolumePlan.actions(from: [channel("com.example.music", [20])], to: [channel("com.example.music", [20], playing: false)])
        #expect(actions == [.rest(bundleID: "com.example.music")])
    }

    @Test func anAppThatStartsPlayingNeedsNothing() {
        // The resting channel starts by itself with the app's first sound.
        let actions = AppVolumePlan.actions(from: [channel("com.example.music", [20], playing: false)], to: [channel("com.example.music", [20])])
        #expect(actions.isEmpty)
    }

    @Test func removalsComeAfterEverythingElse() {
        let actions = AppVolumePlan.actions(
            from: [channel("com.example.music", [20])],
            to: [channel("com.example.browser", [10])]
        )
        #expect(actions == [.create(channel("com.example.browser", [10])), .remove(bundleID: "com.example.music")])
    }
}
