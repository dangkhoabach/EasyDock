import Foundation

/// The health record an NVMe drive keeps about itself (the SMART / Health
/// Information log page, 512 bytes, little-endian). The app reads the bytes
/// from IOKit; this type only knows where each figure sits and what the
/// NVMe specification says it means.
public struct NVMeHealthLog: Sendable, Equatable {
    /// One bit for each thing the drive itself calls critical; see `concerns`.
    public var criticalWarning: UInt8
    /// 0 when the drive reports none.
    public var temperatureKelvin: Int
    /// Spare capacity left, 0 to 100.
    public var availableSpare: Int
    /// Where the drive itself draws the line for `availableSpare`. Drives
    /// differ widely: Apple's SSDs say 99, most others about 10.
    public var spareThreshold: Int
    /// The maker's estimate of the life used. 100 is the endurance the maker
    /// expected, not a failure; the value goes on to 255, which stands for
    /// "more than 254".
    public var percentageUsed: Int
    /// In units of 1,000 blocks of 512 bytes; 0 when not reported.
    public var dataUnitsRead: UInt64
    public var dataUnitsWritten: UInt64
    public var powerCycles: UInt64
    public var powerOnHours: UInt64
    public var unsafeShutdowns: UInt64
    public var mediaErrors: UInt64
    public var errorLogEntries: UInt64

    public static let byteCount = 512

    /// nil when `bytes` is too short to be the record.
    public init?(_ bytes: Data) {
        guard bytes.count >= 192 else { return nil }
        let bytes = [UInt8](bytes)
        // The counters are 16 bytes wide. One too large for 64 bits reads as
        // the largest 64-bit number.
        func counter(_ offset: Int) -> UInt64 {
            guard bytes[(offset + 8)..<(offset + 16)].allSatisfy({ $0 == 0 }) else { return .max }
            return (0..<8).reversed().reduce(0) { $0 << 8 | UInt64(bytes[offset + $1]) }
        }
        criticalWarning = bytes[0]
        temperatureKelvin = Int(bytes[1]) | Int(bytes[2]) << 8
        availableSpare = Int(bytes[3])
        spareThreshold = Int(bytes[4])
        percentageUsed = Int(bytes[5])
        dataUnitsRead = counter(32)
        dataUnitsWritten = counter(48)
        powerCycles = counter(112)
        powerOnHours = counter(128)
        unsafeShutdowns = counter(144)
        mediaErrors = counter(160)
        errorLogEntries = counter(176)
    }

    public var temperatureCelsius: Int? { temperatureKelvin > 0 ? temperatureKelvin - 273 : nil }

    private static let bytesPerDataUnit = 512_000.0

    /// nil when the drive doesn't report it.
    public var bytesRead: Double? { dataUnitsRead > 0 ? Double(dataUnitsRead) * Self.bytesPerDataUnit : nil }
    public var bytesWritten: Double? { dataUnitsWritten > 0 ? Double(dataUnitsWritten) * Self.bytesPerDataUnit : nil }
}

/// How a drive is doing, in the three steps the System page shows.
public enum DriveCondition: Int, Sendable, Comparable, CaseIterable {
    /// The drive reports no problem. It can still fail without a warning.
    case good
    case worthALook
    case backUpNow

    public static func < (a: DriveCondition, b: DriveCondition) -> Bool { a.rawValue < b.rawValue }
}

/// One thing a drive's record says is not as it should be.
public enum DriveConcern: Sendable, Equatable, CaseIterable {
    /// Critical warning bit 0: the spare capacity is below the drive's own threshold.
    case spareBelowThreshold
    /// Bit 1: the temperature is past a threshold of the drive.
    case temperature
    /// Bit 2: reliability is degraded by media or internal errors.
    case reliabilityDegraded
    /// Bit 3: the drive has made itself read-only.
    case readOnly
    /// Bit 4: the backup of its volatile memory has failed.
    case memoryBackupFailed
    /// Bit 5: its persistent memory region is read-only or unreliable.
    case persistentMemoryUnreliable
    /// The estimated life is used up (`percentageUsed` at 100 or more).
    case lifeUsedUp
    /// Most of the estimated life is used (`wearWarningPercent` or more).
    case lifeMostlyUsed
    /// The drive has counted data it could not read back correctly.
    case mediaErrors

    public var condition: DriveCondition {
        switch self {
        case .temperature, .lifeMostlyUsed, .mediaErrors: .worthALook
        default: .backUpNow
        }
    }
}

extension NVMeHealthLog {
    /// Where "most of the life is used" starts. EasyDock's own choice: the
    /// specification names no early-warning level, only 100.
    public static let wearWarningPercent = 80

    /// What the record says is wrong, the worst first; empty for a drive
    /// that reports no problem. Only the drive's own flags and its own
    /// threshold count: a rule like "spare under 20%" would be wrong for
    /// drives whose threshold is 99.
    public var concerns: [DriveConcern] {
        var found: [DriveConcern] = []
        let bits: [(UInt8, DriveConcern)] = [
            (1 << 0, .spareBelowThreshold), (1 << 2, .reliabilityDegraded), (1 << 3, .readOnly),
            (1 << 4, .memoryBackupFailed), (1 << 5, .persistentMemoryUnreliable), (1 << 1, .temperature),
        ]
        for (bit, concern) in bits where criticalWarning & bit != 0 { found.append(concern) }
        if percentageUsed >= 100 {
            found.append(.lifeUsedUp)
        } else if percentageUsed >= Self.wearWarningPercent {
            found.append(.lifeMostlyUsed)
        }
        if mediaErrors > 0 { found.append(.mediaErrors) }
        return found.filter { $0.condition == .backUpNow } + found.filter { $0.condition == .worthALook }
    }

    public var condition: DriveCondition { concerns.map(\.condition).max() ?? .good }
}

/// A physical drive and what could be learnt about its health.
public struct DriveHealth: Sendable, Equatable, Identifiable {
    /// Why there is no record to show.
    public enum Unreadable: Sendable, Equatable {
        /// macOS gives the health of a drive behind USB to nobody without a
        /// kernel extension, which EasyDock does not install.
        case usb
        /// A kind of drive EasyDock has no reader for, SATA among them.
        case unsupported
        /// The drive gives its record, but not this time: it lets one
        /// program read at a time and another one was reading.
        case busy
    }

    /// Tells one drive from another between two readings. Made by the app
    /// from a hash; never the serial number itself.
    public let id: String
    /// The model, as the drive names itself.
    public var name: String
    public var isInternal: Bool
    public var log: NVMeHealthLog?
    /// Set when `log` is nil.
    public var unreadable: Unreadable?

    public init(id: String, name: String, isInternal: Bool, log: NVMeHealthLog?, unreadable: Unreadable? = nil) {
        self.id = id
        self.name = name
        self.isInternal = isInternal
        self.log = log
        self.unreadable = log == nil ? (unreadable ?? .unsupported) : nil
    }

    /// nil for a drive that can't be read: no verdict is not a good verdict.
    public var condition: DriveCondition? { log?.condition }

    /// `fresh` with the record `last` had for each drive that was busy this
    /// time: a drive doesn't become unknown because another app read it at
    /// the same moment.
    public static func keepingRecords(of last: [DriveHealth], in fresh: [DriveHealth]) -> [DriveHealth] {
        fresh.map { drive in
            guard drive.unreadable == .busy, let known = last.first(where: { $0.id == drive.id && $0.log != nil }) else { return drive }
            return known
        }
    }

    /// Which reason a drive without a record gets, from how it is connected
    /// (IOKit's "Physical Interconnect").
    public static func unreadable(connection: String?) -> Unreadable {
        connection?.caseInsensitiveCompare("USB") == .orderedSame ? .usb : .unsupported
    }
}

/// Implemented by the app with IOKit. Separate from `SystemStatsProvider`:
/// the scheduler asks once an hour, not with every reading.
public protocol DriveHealthProviding: Sendable {
    func drives() async -> [DriveHealth]
}
