import CryptoKit
import EasyDockCore
import Foundation
import IOKit

/// The physical drives of this Mac and the health record of each NVMe drive
/// that gives one. macOS hands the record to any program, no administrator
/// needed, through the plug-in a drive names in the I/O registry ("NVMe
/// SMART Capable"); the plug-in's interface is not in the SDK, so its
/// functions are found by their place in its table. Any step that fails
/// leaves the drive listed without a record.
///
/// A drive lets one program read its record at a time and refuses a second
/// while the first is connected. Readings in this app therefore go one by
/// one, each connection is closed before the next is made, and a refusal,
/// which then means another app is reading, is tried again a few times.
///
/// Drives behind USB and SATA drives have no such plug-in: they are listed
/// so the page can say why it shows nothing for them. Disk images and
/// readers with no card in them are left out.
enum DriveHealthReader {
    private static let oneAtATime = NSLock()
    /// How often a refused reading is tried, and how long apart: another
    /// app's reading takes a few milliseconds.
    private static let attempts = 4
    private static let pause: TimeInterval = 0.025

    static func read() -> [DriveHealth] {
        oneAtATime.lock()
        defer { oneAtATime.unlock() }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var drives: [DriveHealth] = []
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            if let drive = drive(device), !drives.contains(where: { $0.id == drive.id }) { drives.append(drive) }
        }
        return drives.sorted { ($0.isInternal ? 0 : 1, $0.name) < ($1.isInternal ? 0 : 1, $1.name) }
    }

    private static func drive(_ device: io_service_t) -> DriveHealth? {
        let connection = dictionary(device, "Protocol Characteristics")
        let interconnect = connection?["Physical Interconnect"] as? String
        guard interconnect != "Virtual Interface" else { return nil }
        let about = dictionary(device, "Device Characteristics")
        let name = (about?["Product Name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let isInternal = (connection?["Physical Interconnect Location"] as? String) == "Internal"
        // The serial number tells two drives of one model apart. It goes
        // into a hash and nowhere else.
        let serial = (about?["Serial Number"] as? String) ?? ""
        let digest = SHA256.hash(data: Data("\(name)\n\(serial)\n\(interconnect ?? "")".utf8))
        let id = digest.prefix(8).map { String(format: "%02x", $0) }.joined()

        if let capable = smartCapable(from: device) {
            defer { IOObjectRelease(capable) }
            for attempt in 0..<attempts {
                if attempt > 0 { Thread.sleep(forTimeInterval: pause) }
                if let record = healthRecord(of: capable), let log = NVMeHealthLog(record) {
                    return DriveHealth(id: id, name: name, isInternal: isInternal, log: log)
                }
            }
            return DriveHealth(id: id, name: name, isInternal: isInternal, log: nil, unreadable: .busy)
        } else if !holdsMedia(device) {
            return nil
        }
        return DriveHealth(id: id, name: name, isInternal: isInternal, log: nil,
                           unreadable: DriveHealth.unreadable(connection: interconnect))
    }

    private static func dictionary(_ entry: io_registry_entry_t, _ key: String) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
    }

    /// The entry that offers the record: the drive itself, or one of the
    /// few entries above it (its controller). Retained; nil when none does.
    private static func smartCapable(from device: io_service_t) -> io_service_t? {
        var entry = device
        IOObjectRetain(entry)
        for _ in 0..<4 {
            let flag = IORegistryEntryCreateCFProperty(entry, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            if flag as? Bool == true { return entry }
            var parent: io_registry_entry_t = 0
            let found = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS
            IOObjectRelease(entry)
            guard found, parent != 0 else { return nil }
            entry = parent
        }
        IOObjectRelease(entry)
        return nil
    }

    /// Whether a disk sits in the device: a card reader is there with or
    /// without a card.
    private static func holdsMedia(_ device: io_service_t) -> Bool {
        let whole = IORegistryEntrySearchCFProperty(device, kIOServicePlane, "Whole" as CFString, kCFAllocatorDefault,
                                                    IOOptionBits(kIORegistryIterateRecursively))
        return whole != nil
    }

    private typealias ReadData = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> IOReturn
    private typealias Release = @convention(c) (UnsafeMutableRawPointer?) -> UInt32

    /// The 512 bytes of the drive's SMART / Health Information log.
    ///
    /// The interface starts like every COM interface (a reserved pointer,
    /// QueryInterface, AddRef, Release), then a version and a revision of
    /// two bytes each, then its functions, of which `SMARTReadData` is the
    /// first. With pointers of eight bytes that puts Release at byte 24 and
    /// SMARTReadData at byte 40 of the table.
    private static func healthRecord(of service: io_service_t) -> Data? {
        guard let plugInType = CFUUIDCreateFromString(nil, "AA0FA6F9-C2D6-457F-B10B-59A13253292F" as CFString),
              let smartInterface = CFUUIDCreateFromString(nil, "CCD1DB19-FD9A-4DAF-BF95-12454B230AB6" as CFString),
              // kIOCFPlugInInterfaceID, a C macro Swift can't see.
              let plugInInterface = CFUUIDCreateFromString(nil, "C244E858-109C-11D4-91D4-0050E4C6426F" as CFString) else { return nil }
        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, plugInType, plugInInterface, &plugIn, &score) == KERN_SUCCESS,
              let plugIn, let plugInTable = plugIn.pointee else { return nil }
        // Not the table's own Release: that leaves the connection to the
        // drive open, and the drive then refuses every later reading until
        // this app quits.
        defer { IODestroyPlugInInterface(plugIn) }

        var interface: LPVOID?
        guard plugInTable.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(smartInterface), &interface) == 0, let interface else { return nil }
        let table = interface.assumingMemoryBound(to: UnsafeMutableRawPointer.self).pointee
        defer { _ = table.load(fromByteOffset: 24, as: Release.self)(interface) }

        var record = Data(count: NVMeHealthLog.byteCount)
        let result = record.withUnsafeMutableBytes { table.load(fromByteOffset: 40, as: ReadData.self)(interface, $0.baseAddress) }
        return result == KERN_SUCCESS ? record : nil
    }
}
