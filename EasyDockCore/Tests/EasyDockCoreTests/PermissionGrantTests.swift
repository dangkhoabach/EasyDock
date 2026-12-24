import Foundation
import Testing
@testable import EasyDockCore

@Suite struct PermissionGrantTests {
    private let before = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)
    private let from = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    @Test func aGrantForSomeAppsDoesNotTurnWindowFeaturesOn() {
        let some = ControlGrant(trusted: true, trustedForAllApps: false)
        #expect(some == .someApps)
        #expect(!some.turnsWindowFeaturesOn)
        #expect(ControlGrant(trusted: true, trustedForAllApps: true).turnsWindowFeaturesOn)
        #expect(!ControlGrant(trusted: false, trustedForAllApps: false).turnsWindowFeaturesOn)
    }

    /// An older macOS can't be asked about every app; trusted is all it knows.
    @Test func withoutTheSecondAnswerTrustedMeansTheWholeMac() {
        #expect(ControlGrant(trusted: true, trustedForAllApps: nil) == .wholeMac)
        #expect(ControlGrant(trusted: false, trustedForAllApps: nil) == .none)
        // Not trusted at all wins over whatever the second answer says.
        #expect(ControlGrant(trusted: false, trustedForAllApps: true) == .none)
    }

    @Test func stepsNameThePlusButtonFrom27_3() {
        #expect(ControlPermission.steps(on: from, grant: .none) == [.pressAdd, .chooseUnderRecentlyRequested, .overrideSystemProtections])
        #expect(ControlPermission.steps(on: OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0), grant: .none).first == .pressAdd)
        #expect(ControlPermission.settingsDelay(on: from) > 0)
    }

    @Test func olderSystemsKeepTheOldWording() {
        #expect(ControlPermission.steps(on: before, grant: .none) == [.turnOnUnderAccessibility])
        #expect(ControlPermission.steps(on: OperatingSystemVersion(majorVersion: 14, minorVersion: 6, patchVersion: 0), grant: .none) == [.turnOnUnderAccessibility])
        #expect(ControlPermission.settingsDelay(on: before) == 0)
    }

    @Test func aGrantForSomeAppsAsksForTheWholeMac() {
        #expect(ControlPermission.steps(on: from, grant: .someApps) == [.allowWholeMac])
        #expect(ControlPermission.steps(on: from, grant: .wholeMac).isEmpty)
    }
}
