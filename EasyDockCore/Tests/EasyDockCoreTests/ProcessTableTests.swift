import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ProcessRatesTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func reading(_ pid: Int32, cpuSeconds: Double?, disk: UInt64? = nil, startTime: UInt64 = 1) -> ProcessReading {
        ProcessReading(pid: pid, name: "p\(pid)", startTime: startTime, cpuNanos: cpuSeconds.map { UInt64($0 * 1_000_000_000) },
                       memoryBytes: 64 << 20, diskBytes: disk)
    }

    @Test func theFirstRoundHasNoLoad() {
        var rates = ProcessRates()
        let usages = rates.usages(from: [reading(10, cpuSeconds: 50, disk: 4_000)], at: start, coreCount: 8)
        #expect(usages[0].cpuPercent == 0)
        #expect(usages[0].diskBytesPerSecond == 0)
        #expect(usages[0].cpuTime == 50)
        #expect(usages[0].memoryMB == 64)
    }

    /// One core kept busy for the whole two seconds, on a Mac with eight.
    @Test func loadIsAShareOfTheWholeMachine() {
        var rates = ProcessRates()
        _ = rates.usages(from: [reading(10, cpuSeconds: 50, disk: 4_000)], at: start, coreCount: 8)
        let usages = rates.usages(from: [reading(10, cpuSeconds: 52, disk: 6_000)], at: start + 2, coreCount: 8)
        #expect(usages[0].cpuPercent == 12.5)
        #expect(usages[0].diskBytesPerSecond == 1_000)
    }

    @Test func noProcessPassesTheWholeMachine() {
        var rates = ProcessRates()
        _ = rates.usages(from: [reading(10, cpuSeconds: 0)], at: start, coreCount: 2)
        #expect(rates.usages(from: [reading(10, cpuSeconds: 9)], at: start + 2, coreCount: 2)[0].cpuPercent == 100)
    }

    /// The pid went to a new process: its counters are not a continuation.
    @Test func aReusedPIDStartsFromNothing() {
        var rates = ProcessRates()
        _ = rates.usages(from: [reading(10, cpuSeconds: 50, startTime: 1)], at: start, coreCount: 8)
        let usages = rates.usages(from: [reading(10, cpuSeconds: 400, startTime: 2)], at: start + 2, coreCount: 8)
        #expect(usages[0].cpuPercent == 0)
    }

    @Test func whatCouldNotBeReadIsNotZero() {
        var rates = ProcessRates()
        _ = rates.usages(from: [reading(10, cpuSeconds: nil)], at: start, coreCount: 8)
        let usage = rates.usages(from: [reading(10, cpuSeconds: nil)], at: start + 2, coreCount: 8)[0]
        #expect(!usage.isMeasured)
        #expect(usage.diskBytesPerSecond == nil)
    }

    /// A process whose figures arrive only later, as the system's do once
    /// they are asked for: no load from the jump between nothing and a total.
    @Test func figuresThatArriveLaterStartFromNothing() {
        var rates = ProcessRates()
        _ = rates.usages(from: [reading(10, cpuSeconds: nil)], at: start, coreCount: 8)
        let first = rates.usages(from: [reading(10, cpuSeconds: 900)], at: start + 2, coreCount: 8)[0]
        #expect(first.isMeasured)
        #expect(first.cpuPercent == 0)
        #expect(rates.usages(from: [reading(10, cpuSeconds: 901.6)], at: start + 4, coreCount: 8)[0].cpuPercent == 10)
    }

    @Test func readsWhatPSPrints() {
        let figures = PSOutput.parse("    0  36000 203:34.10\n  407 166048 263:21.17\n73241   3264   0:00.02\nnot a line\n")
        #expect(figures.count == 3)
        #expect(figures[407] == PSOutput.Figures(residentBytes: 166_048 * 1024, cpuNanos: 15_801_170_000_000))
        #expect(figures[73241]?.cpuNanos == 20_000_000)
        #expect(PSOutput.seconds("4:23:21.5") == 15_801.5)
        #expect(PSOutput.seconds("1:x") == nil)
    }
}

@Suite struct ProcessGroupTests {
    private func usage(_ pid: Int32, _ name: String, parent: Int32 = 1, responsible: Int32? = nil, mine: Bool = true, cpu: Double = 0,
                       memory: Double = 10, disk: Double? = 0, threads: Int? = 1, measured: Bool = true) -> ProcessUsage {
        ProcessUsage(pid: pid, name: name, cpuPercent: cpu, memoryMB: memory, parentPID: parent, responsiblePID: responsible,
                     userName: mine ? "me" : "root", belongsToUser: mine, isMeasured: measured, diskBytesPerSecond: disk, threads: threads)
    }

    private var sample: [ProcessUsage] { [
        usage(1, "launchd", parent: 0, mine: false, disk: nil, threads: nil),
        usage(100, "Browser", responsible: 100, cpu: 2, memory: 300),
        usage(101, "Browser Helper", parent: 100, responsible: 100, cpu: 5, memory: 200),
        // Started by launchd for the browser: only macOS knows whose it is.
        usage(102, "WebContent", responsible: 100, cpu: 1, memory: 150),
        usage(200, "Terminal", responsible: 200, cpu: 0.5),
        usage(201, "zsh", parent: 200, responsible: 200),
        usage(202, "Editor", parent: 201, responsible: 202, cpu: 3),
        usage(300, "agent", responsible: 300, cpu: 0.2),
        usage(301, "agent-child", parent: 300, cpu: 0.1),
        usage(400, "WindowServer", mine: false, cpu: 9, memory: 900, disk: nil, threads: nil),
        usage(401, "daemon", mine: false, disk: nil, threads: nil, measured: false),
        // A process of the user started by a daemon stays out of its group.
        usage(402, "helper", parent: 401, cpu: 0.4),
    ] }

    private var groups: [ProcessGroup] { ProcessGroup.groups(of: sample, apps: [100, 200, 202], names: [100: "My Browser"]) }

    private func group(_ pid: Int32) -> ProcessGroup? { groups.first { $0.id == pid } }

    @Test func helpersGoToTheirApp() {
        #expect(group(100)?.members.map(\.pid) == [100, 101, 102])
        #expect(group(100)?.kind == .app)
        #expect(group(100)?.name == "My Browser")
        #expect(group(100)?.cpuPercent == 8)
        #expect(group(100)?.memoryMB == 650)
        #expect(group(100)?.threads == 3)
    }

    /// The editor opened from the terminal has windows of its own.
    @Test func anAppStartedByAnotherLeadsItsOwnGroup() {
        #expect(group(200)?.members.map(\.pid) == [200, 201])
        #expect(group(202)?.members.map(\.pid) == [202])
    }

    @Test func theRestIsBackgroundOrSystem() {
        #expect(group(300)?.kind == .background)
        #expect(group(300)?.members.map(\.pid) == [300, 301])
        #expect(group(400)?.kind == .system)
        #expect(group(400)?.diskBytesPerSecond == nil)
        #expect(group(400)?.threads == nil)
        #expect(group(402)?.kind == .background)
        #expect(group(401)?.members.count == 1)
        #expect(group(401)?.isMeasured == false)
    }

    @Test func launchdGathersNothing() {
        #expect(group(1)?.members.count == 1)
        #expect(groups.reduce(0) { $0 + $1.members.count } == sample.count)
    }

    @Test func aLoopOfParentsEnds() {
        let loop = [usage(10, "a", parent: 11), usage(11, "b", parent: 10)]
        #expect(ProcessGroup.groups(of: loop, apps: []).reduce(0) { $0 + $1.members.count } == 2)
    }

    // MARK: - The table

    @Test func groupsComeUnderTheirTitleInOrder() {
        let rows = ProcessTable.grouped(groups, sort: ProcessSort(.cpu))
        #expect(rows.map(\.id) == ["s0", "g100", "g202", "g200", "s1", "g402", "g300", "s2", "g400", "g1", "g401"])
        if case .section(_, let count) = rows[0].content { #expect(count == 3) } else { Issue.record("no section first") }
    }

    @Test func aGroupOpensToItsProcessesInTheSameOrder() {
        let rows = ProcessTable.grouped(groups, sort: ProcessSort(.cpu), expanded: [100, 202])
        #expect(Array(rows.map(\.id).prefix(5)) == ["s0", "g100", "p101", "p100", "p102"])
        // One process on its own has nothing to open.
        if case .group(_, let isExpanded) = rows[5].content { #expect(!isExpanded) } else { Issue.record("no group") }
    }

    @Test func aCollapsedSectionKeepsItsTitle() {
        let rows = ProcessTable.grouped(groups, sort: ProcessSort(.cpu), collapsed: [.background, .system])
        #expect(rows.map(\.id) == ["s0", "g100", "g202", "g200", "s1", "s2"])
    }

    @Test func searchFindsProcessesInsideGroups() {
        let rows = ProcessTable.grouped(groups, sort: ProcessSort(.name, ascending: true), filter: "webcontent")
        #expect(rows.map(\.id) == ["s0", "g100", "p102"])
        // By the app's name the group comes back closed, with all it holds.
        #expect(ProcessTable.grouped(groups, sort: ProcessSort(.cpu), filter: "my brow").map(\.id) == ["s0", "g100"])
        #expect(ProcessTable.grouped(groups, sort: ProcessSort(.cpu), filter: "301").map(\.id) == ["s1", "g300", "p301"])
        #expect(ProcessTable.grouped(groups, sort: ProcessSort(.cpu), filter: "nothing").isEmpty)
    }

    @Test func theFlatListSortsEveryProcess() {
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.cpu)).prefix(3).map(\.id) == ["p400", "p101", "p202"])
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.pid, ascending: true)).first?.id == "p1")
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.pid)).first?.id == "p402")
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.name, ascending: true)).first?.id == "p300")
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.cpu), filter: "ZSH").map(\.id) == ["p201"])
    }

    /// The system's processes have no thread count: last, whichever way.
    @Test func unknownFiguresSortLast() {
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.threads)).last?.id == "p401")
        let ascending = ProcessTable.flat(sample, sort: ProcessSort(.threads, ascending: true)).map(\.id)
        #expect(Set(ascending.suffix(3)) == ["p1", "p400", "p401"])
        // Not measured at all: after the idle ones, whichever way.
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.cpu, ascending: true)).last?.id == "p401")
        #expect(ProcessTable.flat(sample, sort: ProcessSort(.cpu)).last?.id == "p401")
    }
}
