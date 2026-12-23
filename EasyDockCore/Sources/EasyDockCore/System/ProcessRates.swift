import Foundation

/// What was read of one process at one moment: who it is, and its counters
/// since it started. `ProcessRates` turns two of these into what it uses now.
public struct ProcessReading: Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var parentPID: Int32
    public var responsiblePID: Int32?
    public var userID: UInt32
    public var userName: String
    public var startTime: UInt64
    public var isSuspended: Bool
    public var path: String?
    public var belongsToUser: Bool
    /// Nanoseconds of processor time; nil when nothing could be read.
    public var cpuNanos: UInt64?
    public var memoryBytes: UInt64
    /// Bytes read and written since it started.
    public var diskBytes: UInt64?
    public var threads: Int?
    /// Bytes received and sent, counted from any moment on.
    public var networkInBytes: UInt64?
    public var networkOutBytes: UInt64?
    /// Nanoseconds of the graphics processor's time.
    public var gpuNanos: UInt64?
    /// Nanojoules the processor has spent on it.
    public var energyNanojoules: UInt64?

    public init(pid: Int32, name: String, parentPID: Int32 = 0, responsiblePID: Int32? = nil, userID: UInt32 = 0, userName: String = "",
                startTime: UInt64 = 0, isSuspended: Bool = false, path: String? = nil, belongsToUser: Bool = true,
                cpuNanos: UInt64? = nil, memoryBytes: UInt64 = 0, diskBytes: UInt64? = nil, threads: Int? = nil,
                networkInBytes: UInt64? = nil, networkOutBytes: UInt64? = nil, gpuNanos: UInt64? = nil,
                energyNanojoules: UInt64? = nil) {
        self.pid = pid
        self.name = name
        self.parentPID = parentPID
        self.responsiblePID = responsiblePID
        self.userID = userID
        self.userName = userName
        self.startTime = startTime
        self.isSuspended = isSuspended
        self.path = path
        self.belongsToUser = belongsToUser
        self.cpuNanos = cpuNanos
        self.memoryBytes = memoryBytes
        self.diskBytes = diskBytes
        self.threads = threads
        self.networkInBytes = networkInBytes
        self.networkOutBytes = networkOutBytes
        self.gpuNanos = gpuNanos
        self.energyNanojoules = energyNanojoules
    }
}

/// Turns counters into rates, from one round of readings to the next.
public struct ProcessRates: Sendable {
    private struct Counters: Sendable {
        let startTime: UInt64
        let cpuNanos: UInt64?
        let diskBytes: UInt64?
        let networkInBytes: UInt64?
        let networkOutBytes: UInt64?
        let gpuNanos: UInt64?
        let energyNanojoules: UInt64?
    }

    private var previous: [Int32: Counters] = [:]
    private var previousTime: Date?

    public init() {}

    /// The first round has nothing to compare with and reports no load. A
    /// pid that now belongs to another process (a different start time)
    /// starts from nothing too, rather than from the old one's counters.
    public mutating func usages(from readings: [ProcessReading], at now: Date, coreCount: Int) -> [ProcessUsage] {
        let elapsed = previousTime.map { max(now.timeIntervalSince($0), 0.1) }
        let cores = Double(max(coreCount, 1))
        var current: [Int32: Counters] = [:]
        current.reserveCapacity(readings.count)

        let usages = readings.map { reading in
            current[reading.pid] = Counters(
                startTime: reading.startTime, cpuNanos: reading.cpuNanos, diskBytes: reading.diskBytes,
                networkInBytes: reading.networkInBytes, networkOutBytes: reading.networkOutBytes, gpuNanos: reading.gpuNanos,
                energyNanojoules: reading.energyNanojoules
            )
            let before = previous[reading.pid].flatMap { $0.startTime == reading.startTime ? $0 : nil }

            /// How much a counter grows in a second: nil where there is no
            /// counter, nothing where there is none to compare with yet or it
            /// fell, as one does when what it counted has closed.
            func rate(_ counter: UInt64?, _ old: KeyPath<Counters, UInt64?>) -> Double? {
                guard let counter else { return nil }
                guard let elapsed, let before, let old = before[keyPath: old], counter >= old else { return 0 }
                return Double(counter - old) / elapsed
            }

            return ProcessUsage(
                pid: reading.pid, name: reading.name,
                cpuPercent: min((rate(reading.cpuNanos, \.cpuNanos) ?? 0) / 1_000_000_000 / cores * 100, 100),
                memoryMB: Double(reading.memoryBytes) / 1_048_576,
                parentPID: reading.parentPID, responsiblePID: reading.responsiblePID, userID: reading.userID, userName: reading.userName,
                startTime: reading.startTime, isSuspended: reading.isSuspended, path: reading.path, belongsToUser: reading.belongsToUser,
                isMeasured: reading.cpuNanos != nil, cpuTime: Double(reading.cpuNanos ?? 0) / 1_000_000_000,
                diskBytesPerSecond: rate(reading.diskBytes, \.diskBytes), threads: reading.threads,
                networkInBytesPerSecond: rate(reading.networkInBytes, \.networkInBytes),
                networkOutBytesPerSecond: rate(reading.networkOutBytes, \.networkOutBytes),
                // There is one graphics processor, whatever the number of cores.
                gpuPercent: rate(reading.gpuNanos, \.gpuNanos).map { min($0 / 1_000_000_000 * 100, 100) },
                powerWatts: rate(reading.energyNanojoules, \.energyNanojoules).map { $0 / 1_000_000_000 }
            )
        }
        previous = current
        previousTime = now
        return usages
    }
}

/// What `ps -axo pid=,rss=,time=` prints: the one way an app without root
/// learns the processor time and the memory of the system's processes.
public enum PSOutput {
    public struct Figures: Sendable, Equatable {
        public var residentBytes: UInt64
        public var cpuNanos: UInt64
    }

    public static func parse(_ text: String) -> [Int32: Figures] {
        var result: [Int32: Figures] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 3, let pid = Int32(fields[0]), let kilobytes = UInt64(fields[1]), let seconds = seconds(fields[2])
            else { continue }
            result[pid] = Figures(residentBytes: kilobytes * 1024, cpuNanos: UInt64(seconds * 1_000_000_000))
        }
        return result
    }

    /// "263:21.17" is 263 minutes; `ps` never rolls them into hours, but
    /// "4:23:21.17" reads the same way.
    static func seconds(_ time: Substring) -> Double? {
        var total = 0.0
        for part in time.split(separator: ":", omittingEmptySubsequences: false) {
            guard let value = Double(part), value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total
    }
}
