import Testing
@testable import EasyDock

@MainActor
@Suite struct MenuBarPreferencesTests {
    @Test func clipboardComesFirstByDefault() {
        #expect(MenuBarPreferences.normalized([]) == [.clipboard, .overview, .system, .tools, .volume])
    }

    @Test func aStoredOrderIsKept() {
        let order: [MenuBarTab] = [.volume, .system, .tools, .overview, .clipboard]
        #expect(MenuBarPreferences.normalized(order) == order)
    }

    /// A stored order from before a tab existed, or a corrupted one, still
    /// gives every tab exactly once.
    @Test func missingTabsAreAppendedAndDuplicatesDropped() {
        #expect(MenuBarPreferences.normalized([.system, .system]) == [.system, .clipboard, .overview, .tools, .volume])
    }

    /// An order saved by 1.11 or earlier still holds Cleanup's tab: it drops
    /// out, and the others keep the order the user gave them.
    @Test func aSavedCleanupTabDropsOut() {
        let saved = ["volume", "cleanup", "system", "tools", "overview", "clipboard"]
        #expect(MenuBarPreferences.tabOrder(stored: saved) == [.volume, .system, .tools, .overview, .clipboard])
    }
}
