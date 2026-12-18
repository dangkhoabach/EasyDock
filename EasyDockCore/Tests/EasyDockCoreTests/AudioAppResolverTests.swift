import Testing
@testable import EasyDockCore

@Suite struct AudioAppResolverTests {
    // A small made-up process table: two apps, their helpers, a daemon.
    private let bundleIDs: [Int32: String] = [100: "com.example.browser", 200: "com.example.music", 900: "com.dangkhoabach.easydock"]
    private let responsible: [Int32: Int32] = [101: 100, 102: 100, 100: 100, 200: 200, 300: 300]
    private let parents: [Int32: Int32] = [100: 1, 101: 100, 102: 100, 200: 1, 300: 1, 401: 400, 400: 200, 900: 1]

    private func apps(_ processes: [AudioProcess]) -> [AudioApp] {
        AudioAppResolver.apps(
            processes: processes,
            excluding: "com.dangkhoabach.easydock",
            bundleID: { bundleIDs[$0] },
            responsible: { responsible[$0] },
            parent: { parents[$0] }
        )
    }

    @Test func anAppWithItsHelpersIsOneRow() {
        let result = apps([
            AudioProcess(objectID: 12, pid: 102, isRunningOutput: false),
            AudioProcess(objectID: 10, pid: 100, isRunningOutput: false),
            AudioProcess(objectID: 11, pid: 101, isRunningOutput: true),
        ])
        #expect(result == [AudioApp(bundleID: "com.example.browser", pid: 100, processObjects: [10, 11, 12], isPlaying: true)])
    }

    @Test func anAppIsPlayingWhenAnyOfItsProcessesIs() {
        let quiet = apps([AudioProcess(objectID: 10, pid: 100, isRunningOutput: false), AudioProcess(objectID: 11, pid: 101, isRunningOutput: false)])
        #expect(quiet.first?.isPlaying == false)
    }

    @Test func aHelperOfAHelperIsFoundThroughItsAncestors() {
        // 401 has no responsible process on record; its parent 400 is a
        // helper too, and 400's parent is the music app.
        let result = apps([AudioProcess(objectID: 40, pid: 401, isRunningOutput: true)])
        #expect(result == [AudioApp(bundleID: "com.example.music", pid: 200, processObjects: [40], isPlaying: true)])
    }

    @Test func aProcessOfTheSystemWithNoAppGetsNoRow() {
        #expect(apps([AudioProcess(objectID: 30, pid: 300, isRunningOutput: true)]).isEmpty)
    }

    @Test func easyDockItselfIsLeftOut() {
        #expect(apps([AudioProcess(objectID: 90, pid: 900, isRunningOutput: true)]).isEmpty)
    }

    @Test func appsComeInASteadyOrder() {
        let result = apps([
            AudioProcess(objectID: 20, pid: 200, isRunningOutput: false),
            AudioProcess(objectID: 10, pid: 100, isRunningOutput: false),
        ])
        #expect(result.map(\.bundleID) == ["com.example.browser", "com.example.music"])
    }

    @Test func twoCopiesOfOneAppShareARow() {
        let result = AudioAppResolver.apps(
            processes: [AudioProcess(objectID: 2, pid: 520, isRunningOutput: false), AudioProcess(objectID: 1, pid: 510, isRunningOutput: true)],
            excluding: "com.dangkhoabach.easydock",
            bundleID: { _ in "com.example.player" },
            responsible: { $0 },
            parent: { _ in 1 }
        )
        #expect(result == [AudioApp(bundleID: "com.example.player", pid: 510, processObjects: [1, 2], isPlaying: true)])
    }

    @Test func aLoopInTheParentsEnds() {
        let result = AudioAppResolver.apps(
            processes: [AudioProcess(objectID: 1, pid: 700, isRunningOutput: true)],
            excluding: "com.dangkhoabach.easydock",
            bundleID: { _ in nil },
            responsible: { _ in nil },
            parent: { $0 == 700 ? 701 : 700 }
        )
        #expect(result.isEmpty)
    }
}
