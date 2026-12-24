import AppKit

// The icon of All Apps for the Dock. It has no window and stays open for a
// moment only: it asks EasyDock to show or hide the grid, opening EasyDock
// first when it isn't running, and quits.
//
// It lies in EasyDock.app/Contents/Helpers, so its bundle identifier is
// EasyDock's with ".allapps" after it.

let suffix = ".allapps"
let ownID = Bundle.main.bundleIdentifier ?? ""
let appID = ownID.hasSuffix(suffix) ? String(ownID.dropLast(suffix.count)) : ownID
let toggle = Notification.Name(appID + suffix + ".toggle")

if NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty {
    // Helpers/All Apps.app → Contents → EasyDock.app
    let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.arguments = ["--show-all-apps"]
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in done.signal() }
    _ = done.wait(timeout: .now() + 10)
} else {
    DistributedNotificationCenter.default().postNotificationName(toggle, object: nil, userInfo: nil, deliverImmediately: true)
}
