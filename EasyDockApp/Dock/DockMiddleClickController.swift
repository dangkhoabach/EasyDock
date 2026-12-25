import AppKit
import EasyDockCore
import Observation
import os

/// A middle click on an app's Dock icon opens a new window of it, as on the
/// Windows taskbar; an app that isn't running or has no window is opened.
///
/// The event tap only listens, like the Dock click's. A middle click made
/// with three fingers arrives here as well.
@MainActor
final class DockMiddleClickController {
    static let shared = DockMiddleClickController()

    private var tap: EventTap?
    private var press: (point: CGPoint, time: TimeInterval)?
    private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "dock")

    func start() {
        SettingsViewModel.shared.loadIfNeeded()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DockMiddleClickController.shared.tap?.revive() }
        }
        trackSettings()
    }

    private func trackSettings() {
        withObservationTracking {
            if SettingsViewModel.shared.settings.dockMiddleClickEnabled && Permissions.shared.accessibility {
                guard tap == nil else { return }
                tap = EventTap([.otherMouseDown, .otherMouseUp], at: .cgSessionEventTap, options: .listenOnly) { type, event in
                    guard event.getIntegerValueField(.mouseEventButtonNumber) == Int64(CGMouseButton.center.rawValue) else { return }
                    let point = event.location, time = ProcessInfo.processInfo.systemUptime
                    DispatchQueue.main.async { MainActor.assumeIsolated { DockMiddleClickController.shared.handle(type, at: point, time: time) } }
                }
            } else {
                tap?.stop()
                tap = nil
            }
        } onChange: {
            Task { @MainActor in DockMiddleClickController.shared.trackSettings() }
        }
    }

    private func handle(_ type: CGEventType, at point: CGPoint, time: TimeInterval) {
        if type == .otherMouseDown {
            press = (point, time)
        } else if type == .otherMouseUp, let press {
            self.press = nil
            guard hypot(press.point.x - point.x, press.point.y - point.y) <= DockClickDecision.maxTravel,
                  time - press.time < DockClickDecision.maxHeldSeconds,
                  let url = DockItemLocator.appURL(at: point)
            else { return }
            openWindow(of: url)
        }
    }

    private func openWindow(of url: URL) {
        let app = DockItemLocator.runningApp(at: url)
        // The Finder without a window opens one when it is opened, like any app.
        guard let pid = app?.processIdentifier, app?.isFinishedLaunching == true, hasWindow(pid) else {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        Task {
            // Reading the menus takes some 30 ms, and longer in a slow app.
            let opened = await Task.detached(priority: .userInitiated) { NewWindowMenu.press(in: pid) }.value
            log.info("middle click \(app?.bundleIdentifier ?? "?", privacy: .public): new window=\(opened)")
            // The app comes forward once its new window is on this desktop:
            // sooner, and macOS goes to the desktop of its other windows.
            if opened { try? await Task.sleep(for: .milliseconds(150)) }
            AX.makeFrontmost(pid)
        }
    }

    private func hasWindow(_ pid: pid_t) -> Bool {
        WindowInventory.items(scope: .allDesktops).contains { $0.pid == pid && $0.kind != .app }
    }
}

/// An app's own New Window command, pressed through Accessibility.
enum NewWindowMenu {
    /// False when the app has no such command.
    static func press(in pid: pid_t) -> Bool {
        guard let bar: AXUIElement = AX.value(AX.application(pid), kAXMenuBarAttribute),
              let menus: [AXUIElement] = AX.value(bar, kAXChildrenAttribute)
        else { return false }
        // After the Apple menu and the app's own comes File, whatever its
        // name; some apps have it one or two places on.
        for menu in menus.dropFirst(2).prefix(3) {
            let elements = items(under: menu, depth: 0)
            if let index = NewWindowCommand.index(in: elements.map(\.item)) {
                return AXUIElementPerformAction(elements[index].element, kAXPressAction as CFString) == .success
            }
        }
        return false
    }

    private static let attributes = [kAXRoleAttribute, kAXTitleAttribute, kAXIdentifierAttribute, kAXMenuItemCmdCharAttribute,
                                     kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute]

    /// The menu's items and those one submenu down, in order.
    private static func items(under parent: AXUIElement, depth: Int) -> [(item: NewWindowCommand.Item, element: AXUIElement)] {
        ((AX.value(parent, kAXChildrenAttribute) as [AXUIElement]?) ?? []).flatMap { element -> [(item: NewWindowCommand.Item, element: AXUIElement)] in
            var read: CFArray?
            // One question for each item instead of six.
            guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &read) == .success,
                  let values = read as? [Any], values.count == 6 else { return [] }
            if values[0] as? String == kAXMenuRole { return items(under: element, depth: depth) }
            if let children = values[5] as? [AXUIElement], !children.isEmpty {
                return depth < 1 ? items(under: element, depth: depth + 1) : []
            }
            return [(NewWindowCommand.Item(title: values[1] as? String ?? "", identifier: values[2] as? String ?? "",
                                           key: values[3] as? String ?? "", modifiers: values[4] as? Int ?? 0), element)]
        }
    }
}
