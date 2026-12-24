import Foundation

/// One item of an archive, as `7zz l -slt` lists it.
public struct ArchiveEntry: Sendable, Equatable {
    /// The path as 7-Zip printed it, which is also what it is asked for
    /// when the item is taken out by name.
    public var path: String
    public var isFolder = false
    public var size: UInt64 = 0
    public var packedSize: UInt64?
    /// When the item was last changed, as the clock on the wall read: the
    /// seconds since 1970 of that date and time taken as UTC. 7-Zip prints
    /// local time and an archive may hold nothing else.
    public var modifiedWallSeconds: Int64?
    public var isEncrypted = false
    public var isLink = false

    public init(path: String) { self.path = path }

    /// The moment `modifiedWallSeconds` stands for on a Mac in `timeZone`.
    public static func date(wallSeconds: Int64, in timeZone: TimeZone) -> Date {
        let asUTC = Date(timeIntervalSince1970: TimeInterval(wallSeconds))
        return asUTC.addingTimeInterval(-TimeInterval(timeZone.secondsFromGMT(for: asUTC)))
    }
}

/// What 7-Zip says about the archive itself, above its list of items.
public struct ArchiveInfo: Sendable, Equatable {
    /// 7-Zip's name for the format: "zip", "7z", "Rar5", "tar".
    public var type: String?
    /// Every part together, for an archive in several.
    public var physicalSize: UInt64?
    public var isSolid: Bool?
    public var method: String?
    public var comment: String?
    public var volumes: Int?
    /// What 7-Zip found odd about the archive while still listing it.
    public var warnings: [String] = []

    public init() {}
}

/// Reads the output of `7zz l -slt` as it arrives, a block of bytes at a
/// time: an archive of 100,000 items prints 30 MB, which is never held as
/// one string. Only the lines the browser shows are turned into text.
///
/// The output is a header ("--", then `Key = Value` lines; a split archive
/// has two), a line of ten dashes, and one block of `Key = Value` lines for
/// each item, blocks apart by an empty line. 7-Zip prints a line break in a
/// name as "_", so a name can't end a block early.
public struct ArchiveListingParser: Sendable {
    public private(set) var info = ArchiveInfo()
    public private(set) var entries: [ArchiveEntry] = []

    private enum State { case preamble, header, entries }
    private var state = State.preamble
    private var pending: [UInt8] = []
    private var current: ArchiveEntry?
    /// The lines of a comment in braces, while it is being read.
    private var comment: [String]?
    private var readsWarnings = false
    private var totalPhysicalSize: UInt64?

    public init() {}

    public mutating func append(_ data: Data) {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while start < bytes.count, let found = memchr(base + start, 0x0A, bytes.count - start) {
                let index = base.distance(to: UnsafeRawPointer(found))
                if pending.isEmpty {
                    line(UnsafeRawBufferPointer(rebasing: bytes[start..<index]))
                } else {
                    pending.append(contentsOf: bytes[start..<index])
                    let whole = pending
                    pending.removeAll(keepingCapacity: true)
                    whole.withUnsafeBytes { line($0) }
                }
                start = index + 1
            }
            if start < bytes.count { pending.append(contentsOf: bytes[start...]) }
        }
    }

    /// The output has ended: the last item has no empty line after it.
    public mutating func finish() {
        if !pending.isEmpty {
            let whole = pending
            pending.removeAll()
            whole.withUnsafeBytes { line($0) }
        }
        flush()
        if let totalPhysicalSize { info.physicalSize = totalPhysicalSize }
    }

    private mutating func flush() {
        if let entry = current, !entry.path.isEmpty { entries.append(entry) }
        current = nil
    }

    private mutating func line(_ raw: UnsafeRawBufferPointer) {
        var bytes = raw
        if bytes.last == 0x0D { bytes = UnsafeRawBufferPointer(rebasing: bytes.dropLast()) }
        switch state {
        case .preamble:
            if Self.isDashes(bytes, count: 2) { state = .header }
        case .header:
            header(bytes)
        case .entries:
            guard !bytes.isEmpty else { return flush() }
            guard let (key, value) = Self.pair(bytes) else { return }
            entry(key, value)
        }
    }

    // MARK: - Header

    private mutating func header(_ bytes: UnsafeRawBufferPointer) {
        if comment != nil {
            if bytes.count == 1, bytes[0] == UInt8(ascii: "}") {
                info.comment = comment?.joined(separator: "\n")
                comment = nil
            } else if !(bytes.count == 1 && bytes[0] == UInt8(ascii: "{")) {
                comment?.append(String(decoding: bytes, as: UTF8.self))
            }
            return
        }
        if Self.isDashes(bytes, count: 10) {
            state = .entries
            return
        }
        guard let (key, value) = Self.pair(bytes) else {
            let text = String(decoding: bytes, as: UTF8.self)
            if text == "WARNINGS:" || text == "ERRORS:" {
                readsWarnings = true
            } else if text.isEmpty || text.allSatisfy({ $0 == "-" }) {
                readsWarnings = false
            } else if readsWarnings {
                info.warnings.append(text)
            }
            return
        }
        readsWarnings = false
        let text = String(decoding: value, as: UTF8.self)
        switch String(decoding: key, as: UTF8.self) {
        case "Type": info.type = text
        case "Physical Size": info.physicalSize = UInt64(text)
        case "Total Physical Size": totalPhysicalSize = UInt64(text)
        case "Solid": info.isSolid = text == "+"
        case "Method": info.method = text
        case "Volumes": info.volumes = Int(text)
        case "Comment":
            // On several lines it follows in braces.
            if text.isEmpty { comment = [] } else { info.comment = text }
        default: break
        }
    }

    // MARK: - Items

    private mutating func entry(_ key: UnsafeRawBufferPointer, _ value: UnsafeRawBufferPointer) {
        if Self.equals(key, "Path") {
            flush()
            current = ArchiveEntry(path: String(decoding: value, as: UTF8.self))
            return
        }
        guard current != nil, !value.isEmpty else { return }
        if Self.equals(key, "Size") {
            current?.size = Self.number(value) ?? 0
        } else if Self.equals(key, "Packed Size") {
            current?.packedSize = Self.number(value)
        } else if Self.equals(key, "Modified") {
            current?.modifiedWallSeconds = Self.wallSeconds(value)
        } else if Self.equals(key, "Folder") {
            if value[0] == UInt8(ascii: "+") { current?.isFolder = true }
        } else if Self.equals(key, "Encrypted") {
            current?.isEncrypted = value[0] == UInt8(ascii: "+")
        } else if Self.equals(key, "Symbolic Link") {
            current?.isLink = true
        } else if Self.equals(key, "Attributes") || Self.equals(key, "Mode") {
            // "D drwxr-xr-x", " lrwxr-xr-x", "-rw-r--r--": Windows letters, then the Unix mode.
            if value[0] == UInt8(ascii: "D") { current?.isFolder = true }
            if let space = value.lastIndex(of: 0x20), space + 1 < value.count {
                if value[space + 1] == UInt8(ascii: "d") { current?.isFolder = true }
                if value[space + 1] == UInt8(ascii: "l") { current?.isLink = true }
            } else if value[0] == UInt8(ascii: "d") {
                current?.isFolder = true
            } else if value[0] == UInt8(ascii: "l") {
                current?.isLink = true
            }
        }
    }

    // MARK: - Bytes

    /// "Key = Value" split at the first " = "; a value may hold one itself.
    /// With nothing after it the line ends in "= ".
    private static func pair(_ bytes: UnsafeRawBufferPointer) -> (UnsafeRawBufferPointer, UnsafeRawBufferPointer)? {
        guard let base = bytes.baseAddress, let found = memchr(base, 0x3D, bytes.count) else { return nil }
        let index = base.distance(to: UnsafeRawPointer(found))
        guard index >= 2, bytes[index - 1] == 0x20 else { return nil }
        let value = index + 1 < bytes.count && bytes[index + 1] == 0x20 ? index + 2 : index + 1
        guard value == bytes.count || bytes[value - 1] == 0x20 else { return nil }
        return (UnsafeRawBufferPointer(rebasing: bytes[..<(index - 1)]), UnsafeRawBufferPointer(rebasing: bytes[value...]))
    }

    private static func isDashes(_ bytes: UnsafeRawBufferPointer, count: Int) -> Bool {
        bytes.count == count && bytes.allSatisfy { $0 == UInt8(ascii: "-") }
    }

    private static func equals(_ bytes: UnsafeRawBufferPointer, _ text: StaticString) -> Bool {
        bytes.count == text.utf8CodeUnitCount && memcmp(bytes.baseAddress, text.utf8Start, bytes.count) == 0
    }

    private static func number(_ bytes: UnsafeRawBufferPointer) -> UInt64? {
        var value: UInt64 = 0
        for byte in bytes {
            guard byte >= 0x30, byte <= 0x39 else { return nil }
            let (next, overflow) = value.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            value = next + UInt64(byte - 0x30)
        }
        return bytes.isEmpty ? nil : value
    }

    /// "2026-11-06 01:14:26.5035307": the date and time, any fraction dropped.
    static func wallSeconds(_ bytes: UnsafeRawBufferPointer) -> Int64? {
        guard bytes.count >= 19 else { return nil }
        func digits(_ from: Int, _ count: Int) -> Int64? {
            var value: Int64 = 0
            for index in from..<(from + count) {
                guard bytes[index] >= 0x30, bytes[index] <= 0x39 else { return nil }
                value = value * 10 + Int64(bytes[index] - 0x30)
            }
            return value
        }
        guard let year = digits(0, 4), let month = digits(5, 2), let day = digits(8, 2),
              let hour = digits(11, 2), let minute = digits(14, 2), let second = digits(17, 2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Days since 1970 of a date in the Gregorian calendar.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        return days * 86_400 + hour * 3_600 + minute * 60 + second
    }
}
