import Foundation

/// The last readings of every process, so the page can draw the last
/// minutes of whichever one is chosen, from the moment it is chosen.
public struct ProcessHistory: Sendable {
    public struct Series: Sendable, Equatable {
        public var cpuPercent: [Double]
        public var memoryMB: [Double]
    }

    /// One process, a reading for every round since `record` first saw it;
    /// all tracks end at the newest round.
    private struct Track: Sendable {
        let startTime: UInt64
        var cpuPercent: [Float] = []
        var memoryMB: [Float] = []
    }

    private var tracks: [Int32: Track] = [:]
    public let limit: Int

    public init(limit: Int = 60) {
        self.limit = max(limit, 1)
    }

    /// One round. A process that has ended is forgotten, and so is one whose
    /// figures could not be read this time: its line would have a hole.
    public mutating func record(_ usages: [ProcessUsage]) {
        var next: [Int32: Track] = [:]
        next.reserveCapacity(usages.count)
        for usage in usages where usage.isMeasured {
            var track = tracks[usage.pid].flatMap { $0.startTime == usage.startTime ? $0 : nil } ?? Track(startTime: usage.startTime)
            if track.cpuPercent.count >= limit {
                track.cpuPercent.removeFirst(track.cpuPercent.count - limit + 1)
                track.memoryMB.removeFirst(track.memoryMB.count - limit + 1)
            }
            track.cpuPercent.append(Float(usage.cpuPercent))
            track.memoryMB.append(Float(usage.memoryMB))
            next[usage.pid] = track
        }
        tracks = next
    }

    /// The readings of these processes added up, oldest first, as far back
    /// as the one known longest goes.
    public func series(of processes: [ProcessUsage]) -> Series {
        let found = processes.compactMap { usage in tracks[usage.pid].flatMap { $0.startTime == usage.startTime ? $0 : nil } }
        let count = found.map(\.cpuPercent.count).max() ?? 0
        var series = Series(cpuPercent: Array(repeating: 0, count: count), memoryMB: Array(repeating: 0, count: count))
        for track in found {
            let offset = count - track.cpuPercent.count
            for index in track.cpuPercent.indices {
                series.cpuPercent[offset + index] += Double(track.cpuPercent[index])
                series.memoryMB[offset + index] += Double(track.memoryMB[index])
            }
        }
        return series
    }
}
