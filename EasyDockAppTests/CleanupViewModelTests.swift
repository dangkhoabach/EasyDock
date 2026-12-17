import Foundation
import Testing
@testable import EasyDockCore
@testable import EasyDock

@MainActor
@Suite struct CleanupViewModelTests {
    private let caches = "/Users/example/Library/Caches"

    /// A view model over two locations, one inside the other, with made-up
    /// entries: nothing here reads or changes a real folder.
    private func model() -> (CleanupViewModel, caches: JunkTarget, homebrew: JunkTarget) {
        let model = CleanupViewModel()
        let cachesTarget = JunkTarget(name: "App caches", detail: "", path: caches, mode: .contents, deletesPermanently: false)
        let homebrew = JunkTarget(name: "Homebrew cache", detail: "", path: caches + "/Homebrew", mode: .contents, deletesPermanently: false)
        model.junkTargets = [cachesTarget, homebrew]
        model.junkItems = [
            caches: [
                .init(id: caches + "/com.example.Big", bytes: 500),
                .init(id: caches + "/Homebrew", bytes: 300),
                .init(id: caches + "/ms-playwright", bytes: 200, needsReview: true),
                .init(id: caches + "/com.example.Open", bytes: 100, openApp: "Open"),
                .init(id: caches + "/org.swift.swiftpm", bytes: 50, isBuilding: true),
            ],
            homebrew.path: [.init(id: caches + "/Homebrew/downloads", bytes: 300)],
        ]
        // What a location offers leaves the download out.
        model.junkSizes = [caches: 950, homebrew.path: 300]
        return (model, cachesTarget, homebrew)
    }

    private func item(_ name: String, in model: CleanupViewModel) -> JunkCleanerService.Item {
        model.junkItems.values.joined().first { $0.name == name }!
    }

    /// Ticking a location takes all of it; its entries show ticked without
    /// being picked one by one, except what would be left and the download.
    @Test func tickingALocationTicksItsEntries() {
        let (model, target, _) = model()
        model.select(true, items: [item("com.example.Big", in: model)], in: target)
        #expect(model.selectedJunkBytes == 500)

        model.select(true, target: target)
        #expect(model.junkItemSelection.isEmpty)
        #expect(model.selectedJunkBytes == 950)
        #expect(model.isSelected(item("com.example.Big", in: model), in: target))
        #expect(model.isSelected(item("Homebrew", in: model), in: target))
        #expect(!model.isSelected(item("ms-playwright", in: model), in: target))
        #expect(!model.isSelected(item("com.example.Open", in: model), in: target))
        #expect(!model.isSelected(item("org.swift.swiftpm", in: model), in: target))
    }

    /// Unticking one entry of a ticked location keeps the others, one by one.
    @Test func untickingAnEntryOfATickedLocationKeepsTheOthers() {
        let (model, target, _) = model()
        model.select(true, target: target)
        model.select(false, items: [item("com.example.Big", in: model)], in: target)

        #expect(model.junkSelection.isEmpty)
        #expect(model.junkItemSelection == [caches + "/Homebrew"])
        #expect(model.selectedJunkBytes == 300)
        #expect(model.hasJunkSelection)
    }

    /// A download is never ticked by its location: only by itself, and
    /// then it counts on top of the location.
    @Test func aDownloadIsPickedOnlyByItself() {
        let (model, target, _) = model()
        model.select(true, target: target)
        model.select(true, items: [item("ms-playwright", in: model)], in: target)
        #expect(model.isSelected(item("ms-playwright", in: model), in: target))
        #expect(model.selectedJunkBytes == 1150)

        // Ticking the location again doesn't drop the pick.
        model.select(true, target: target)
        #expect(model.junkItemSelection == [caches + "/ms-playwright"])

        model.select(false, items: [item("ms-playwright", in: model)], in: target)
        #expect(model.junkItemSelection.isEmpty)
        #expect(model.junkSelection == [caches])
    }

    /// What a clean would leave can't be ticked.
    @Test func whatWouldBeLeftCannotBeTicked() {
        let (model, target, _) = model()
        model.select(true, items: [item("com.example.Open", in: model), item("org.swift.swiftpm", in: model)], in: target)
        #expect(!model.hasJunkSelection)
        #expect(model.selectedJunkBytes == 0)
    }

    /// A location inside another: an entry and the location it stands for,
    /// or an entry of the inner one and the outer one, count once.
    @Test func nestedPicksCountOnce() {
        let (model, target, homebrew) = model()
        model.select(true, items: [item("Homebrew", in: model)], in: target)
        model.select(true, target: homebrew)
        #expect(model.selectedJunkBytes == 300)

        model.select(false, target: homebrew)
        model.select(false, items: [item("Homebrew", in: model)], in: target)
        model.select(true, items: [item("downloads", in: model)], in: homebrew)
        model.select(true, target: target)
        #expect(model.selectedJunkBytes == 950)
    }

    private func copy(_ path: String, modified: TimeInterval, inode: UInt64) -> DuplicateFinder.File {
        .init(path: path, size: 4_000_000, allocated: 4_000_000, modified: Date(timeIntervalSince1970: modified), device: 1, inode: inode)
    }

    /// "All but the oldest" leaves one copy of every set, and says when a
    /// pick by hand would leave none.
    @Test func allButTheOldestLeavesOneCopyOfEachSet() {
        let model = CleanupViewModel()
        let films = DuplicateFinder.Group(id: "A", files: [copy("/d/film.mov", modified: 1, inode: 1), copy("/d/film 2.mov", modified: 2, inode: 2), copy("/d/film 3.mov", modified: 3, inode: 3)])
        let photos = DuplicateFinder.Group(id: "B", files: [copy("/d/a.heic", modified: 1, inode: 4), copy("/d/b.heic", modified: 2, inode: 5)])
        model.duplicateGroups = [films, photos]

        model.duplicateSelection = ["/d/film.mov"]
        model.selectAllButOldest(in: films)
        #expect(model.duplicateSelection == ["/d/film 2.mov", "/d/film 3.mov"])
        #expect(model.setsLosingEveryCopy == 0)

        model.selectAllButOldest()
        #expect(model.duplicateSelection == ["/d/film 2.mov", "/d/film 3.mov", "/d/b.heic"])
        #expect(model.selectedDuplicateBytes == 12_000_000)
        #expect(model.reclaimableDuplicateBytes == 12_000_000)

        model.duplicateSelection.insert("/d/a.heic")
        #expect(model.setsLosingEveryCopy == 1)
    }

    /// The kind filter narrows what is shown and what is picked.
    @Test func theKindFilterNarrowsTheListAndThePick() {
        let model = CleanupViewModel()
        model.scanResults = [
            LargeFileEntry(path: "/d/film.mov", sizeBytes: 900, modified: .distantPast),
            LargeFileEntry(path: "/d/setup.dmg", sizeBytes: 500, modified: .distantPast),
            LargeFileEntry(path: "/d/clip.mp4", sizeBytes: 100, modified: .distantPast),
        ]
        model.matchedBytes = 5_000
        model.fileSelection = ["/d/film.mov", "/d/setup.dmg"]
        #expect(model.visibleScanBytes == 5_000)

        model.kindFilter = .video
        #expect(model.visibleScanResults.map(\.name) == ["film.mov", "clip.mp4"])
        #expect(model.visibleScanBytes == 1_000)
        #expect(model.fileSelection == ["/d/film.mov"])

        model.kindFilter = .audio
        #expect(model.visibleScanResults.isEmpty)
        #expect(model.fileSelection.isEmpty)
    }

    /// The history keeps a line per clean: many names are cut to the first
    /// few and a count of the rest.
    @Test func aLongListOfNamesIsCutWithACount() {
        let names = (1...30).map { "file-\($0)" }
        let listed = CleanupViewModel.listed(names, limit: 12)
        #expect(listed.count == 13)
        #expect(listed.first == "file-1")
        #expect(listed.last == "+18")
        #expect(CleanupViewModel.listed(["a", "b"], limit: 12) == ["a", "b"])
    }
}
