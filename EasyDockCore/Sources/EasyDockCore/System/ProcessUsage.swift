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

    public init(pid: Int32, name: String, cpuPercent: Double, memoryMB: Double, parentPID: Int32 = 0, responsiblePID: Int32? = nil,
                userID: UInt32 = 0, userName: String = "", startTime: UInt64 = 0, isSuspended: Bool = false, path: String? = nil,
                belongsToUser: Bool = true, isMeasured: Bool = true, cpuTime: Double = 0, diskBytesPerSecond: Double? = nil,
                threads: Int? = nil) {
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
    }
}

/// Implemented by the app target using `libproc` — cannot live in this
/// package, which deliberately links no system frameworks beyond
/// Foundation/Security.
public protocol ProcessListProvider: Sendable {
    /// Every process there is, unsorted. The figures of the system's own
    /// processes cost a run of `ps`, so they are read only when asked for;
    /// without them those processes come back unmeasured.
    func processUsages(includingSystem: Bool) async -> [ProcessUsage]
}
