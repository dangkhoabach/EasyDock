import Foundation
import GRDB
import Testing
@testable import EasyDockCore

@Suite struct SchedulerStateStoreTests {
    private func makeStore() throws -> SchedulerStateStore {
        let app = try AppDatabase(inMemory: DatabaseQueue())
        return SchedulerStateStore(dbQueue: app.dbQueue)
    }

    @Test func alertFlagRoundTrips() throws {
        let store = try makeStore()
        #expect(try store.alertFlag("system_temp_alert_active") == false)
        try store.setAlertFlag("system_temp_alert_active", true)
        #expect(try store.alertFlag("system_temp_alert_active") == true)
        try store.setAlertFlag("system_temp_alert_active", false)
        #expect(try store.alertFlag("system_temp_alert_active") == false)
    }
}
