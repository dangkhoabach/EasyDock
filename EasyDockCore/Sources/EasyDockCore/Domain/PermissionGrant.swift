import Foundation

/// How far the user lets EasyDock control other apps: the permission macOS
/// calls Accessibility, and System & App Protection Override from 27.3, where
/// it can be given for some apps only.
public enum ControlGrant: Sendable, Equatable {
    case none
    /// For the apps the user chose, not for the rest.
    case someApps
    case wholeMac

    /// From the two answers macOS gives: whether EasyDock is trusted at
    /// all, and whether it is trusted for every app. The second question
    /// exists from macOS 27.3; nil before, where trusted means every app.
    public init(trusted: Bool, trustedForAllApps: Bool?) {
        if !trusted {
            self = .none
        } else {
            self = trustedForAllApps == false ? .someApps : .wholeMac
        }
    }

    /// Dock clicks, the window switcher and snapping act on whichever app
    /// is in front, so they need every app. With some apps only, they would
    /// be on and silently do nothing in the others.
    public var turnsWindowFeaturesOn: Bool { self == .wholeMac }
}

/// One thing the user does in System Settings to give the permission.
public enum ControlPermissionStep: Sendable, Equatable {
    /// Up to macOS 27.2: macOS asks, and lists EasyDock under Accessibility
    /// with a switch to turn on.
    case turnOnUnderAccessibility
    /// From 27.3 macOS asks nothing and lists nothing: the user adds the app.
    case pressAdd
    /// The app is offered under "Recently Requested" in the menu of "+",
    /// for a few minutes after it asked.
    case chooseUnderRecentlyRequested
    case overrideSystemProtections
    /// Allowed for some apps already: change that to the whole Mac.
    case allowWholeMac
}

public enum ControlPermission {
    /// macOS 27.3 moved the permission to System & App Protection Override
    /// and stopped showing a request.
    public static func usesProtectionOverride(_ version: OperatingSystemVersion) -> Bool {
        (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    /// What is left to do, in order.
    public static func steps(on version: OperatingSystemVersion, grant: ControlGrant) -> [ControlPermissionStep] {
        switch grant {
        case .wholeMac: []
        case .someApps: [.allowWholeMac]
        case .none:
            usesProtectionOverride(version)
                ? [.pressAdd, .chooseUnderRecentlyRequested, .overrideSystemProtections]
                : [.turnOnUnderAccessibility]
        }
    }

    /// How long to wait between asking macOS and opening System Settings.
    /// From 27.3 the app is offered under Recently Requested only when it
    /// asked before the pane loaded.
    public static func settingsDelay(on version: OperatingSystemVersion) -> TimeInterval {
        usesProtectionOverride(version) ? 0.4 : 0
    }
}
