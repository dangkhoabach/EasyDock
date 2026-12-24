import EasyDockCore
import Testing
@testable import EasyDock

/// Like the real service, reads 0 for the load the first time it is asked.
private actor StubStats: SystemStatsProvider {
    private var readings = 0

    func snapshot() async -> SystemStats {
        readings += 1
        return SystemStats(cpuPercent: readings == 1 ? 0 : 42, ramUsedMB: 1024, ramTotalMB: 4096)
    }
}

private struct StubProcesses: ProcessListProvider {
    func processUsages(inFull: Bool) async -> [ProcessUsage] { [] }
}

/// A made-up program with a helper and a daemon, under pids macOS never
/// hands out; keeps what it was asked for.
private actor RecordingProcesses: ProcessListProvider {
    private(set) var askedInFull: [Bool] = []

    func processUsages(inFull: Bool) async -> [ProcessUsage] {
        askedInFull.append(inFull)
        return [
            ProcessUsage(pid: 1_000_010, name: "program", cpuPercent: 2, memoryMB: 100, responsiblePID: 1_000_010),
            ProcessUsage(pid: 1_000_011, name: "helper", cpuPercent: 3, memoryMB: 50, parentPID: 1_000_010),
            ProcessUsage(pid: 1_000_012, name: "daemon", cpuPercent: 0, memoryMB: 0, belongsToUser: false, isMeasured: inFull),
        ]
    }
}

@MainActor
@Suite struct SystemViewModelTests {
    @Test func theFirstReadingOfZerosIsNeverShown() async {
        let model = SystemViewModel(statsProvider: StubStats(), processProvider: StubProcesses())
        await model.refresh()
        #expect(!model.hasLoadedOnce)
        #expect(model.cpuHistory.isEmpty)

        await model.refresh()
        #expect(model.hasLoadedOnce)
        #expect(model.current.cpuPercent == 42)
        #expect(model.cpuHistory == [42])
    }

    /// The grey rows give way to the list, even an empty one, and closing
    /// the page and opening it again keeps the last figures in place.
    @Test func placeholdersNeverStandInForFigures() async {
        let model = SystemViewModel(statsProvider: StubStats(), processProvider: StubProcesses())
        #expect(!model.topApps.isEmpty)
        await model.refresh()
        await model.refresh()
        #expect(model.topApps.isEmpty)

        model.stop()
        model.start()
        defer { model.stop() }
        #expect(model.hasLoadedOnce)
        #expect(model.current.cpuPercent == 42)
    }

    /// The figures of the system's processes cost a run of `ps`, and the
    /// network use of every process a helper: read for the page that lists
    /// them, and no longer once it is closed.
    @Test func theSystemsProcessesAreReadOnlyWhenAskedFor() async {
        let processes = RecordingProcesses()
        let model = SystemViewModel(statsProvider: StubStats(), processProvider: processes)
        await model.refresh()
        model.readProcessesInFull(true)
        await model.refresh()
        #expect(model.processes.last?.isMeasured == true)
        model.readProcessesInFull(false)
        await model.refresh()
        #expect(await processes.askedInFull == [false, true, false])
        #expect(model.processes.last?.isMeasured == false)
    }

    /// A helper counts towards its leader; neither is an app macOS knows,
    /// so the list of apps stays without them.
    @Test func processesAreGathered() async {
        let model = SystemViewModel(statsProvider: StubStats(), processProvider: RecordingProcesses())
        await model.refresh()
        await model.refresh()
        #expect(model.processes.count == 3)
        #expect(model.groups.map(\.members.count) == [2, 1])
        #expect(model.groups.first?.cpuPercent == 5)
        #expect(model.groups.map(\.kind) == [.background, .system])
        #expect(model.topApps.isEmpty)
    }

    /// As many columns as this Mac has cores, so the card keeps its shape.
    @Test func thePlaceholderHasTheShapeOfARealReading() async {
        let real = await SystemStatsService().snapshot()
        #expect(SystemStats.placeholder.cpuCores.count == real.cpuCores.count)
        #expect(SystemStats.placeholder.cpuTopology == real.cpuTopology)
        #expect(SystemStats.placeholder.ramTotalMB == real.ramTotalMB)
    }

    /// Made-up figures once raised "Almost full"; a made-up drive must not
    /// raise a warning either.
    @Test func thePlaceholderRaisesNoWarning() {
        #expect(SystemStats.placeholder.issues.isEmpty)
        #expect(SystemStats.placeholder.drives.allSatisfy { $0.condition == .good })
    }
}
