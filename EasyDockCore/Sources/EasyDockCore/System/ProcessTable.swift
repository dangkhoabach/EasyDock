import Foundation

public enum ProcessSortKey: String, Sendable, CaseIterable {
    case name, pid, user, cpu, cpuTime, memory, disk, threads, network, gpu, power
}

public struct ProcessSort: Sendable, Equatable {
    public var key: ProcessSortKey
    public var ascending: Bool

    public init(_ key: ProcessSortKey, ascending: Bool = false) {
        self.key = key
        self.ascending = ascending
    }
}

/// One line of the Processes page.
public struct ProcessTableRow: Sendable, Identifiable {
    public enum Content: Sendable {
        /// The title of a kind of group, with how many it holds.
        case section(ProcessGroup.Kind, count: Int)
        case group(ProcessGroup, isExpanded: Bool)
        /// A process of its own in the flat list, or under its group.
        case process(ProcessUsage, isChild: Bool)
    }

    public var id: String
    public var content: Content

    public static func sectionID(_ kind: ProcessGroup.Kind) -> String { "s\(kind.rawValue)" }
    public static func groupID(_ pid: Int32) -> String { "g\(pid)" }
    public static func processID(_ pid: Int32) -> String { "p\(pid)" }
}

/// The lines of the Processes page, in order: what is shown, sorted, found.
public enum ProcessTable {
    /// Apps, background processes and the system's, each under its title
    /// and sorted within it. A group opens to its processes; a search that
    /// finds a process inside a group opens it to the ones found.
    public static func grouped(_ groups: [ProcessGroup], sort: ProcessSort, filter: String = "", expanded: Set<Int32> = [],
                               collapsed: Set<ProcessGroup.Kind> = []) -> [ProcessTableRow] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        var rows: [ProcessTableRow] = []
        for kind in ProcessGroup.Kind.allCases {
            var shown: [(group: ProcessGroup, found: [ProcessUsage]?)] = []
            for group in groups where group.kind == kind {
                if query.isEmpty || matches(group.name, query) {
                    shown.append((group, nil))
                } else {
                    let found = group.members.filter { matches($0, query) }
                    if !found.isEmpty { shown.append((group, found)) }
                }
            }
            guard !shown.isEmpty else { continue }
            rows.append(ProcessTableRow(id: ProcessTableRow.sectionID(kind), content: .section(kind, count: shown.count)))
            guard !collapsed.contains(kind) else { continue }
            for (group, found) in shown.sorted(by: { inOrder($0.group, $1.group, sort) }) {
                let children = found ?? group.members
                let isExpanded = group.members.count > 1 && (found != nil || expanded.contains(group.id))
                rows.append(ProcessTableRow(id: ProcessTableRow.groupID(group.id), content: .group(group, isExpanded: isExpanded)))
                guard isExpanded else { continue }
                for usage in children.sorted(by: { inOrder($0, $1, sort) }) {
                    rows.append(ProcessTableRow(id: ProcessTableRow.processID(usage.pid), content: .process(usage, isChild: true)))
                }
            }
        }
        return rows
    }

    /// Every process on a line of its own.
    public static func flat(_ usages: [ProcessUsage], sort: ProcessSort, filter: String = "") -> [ProcessTableRow] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        return usages
            .filter { query.isEmpty || matches($0, query) }
            .sorted { inOrder($0, $1, sort) }
            .map { ProcessTableRow(id: ProcessTableRow.processID($0.pid), content: .process($0, isChild: false)) }
    }

    private static func matches(_ name: String, _ query: String) -> Bool {
        name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// By name, or by the pid typed in full.
    private static func matches(_ usage: ProcessUsage, _ query: String) -> Bool {
        matches(usage.name, query) || Int32(query) == usage.pid
    }

    /// A figure macOS doesn't give sorts after every figure it does, in
    /// both directions; equal ones stay in pid order, so rows don't swap
    /// places from one reading to the next.
    private static func inOrder<Row: ProcessFigures>(_ a: Row, _ b: Row, _ sort: ProcessSort) -> Bool {
        func compare<Value: Comparable>(_ x: Value?, _ y: Value?) -> Bool? {
            switch (x, y) {
            case let (x?, y?): x == y ? nil : (x < y) == sort.ascending
            case (nil, nil): nil
            case (nil, _): false
            case (_, nil): true
            }
        }
        let decided: Bool? = switch sort.key {
        case .name:
            switch a.name.localizedStandardCompare(b.name) {
            case .orderedSame: nil
            case .orderedAscending: sort.ascending
            case .orderedDescending: !sort.ascending
            }
        case .pid: nil
        case .user: compare(a.userName, b.userName)
        case .cpu: compare(a.isMeasured ? a.cpuPercent : nil, b.isMeasured ? b.cpuPercent : nil)
        case .cpuTime: compare(a.isMeasured ? a.cpuTime : nil, b.isMeasured ? b.cpuTime : nil)
        case .memory: compare(a.isMeasured ? a.memoryMB : nil, b.isMeasured ? b.memoryMB : nil)
        case .disk: compare(a.diskBytesPerSecond, b.diskBytesPerSecond)
        case .threads: compare(a.threads, b.threads)
        case .network: compare(a.networkBytesPerSecond, b.networkBytesPerSecond)
        case .gpu: compare(a.gpuPercent, b.gpuPercent)
        case .power: compare(a.powerWatts, b.powerWatts)
        }
        return decided ?? ((a.pid < b.pid) == (sort.key == .pid ? sort.ascending : true))
    }
}

private protocol ProcessFigures {
    var pid: Int32 { get }
    var name: String { get }
    var userName: String { get }
    var isMeasured: Bool { get }
    var cpuPercent: Double { get }
    var cpuTime: Double { get }
    var memoryMB: Double { get }
    var diskBytesPerSecond: Double? { get }
    var threads: Int? { get }
    var networkBytesPerSecond: Double? { get }
    var gpuPercent: Double? { get }
    var powerWatts: Double? { get }
}

extension ProcessUsage: ProcessFigures {}

extension ProcessGroup: ProcessFigures {
    var pid: Int32 { leader.pid }
    var userName: String { leader.userName }
}
