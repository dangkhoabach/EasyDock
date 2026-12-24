import EasyDockCore
import Foundation
import SwiftUI
import Testing
@testable import EasyDock

/// Reads the real drives of the Mac the tests run on. A machine with no
/// drive that gives its record (a virtual one) has nothing to check beyond
/// "the reader returns".
@Suite(.serialized) struct DriveHealthReaderTests {
    private static let readable = DriveHealthReader.read().filter { $0.log != nil }

    @Test func readingNeverFails() {
        let drives = DriveHealthReader.read()
        #expect(Set(drives.map(\.id)).count == drives.count)
        for drive in drives {
            #expect((drive.log == nil) == (drive.unreadable != nil))
        }
    }

    @Test(.enabled(if: !readable.isEmpty, "no drive on this Mac gives its health record"))
    func aRecordHoldsFiguresADriveCanHave() throws {
        for drive in Self.readable {
            let log = try #require(drive.log)
            #expect(log.availableSpare <= 100)
            #expect(log.spareThreshold <= 100)
            if let celsius = log.temperatureCelsius { #expect((0...100).contains(celsius)) }
            #expect(!drive.name.isEmpty)
            // Sixteen hexadecimal digits of a hash: nothing a serial number could be read from.
            #expect(drive.id.count == 16)
        }
    }

    /// Each reading opens a plug-in and a connection to the drive, and both
    /// must be given back: a drive refuses a second connection while the
    /// first is open, so a reader that keeps one gets a record once and
    /// never again.
    @Test func everyReadingInARowGivesTheRecord() {
        func openFiles() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }
        let first = DriveHealthReader.read().filter { $0.log != nil }.map(\.id)
        let before = openFiles()
        for round in 0..<100 {
            #expect(DriveHealthReader.read().filter { $0.log != nil }.map(\.id) == first, "reading \(round + 2)")
        }
        #expect(openFiles() < before + 20)
    }

    /// Two readings at the same moment, as the page and the hourly check
    /// can ask: neither loses its record to the other.
    @Test func readingsAtTheSameTimeBothGetTheRecord() async {
        let alone = DriveHealthReader.read().filter { $0.log != nil }.map(\.id)
        await withTaskGroup(of: [String].self) { group in
            for _ in 0..<8 {
                group.addTask { DriveHealthReader.read().filter { $0.log != nil }.map(\.id) }
            }
            for await ids in group { #expect(ids == alone) }
        }
    }
}

/// Draws the drive rows, a drive's details and the permission notices to
/// PNG files for a look at the layout, in light and dark, English and
/// Vietnamese: run only when asked, with
/// `TEST_RUNNER_EASYDOCK_RENDER_DIR=<folder>`. Every drive is made up.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"] != nil))
struct DriveHealthRenderTests {
    private func record(warning: UInt8 = 0, kelvin: UInt16 = 307, spare: UInt8 = 100, threshold: UInt8 = 10, used: UInt8 = 3,
                        mediaErrors: UInt8 = 0) -> NVMeHealthLog? {
        var bytes = Data(count: NVMeHealthLog.byteCount)
        bytes[0] = warning
        bytes[1] = UInt8(kelvin & 0xFF)
        bytes[2] = UInt8(kelvin >> 8)
        bytes[3] = spare
        bytes[4] = threshold
        bytes[5] = used
        for (offset, value) in [(32, UInt32(137_910_034)), (48, 40_171_063), (112, 556), (128, 5_340), (144, 48), (176, 12)] {
            withUnsafeBytes(of: value.littleEndian) { bytes.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        bytes[160] = mediaErrors
        return NVMeHealthLog(bytes)
    }

    private func render(_ view: some View, size: NSSize, appearance: NSAppearance.Name, to file: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading).background(Theme.card))
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: file)
    }

    @Test func renderTheRows() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"]))
        let worn = try #require(record(used: 86, mediaErrors: 2))
        let drives = [
            DriveHealth(id: "1", name: "Made-up SSD 1TB", isInternal: true, log: record()),
            DriveHealth(id: "2", name: "Made-up Portable NVMe With A Long Model Name 2TB", isInternal: false, log: worn),
            DriveHealth(id: "3", name: "Made-up SSD 512GB", isInternal: true, log: record(warning: 0b0000_0101, spare: 4, used: 104)),
            DriveHealth(id: "4", name: "Made-up USB Disk", isInternal: false, log: nil, unreadable: .usb),
            DriveHealth(id: "5", name: "Made-up SATA Disk", isInternal: true, log: nil, unreadable: .unsupported),
            DriveHealth(id: "6", name: "Made-up SSD 256GB", isInternal: true, log: nil, unreadable: .busy),
        ]
        for (language, appearance) in [("en", NSAppearance.Name.aqua), ("vi", .darkAqua)] {
            let locale = Locale(identifier: language)
            let format = SystemFormat(locale: locale)
            // As wide as the Storage card is in the smallest window.
            let rows = VStack(alignment: .leading, spacing: 10) {
                ForEach(drives) { DriveRow(drive: $0, format: format) }
            }
            .padding(14)
            .environment(\.locale, locale)
            try render(rows, size: NSSize(width: 300, height: 420), appearance: appearance, to: folder.appendingPathComponent("drives-\(language).png"))
            let details = DriveDetails(drive: drives[1], log: worn, format: format).environment(\.locale, locale)
            try render(details, size: NSSize(width: 360, height: 420), appearance: appearance, to: folder.appendingPathComponent("drive-details-\(language).png"))

            let newer = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
            let older = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
            let notices = Form {
                NoticeRow(ControlPermissionNotice.text(for: .none, on: newer)) {}
                NoticeRow(ControlPermissionNotice.text(for: .someApps, on: newer)) {}
                NoticeRow(ControlPermissionNotice.text(for: .none, on: older)) {}
            }
            .formStyle(.grouped)
            .environment(\.locale, locale)
            try render(notices, size: NSSize(width: 520, height: 330), appearance: appearance, to: folder.appendingPathComponent("permission-\(language).png"))
        }
    }
}
