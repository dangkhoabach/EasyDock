import Observation

/// Sidebar selection, shared between `ContentView` and whatever opens a tab
/// from outside the window: the menu items (Settings…) and a click on a
/// notification (`NotificationManager`'s routes, wired in `AppDelegate`).
@MainActor
@Observable
final class AppNavigationState {
    static let shared = AppNavigationState()

    var sidebarSelection: SidebarSection = .dockWindows

    private init() {}

    /// A route nothing here knows, such as `/cleanup` from a notification
    /// EasyDock 1.11 posted before Cleanup moved to CleanAway, leaves the
    /// selection as it is: the window is already open by then.
    func handleNotificationRoute(_ route: String) {
        switch route {
        case "/system": sidebarSelection = .system
        case "/processes": sidebarSelection = .processes
        default: break
        }
    }
}
