import GRDB
import Testing
@testable import EasyDockCore
@testable import EasyDock

@MainActor
private final class AuthorizationRequests {
    var count = 0
}

@MainActor
@Suite struct SettingsViewModelTests {
    private func makeModel() throws -> (SettingsViewModel, AppDatabase, AuthorizationRequests) {
        let database = try AppDatabase(inMemory: DatabaseQueue())
        let requests = AuthorizationRequests()
        let model = SettingsViewModel(database: database, requestNotificationAuthorization: { requests.count += 1 })
        model.loadIfNeeded()
        return (model, database, requests)
    }

    /// Saved as it changes, so a change made right before quitting is not
    /// lost to a pending write.
    @Test func aChangeIsSavedImmediately() throws {
        let (model, database, _) = try makeModel()

        model.settings.batteryLowAlertThresholdPercent = 12

        #expect(try SettingsRepository(dbQueue: database.dbQueue).load().batteryLowAlertThresholdPercent == 12)
    }

    /// Raising a threshold from 0 is the moment to ask macOS; other edits
    /// are not.
    @Test func notificationsAreAskedForOnlyWhenSomethingStartsSendingThem() throws {
        let (model, _, requests) = try makeModel()

        model.settings.clipboardMaxItems = 100
        model.settings.systemTempAlertThresholdCelsius = 90
        model.settings.systemTempAlertThresholdCelsius = 85
        model.settings.batteryLowAlertThresholdPercent = 10

        #expect(requests.count == 2)
    }

    @Test func turningThingsOffAsksForNothing() {
        var on = AppSettings.defaults
        on.systemTempAlertThresholdCelsius = 90
        on.batteryLowAlertThresholdPercent = 10

        #expect(!SettingsViewModel.startsSendingNotifications(from: on, to: .defaults))
        #expect(SettingsViewModel.startsSendingNotifications(from: .defaults, to: on))
    }

    /// The memory alert is on by default; turning it back on asks again.
    @Test func turningMemoryAlertsBackOnAsks() {
        var off = AppSettings.defaults
        off.memoryPressureAlerts = false
        #expect(SettingsViewModel.startsSendingNotifications(from: off, to: .defaults))
        #expect(!SettingsViewModel.startsSendingNotifications(from: .defaults, to: off))
    }
}

@MainActor
@Suite struct AppNavigationStateTests {
    @Test func notificationRoutesOpenTheirTab() {
        let state = AppNavigationState.shared
        let original = state.sidebarSelection
        defer { state.sidebarSelection = original }

        state.sidebarSelection = .clipboard
        state.handleNotificationRoute("/system")
        #expect(state.sidebarSelection == .system)

        state.handleNotificationRoute("/unknown")
        #expect(state.sidebarSelection == .system)
    }

    /// A notification EasyDock 1.11 posted for Cleanup can still be clicked
    /// after the update: it opens the window where it was, and nothing else.
    @Test func cleanupsOldRoutesChangeNothing() {
        let state = AppNavigationState.shared
        let original = state.sidebarSelection
        defer { state.sidebarSelection = original }

        state.sidebarSelection = .clipboard
        state.handleNotificationRoute("/cleanup")
        state.handleNotificationRoute("/cleanup/uninstall/com.example.Gone")
        #expect(state.sidebarSelection == .clipboard)
    }
}
