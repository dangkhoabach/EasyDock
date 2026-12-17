import Foundation
import GRDB
import Testing
@testable import EasyDockCore

@Suite struct CleanupHistoryTests {
    private func history() throws -> CleanupHistory {
        CleanupHistory(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
    }

    @Test func keepsWhatARunTookAndLeftNewestFirst() throws {
        let history = try history()
        let earlier = Date(timeIntervalSince1970: 1_000), later = Date(timeIntervalSince1970: 2_000)
        try history.record(.init(at: earlier, kind: .junk, bytes: 5_000, items: ["App caches", "Logs"], left: ["Xcode"]))
        try history.record(.init(at: later, kind: .uninstall, bytes: 9_000, items: ["Example"]))

        let runs = try history.runs()
        #expect(runs.map(\.kind) == [.uninstall, .junk])
        #expect(runs[1].at == earlier)
        #expect(runs[1].bytes == 5_000)
        #expect(runs[1].items == ["App caches", "Logs"])
        #expect(runs[1].left == ["Xcode"])
        #expect(runs[0].left.isEmpty)
        #expect(Set(runs.map(\.id)).count == 2)
    }

    /// A clean that found nothing to take and nothing to leave says nothing.
    @Test func aRunThatDidNothingIsNotKept() throws {
        let history = try history()
        try history.record(.init(kind: .junk, bytes: 0, items: []))
        #expect(try history.runs().isEmpty)

        // Everything was left: that is worth reading afterwards.
        try history.record(.init(kind: .junk, bytes: 0, items: [], left: ["Xcode DerivedData"]))
        #expect(try history.runs().count == 1)
    }

    @Test func dropsTheOldestPastTheLimit() throws {
        let history = try history()
        for index in 0..<(CleanupHistory.limit + 5) {
            try history.record(.init(at: Date(timeIntervalSince1970: Double(index)), kind: .files, bytes: Int64(index + 1), items: ["file"]))
        }

        let runs = try history.runs()
        #expect(runs.count == CleanupHistory.limit)
        #expect(runs.first?.bytes == Int64(CleanupHistory.limit + 5))
        #expect(runs.last?.bytes == 6)
    }
}
