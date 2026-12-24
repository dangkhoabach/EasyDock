import AppKit
import EasyDockCore

/// Finds the apps the grid shows: the folders, the depth and what counts as
/// one app are `AppCatalog`'s; this reads the disk for it. Run when the
/// grid opens; nothing is watched while it is closed.
enum AppScanner {
    /// EasyDock's own helper that opens the grid from the Dock.
    static let helperBundleID = (Bundle.main.bundleIdentifier ?? "com.dangkhoabach.easydock") + ".allapps"

    static func scan(home: String = NSHomeDirectory()) -> [LauncherApp] {
        let files = FileManager.default
        let paths = AppCatalog.appPaths(under: AppCatalog.roots(home: home)) { folder in
            let urls = (try? files.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            return urls.map { url in
                AppCatalog.Entry(name: url.lastPathComponent, isDirectory: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
            }
        }
        let found = paths.map { path in
            LauncherApp(path: path, resolvedPath: URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
                        bundleID: Bundle(path: path)?.bundleIdentifier, name: displayName(of: path))
        }
        return AppCatalog.catalog(found, excluding: [helperBundleID])
    }

    /// The name Finder shows, in the Mac's language, without ".app".
    static func displayName(of path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
