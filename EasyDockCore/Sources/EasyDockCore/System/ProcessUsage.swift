import Foundation

/// One process as the Processes page shows it: who it is, and what it uses
/// now.
public struct ProcessUsage: Sendable, Equatable, Identifiable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var name: String
    /// Share of the whole machine, all cores together, as Windows Task
    /// Manager counts it: the sum over every process is comparable to
    /// `SystemStats.cpuPercent`, and no process passes 100.
    public var cpuPercent: Double
    /// The footprint Activity Monitor shows; the resident size for a process
    /// of another user, the only figure macOS gives for those.
    public var memoryMB: Double
    public var parentPID: Int32
    /// The app macOS holds responsible for this process, when it says.
    public var responsiblePID: Int32?
    public var userID: UInt32
    public var userName: String
    /// Microseconds since 1970. With the pid it names one process for good:
    /// a pid is handed out again once its process ends.
    public var startTime: UInt64
    public var isSuspended: Bool
    public var path: String?
    /// False for the processes of the system and of other users, which give
    /// an app fewer figures: no disk, no threads.
    public var belongsToUser: Bool
    /// False until anything could be read for it: its figures are unknown
    /// then, not zero.
    public var isMeasured: Bool
    /// Seconds of processor time since it started.
    public var cpuTime: Double
    /// Read and written together; nil where macOS doesn't say.
    public var diskBytesPerSecond: Double?
    public var threads: Int?
    /// Bytes a second over the network; nil while nobody counts them.
    public var networkInBytesPerSecond: Double?
    public var networkOutBytesPerSecond: Double?
    /// Share of the graphics processor's time; nil where macOS doesn't say.
    public var gpuPercent: Double?
    /// Watts the processor spends on it; nil where macOS doesn't say.
    public var powerWatts: Double?
    /// An app that has stopped taking the events sent to it, as the window
    /// server sees it.
    public var isNotResponding: Bool

    public var networkBytesPerSecond: Double? {
        guard networkInBytesPerSecond != nil || networkOutBytesPerSecond != nil else { return nil }
        return (networkInBytesPerSecond ?? 0) + (networkOutBytesPerSecond ?? 0)
    }

    public init(pid: Int32, name: String, cpuPercent: Double, memoryMB: Double, parentPID: Int32 = 0, responsiblePID: Int32? = nil,
                userID: UInt32 = 0, userName: String = "", startTime: UInt64 = 0, isSuspended: Bool = false, path: String? = nil,
                belongsToUser: Bool = true, isMeasured: Bool = true, cpuTime: Double = 0, diskBytesPerSecond: Double? = nil,
                threads: Int? = nil, networkInBytesPerSecond: Double? = nil, networkOutBytesPerSecond: Double? = nil,
                gpuPercent: Double? = nil, powerWatts: Double? = nil, isNotResponding: Bool = false) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
        self.parentPID = parentPID
        self.responsiblePID = responsiblePID
        self.userID = userID
        self.userName = userName
        self.startTime = startTime
        self.isSuspended = isSuspended
        self.path = path
        self.belongsToUser = belongsToUser
        self.isMeasured = isMeasured
        self.cpuTime = cpuTime
        self.diskBytesPerSecond = diskBytesPerSecond
        self.threads = threads
        self.networkInBytesPerSecond = networkInBytesPerSecond
        self.networkOutBytesPerSecond = networkOutBytesPerSecond
        self.gpuPercent = gpuPercent
        self.powerWatts = powerWatts
        self.isNotResponding = isNotResponding
    }
}

/// Implemented by the app target using `libproc` — cannot live in this
/// package, which deliberately links no system frameworks beyond
/// Foundation/Security.
public protocol ProcessListProvider: Sendable {
    /// Every process there is, unsorted. In full, the system's own processes
    /// have figures too, and every process its network and graphics use:
    /// those cost a run of `ps` every round and a helper that counts the
    /// traffic, so they are read only when asked for. Without them the
    /// system's processes come back unmeasured.
    func processUsages(inFull: Bool) async -> [ProcessUsage]
}
