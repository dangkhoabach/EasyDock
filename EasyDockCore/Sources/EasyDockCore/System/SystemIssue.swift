import Foundation

/// Something on this Mac that needs a look, for the badge beside the System
/// page's title and the warnings on its cards.
public struct SystemIssue: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case temperature, memory, storage, battery, drive }

    public enum Severity: Int, Sendable, Comparable {
        case warning, critical

        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    public let kind: Kind
    public let severity: Severity

    public init(_ kind: Kind, _ severity: Severity) {
        self.kind = kind
        self.severity = severity
    }
}

extension SystemStats {
    /// Worst first; empty when all is well. A busy processor is not in here:
    /// it is doing what it was asked to. Each limit is the one macOS or the
    /// card itself goes by: thermal state and memory pressure as macOS
    /// reports them, `VolumeUsage.spaceLevel` for the Mac's own disks, 20%
    /// for a battery that isn't charging, and what a drive's own health
    /// record says.
    public var issues: [SystemIssue] {
        var issues: [SystemIssue] = []
        switch thermalStateRawValue {
        case 3: issues.append(SystemIssue(.temperature, .critical))
        case 2: issues.append(SystemIssue(.temperature, .warning))
        default: break
        }
        switch memoryPressureLevel {
        case 4: issues.append(SystemIssue(.memory, .critical))
        case 2: issues.append(SystemIssue(.memory, .warning))
        default: break
        }
        let levels = [bootSpaceLevel] + volumes.filter(\.isInternal).map(\.spaceLevel)
        if levels.contains(.critical) {
            issues.append(SystemIssue(.storage, .critical))
        } else if levels.contains(.low) {
            issues.append(SystemIssue(.storage, .warning))
        }
        if let batteryPercent, batteryPercent <= 20, batteryCharging != true {
            issues.append(SystemIssue(.battery, .warning))
        }
        switch drives.compactMap(\.condition).max() {
        case .backUpNow: issues.append(SystemIssue(.drive, .critical))
        case .worthALook: issues.append(SystemIssue(.drive, .warning))
        default: break
        }
        // Sorted by hand: `sorted(by:)` promises no order among equals.
        return issues.filter { $0.severity == .critical } + issues.filter { $0.severity == .warning }
    }

    public func issue(_ kind: SystemIssue.Kind) -> SystemIssue? { issues.first { $0.kind == kind } }

    /// Free space on the startup disk.
    public var diskFreeBytes: UInt64 { UInt64(max(diskTotalGB - diskUsedGB, 0) * 1_073_741_824) }

    public var bootSpaceLevel: VolumeUsage.SpaceLevel {
        VolumeUsage.spaceLevel(freeBytes: diskFreeBytes, totalBytes: UInt64(max(diskTotalGB, 0) * 1_073_741_824))
    }
}
