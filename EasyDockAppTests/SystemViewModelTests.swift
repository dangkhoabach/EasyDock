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
    func processUsages() async -> [ProcessUsage] { [] }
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

    /// As many columns as this Mac has cores, so the card keeps its shape.
    @Test func thePlaceholderHasTheShapeOfARealReading() async {
        let real = await SystemStatsService().snapshot()
        #expect(SystemStats.placeholder.cpuCores.count == real.cpuCores.count)
        #expect(SystemStats.placeholder.cpuTopology == real.cpuTopology)
        #expect(SystemStats.placeholder.ramTotalMB == real.ramTotalMB)
    }
}
