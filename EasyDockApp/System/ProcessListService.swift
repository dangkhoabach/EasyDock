import Darwin
import EasyDockCore
import Foundation

/// Every process on the Mac and what it uses, read the ways an app without
/// root can:
///
/// - who each process is (pid, parent, user, start time, state) from the
///   kernel's process table, which lists them all;
/// - the user's own processes in full from `proc_pid_rusage`: processor
///   time, the footprint Activity Monitor shows, bytes read and written;
/// - the system's and other users' processes from `ps`, which macOS lets
///   read them: processor time and resident memory, nothing more. That costs
///   a short-lived process every round, so it runs only when asked for;
/// - with those, what each process sends and receives (`ProcessNetworkSampler`)
///   and its time on the graphics processor (`ProcessGraphics`).
///
/// The load is the processor time used between two rounds, as a share of
/// all cores together (see `ProcessRates`); the other rates are made the
/// same way.
/// What is read of one line when it is chosen; see `ProcessListService.details`.
struct ProcessDetails: Sendable, Equatable {
    /// The command the first process was started with.
    var arguments: [String]?
    /// Since they started, of all of them together.
    var diskBytesRead: UInt64?
    var diskBytesWritten: UInt64?
    var energyJoules: Double?
    /// An Intel program on a Mac with Apple's chip; nil on an Intel Mac,
    /// where every program is one.
    var isTranslated: Bool?
}

public actor ProcessListService: ProcessListProvider {
    /// What stays the same for as long as a process lives, read once.
    private struct Identity {
        let startTime: UInt64
        let name: String
        let path: String?
        let responsiblePID: pid_t?
    }

    private var identities: [pid_t: Identity] = [:]
    private var userNames: [uid_t: String] = [:]
    private var rates = ProcessRates()
    private let network = ProcessNetworkSampler()
    private let ownUser = getuid()

    /// `proc_pid_rusage` counts processor time in Mach ticks, which are not
    /// nanoseconds on Apple silicon (125/3 of one each).
    private static let nanosPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? 1 : Double(info.numer) / Double(info.denom)
    }()

    public init() {}

    public func processUsages(inFull: Bool) async -> [ProcessUsage] {
        let table = Self.processTable()
        let fromPS = inFull ? Self.psFigures() : [:]
        let graphics = inFull ? ProcessGraphics.times() : [:]
        let traffic = inFull ? network.totals(alive: Set(table.map(\.kp_proc.p_pid))) : nil

        var readings: [ProcessReading] = []
        readings.reserveCapacity(table.count)
        var alive: [pid_t: Identity] = [:]
        alive.reserveCapacity(table.count)

        for entry in table {
            let pid = entry.kp_proc.p_pid
            // A zombie has ended and only waits for its parent to notice.
            guard pid >= 0, entry.kp_proc.p_stat != SZOMB else { continue }
            let startTime = Self.startTime(of: entry)
            let identity: Identity
            if let known = identities[pid], known.startTime == startTime {
                identity = known
            } else {
                let path = Self.path(of: pid)
                identity = Identity(
                    startTime: startTime,
                    name: path.map { ($0 as NSString).lastPathComponent } ?? Self.shortName(of: entry),
                    path: path,
                    responsiblePID: PrivateAPIs.responsibleProcess(of: pid).flatMap { $0 > 0 ? $0 : nil }
                )
            }
            alive[pid] = identity

            let user = entry.kp_eproc.e_ucred.cr_uid
            var reading = ProcessReading(
                pid: pid, name: identity.name, parentPID: entry.kp_eproc.e_ppid, responsiblePID: identity.responsiblePID,
                userID: user, userName: userName(of: user), startTime: startTime, isSuspended: entry.kp_proc.p_stat == SSTOP,
                path: identity.path, belongsToUser: user == ownUser
            )
            if user == ownUser, let usage = Self.resourceUsage(of: pid) {
                reading.cpuNanos = UInt64(Double(usage.ri_user_time + usage.ri_system_time) * Self.nanosPerTick)
                reading.memoryBytes = usage.ri_phys_footprint
                reading.diskBytes = usage.ri_diskio_bytesread + usage.ri_diskio_byteswritten
                reading.threads = Self.threadCount(of: pid)
                // Counted on Apple's own chips only; nothing on others.
                reading.energyNanojoules = usage.ri_energy_nj > 0 ? usage.ri_energy_nj : nil
            } else if let figures = fromPS[pid] {
                reading.cpuNanos = figures.cpuNanos
                reading.memoryBytes = figures.residentBytes
            }
            // A process the driver or `nettop` doesn't list uses none of it.
            if !graphics.isEmpty { reading.gpuNanos = graphics[pid] ?? 0 }
            if let traffic {
                reading.networkInBytes = traffic[pid]?.received ?? 0
                reading.networkOutBytes = traffic[pid]?.sent ?? 0
            }
            readings.append(reading)
        }

        identities = alive
        return rates.usages(from: readings, at: Date(), coreCount: ProcessInfo.processInfo.activeProcessorCount)
    }

    // MARK: - Reading

    private static func processTable() -> [kinfo_proc] {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // Room for the processes started between the two calls.
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
        size = table.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 3, &table, &size, nil, 0) == 0 else { return [] }
        return Array(table.prefix(size / MemoryLayout<kinfo_proc>.stride))
    }

    private static func startTime(of entry: kinfo_proc) -> UInt64 {
        let time = entry.kp_proc.p_starttime
        return UInt64(max(time.tv_sec, 0)) * 1_000_000 + UInt64(max(time.tv_usec, 0))
    }

    /// When the process started, in microseconds; with the pid it names one
    /// process for good, since a pid is handed out again once its process
    /// ends. nil when there is no such process any more.
    nonisolated static func startTime(of pid: pid_t) -> UInt64? {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var entry = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &entry, &size, nil, 0) == 0, size > 0, entry.kp_proc.p_pid == pid else { return nil }
        return startTime(of: entry)
    }

    /// The kernel's own name for the process, cut at 16 characters: all
    /// there is for the kernel itself, which has no file.
    private static func shortName(of entry: kinfo_proc) -> String {
        let name = withUnsafeBytes(of: entry.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return name.isEmpty ? "pid \(entry.kp_proc.p_pid)" : name
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    private static func resourceUsage(of pid: pid_t) -> rusage_info_v6? {
        var usage = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? usage : nil
    }

    // MARK: - One process in detail

    /// What the page shows of the chosen line only, read when it is chosen:
    /// the totals since the processes started, and how the first of them was
    /// started. Of the user's own processes; the rest stays nil.
    nonisolated static func details(of processes: [ProcessUsage]) -> ProcessDetails {
        var details = ProcessDetails()
        for process in processes {
            // The same process still, not another with its pid.
            guard process.belongsToUser, startTime(of: process.pid) == process.startTime, let usage = resourceUsage(of: process.pid)
            else { continue }
            details.diskBytesRead = (details.diskBytesRead ?? 0) + usage.ri_diskio_bytesread
            details.diskBytesWritten = (details.diskBytesWritten ?? 0) + usage.ri_diskio_byteswritten
            if usage.ri_energy_nj > 0 { details.energyJoules = (details.energyJoules ?? 0) + Double(usage.ri_energy_nj) / 1_000_000_000 }
        }
        if let leader = processes.first, startTime(of: leader.pid) == leader.startTime {
            details.arguments = arguments(of: leader.pid)
            #if arch(arm64)
            details.isTranslated = isTranslated(leader.pid)
            #endif
        }
        return details
    }

    private static func arguments(of pid: pid_t) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        return ProcessArguments.parse(Array(bytes.prefix(size)))
    }

    /// An Intel program that Rosetta runs.
    private static func isTranslated(_ pid: pid_t) -> Bool? {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var entry = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &entry, &size, nil, 0) == 0, size > 0 else { return nil }
        return entry.kp_proc.p_flag & P_TRANSLATED != 0
    }

    private static func threadCount(of pid: pid_t) -> Int? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.stride)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size ? Int(info.pti_threadnum) : nil
    }

    private func userName(of user: uid_t) -> String {
        if let known = userNames[user] { return known }
        let name = getpwuid(user).flatMap { $0.pointee.pw_name }.map { String(cString: $0) } ?? String(user)
        userNames[user] = name
        return name
    }

    /// `ps` runs as root by its file's own permission, which is how it sees
    /// every process. The C locale keeps the decimal point a point.
    private static func psFigures() -> [Int32: PSOutput.Figures] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,rss=,time="]
        process.environment = ["LC_ALL": "C"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return PSOutput.parse(String(decoding: data, as: UTF8.self))
    }
}
