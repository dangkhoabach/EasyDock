import Foundation
import Testing
@testable import EasyDockCore

@Suite struct FileKindsTests {
    @Test(arguments: [
        ("film.mp4", FileKind.video), ("clip.MOV", .video), ("show.mkv", .video),
        ("song.mp3", .audio), ("take.flac", .audio), ("photo.heic", .image), ("scan.png", .image),
        ("backup.zip", .archive), ("old.tar.gz", .archive), ("pack.7z", .archive),
        ("Installer.dmg", .diskImage), ("setup.pkg", .diskImage), ("restore.ipsw", .diskImage), ("Xcode.xip", .diskImage),
        ("report.pdf", .document), ("notes.txt", .document), ("deck.pptx", .document), ("book.epub", .document),
        ("model.gguf", .other), ("data.bin", .other), ("noextension", .other),
    ])
    func tellsWhatAFileIs(name: String, kind: FileKind) {
        #expect(FileKind.of("/Users/me/Downloads/" + name) == kind)
    }
}

@Suite struct DuplicateFinderTests {
    private func file(_ path: String, size: Int64, inode: UInt64, modified: TimeInterval = 0, contentID: Int64? = nil) -> DuplicateFinder.File {
        .init(path: path, size: size, allocated: size, modified: Date(timeIntervalSince1970: modified), device: 1, inode: inode, contentID: contentID)
    }

    /// Two names of one file are one file; a size nothing else has can't
    /// have a copy.
    @Test func candidatesAreDistinctFilesOfASharedSize() {
        let sets = DuplicateFinder.candidates([
            file("/a/one", size: 5_000_000, inode: 1), file("/a/link-to-one", size: 5_000_000, inode: 1),
            file("/a/two", size: 5_000_000, inode: 2), file("/a/alone", size: 7_000_000, inode: 3),
            file("/a/big-1", size: 9_000_000, inode: 4), file("/a/big-2", size: 9_000_000, inode: 5),
        ])
        #expect(sets.map { $0.map(\.path) } == [["/a/big-1", "/a/big-2"], ["/a/link-to-one", "/a/two"]])
    }

    /// Whole files are hashed only where the size and both ends agree, and
    /// a group needs the whole to agree.
    @Test func groupsNeedSizeEdgesAndWholeToAgree() {
        let files = [
            file("/a/copy-new", size: 5_000_000, inode: 1, modified: 300), file("/a/copy-old", size: 5_000_000, inode: 2, modified: 100),
            file("/a/same-edges", size: 5_000_000, inode: 3), file("/a/other-edges", size: 5_000_000, inode: 4),
            file("/a/unreadable", size: 5_000_000, inode: 5),
        ]
        let edges = ["/a/copy-new": "E1", "/a/copy-old": "E1", "/a/same-edges": "E1", "/a/other-edges": "E2"]
        let whole = ["/a/copy-new": "H1", "/a/copy-old": "H1", "/a/same-edges": "H2"]
        var hashed: [String] = []

        let groups = DuplicateFinder.groups(of: files, edgeHash: { edges[$0.path] }, fullHashes: { asked in
            hashed += asked.map(\.path)
            return whole.filter { path, _ in asked.contains { $0.path == path } }
        })

        #expect(groups.map(\.id) == ["H1"])
        #expect(groups.first?.files.map(\.path) == ["/a/copy-old", "/a/copy-new"])
        #expect(groups.first?.reclaimableBytes == 5_000_000)
        #expect(hashed.sorted() == ["/a/copy-new", "/a/copy-old", "/a/same-edges"])
    }

    @Test func clonesAreCopiesThatGiveNothingBack() {
        let cloned = DuplicateFinder.Group(id: "H", files: [
            file("/a/x", size: 3_000_000, inode: 1, contentID: 77), file("/a/y", size: 3_000_000, inode: 2, contentID: 77),
        ])
        let mixed = DuplicateFinder.Group(id: "H", files: [
            file("/a/x", size: 3_000_000, inode: 1, contentID: 77), file("/a/y", size: 3_000_000, inode: 2, contentID: 78),
            file("/a/z", size: 3_000_000, inode: 3),
        ])
        #expect(cloned.sharesStorage && cloned.reclaimableBytes == 0)
        #expect(!mixed.sharesStorage && mixed.reclaimableBytes == 6_000_000)
    }

    @Test func stopsWhenCancelled() {
        let files = [file("/a/1", size: 5_000_000, inode: 1), file("/a/2", size: 5_000_000, inode: 2)]
        #expect(DuplicateFinder.groups(of: files, isCancelled: { true }, edgeHash: { _ in "E" }, fullHashes: { _ in [:] }).isEmpty)
    }

    /// Real files: copies differ from a file that only shares its size and
    /// both ends.
    @Test func hashesRealFiles() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("DuplicateFinderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var contents = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let original = folder.appendingPathComponent("original.bin"), copy = folder.appendingPathComponent("copy.bin")
        let middle = folder.appendingPathComponent("middle.bin"), small = folder.appendingPathComponent("small.bin")
        try contents.write(to: original)
        try contents.write(to: copy)
        contents[150_000] ^= 0xFF
        try contents.write(to: middle)
        try Data("short".utf8).write(to: small)
        let size = Int64(contents.count)

        let edge = try #require(DuplicateFinder.edgeHash(ofFileAt: original.path, size: size))
        #expect(edge == DuplicateFinder.edgeHash(ofFileAt: copy.path, size: size))
        #expect(edge == DuplicateFinder.edgeHash(ofFileAt: middle.path, size: size))
        #expect(DuplicateFinder.edgeHash(ofFileAt: small.path, size: 5) == DuplicateFinder.fullHash(ofFileAt: small.path))
        #expect(DuplicateFinder.edgeHash(ofFileAt: folder.appendingPathComponent("missing").path, size: 10) == nil)

        let files = [original, copy, middle].enumerated().map { index, url in
            file(url.path, size: size, inode: UInt64(index + 1), modified: TimeInterval(index))
        }
        let groups = DuplicateFinder.groups(of: files)
        #expect(groups.count == 1)
        #expect(groups.first?.files.map(\.name) == ["original.bin", "copy.bin"])
        #expect(DuplicateFinder.fullHashes(of: files).count == 3)
    }
}
