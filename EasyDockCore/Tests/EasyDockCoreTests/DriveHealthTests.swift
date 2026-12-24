import Foundation
import Testing
@testable import EasyDockCore

/// A health record with the given figures; everything else zero.
func healthRecord(warning: UInt8 = 0, kelvin: Int = 307, spare: UInt8 = 100, threshold: UInt8 = 99, used: UInt8 = 0,
                  mediaErrors: UInt64 = 0, counters: [Int: UInt64] = [:]) -> Data {
    var bytes = [UInt8](repeating: 0, count: NVMeHealthLog.byteCount)
    bytes[0] = warning
    bytes[1] = UInt8(kelvin & 0xFF)
    bytes[2] = UInt8(kelvin >> 8)
    bytes[3] = spare
    bytes[4] = threshold
    bytes[5] = used
    func put(_ value: UInt64, at offset: Int) {
        for index in 0..<8 { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * UInt64(index))) }
    }
    put(mediaErrors, at: 160)
    for (offset, value) in counters { put(value, at: offset) }
    return Data(bytes)
}

@Suite struct DriveHealthTests {
    /// A drive lets one program read at a time; a reading that lost to
    /// another app keeps the record of the reading before.
    @Test func aBusyDriveKeepsTheRecordItHad() throws {
        let log = try #require(NVMeHealthLog(healthRecord()))
        let known = DriveHealth(id: "a", name: "Made-up SSD", isInternal: true, log: log)
        let busy = DriveHealth(id: "a", name: "Made-up SSD", isInternal: true, log: nil, unreadable: .busy)
        let other = DriveHealth(id: "b", name: "Made-up USB", isInternal: false, log: nil, unreadable: .usb)
        #expect(DriveHealth.keepingRecords(of: [known, other], in: [busy, other]) == [known, other])
        // Nothing known yet: it stays busy, which is not a verdict.
        #expect(DriveHealth.keepingRecords(of: [], in: [busy]) == [busy])
        #expect(busy.condition == nil)
        // A drive that is gone is not brought back.
        #expect(DriveHealth.keepingRecords(of: [known, other], in: [other]) == [other])
    }

    /// The figures an Apple SSD gave when this was written.
    @Test func readsTheRecord() throws {
        let record = healthRecord(counters: [32: 137_910_034, 48: 40_171_063, 112: 556, 128: 534, 144: 48])
        let log = try #require(NVMeHealthLog(record))
        #expect(log.criticalWarning == 0)
        #expect(log.temperatureCelsius == 34)
        #expect(log.availableSpare == 100)
        #expect(log.spareThreshold == 99)
        #expect(log.percentageUsed == 0)
        #expect(log.dataUnitsRead == 137_910_034)
        #expect(log.dataUnitsWritten == 40_171_063)
        #expect(log.powerCycles == 556)
        #expect(log.powerOnHours == 534)
        #expect(log.unsafeShutdowns == 48)
        #expect(log.mediaErrors == 0)
        #expect(log.errorLogEntries == 0)
        // 40,171,063 units of 512,000 bytes: 20.6 TB.
        #expect(log.bytesWritten == 20_567_584_256_000)
        #expect(log.condition == .good)
    }

    @Test func aShortRecordIsNoRecord() {
        #expect(NVMeHealthLog(Data(count: 100)) == nil)
        #expect(NVMeHealthLog(Data()) == nil)
    }

    @Test func aCounterTooLargeFor64BitsReadsAsTheLargest() throws {
        var record = healthRecord()
        record[48 + 9] = 1
        #expect(try #require(NVMeHealthLog(record)).dataUnitsWritten == .max)
    }

    @Test func figuresTheDriveDoesNotReportAreMissingNotZero() throws {
        let log = try #require(NVMeHealthLog(healthRecord(kelvin: 0)))
        #expect(log.temperatureCelsius == nil)
        #expect(log.bytesRead == nil)
        #expect(log.bytesWritten == nil)
    }

    private func log(warning: UInt8 = 0, spare: UInt8 = 100, threshold: UInt8 = 99, used: UInt8 = 0, mediaErrors: UInt64 = 0) -> NVMeHealthLog {
        NVMeHealthLog(healthRecord(warning: warning, spare: spare, threshold: threshold, used: used, mediaErrors: mediaErrors))!
    }

    @Test func eachWarningBitHasItsMeaning() {
        #expect(log(warning: 1 << 0).concerns == [.spareBelowThreshold])
        #expect(log(warning: 1 << 1).concerns == [.temperature])
        #expect(log(warning: 1 << 2).concerns == [.reliabilityDegraded])
        #expect(log(warning: 1 << 3).concerns == [.readOnly])
        #expect(log(warning: 1 << 4).concerns == [.memoryBackupFailed])
        #expect(log(warning: 1 << 5).concerns == [.persistentMemoryUnreliable])
        // The two reserved bits mean nothing.
        #expect(log(warning: 0b1100_0000).concerns.isEmpty)
    }

    @Test func onlyTheTemperatureBitIsLessThanBackUpNow() {
        #expect(log(warning: 1 << 1).condition == .worthALook)
        for bit in [0, 2, 3, 4, 5] {
            #expect(log(warning: 1 << UInt8(bit)).condition == .backUpNow)
        }
    }

    @Test func wearCountsFromEightyAndIsUsedUpAtAHundred() {
        #expect(log(used: 79).condition == .good)
        #expect(log(used: 80).concerns == [.lifeMostlyUsed])
        #expect(log(used: 99).condition == .worthALook)
        #expect(log(used: 100).concerns == [.lifeUsedUp])
        #expect(log(used: 100).condition == .backUpNow)
        #expect(log(used: 255).condition == .backUpNow)
    }

    @Test func mediaErrorsAreWorthALook() {
        #expect(log(mediaErrors: 1).concerns == [.mediaErrors])
        #expect(log(mediaErrors: 1).condition == .worthALook)
    }

    /// Apple's SSDs put the threshold at 99: a full spare is good there, and
    /// no rule of EasyDock's own second-guesses the drive's flag.
    @Test func spareIsJudgedByTheDrivesOwnFlagOnly() {
        #expect(log(spare: 100, threshold: 99).condition == .good)
        #expect(log(spare: 15, threshold: 10).condition == .good)
        #expect(log(warning: 1, spare: 98, threshold: 99).condition == .backUpNow)
    }

    @Test func theWorstConcernComesFirst() {
        let concerns = log(warning: 0b0000_0110, used: 85, mediaErrors: 3).concerns
        #expect(concerns == [.reliabilityDegraded, .temperature, .lifeMostlyUsed, .mediaErrors])
    }

    @Test func aDriveWithoutARecordHasNoVerdict() {
        let usb = DriveHealth(id: "a", name: "Portable SSD", isInternal: false, log: nil,
                              unreadable: DriveHealth.unreadable(connection: "USB"))
        #expect(usb.condition == nil)
        #expect(usb.unreadable == .usb)
        #expect(DriveHealth.unreadable(connection: "SATA") == .unsupported)
        #expect(DriveHealth.unreadable(connection: nil) == .unsupported)
        // A record leaves no reason behind.
        #expect(DriveHealth(id: "b", name: "SSD", isInternal: true, log: log(), unreadable: .usb).unreadable == nil)
    }
}
