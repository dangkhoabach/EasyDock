import Foundation
import GRDB
import Testing
@testable import EasyDockCore

@Suite struct SettingsRepositoryTests {
    private func makeRepo() throws -> SettingsRepository {
        let app = try AppDatabase(inMemory: DatabaseQueue())
        return SettingsRepository(dbQueue: app.dbQueue)
    }

    /// Every field must survive a write followed by a read.
    ///
    /// `load` and `update` each spell out the same `app_settings` keys by
    /// hand, in two separate lists. One typo on either side is invisible —
    /// the write lands under a key nothing reads, and the setting silently
    /// reverts to its default the next time the app starts. Round-tripping
    /// values that are all distinct from the defaults is what makes such a
    /// mismatch fail here.
    @Test func everySettingSurvivesARoundTrip() throws {
        let repo = try makeRepo()
        let settings = AppSettings(
            systemTempAlertThresholdCelsius: 85,
            batteryLowAlertThresholdPercent: 15,
            dockClickEnabled: false,
            dockClickAction: .hide,
            dockClickExcludedApps: ["com.example.one", "com.example.two"],
            switcherEnabled: false,
            switcherShortcut: .optionTab,
            switcherScope: .currentDesktop,
            switcherThumbnails: false,
            clipboardEnabled: false,
            clipboardMaxItems: 123,
            clipboardMaxDays: 7,
            clipboardExcludedApps: ["com.example.vault"],
            clipboardPasteDirectly: false,
            clipboardCopyScreenshots: true,
            screenshotThumbnail: true,
            codeScanScreenshots: true,
            keepAwakeMinutes: 60,
            keepAwakeAllowDisplaySleep: true,
            keepAwakeBatteryMinimumPercent: 35,
            keepAwakeApps: ["com.example.render", "com.example.slides"],
            colorPickerFormat: .swiftUI,
            dropZoneShake: false,
            dropZoneTopEdge: false,
            convertImageFormat: .avif,
            convertMaxDimension: 1280,
            convertQuality: 60,
            convertKeepMetadata: true,
            convertVideoPreset: .hevc_1080p,
            memoryPressureAlerts: false,
            driveHealthAlerts: false,
            launcherEnabled: false,
            launcherPinch: true,
            quitIdleApps: ["com.example.render": 60, "com.example.chat": 15],
            extractTrashArchives: true,
            archiveOpenAction: .browse,
            compressFormat: .tarXz,
            compressLevel: .smallest,
            compressPartSize: 20_000_000,
            compressEachItem: true,
            snapEnabled: false,
            snapDragEnabled: true,
            snapRestoreOnDrag: false,
            snapCycleSizes: false,
            snapGap: 12,
            snapZones: [.left: .action(.firstTwoThirds), .top: .custom(UUID(uuidString: "6F1C2B9A-0D4E-4C1B-9A55-3E2F1D0C8B7A")!)],
            snapExcludedApps: ["com.example.game"],
            middleClickEnabled: true,
            middleClickGesture: .tap,
            middleClickExcludedApps: ["com.example.sketch"],
            mouseScrollReversed: true,
            dockMiddleClickEnabled: true,
            switcherMiddleClickCloses: true
        )
        try repo.update(settings)
        #expect(try repo.load() == settings)
    }

    @Test func aFreshDatabaseLoadsTheDefaults() throws {
        #expect(try makeRepo().load() == AppSettings.defaults)
    }
}
