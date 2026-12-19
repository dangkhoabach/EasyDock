import Foundation

/// Implemented by the app target using `UNUserNotificationCenter`.
/// `route` is an app-internal path to navigate to if the user clicks through.
public protocol NotificationSending: Sendable {
    func notify(title: String, body: String, route: String?) async
}
