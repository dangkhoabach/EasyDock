import Foundation

/// An app with the processes that work for it, or a process on its own, as
/// one row of the Processes page with the figures of all of them together.
public struct ProcessGroup: Sendable, Equatable, Identifiable {
    public enum Kind: Int, Sendable, CaseIterable {
        /// An app with windows, a background process of the user, a process
        /// of the system.
        case app, background, system
    }

    public var id: Int32 { leader.pid }
    public var kind: Kind
    /// The app's own name where it has one, the leader's otherwise.
    public var name: String
    public var leader: ProcessUsage
    /// The leader first, then the others.
    public var members: [ProcessUsage]

    public init(kind: Kind, name: String, leader: ProcessUsage, members: [ProcessUsage]) {
        self.kind = kind
        self.name = name
        self.leader = leader
        self.members = members
    }

    /// A process on its own, where a line of the page stands for just one.
    public init(_ usage: ProcessUsage) {
        self.init(kind: usage.belongsToUser ? .background : .system, name: usage.name, leader: usage, members: [usage])
    }

    public var cpuPercent: Double { members.reduce(0) { $0 + $1.cpuPercent } }
    public var memoryMB: Double { members.reduce(0) { $0 + $1.memoryMB } }
    public var cpuTime: Double { members.reduce(0) { $0 + $1.cpuTime } }
    public var isMeasured: Bool { members.contains(where: \.isMeasured) }

    /// nil when none of them has the figure; so are the ones after it.
    public var diskBytesPerSecond: Double? { sum(\.diskBytesPerSecond) }

    public var threads: Int? {
        let known = members.compactMap(\.threads)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var networkInBytesPerSecond: Double? { sum(\.networkInBytesPerSecond) }
    public var networkOutBytesPerSecond: Double? { sum(\.networkOutBytesPerSecond) }
    public var networkBytesPerSecond: Double? { sum(\.networkBytesPerSecond) }
    public var gpuPercent: Double? { sum(\.gpuPercent).map { min($0, 100) } }
    public var powerWatts: Double? { sum(\.powerWatts) }
    /// The app itself; a helper is never asked.
    public var isNotResponding: Bool { leader.isNotResponding }

    private func sum(_ figure: KeyPath<ProcessUsage, Double?>) -> Double? {
        let known = members.compactMap { $0[keyPath: figure] }
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    /// Every process under one leader. A process goes to the app macOS holds
    /// responsible for it, or else up to its parent, until an app with
    /// windows is reached or there is nothing above. `launchd` gathers
    /// nothing, and a group never mixes the user's processes with the
    /// system's.
    ///
    /// - Parameters:
    ///   - apps: The apps with windows; each leads a group of its own, even
    ///     when another app started it.
    ///   - names: Names to show instead of a leader's process name.
    public static func groups(of usages: [ProcessUsage], apps: Set<Int32>, names: [Int32: String] = [:]) -> [ProcessGroup] {
        let byPID = Dictionary(usages.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })

        func owner(of usage: ProcessUsage) -> ProcessUsage? {
            let candidate = usage.responsiblePID.flatMap { $0 != usage.pid && $0 > 1 ? byPID[$0] : nil }
                ?? (usage.parentPID > 1 ? byPID[usage.parentPID] : nil)
            guard let candidate, candidate.pid != usage.pid, candidate.belongsToUser == usage.belongsToUser else { return nil }
            return candidate
        }

        var leaders: [Int32: Int32] = [:]
        func leader(of usage: ProcessUsage) -> Int32 {
            if let known = leaders[usage.pid] { return known }
            var current = usage
            var path: [Int32] = [usage.pid]
            // A loop of parents can't happen, but a pid reused between two
            // reads of the list could make one; everything on the way gets
            // the same leader, so no process is counted twice.
            while !apps.contains(current.pid), let next = owner(of: current), !path.contains(next.pid) {
                if let known = leaders[next.pid] {
                    path.append(known)
                    break
                }
                current = next
                path.append(next.pid)
            }
            let found = path[path.count - 1]
            for pid in path { leaders[pid] = found }
            return found
        }

        var members: [Int32: [ProcessUsage]] = [:]
        var order: [Int32] = []
        for usage in usages {
            let pid = leader(of: usage)
            if members[pid] == nil { order.append(pid) }
            members[pid, default: []].append(usage)
        }
        return order.compactMap { pid in
            guard let leader = byPID[pid], let all = members[pid] else { return nil }
            let kind: Kind = apps.contains(pid) ? .app : leader.belongsToUser ? .background : .system
            return ProcessGroup(kind: kind, name: names[pid] ?? leader.name, leader: leader,
                                members: [leader] + all.filter { $0.pid != pid })
        }
    }
}
