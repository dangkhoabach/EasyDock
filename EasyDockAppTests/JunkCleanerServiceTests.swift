import Foundation
import GRDB
import Testing
@testable import EasyDockCore
@testable import EasyDock

@Suite struct JunkCleanerServiceTests {
    private let home = "/Users/example"

    private func target(
        name: String = "Cache", path: String, deletesPermanently: Bool
    ) -> JunkTarget {
        JunkTarget(
            name: name, detail: "", path: path,
            mode: .contents, deletesPermanently: deletesPermanently
        )
    }

    /// The Trash is the one place the app deletes outright, because it cannot
    /// be moved into itself.
    @Test func theTrashMaySkipTheTrash() {
        let trash = target(name: "Trash", path: home + "/.Trash", deletesPermanently: true)
        #expect(JunkCleanerService.maySkipTheTrash(trash, homeDirectory: home))
    }

    /// The regression this guards: permission to delete outright is pinned to
    /// the path, not to the flag. A future target copy-pasted with
    /// `deletesPermanently: true` still only reaches the Trash, so the
    /// mistake costs nothing instead of destroying a cache tree for good.
    @Test func aNonTrashTargetNeverSkipsTheTrashEvenWhenItClaimsTo() {
        let mislabelled = target(path: home + "/Library/Caches", deletesPermanently: true)
        #expect(!JunkCleanerService.maySkipTheTrash(mislabelled, homeDirectory: home))
    }

    @Test func anOrdinaryTargetDoesNotSkipTheTrash() {
        let ordinary = target(path: home + "/Library/Caches", deletesPermanently: false)
        #expect(!JunkCleanerService.maySkipTheTrash(ordinary, homeDirectory: home))
    }

    /// A relocated cache — moved to another volume and symlinked back — must
    /// be recognised, because `contentsOfDirectory` follows the link and would
    /// empty the destination instead of the folder the user selected.
    @Test func detectsASymlinkedTargetPath() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("JunkCleanerServiceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let real = root.appendingPathComponent("real-cache")
        let link = root.appendingPathComponent("linked-cache")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        #expect(JunkCleanerService.isRelocated(link.path))
        #expect(!JunkCleanerService.isRelocated(real.path))
    }

    /// Emptying the Trash takes what `removeItem` alone refused — a locked
    /// file, an app bundle's read-only folders — from every Trash folder,
    /// and counts iCloud Drive's as still there, for Finder to empty.
    /// Run on folders of its own, never the real Trash.
    @Test func emptyingTheTrashTakesLockedAndReadOnlyItemsFromEveryFolder() throws {
        let fileManager = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("JunkCleanerServiceTests-\(UUID().uuidString)")
        defer { try? TrashFolders.removePermanently(root) }
        let home = root.appendingPathComponent("home-trash")
        let volume = root.appendingPathComponent("volume-trash")
        let iCloud = root.appendingPathComponent("icloud-trash")
        for folder in [home, volume, iCloud] {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let bytes = Data(repeating: 1, count: 64 * 1024)

        let bundle = home.appendingPathComponent("Old.app/Contents")
        try fileManager.createDirectory(at: bundle, withIntermediateDirectories: true)
        try bytes.write(to: bundle.appendingPathComponent("Info.plist"))
        try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bundle.path)
        let locked = home.appendingPathComponent("locked.zip")
        try bytes.write(to: locked)
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        try bytes.write(to: volume.appendingPathComponent("movie.mov"))
        try bytes.write(to: iCloud.appendingPathComponent("note.pages"))

        let result = JunkCleanerService.emptyTrash(local: [home.path, volume.path], iCloud: [iCloud.path])

        #expect(try fileManager.contentsOfDirectory(atPath: home.path).isEmpty)
        #expect(try fileManager.contentsOfDirectory(atPath: volume.path).isEmpty)
        #expect(result.freed >= 3 * 64 * 1024)
        #expect(result.iCloud >= 64 * 1024)
        #expect(result.left == result.iCloud)
        #expect(fileManager.fileExists(atPath: iCloud.appendingPathComponent("note.pages").path))
    }

    /// An open app's cache and a folder macOS won't list are left without
    /// counting as failures; the rest moves, measured as it goes, and is
    /// recorded where it went so it can be deleted for good later. A
    /// folder of its own stands in for the Trash.
    @Test func leavesOpenAppsAndProtectedFoldersAndRecordsTheRest() async throws {
        let fileManager = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("JunkCleanerServiceTests-\(UUID().uuidString)")
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("Library/Caches/Protected").path)
            try? TrashFolders.removePermanently(root)
        }
        // An entry belongs to an open app by its name only in the folders named after apps.
        let caches = root.appendingPathComponent("Library/Caches"), trash = root.appendingPathComponent("trash")
        for folder in ["com.example.Open", "com.example.Closed", "Protected"] {
            try fileManager.createDirectory(at: caches.appendingPathComponent(folder), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 64 * 1024).write(to: caches.appendingPathComponent(folder + "/cache.db"))
        }
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: caches.appendingPathComponent("Protected").path)
        let database = try AppDatabase(inMemory: DatabaseQueue())
        let ledger = TrashLedger(dbQueue: database.dbQueue)
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)
        let service = JunkCleanerService(
            targets: [target],
            discard: { url in
                let moved = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: moved)
                return moved
            },
            ledger: ledger,
            running: { [AppFootprint(bundleID: "com.example.Open", name: "Open", path: "/Applications/Open.app")] }
        )

        let result = await service.clean(paths: [caches.path])

        #expect(result.inUse == ["Open"])
        #expect(result.skipped.isEmpty)
        #expect(result.freedBytes >= 64 * 1024)
        #expect(try fileManager.contentsOfDirectory(atPath: trash.path) == ["com.example.Closed"])
        #expect(try ledger.entries().map(\.trashPath) == [trash.appendingPathComponent("com.example.Closed").path])
        #expect(try ledger.entries().first?.bytes == result.freedBytes)
    }

    /// A folder to stand in for the home folder, and one for the Trash.
    private func scratch() throws -> (home: URL, trash: URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("JunkCleanerServiceTests-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home"), trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        return (home, trash)
    }

    private func fill(_ folder: URL, with names: [String]) throws {
        for name in names {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 64 * 1024).write(to: folder.appendingPathComponent(name + "/cache.db"))
        }
    }

    private func service(_ target: JunkTarget, trash: URL, tools: Set<String> = []) -> JunkCleanerService {
        JunkCleanerService(
            targets: [target],
            discard: { url in
                let moved = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: moved)
                return moved
            },
            ledger: nil,
            running: { [] },
            runningTools: { tools }
        )
    }

    /// What sign-in and iCloud depend on, and downloads kept in the cache
    /// folder, stay, and the size shown is what would move, without them.
    @Test func keepsWhatMustStayAndLeavesItOutOfTheSize() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let caches = home.appendingPathComponent("Library/Caches")
        try fill(caches, with: ["CloudKit", "com.apple.akd", "huggingface", "com.example.App"])
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)

        let whole = JunkCleanerService.directorySize(at: caches.path)
        let items = JunkCleanerService.items(of: target, running: [], tools: [])
        let offered = JunkCleanerService.offeredBytes(items)
        // The download is listed, apart from the size; what sign-in needs is not listed at all.
        #expect(items.map(\.name).sorted() == ["com.example.App", "huggingface"])
        #expect(items.first { $0.name == "huggingface" }?.needsReview == true)
        #expect(offered == JunkCleanerService.itemSize(at: caches.appendingPathComponent("com.example.App").path))
        #expect(offered < whole)

        let result = await service(target, trash: trash).clean(paths: [caches.path])

        #expect(result.skipped.isEmpty)
        #expect(result.freedBytes == offered)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == ["com.example.App"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path).sorted() == ["CloudKit", "com.apple.akd", "huggingface"])
    }

    /// One entry picked inside a location goes by itself. A download kept
    /// in the cache folder goes when it is the one picked; what sign-in
    /// depends on stays even then, and so does anything that is not an
    /// entry of a location.
    @Test func takesOnlyThePickedEntries() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let caches = home.appendingPathComponent("Library/Caches")
        try fill(caches, with: ["CloudKit", "huggingface", "com.example.App", "com.example.Other"])
        try fill(home.appendingPathComponent("Documents"), with: ["Thesis"])
        try fill(caches.appendingPathComponent("com.example.Other"), with: ["Deeper"])
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)
        func entry(_ name: String) -> String { caches.appendingPathComponent(name).path }

        let result = await service(target, trash: trash).clean(paths: [], items: [
            entry("com.example.App"), entry("huggingface"), entry("CloudKit"), entry("Gone"),
            entry("com.example.Other/Deeper"), home.appendingPathComponent("Documents/Thesis").path,
        ])

        #expect(result.skipped.isEmpty)
        #expect(result.freedBytes >= 2 * 64 * 1024)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted() == ["com.example.App", "huggingface"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path).sorted() == ["CloudKit", "com.example.Other"])
        #expect(FileManager.default.fileExists(atPath: entry("com.example.Other/Deeper/cache.db")))
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Documents/Thesis/cache.db").path))
    }

    /// The checks of a whole clean hold for a picked entry: an open app's
    /// cache and a build cache in use are left, and said.
    @Test func leavesAPickedEntryThatIsInUse() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let caches = home.appendingPathComponent("Library/Caches")
        try fill(caches, with: ["com.example.Open", "org.swift.swiftpm", "com.example.Closed"])
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)
        let open = AppFootprint(bundleID: "com.example.Open", name: "Open", path: "/Applications/Open.app")
        let service = JunkCleanerService(
            targets: [target],
            discard: { url in
                let moved = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: moved)
                return moved
            },
            ledger: nil, running: { [open] }, runningTools: { ["swift-build"] }
        )

        let items = JunkCleanerService.items(of: target, running: [open], tools: ["swift-build"])
        #expect(items.first { $0.name == "com.example.Open" }?.openApp == "Open")
        #expect(items.first { $0.name == "org.swift.swiftpm" }?.isBuilding == true)
        #expect(items.first { $0.name == "com.example.Closed" }.map { $0.openApp == nil && !$0.isBuilding } == true)

        let result = await service.clean(paths: [], items: Set(items.map(\.id)))

        #expect(result.inUse == ["Open"])
        #expect(result.building == ["Caches"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == ["com.example.Closed"])
    }

    /// In Application Support an entry is an app's folder, and only its
    /// cache folders go: the rest of the folder is the app's data.
    @Test func aPickedAppInApplicationSupportLosesOnlyItsCacheFolders() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let support = home.appendingPathComponent("Library/Application Support")
        try fill(support.appendingPathComponent("Alpha"), with: ["GPUCache", "Local Storage"])
        try fill(support.appendingPathComponent("Beta"), with: ["Code Cache", "IndexedDB"])
        let target = JunkTarget(name: "Web caches", detail: "", path: support.path, mode: .chromiumCaches, deletesPermanently: false)

        let items = JunkCleanerService.items(of: target, running: [], tools: [])
        #expect(items.map(\.name) == ["Alpha", "Beta"])
        #expect(items.first?.bytes == JunkCleanerService.itemSize(at: support.appendingPathComponent("Alpha/GPUCache").path))

        let result = await service(target, trash: trash).clean(paths: [], items: [support.appendingPathComponent("Alpha").path])

        #expect(result.skipped.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == ["GPUCache"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("Alpha").path) == ["Local Storage"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("Beta").path).sorted() == ["Code Cache", "IndexedDB"])
    }

    /// A whole location and one of its own entries picked together: the
    /// entry goes with the location and is counted once.
    @Test func anEntryOfATickedLocationIsCountedOnce() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let caches = home.appendingPathComponent("Library/Caches")
        try fill(caches, with: ["com.example.App", "com.example.Other"])
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)
        let offered = JunkCleanerService.offeredBytes(JunkCleanerService.items(of: target, running: [], tools: []))

        let result = await service(target, trash: trash).clean(paths: [caches.path], items: [caches.appendingPathComponent("com.example.App").path])

        #expect(result.skipped.isEmpty)
        #expect(result.freedBytes == offered)
        #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path).isEmpty)
    }

    /// A build in progress writes to its cache: taking it would break the
    /// build and the tool would write it again, into the Trash.
    @Test func leavesABuildCacheWhileItsToolRuns() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let derivedData = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        try fill(derivedData, with: ["App-abc"])
        let target = JunkTarget(name: "DerivedData", detail: "", path: derivedData.path, mode: .contents, deletesPermanently: false)

        let during = await service(target, trash: trash, tools: ["finder", "xcodebuild"]).clean(paths: [derivedData.path])
        #expect(during.building == ["DerivedData"])
        #expect(during.skipped.isEmpty)
        #expect(during.freedBytes == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)

        let after = await service(target, trash: trash, tools: ["finder"]).clean(paths: [derivedData.path])
        #expect(after.building.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == ["App-abc"])
    }

    /// The package caches inside `~/Library/Caches` are met one by one when
    /// all of it is emptied: only the one being written to stays.
    @Test func leavesOnlyTheBusyToolCacheWhenTheAppCachesAreEmptied() async throws {
        let (home, trash) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let caches = home.appendingPathComponent("Library/Caches")
        try fill(caches, with: ["org.swift.swiftpm", "com.example.App"])
        let target = JunkTarget(name: "Caches", detail: "", path: caches.path, mode: .contents, deletesPermanently: false)

        let result = await service(target, trash: trash, tools: ["swift-build"]).clean(paths: [caches.path])

        #expect(result.building == ["Caches"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == ["com.example.App"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path) == ["org.swift.swiftpm"])
    }

    /// A folder above the target moved to another volume and linked back
    /// relocates the target just as a link at the target does.
    @Test func detectsALinkAboveTheTarget() throws {
        let (home, _) = try scratch()
        defer { try? TrashFolders.removePermanently(home.deletingLastPathComponent()) }
        let fileManager = FileManager.default
        let real = home.appendingPathComponent("Elsewhere")
        try fileManager.createDirectory(at: real.appendingPathComponent("Xcode/DerivedData"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home.appendingPathComponent("Library"), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: home.appendingPathComponent("Library/Developer"), withDestinationURL: real)

        let linked = home.appendingPathComponent("Library/Developer/Xcode/DerivedData").path
        #expect(JunkCleanerService.isRelocated(linked, homeDirectory: home.path))
        #expect(!JunkCleanerService.isRelocated(real.appendingPathComponent("Xcode/DerivedData").path, homeDirectory: home.path))
    }

    /// The names come from real processes: this one is among them.
    @Test func readsTheNamesOfRunningPrograms() {
        let names = JunkCleanerService.runningPrograms()
        #expect(!names.isEmpty)
        #expect(names.contains(ProcessInfo.processInfo.processName.lowercased()))
    }
}
