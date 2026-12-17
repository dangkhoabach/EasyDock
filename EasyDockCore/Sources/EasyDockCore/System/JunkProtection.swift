import Foundation

/// What sits in a cache folder and must stay when the folder is emptied.
///
/// Two kinds. The caches macOS's sign-in, iCloud and payment services keep:
/// without them those services ask for the login keychain again and again,
/// and a few of them macOS won't let go at all, so the clean never finishes.
/// And what tools download into a cache folder that isn't a cache: AI models
/// and the browsers of test tools come back only when someone installs them
/// again.
///
/// Matching too much is the safe side: the entry just stays, and the
/// sign-in caches hold next to nothing.
public enum JunkProtection {
    private static let names: Set<String> = [
        "cloudkit", "familycircle", "passkit", "com.apple.akd", "com.apple.containermanagerd",
    ]
    /// Anywhere in the name: the services are named in several ways
    /// (`com.apple.amsaccountsd`, `com.apple.iCloudNotificationAgent`).
    /// Password managers keep unlock state and input methods their learned
    /// words next to their caches.
    private static let fragments = [
        "account", "icloud", "itunescloud", "appleid", "authkit", "authentication", "authorization",
        "identityservice", "keychain", "passkit", "screentime",
        "1password", "agilebits", "bitwarden", "lastpass", "dashlane", "keepass", "authy", "yubico",
        "inputmethod",
    ]
    /// Finder, the Dock, Control Center and System Settings can show blank
    /// panels until the next login without theirs; a company's security
    /// agent can report a change to its files as an attack.
    private static let prefixes = [
        "com.apple.finder", "com.apple.dock", "com.apple.controlcenter", "com.apple.systempreferences",
        "com.apple.settings", "com.apple.systemsettings",
        "com.crowdstrike.", "com.sentinelone.", "com.sentinel-labs.", "com.eset.", "com.jamf.", "com.jamfsoftware.",
        "com.paloaltonetworks.", "com.cisco.anyconnect", "com.cisco.secureclient",
    ]
    /// Downloads, not caches.
    private static let downloads: Set<String> = [
        "huggingface", "torch", "whisper", "lm-studio", "ms-playwright", "ms-playwright-go", "puppeteer", "codex-runtimes",
    ]

    /// Whether `entry`, directly inside the location at `path`, stays.
    /// Only `~/Library/Caches`, `~/.cache` and `~/Library/Logs` hold any.
    public static func isProtected(_ entry: String, inTargetAt path: String) -> Bool {
        let name = entry.lowercased()
        if path.hasSuffix("/Library/Caches") {
            return names.contains(name) || downloads.contains(name)
                || fragments.contains(where: name.contains) || prefixes.contains(where: name.hasPrefix)
        }
        if path.hasSuffix("/.cache") { return downloads.contains(name) }
        // macOS refuses to let this one go.
        if path.hasSuffix("/Library/Logs") { return name == "diagnosticreportsfornewhardware" }
        return false
    }

    /// Whether a protected entry is one of the downloads: it stays when
    /// its location is emptied, but can go when it is picked by itself,
    /// by someone who knows it has to be installed again.
    public static func needsReview(_ entry: String, inTargetAt path: String) -> Bool {
        (path.hasSuffix("/Library/Caches") || path.hasSuffix("/.cache")) && downloads.contains(entry.lowercased())
    }
}

/// Telling a build cache a build tool is writing to from one that can go.
/// An open app's cache is known by its name (`JunkInUse`); a build cache is
/// named after a project, so it is known by the tools that use its folder.
public enum JunkBuildTools {
    private static let apple: Set<String> = [
        "xcode", "xcodebuild", "xcbbuildservice", "swbbuildservice", "swift", "swiftc", "swift-build", "swift-test",
        "swift-run", "swift-package", "swift-frontend", "clang",
    ]
    /// The end of a location's path, and the programs that write there.
    private static let rules: [(folder: String, tools: Set<String>)] = [
        ("/Library/Developer/Xcode/DerivedData", apple),
        ("/Library/Developer/Xcode/Archives", apple),
        ("/Library/Caches/org.swift.swiftpm", apple),
        // The compiler's module cache, in macOS's per-user cache folder.
        ("/C/clang", apple),
        ("/.nuget/packages", ["dotnet", "msbuild", "nuget"]),
        ("/.npm/_cacache", ["npm", "npx"]),
        ("/Library/Caches/Yarn", ["yarn", "yarnpkg"]),
        ("/Library/pnpm/store", ["pnpm", "pnpx"]),
        ("/Library/Caches/pip", ["pip", "pip3"]),
        ("/.gradle/caches", ["gradle", "gradlew"]),
        ("/Library/Caches/CocoaPods", ["pod"]),
        ("/Library/Caches/Homebrew", ["brew"]),
        ("/.cargo/registry", ["cargo", "rustc"]),
    ]

    /// The programs that write to `path`: a location, or an item inside one.
    public static func tools(writingTo path: String) -> Set<String> {
        rules.first { path.hasSuffix($0.folder) || path.contains($0.folder + "/") }?.tools ?? []
    }

    /// Whether one of the `running` programs (`programNames`) writes to `path`.
    public static func isBusy(_ path: String, running: Set<String>) -> Bool {
        !tools(writingTo: path).isDisjoint(with: running)
    }

    /// The programs a process may be, lowercased, from its arguments: the
    /// file names of the first few, without a script's ending. npm runs as
    /// `node …/npm-cli.js`, Homebrew as `ruby …/brew.rb`, Gradle as a `java`
    /// that names it somewhere on its command line.
    public static func programNames(arguments: [String]) -> Set<String> {
        var names: Set<String> = []
        for argument in arguments.prefix(6) {
            var name = (argument as NSString).lastPathComponent.lowercased()
            if let ending = ["-cli.js", ".js", ".cjs", ".mjs", ".rb", ".py"].first(where: name.hasSuffix) {
                name = String(name.dropLast(ending.count))
            }
            names.insert(name)
            // A Node tool can rename its process: "npm install".
            if let first = name.split(separator: " ").first { names.insert(String(first)) }
        }
        if arguments.contains(where: { $0.lowercased().contains("gradle") }) { names.insert("gradle") }
        return names
    }

    /// A process's arguments from what `sysctl` gives for `KERN_PROCARGS2`:
    /// their number, the program's path, padding, then each argument ended
    /// by a zero byte, and the environment after them.
    public static func arguments(fromProcArgs bytes: [UInt8]) -> [String] {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var rest = bytes[countSize...]
        guard let pathEnd = rest.firstIndex(of: 0) else { return [] }
        rest = rest[pathEnd...].drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < count, !rest.isEmpty {
            let end = rest.firstIndex(of: 0) ?? rest.endIndex
            arguments.append(String(decoding: rest[..<end], as: UTF8.self))
            rest = rest[end...].dropFirst()
        }
        return arguments
    }
}
