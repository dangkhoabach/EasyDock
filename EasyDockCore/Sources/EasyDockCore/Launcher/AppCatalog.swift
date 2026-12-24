import Foundation

/// One app the grid shows.
public struct LauncherApp: Equatable, Sendable, Identifiable {
    /// Where it comes from, for the order a grid starts in.
    public enum Origin: Equatable, Sendable {
        /// One of macOS's own.
        case system
        /// In a Utilities folder.
        case utilities
        case other
    }

    /// The path it was found at; what a layout knows it by.
    public let path: String
    /// The same with links followed: Safari in `/Applications` is a link
    /// into a system volume.
    public let resolvedPath: String
    public let bundleID: String?
    /// The name under its icon, in the Mac's language.
    public let name: String

    public var id: String { path }

    public init(path: String, resolvedPath: String? = nil, bundleID: String? = nil, name: String) {
        self.path = path
        self.resolvedPath = resolvedPath ?? path
        self.bundleID = bundleID
        self.name = name
    }

    /// The bundle's name on disk without ".app": the English name on a Mac
    /// set to another language.
    public var fileName: String {
        let name = (path as NSString).lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    public var origin: Origin {
        let folders = resolvedPath.split(separator: "/").dropLast()
        if folders.contains("Utilities") { return .utilities }
        return resolvedPath.hasPrefix("/System/") ? .system : .other
    }
}

/// Finding the apps on the Mac: which folders are looked in, how deep, and
/// what counts as one app.
public enum AppCatalog {
    /// What a folder holds, as the walk needs it.
    public struct Entry: Equatable, Sendable {
        public let name: String
        public let isDirectory: Bool

        public init(name: String, isDirectory: Bool) {
            self.name = name
            self.isDirectory = isDirectory
        }
    }

    /// Apps are looked for here. Not `/System/Library/CoreServices`: what
    /// lies there is opened by macOS itself, not by the user.
    public static func roots(home: String) -> [String] {
        ["/Applications", "/System/Applications", home + "/Applications"]
    }

    /// `/Applications/Utilities/Some Suite/Tool.app` is as deep as an app
    /// is looked for.
    public static let depth = 3

    /// The apps under `roots`. Nothing inside an app is looked at: the apps
    /// an app carries within it are its own.
    public static func appPaths(under roots: [String], depth: Int = AppCatalog.depth, contents: (String) -> [Entry]) -> [String] {
        var found: [String] = []
        func walk(_ folder: String, level: Int) {
            for entry in contents(folder).sorted(by: { $0.name < $1.name }) where !entry.name.hasPrefix(".") {
                let path = folder + "/" + entry.name
                if entry.name.hasSuffix(".app") {
                    found.append(path)
                } else if entry.isDirectory, level < depth {
                    walk(path, level: level + 1)
                }
            }
        }
        for root in roots { walk(root, level: 1) }
        return found
    }

    /// One entry for each app: the same app reached twice, by a link and
    /// by its own path, is kept under the path found first. `excluding`:
    /// bundle identifiers left out, EasyDock's own helper on the Dock.
    public static func catalog(_ found: [LauncherApp], excluding: Set<String> = []) -> [LauncherApp] {
        var seen = Set<String>()
        var apps: [LauncherApp] = []
        for app in found {
            if let bundleID = app.bundleID, excluding.contains(bundleID) { continue }
            guard seen.insert(app.resolvedPath).inserted else { continue }
            apps.append(app)
        }
        return apps
    }
}
