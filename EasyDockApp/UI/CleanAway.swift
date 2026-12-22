import AppKit

/// CleanAway, the sibling app that frees space: opened when it is installed,
/// its download page otherwise.
@MainActor
enum CleanAway {
    static var installedURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.dangkhoabach.cleanaway")
    }

    static func openOrDownload(_ installed: URL?) {
        if let installed {
            NSWorkspace.shared.openApplication(at: installed, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(URL(string: "https://apps.dangkhoabach.vn/cleanaway")!)
        }
    }
}
