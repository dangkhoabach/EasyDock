import EasyDockCore
import SwiftUI

/// The warning a window feature shows while EasyDock may not control other
/// apps. From macOS 27.3 nothing is asked and nothing is listed, so the
/// text is the steps the user takes in System Settings.
struct ControlPermissionNotice: View {
    private let permissions = Permissions.shared

    var body: some View {
        NoticeRow(Self.text(for: permissions.control)) { permissions.requestAccessibility() }
    }

    static func text(for grant: ControlGrant,
                     on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> LocalizedStringKey {
        switch ControlPermission.steps(on: version, grant: grant).first {
        case .pressAdd:
            "This needs permission to control other apps, and macOS doesn't ask for it. Press Allow…, then in System Settings press +, choose EasyDock under Recently Requested, and then Override System Protections."
        case .allowWholeMac:
            "EasyDock may control only some apps, and this works in every app. In System Settings, under System & App Protection Override, allow EasyDock for the whole Mac."
        default:
            "This needs the Accessibility permission."
        }
    }

    /// What macOS calls the permission on this version.
    static var name: LocalizedStringKey {
        ControlPermission.usesProtectionOverride(ProcessInfo.processInfo.operatingSystemVersion)
            ? "System & App Protection Override" : "Accessibility"
    }
}
