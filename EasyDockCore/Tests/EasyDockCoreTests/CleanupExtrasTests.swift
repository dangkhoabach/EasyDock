import Foundation
import Testing
@testable import EasyDockCore

/// The uninstaller's matching, the developer tools' output and the age of a
/// download.
@Suite struct CleanupExtrasTests {
    private func matches(_ entry: String, _ folder: String, id: String = "com.example.Notes", name: String = "Notes") -> Bool {
        AppLeftovers.match(entry, in: folder, app: AppFootprint(bundleID: id, name: name, path: "/Applications/\(name).app")) != nil
    }

    @Test func theAppsOwnFilesAreFound() {
        #expect(matches("com.example.Notes", "Containers"))
        #expect(matches("com.example.notes.plist", "Preferences"))
        #expect(matches("com.example.Notes.savedState", "Saved Application State"))
        #expect(matches("com.example.Notes.binarycookies", "Cookies"))
        #expect(matches("com.example.Notes.0A1B2C3D-1111-2222-3333-444455556666.plist", "Preferences/ByHost"))
        #expect(matches("com.example.Notes.001122aabbcc.plist", "Preferences/ByHost"))
        #expect(matches("com.example.Notes.plist", "LaunchAgents"))
        #expect(matches("ABCDE12345.com.example.Notes", "Group Containers"))
        #expect(matches("Notes", "Application Support"))
    }

    @Test func anotherAppSharingThePrefixOrTheNameIsLeftAlone() {
        #expect(!matches("com.example.Notes.canary", "Application Support"))
        #expect(!matches("com.example.Notes.canary.plist", "Preferences"))
        #expect(!matches("com.example.NotesPro", "Containers"))
        #expect(!matches("Notes", "Preferences"))
        #expect(!matches("com.example.Notes.canary.0A1B2C3D-1111-2222-3333-444455556666.plist", "Preferences/ByHost"))
        #expect(!matches("com.example.Notes.helper.plist", "LaunchAgents"))
        #expect(!matches("Go", "Caches", name: "Go"))
        #expect(!matches("anything", "Caches", id: ""))
    }

    /// A folder named after the app may be shared with another edition of
    /// it, so it is told apart from the app's own files.
    @Test func aMatchByNameIsMarkedAsSuch() {
        let notes = AppFootprint(bundleID: "com.example.Notes", name: "Notes", path: "/Applications/Notes.app")
        #expect(AppLeftovers.match("Notes", in: "Application Support", app: notes) == .name)
        #expect(AppLeftovers.match("com.example.Notes", in: "Caches", app: notes) == .identifier)
    }

    @Test func systemAppsAndEasyDockAreNeverOffered() {
        #expect(AppLeftovers.isProtected(bundleID: "com.apple.Safari", path: "/Applications/Safari.app"))
        #expect(AppLeftovers.isProtected(bundleID: "com.example.Tool", path: "/System/Applications/Tool.app"))
        #expect(AppLeftovers.isProtected(bundleID: "com.dangkhoabach.easydock", path: "/Applications/EasyDock.app"))
        #expect(AppLeftovers.isProtected(bundleID: nil, path: "/Applications/Broken.app"))
        #expect(!AppLeftovers.isProtected(bundleID: "com.example.Notes", path: "/Applications/Notes.app"))
    }

    @Test func unavailableSimulatorsAreCounted() {
        let json = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"name":"iPhone 15"},{"name":"iPad"}],"com.apple.CoreSimulator.SimRuntime.iOS-16-4":[{"name":"iPhone 14"}]}}"#
        #expect(DeveloperCleanup.unavailableSimulatorCount(fromJSON: Data(json.utf8)) == 3)
        #expect(DeveloperCleanup.unavailableSimulatorCount(fromJSON: Data(#"{"devices":{}}"#.utf8)) == 0)
        #expect(DeveloperCleanup.unavailableSimulatorCount(fromJSON: Data("not json".utf8)) == nil)
    }

    @Test func homebrewsDryRunSizeIsRead() {
        let output = """
            Would remove: /Users/me/Library/Caches/Homebrew/wget--1.21.bottle.tar.gz (1.5MB)
            ==> This operation would free approximately 312.4MB of disk space.
            """
        #expect(DeveloperCleanup.brewReclaimable(fromDryRun: output) == "312.4MB")
        #expect(DeveloperCleanup.brewReclaimable(fromDryRun: "") == nil)
    }

    /// Only what `simctl` itself calls deletable is offered, with the
    /// simulators that would stop working.
    @Test func listsTheSimulatorRuntimesThatCanBeDeleted() throws {
        let runtimes = """
        {
          "AAAA-1111": {"build": "24A434", "deletable": true, "identifier": "AAAA-1111", "kind": "Patchable Cryptex Disk Image",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "runtimeBundlePath": "/private/var/run/mnt/x/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.0.simruntime",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0", "sizeBytes": 8067000161, "state": "Ready", "version": "27.0"},
          "BBBB-2222": {"build": "22C150", "deletable": false, "identifier": "BBBB-2222", "sizeBytes": 7000000000, "state": "Ready",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-2", "version": "26.2"},
          "CCCC-3333": {"build": "23J352", "deletable": true, "identifier": "CCCC-3333", "platformIdentifier": "com.apple.platform.appletvsimulator",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.tvOS-26-0", "sizeBytes": 3900000000, "state": "Ready", "version": "26.0"},
          "DDDD-4444": {"build": "22A100", "deletable": true, "identifier": "DDDD-4444", "sizeBytes": 9000000000, "state": "Deleting", "version": "26.0"}
        }
        """
        let devices = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-27-0": [{"name": "iPhone 18", "state": "Shutdown"}, {"name": "iPad", "state": "Booted"}],
          "com.apple.CoreSimulator.SimRuntime.tvOS-26-0": []
        }}
        """
        let found = try #require(DeveloperCleanup.simulatorRuntimes(fromJSON: Data(runtimes.utf8), devices: Data(devices.utf8)))
        #expect(found == [
            .init(id: "AAAA-1111", name: "iOS 27.0", build: "24A434", bytes: 8_067_000_161, simulators: 2, hasBootedSimulator: true),
            .init(id: "CCCC-3333", name: "tvOS 26.0", build: "23J352", bytes: 3_900_000_000),
        ])
        #expect(DeveloperCleanup.simulatorRuntimes(fromJSON: Data(runtimes.utf8))?.first?.simulators == 0)
        #expect(DeveloperCleanup.simulatorRuntimes(fromJSON: Data("{}".utf8)) == [])
        #expect(DeveloperCleanup.simulatorRuntimes(fromJSON: Data("not json".utf8)) == nil)
    }

    @Test func readsWhatDockersBuildCacheWouldGiveBack() {
        let lines = """
        {"Active":"2","Reclaimable":"1.2GB (35%)","Size":"3.4GB","TotalCount":"5","Type":"Images"}
        {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Containers"}
        {"Active":"0","Reclaimable":"812.5MB","Size":"812.5MB","TotalCount":"140","Type":"Build Cache"}
        """
        #expect(DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: lines) == "812.5MB")
        let list = #"[{"Type":"Images","Reclaimable":"1GB"},{"Type":"Build Cache","Reclaimable":"2.1GB"}]"#
        #expect(DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: list) == "2.1GB")
        #expect(DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: #"{"Type":"Build Cache","Reclaimable":"0B"}"#) == nil)
        #expect(DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: #"{"Type":"Images","Reclaimable":"1GB"}"#) == nil)
        #expect(DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: "Cannot connect to the Docker daemon") == nil)
    }

    @Test func aDownloadIsOldOnlyPastTheChosenAge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(OldDownloads.isOld(addedAt: now - 31 * 86_400, olderThanDays: 30, now: now))
        #expect(!OldDownloads.isOld(addedAt: now - 29 * 86_400, olderThanDays: 30, now: now))
    }
}

@Suite struct OrphanLeftoversTests {
    @Test func identifiersAreReadFromNames() {
        #expect(OrphanLeftovers.bundleID(fromEntry: "com.example.Notes.plist") == "com.example.Notes")
        #expect(OrphanLeftovers.bundleID(fromEntry: "com.example.Notes.savedState") == "com.example.Notes")
        #expect(OrphanLeftovers.bundleID(fromEntry: "io.my-app.desktop_2") == "io.my-app.desktop_2")
        #expect(OrphanLeftovers.bundleID(fromEntry: "com.example.Notes") == "com.example.Notes")
    }

    /// Folders named after an app, a version or a vendor, and two-part names, aren't identifiers.
    @Test func otherNamesAreNot() {
        #expect(OrphanLeftovers.bundleID(fromEntry: "Google") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: "Code Cache") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: "1.2.3") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: "com.example") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: "com..example.App") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: "com.example.My App") == nil)
        #expect(OrphanLeftovers.bundleID(fromEntry: ".com.example.App") == nil)
    }

    @Test func anIdentifierOwnedByAnInstalledAppIsNoOrphan() {
        let installed: Set<String> = ["com.example.App"]
        let isInstalled = { installed.contains($0) }
        #expect(!OrphanLeftovers.isOrphan("com.example.App", isInstalled: isInstalled))
        #expect(!OrphanLeftovers.isOrphan("com.example.App.helper.cache", isInstalled: isInstalled))
        #expect(OrphanLeftovers.isOrphan("com.example.Gone", isInstalled: isInstalled))
        // The vendor prefix alone is not an app.
        #expect(OrphanLeftovers.isOrphan("com.example.AppTwo", isInstalled: isInstalled))
        #expect(!OrphanLeftovers.isOrphan("com.apple.Safari.SafeBrowsing", isInstalled: { _ in false }))
    }
}

@Suite struct AppRemovalTests {
    @Test func onlyTheWatchedFoldersAndFoldersOfApps() {
        let roots = ["/Applications", "/Users/me/Applications"]
        #expect(AppRemoval.root(forChangeAt: "/Applications/", roots: roots) == "/Applications")
        #expect(AppRemoval.root(forChangeAt: "/Users/me/Applications", roots: roots) == "/Users/me/Applications")
        #expect(AppRemoval.root(forChangeAt: "/Applications/Adobe Photoshop 2026", roots: roots) == "/Applications")
        #expect(AppRemoval.root(forChangeAt: "/Applications/Xcode.app", roots: roots) == nil)
        #expect(AppRemoval.root(forChangeAt: "/Applications/Xcode.app/Contents", roots: roots) == nil)
        #expect(AppRemoval.root(forChangeAt: "/Applications/Adobe Photoshop 2026/Photoshop.app/Contents", roots: roots) == nil)
    }

    /// LaunchServices keeps a copy in the Trash on its list; it doesn't count.
    @Test func aCopyInTheTrashIsNotLive() {
        let paths = ["/Users/me/.Trash/Notes.app", "/Users/me/Applications/Notes.app", "/Volumes/Old/Notes.app"]
        #expect(AppRemoval.liveCopies(paths) { $0 != "/Volumes/Old/Notes.app" } == ["/Users/me/Applications/Notes.app"])
    }
}
