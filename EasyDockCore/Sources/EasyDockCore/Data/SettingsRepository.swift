import Foundation
import GRDB

/// EasyDock's settings in `app_settings`. The alert keys are the same as
/// SignalBar's, with its defaults, so values imported from it read back
/// unchanged.
///
/// The keys of the Cleanup EasyDock had until 1.11 (`cleanup_*`,
/// `trash_purge_days`, `removed_app_alerts`) are neither read nor written
/// any more, and left in place: CleanAway, which took Cleanup over, imports
/// them from here.
public struct AppSettings: Equatable, Sendable {
    /// CPU/SoC temperature (°C) that triggers a "running hot" alert. 0 disables it.
    public var systemTempAlertThresholdCelsius: Int
    /// Battery percentage (while unplugged) that triggers a "battery low" alert. 0 disables it.
    public var batteryLowAlertThresholdPercent: Int
    /// A click on the Dock icon of the app in front minimizes it. On by
    /// default: it is the feature the app is named for, and it does nothing
    /// until Accessibility is allowed.
    public var dockClickEnabled: Bool
    public var dockClickAction: DockClickPreference
    /// Bundle identifiers whose Dock icon keeps the macOS behaviour.
    public var dockClickExcludedApps: [String]
    /// Every window on the switcher's shortcut instead of one icon per app.
    public var switcherEnabled: Bool
    public var switcherShortcut: SwitcherShortcut
    /// Windows from every desktop, or only from the desktops on screen.
    public var switcherScope: SwitcherScope
    /// Window pictures in the switcher; they need Screen Recording.
    public var switcherThumbnails: Bool
    /// The clipboard history records what is copied.
    public var clipboardEnabled: Bool
    public var clipboardMaxItems: Int
    /// Unpinned items older than this many days go; 0 keeps them.
    public var clipboardMaxDays: Int
    /// Bundle identifiers whose copies are never recorded.
    public var clipboardExcludedApps: [String]
    /// Choosing an item pastes it into the app in front; off, it is only copied.
    public var clipboardPasteDirectly: Bool
    /// A screenshot macOS saves as a file is put on the clipboard too. Off by
    /// default: it replaces what was copied before the screenshot.
    public var clipboardCopyScreenshots: Bool
    /// EasyDock shows its own thumbnail of a new screenshot while macOS's is
    /// turned off. Off by default.
    public var screenshotThumbnail: Bool
    /// A new screenshot with a QR code or another code in it brings a
    /// notification of what it holds. Off by default.
    public var codeScanScreenshots: Bool
    /// How long a Keep Awake session started from the menu bar or the
    /// shortcut lasts, in minutes; 0 is until turned off.
    public var keepAwakeMinutes: Int
    /// Keep only the Mac awake and let the display sleep.
    public var keepAwakeAllowDisplaySleep: Bool
    /// Unplugged at or below this percentage, nothing keeps the Mac awake. 0 turns it off.
    public var keepAwakeBatteryMinimumPercent: Int
    /// Bundle identifiers that keep the Mac awake while they run.
    public var keepAwakeApps: [String]
    /// How a picked color is copied; the others are a right-click away.
    public var colorPickerFormat: ColorFormat
    /// Shaking the pointer while dragging a file opens the Drop Zone.
    public var dropZoneShake: Bool
    /// Dragging a file onto the notch, or the middle of a screen's top edge, opens the Drop Zone.
    public var dropZoneTopEdge: Bool
    /// Quick Convert's last choices, offered again next time.
    public var convertImageFormat: ImageFormat
    /// Longest side in pixels; 0 keeps the size.
    public var convertMaxDimension: Int
    /// 1…100, for every format but PNG.
    public var convertQuality: Int
    /// Camera, location and other details travel with the picture.
    public var convertKeepMetadata: Bool
    public var convertVideoPreset: VideoPreset
    /// A notification naming the heaviest unused apps when macOS runs short of memory.
    public var memoryPressureAlerts: Bool
    /// A notification when a drive's health gets worse.
    public var driveHealthAlerts: Bool
    /// The full-screen grid of apps can be opened.
    public var launcherEnabled: Bool
    /// A pinch of a thumb and three fingers on the trackpad opens the grid.
    /// Off by default: it means reading the trackpad all the time.
    public var launcherPinch: Bool
    /// Bundle identifier to minutes unused before the app is quit.
    public var quitIdleApps: [String: Int]
    /// An archive, every part of it, goes to the Trash once extracted.
    public var extractTrashArchives: Bool
    /// What a double-click on an archive does.
    public var archiveOpenAction: ArchiveOpenAction
    /// Compress's last choices, offered again next time. Never the password.
    public var compressFormat: CompressFormat
    public var compressLevel: CompressLevel
    /// Bytes in each part; 0 doesn't split.
    public var compressPartSize: Int
    /// Several items make one archive each instead of one together.
    public var compressEachItem: Bool
    /// Window Snapping's shortcuts. On by default, like the Dock click: they
    /// do nothing until Accessibility is allowed.
    public var snapEnabled: Bool
    /// Dropping a window at a screen's edge snaps it. Off by default: macOS
    /// does the same out of the box, and with both on a window is placed twice.
    public var snapDragEnabled: Bool
    /// A snapped window dragged away gets its earlier size back.
    public var snapRestoreOnDrag: Bool
    /// Pressing a half or a quarter again makes it two thirds, then one third.
    public var snapCycleSizes: Bool
    /// Points between snapped windows and from the screen's edges.
    public var snapGap: Int
    /// What each edge zone does; a zone missing here does nothing.
    public var snapZones: [SnapZone: SnapTarget]
    /// Bundle identifiers whose windows are never snapped.
    public var snapExcludedApps: [String]
    /// Three fingers on the trackpad make a middle click. This and the rest
    /// of Mouse & Trackpad are off by default: they change what the hand
    /// has always done.
    public var middleClickEnabled: Bool
    public var middleClickGesture: MiddleClickGesture
    /// Bundle identifiers of the apps in which three fingers do what macOS makes of them.
    public var middleClickExcludedApps: [String]
    /// A mouse scrolls the other way than macOS is set to; a trackpad is left alone.
    public var mouseScrollReversed: Bool
    /// A middle click on a Dock icon opens a new window of the app.
    public var dockMiddleClickEnabled: Bool
    /// A middle click on a window in the switcher closes it.
    public var switcherMiddleClickCloses: Bool

    /// Password managers and Apple's own password apps.
    public static let defaultClipboardExcludedApps = [
        "com.dangkhoabach.dkb-secret",      // KeyCellar
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
    ]

    public static let defaults = AppSettings(
        systemTempAlertThresholdCelsius: 0,
        batteryLowAlertThresholdPercent: 0,
        dockClickEnabled: true,
        dockClickAction: .minimize,
        dockClickExcludedApps: [],
        switcherEnabled: true,
        switcherShortcut: .commandTab,
        switcherScope: .allDesktops,
        switcherThumbnails: true,
        clipboardEnabled: true,
        clipboardMaxItems: 500,
        clipboardMaxDays: 30,
        clipboardExcludedApps: AppSettings.defaultClipboardExcludedApps,
        clipboardPasteDirectly: true,
        clipboardCopyScreenshots: false,
        screenshotThumbnail: false,
        codeScanScreenshots: false,
        keepAwakeMinutes: 0,
        keepAwakeAllowDisplaySleep: false,
        keepAwakeBatteryMinimumPercent: 20,
        keepAwakeApps: [],
        colorPickerFormat: .hex,
        dropZoneShake: true,
        dropZoneTopEdge: true,
        convertImageFormat: .webp,
        convertMaxDimension: 0,
        convertQuality: 85,
        convertKeepMetadata: false,
        convertVideoPreset: .mp4Copy,
        memoryPressureAlerts: true,
        driveHealthAlerts: true,
        launcherEnabled: true,
        launcherPinch: false,
        quitIdleApps: [:],
        extractTrashArchives: false,
        archiveOpenAction: .extract,
        compressFormat: .zip,
        compressLevel: .balanced,
        compressPartSize: 0,
        compressEachItem: false,
        snapEnabled: true,
        snapDragEnabled: false,
        snapRestoreOnDrag: true,
        snapCycleSizes: true,
        snapGap: 0,
        snapZones: SnapZones.defaults,
        snapExcludedApps: [],
        middleClickEnabled: false,
        middleClickGesture: .clickOrTap,
        middleClickExcludedApps: [],
        mouseScrollReversed: false,
        dockMiddleClickEnabled: false,
        switcherMiddleClickCloses: false
    )
}

public struct SettingsRepository: Sendable {
    let dbQueue: DatabaseQueue

    public init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    public func load() throws -> AppSettings {
        try dbQueue.read { db in
            let d = AppSettings.defaults
            func int(_ key: String, _ fallback: Int) throws -> Int {
                Int(try AppSettingsStore.get(db, key: key, default: String(fallback))) ?? fallback
            }
            return AppSettings(
                systemTempAlertThresholdCelsius: try int("system_temp_alert_threshold_celsius", d.systemTempAlertThresholdCelsius),
                batteryLowAlertThresholdPercent: try int("battery_low_alert_threshold_percent", d.batteryLowAlertThresholdPercent),
                dockClickEnabled: try AppSettingsStore.get(db, key: "dock_click_enabled", default: "1") == "1",
                dockClickAction: DockClickPreference(rawValue: try AppSettingsStore.get(db, key: "dock_click_action", default: d.dockClickAction.rawValue)) ?? d.dockClickAction,
                dockClickExcludedApps: try AppSettingsStore.get(db, key: "dock_click_excluded_apps", default: "")
                    .split(separator: "\n").map(String.init),
                switcherEnabled: try AppSettingsStore.get(db, key: "switcher_enabled", default: "1") == "1",
                switcherShortcut: SwitcherShortcut(rawValue: try AppSettingsStore.get(db, key: "switcher_shortcut", default: d.switcherShortcut.rawValue)) ?? d.switcherShortcut,
                switcherScope: SwitcherScope(rawValue: try AppSettingsStore.get(db, key: "switcher_scope", default: d.switcherScope.rawValue)) ?? d.switcherScope,
                switcherThumbnails: try AppSettingsStore.get(db, key: "switcher_thumbnails", default: "1") == "1",
                clipboardEnabled: try AppSettingsStore.get(db, key: "clipboard_enabled", default: "1") == "1",
                clipboardMaxItems: try int("clipboard_max_items", d.clipboardMaxItems),
                clipboardMaxDays: try int("clipboard_max_days", d.clipboardMaxDays),
                clipboardExcludedApps: try AppSettingsStore.get(db, key: "clipboard_excluded_apps", default: d.clipboardExcludedApps.joined(separator: "\n"))
                    .split(separator: "\n").map(String.init),
                clipboardPasteDirectly: try AppSettingsStore.get(db, key: "clipboard_paste_directly", default: "1") == "1",
                clipboardCopyScreenshots: try AppSettingsStore.get(db, key: "clipboard_copy_screenshots", default: "0") == "1",
                screenshotThumbnail: try AppSettingsStore.get(db, key: "screenshot_thumbnail", default: "0") == "1",
                codeScanScreenshots: try AppSettingsStore.get(db, key: "code_scan_screenshots", default: "0") == "1",
                keepAwakeMinutes: try int("keep_awake_minutes", d.keepAwakeMinutes),
                keepAwakeAllowDisplaySleep: try AppSettingsStore.get(db, key: "keep_awake_allow_display_sleep", default: "0") == "1",
                keepAwakeBatteryMinimumPercent: try int("keep_awake_battery_minimum_percent", d.keepAwakeBatteryMinimumPercent),
                keepAwakeApps: try AppSettingsStore.get(db, key: "keep_awake_apps", default: "")
                    .split(separator: "\n").map(String.init),
                colorPickerFormat: ColorFormat(rawValue: try AppSettingsStore.get(db, key: "color_picker_format", default: d.colorPickerFormat.rawValue)) ?? d.colorPickerFormat,
                dropZoneShake: try AppSettingsStore.get(db, key: "drop_zone_shake", default: "1") == "1",
                dropZoneTopEdge: try AppSettingsStore.get(db, key: "drop_zone_top_edge", default: "1") == "1",
                convertImageFormat: ImageFormat(rawValue: try AppSettingsStore.get(db, key: "convert_image_format", default: d.convertImageFormat.rawValue)) ?? d.convertImageFormat,
                convertMaxDimension: try int("convert_max_dimension", d.convertMaxDimension),
                convertQuality: try int("convert_quality", d.convertQuality),
                convertKeepMetadata: try AppSettingsStore.get(db, key: "convert_keep_metadata", default: "0") == "1",
                convertVideoPreset: VideoPreset(rawValue: try AppSettingsStore.get(db, key: "convert_video_preset", default: d.convertVideoPreset.rawValue)) ?? d.convertVideoPreset,
                memoryPressureAlerts: try AppSettingsStore.get(db, key: "memory_pressure_alerts", default: "1") == "1",
                driveHealthAlerts: try AppSettingsStore.get(db, key: "drive_health_alerts", default: "1") == "1",
                launcherEnabled: try AppSettingsStore.get(db, key: "launcher_enabled", default: "1") == "1",
                launcherPinch: try AppSettingsStore.get(db, key: "launcher_pinch", default: "0") == "1",
                quitIdleApps: IdleQuit.decode(try AppSettingsStore.get(db, key: "quit_idle_apps", default: "")),
                extractTrashArchives: try AppSettingsStore.get(db, key: "extract_trash_archives", default: "0") == "1",
                archiveOpenAction: ArchiveOpenAction(rawValue: try AppSettingsStore.get(db, key: "archive_open_action", default: d.archiveOpenAction.rawValue)) ?? d.archiveOpenAction,
                compressFormat: CompressFormat(rawValue: try AppSettingsStore.get(db, key: "compress_format", default: d.compressFormat.rawValue)) ?? d.compressFormat,
                compressLevel: CompressLevel(rawValue: try AppSettingsStore.get(db, key: "compress_level", default: d.compressLevel.rawValue)) ?? d.compressLevel,
                compressPartSize: try int("compress_part_size", d.compressPartSize),
                compressEachItem: try AppSettingsStore.get(db, key: "compress_each_item", default: "0") == "1",
                snapEnabled: try AppSettingsStore.get(db, key: "snap_enabled", default: "1") == "1",
                snapDragEnabled: try AppSettingsStore.get(db, key: "snap_drag_enabled", default: "0") == "1",
                snapRestoreOnDrag: try AppSettingsStore.get(db, key: "snap_restore_on_drag", default: "1") == "1",
                snapCycleSizes: try AppSettingsStore.get(db, key: "snap_cycle_sizes", default: "1") == "1",
                snapGap: min(max(try int("snap_gap", d.snapGap), 0), 30),
                snapZones: SnapZones.decode(try AppSettingsStore.get(db, key: "snap_zones", default: "")),
                snapExcludedApps: try AppSettingsStore.get(db, key: "snap_excluded_apps", default: "")
                    .split(separator: "\n").map(String.init),
                middleClickEnabled: try AppSettingsStore.get(db, key: "middle_click_enabled", default: "0") == "1",
                middleClickGesture: MiddleClickGesture(rawValue: try AppSettingsStore.get(db, key: "middle_click_gesture", default: d.middleClickGesture.rawValue)) ?? d.middleClickGesture,
                middleClickExcludedApps: try AppSettingsStore.get(db, key: "middle_click_excluded_apps", default: "")
                    .split(separator: "\n").map(String.init),
                mouseScrollReversed: try AppSettingsStore.get(db, key: "mouse_scroll_reversed", default: "0") == "1",
                dockMiddleClickEnabled: try AppSettingsStore.get(db, key: "dock_middle_click_enabled", default: "0") == "1",
                switcherMiddleClickCloses: try AppSettingsStore.get(db, key: "switcher_middle_click_closes", default: "0") == "1"
            )
        }
    }

    public func update(_ settings: AppSettings) throws {
        try dbQueue.write { db in
            try AppSettingsStore.set(db, key: "system_temp_alert_threshold_celsius", value: String(settings.systemTempAlertThresholdCelsius))
            try AppSettingsStore.set(db, key: "battery_low_alert_threshold_percent", value: String(settings.batteryLowAlertThresholdPercent))
            try AppSettingsStore.set(db, key: "dock_click_enabled", value: settings.dockClickEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "dock_click_action", value: settings.dockClickAction.rawValue)
            try AppSettingsStore.set(db, key: "dock_click_excluded_apps", value: settings.dockClickExcludedApps.joined(separator: "\n"))
            try AppSettingsStore.set(db, key: "switcher_enabled", value: settings.switcherEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "switcher_shortcut", value: settings.switcherShortcut.rawValue)
            try AppSettingsStore.set(db, key: "switcher_scope", value: settings.switcherScope.rawValue)
            try AppSettingsStore.set(db, key: "switcher_thumbnails", value: settings.switcherThumbnails ? "1" : "0")
            try AppSettingsStore.set(db, key: "clipboard_enabled", value: settings.clipboardEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "clipboard_max_items", value: String(settings.clipboardMaxItems))
            try AppSettingsStore.set(db, key: "clipboard_max_days", value: String(settings.clipboardMaxDays))
            try AppSettingsStore.set(db, key: "clipboard_excluded_apps", value: settings.clipboardExcludedApps.joined(separator: "\n"))
            try AppSettingsStore.set(db, key: "clipboard_paste_directly", value: settings.clipboardPasteDirectly ? "1" : "0")
            try AppSettingsStore.set(db, key: "clipboard_copy_screenshots", value: settings.clipboardCopyScreenshots ? "1" : "0")
            try AppSettingsStore.set(db, key: "screenshot_thumbnail", value: settings.screenshotThumbnail ? "1" : "0")
            try AppSettingsStore.set(db, key: "code_scan_screenshots", value: settings.codeScanScreenshots ? "1" : "0")
            try AppSettingsStore.set(db, key: "keep_awake_minutes", value: String(settings.keepAwakeMinutes))
            try AppSettingsStore.set(db, key: "keep_awake_allow_display_sleep", value: settings.keepAwakeAllowDisplaySleep ? "1" : "0")
            try AppSettingsStore.set(db, key: "keep_awake_battery_minimum_percent", value: String(settings.keepAwakeBatteryMinimumPercent))
            try AppSettingsStore.set(db, key: "keep_awake_apps", value: settings.keepAwakeApps.joined(separator: "\n"))
            try AppSettingsStore.set(db, key: "color_picker_format", value: settings.colorPickerFormat.rawValue)
            try AppSettingsStore.set(db, key: "drop_zone_shake", value: settings.dropZoneShake ? "1" : "0")
            try AppSettingsStore.set(db, key: "drop_zone_top_edge", value: settings.dropZoneTopEdge ? "1" : "0")
            try AppSettingsStore.set(db, key: "convert_image_format", value: settings.convertImageFormat.rawValue)
            try AppSettingsStore.set(db, key: "convert_max_dimension", value: String(settings.convertMaxDimension))
            try AppSettingsStore.set(db, key: "convert_quality", value: String(settings.convertQuality))
            try AppSettingsStore.set(db, key: "convert_keep_metadata", value: settings.convertKeepMetadata ? "1" : "0")
            try AppSettingsStore.set(db, key: "convert_video_preset", value: settings.convertVideoPreset.rawValue)
            try AppSettingsStore.set(db, key: "memory_pressure_alerts", value: settings.memoryPressureAlerts ? "1" : "0")
            try AppSettingsStore.set(db, key: "drive_health_alerts", value: settings.driveHealthAlerts ? "1" : "0")
            try AppSettingsStore.set(db, key: "launcher_enabled", value: settings.launcherEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "launcher_pinch", value: settings.launcherPinch ? "1" : "0")
            try AppSettingsStore.set(db, key: "quit_idle_apps", value: IdleQuit.encode(settings.quitIdleApps))
            try AppSettingsStore.set(db, key: "extract_trash_archives", value: settings.extractTrashArchives ? "1" : "0")
            try AppSettingsStore.set(db, key: "archive_open_action", value: settings.archiveOpenAction.rawValue)
            try AppSettingsStore.set(db, key: "compress_format", value: settings.compressFormat.rawValue)
            try AppSettingsStore.set(db, key: "compress_level", value: settings.compressLevel.rawValue)
            try AppSettingsStore.set(db, key: "compress_part_size", value: String(settings.compressPartSize))
            try AppSettingsStore.set(db, key: "compress_each_item", value: settings.compressEachItem ? "1" : "0")
            try AppSettingsStore.set(db, key: "snap_enabled", value: settings.snapEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "snap_drag_enabled", value: settings.snapDragEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "snap_restore_on_drag", value: settings.snapRestoreOnDrag ? "1" : "0")
            try AppSettingsStore.set(db, key: "snap_cycle_sizes", value: settings.snapCycleSizes ? "1" : "0")
            try AppSettingsStore.set(db, key: "snap_gap", value: String(settings.snapGap))
            try AppSettingsStore.set(db, key: "snap_zones", value: SnapZones.encode(settings.snapZones))
            try AppSettingsStore.set(db, key: "snap_excluded_apps", value: settings.snapExcludedApps.joined(separator: "\n"))
            try AppSettingsStore.set(db, key: "middle_click_enabled", value: settings.middleClickEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "middle_click_gesture", value: settings.middleClickGesture.rawValue)
            try AppSettingsStore.set(db, key: "middle_click_excluded_apps", value: settings.middleClickExcludedApps.joined(separator: "\n"))
            try AppSettingsStore.set(db, key: "mouse_scroll_reversed", value: settings.mouseScrollReversed ? "1" : "0")
            try AppSettingsStore.set(db, key: "dock_middle_click_enabled", value: settings.dockMiddleClickEnabled ? "1" : "0")
            try AppSettingsStore.set(db, key: "switcher_middle_click_closes", value: settings.switcherMiddleClickCloses ? "1" : "0")
        }
    }
}

/// The key that opens the window switcher while ⌘ or ⌥ is held.
public enum SwitcherShortcut: String, Sendable, CaseIterable {
    /// Replaces the system's app switcher.
    case commandTab
    /// Leaves ⌘Tab to the system.
    case optionTab
}

/// Which windows the switcher lists.
public enum SwitcherScope: String, Sendable, CaseIterable {
    case allDesktops
    /// The desktop on each display, plus full-screen apps; see `SwitcherSpaces`.
    case currentDesktop
}
