import Testing
@testable import EasyDockCore

@Suite struct SystemIssueTests {
    private func stats(thermal: Int = 0, pressure: Int32 = 1, freeGB: Double = 200, battery: Double? = 80,
                       charging: Bool? = false, volumes: [VolumeUsage] = []) -> SystemStats {
        SystemStats(memoryPressureLevel: pressure, diskUsedGB: 460 - freeGB, diskTotalGB: 460, volumes: volumes,
                    thermalStateRawValue: thermal, batteryPercent: battery, batteryCharging: charging)
    }

    private func volume(freeGB: UInt64, isInternal: Bool) -> VolumeUsage {
        VolumeUsage(path: "/Volumes/Test", name: "Test", totalBytes: 500 << 30, freeBytes: freeGB << 30, isInternal: isInternal)
    }

    @Test func nothingWhenAllIsWell() {
        #expect(stats().issues.isEmpty)
        #expect(stats(thermal: 1).issues.isEmpty)
        // Unknown figures are not a warning.
        #expect(SystemStats().issues.isEmpty)
    }

    @Test func aBusyProcessorIsNotAnIssue() {
        var busy = stats()
        busy.cpuPercent = 100
        #expect(busy.issues.isEmpty)
    }

    @Test func criticalComesFirst() {
        let issues = stats(thermal: 2, pressure: 2, freeGB: 5).issues
        #expect(issues == [SystemIssue(.storage, .critical), SystemIssue(.temperature, .warning), SystemIssue(.memory, .warning)])
    }

    @Test func storageFollowsTheSpaceLeft() {
        #expect(stats(freeGB: 16).issue(.storage)?.severity == .warning)
        #expect(stats(freeGB: 40).issue(.storage) == nil)
    }

    @Test func onlyTheMacsOwnDisksCount() {
        #expect(stats(volumes: [volume(freeGB: 1, isInternal: false)]).issues.isEmpty)
        #expect(stats(volumes: [volume(freeGB: 1, isInternal: true)]).issue(.storage)?.severity == .critical)
    }

    @Test func aLowBatteryCountsUntilItCharges() {
        #expect(stats(battery: 15).issue(.battery)?.severity == .warning)
        #expect(stats(battery: 15, charging: true).issues.isEmpty)
        #expect(stats(battery: nil, charging: nil).issues.isEmpty)
    }

    private func drive(_ id: String, warning: UInt8 = 0, used: UInt8 = 0, readable: Bool = true) -> DriveHealth {
        DriveHealth(id: id, name: "SSD", isInternal: true,
                    log: readable ? NVMeHealthLog(healthRecord(warning: warning, used: used)) : nil)
    }

    @Test func aDriveCountsByWhatItsRecordSays() {
        var machine = stats()
        machine.drives = [drive("a"), drive("b", readable: false)]
        #expect(machine.issues.isEmpty)
        machine.drives = [drive("a"), drive("b", used: 85)]
        #expect(machine.issue(.drive)?.severity == .warning)
        machine.drives = [drive("a", used: 85), drive("b", warning: 1 << 3)]
        #expect(machine.issue(.drive)?.severity == .critical)
    }

    @Test func aFailingDriveComesBeforeAWarmMac() {
        var machine = stats(thermal: 2)
        machine.drives = [drive("a", warning: 1)]
        #expect(machine.issues == [SystemIssue(.drive, .critical), SystemIssue(.temperature, .warning)])
    }
}
