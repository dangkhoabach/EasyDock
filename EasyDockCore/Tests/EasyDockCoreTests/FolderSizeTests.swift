import Foundation
import Testing
@testable import EasyDockCore

@Suite struct FolderSizeTests {
    private let fileManager = FileManager.default

    private func scratch() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("FolderSizeTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// What the file system says one file takes.
    private func allocated(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0)
    }

    @Test func addsUpTheFilesOfEveryFolderBelow() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root.appendingPathComponent("a/b/c"), withIntermediateDirectories: true)
        let files = ["top.bin", "a/one.bin", "a/b/two.bin", "a/b/c/three.bin"].map(root.appendingPathComponent)
        for (index, file) in files.enumerated() {
            try Data(repeating: 1, count: (index + 1) * 40_000).write(to: file)
        }
        let expected = try files.reduce(Int64(0)) { $0 + (try allocated($1)) }

        #expect(FolderSize.allocatedBytes(of: root.path) == expected)
        #expect(expected >= 400_000)
    }

    /// A file with two names is on the disk once.
    @Test func countsAHardLinkedFileOnce() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("file.bin")
        try Data(repeating: 1, count: 200_000).write(to: file)
        try fileManager.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fileManager.linkItem(at: file, to: root.appendingPathComponent("sub/again.bin"))

        #expect(FolderSize.allocatedBytes(of: root.path) == (try allocated(file)))
    }

    /// Two clones of one file share its blocks: together they take what
    /// one takes. Skipped where the volume has no clones.
    @Test func countsClonesAsTheBlocksTheyShare() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("file.bin")
        try Data(repeating: 1, count: 400_000).write(to: file)
        guard clonefile(file.path, root.appendingPathComponent("clone.bin").path, 0) == 0 else { return }

        let one = try allocated(file)
        let measured = try #require(FolderSize.allocatedBytes(of: root.path))
        #expect(measured == one)
    }

    @Test func aCloneCountsForItsShareAndAnOrdinaryFileInFull() {
        #expect(FolderSize.counted(allocated: 900, sharesAllBlocks: true, copies: 3) == 300)
        #expect(FolderSize.counted(allocated: 900, sharesAllBlocks: true, copies: 1) == 900)
        #expect(FolderSize.counted(allocated: 900, sharesAllBlocks: false, copies: 3) == 900)
    }

    /// A link to a large folder elsewhere is a link, not the folder.
    @Test func doesNotFollowLinks() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let inside = root.appendingPathComponent("inside"), outside = root.appendingPathComponent("outside")
        try fileManager.createDirectory(at: inside, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 300_000).write(to: outside.appendingPathComponent("big.bin"))
        try Data(repeating: 1, count: 50_000).write(to: inside.appendingPathComponent("small.bin"))
        try fileManager.createSymbolicLink(at: inside.appendingPathComponent("link"), withDestinationURL: outside)
        try fileManager.createSymbolicLink(at: inside.appendingPathComponent("file-link"), withDestinationURL: outside.appendingPathComponent("big.bin"))

        #expect(FolderSize.allocatedBytes(of: inside.path) == (try allocated(inside.appendingPathComponent("small.bin"))))
    }

    /// The folder asked for may itself be reached through a link, as
    /// macOS's own `/var` is.
    @Test func measuresAFolderReachedThroughALink() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let real = root.appendingPathComponent("real")
        try fileManager.createDirectory(at: real, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 50_000).write(to: real.appendingPathComponent("file.bin"))
        try fileManager.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: real)

        #expect(FolderSize.allocatedBytes(of: root.appendingPathComponent("link").path) == FolderSize.allocatedBytes(of: real.path))
    }

    @Test func stepsOverAFolderItCannotRead() throws {
        let root = try scratch()
        let locked = root.appendingPathComponent("locked")
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fileManager.removeItem(at: root)
        }
        try fileManager.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 50_000).write(to: locked.appendingPathComponent("hidden.bin"))
        try Data(repeating: 1, count: 50_000).write(to: root.appendingPathComponent("seen.bin"))
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        #expect(FolderSize.allocatedBytes(of: root.path) == (try allocated(root.appendingPathComponent("seen.bin"))))
    }

    @Test func aFileOrAMissingPathIsNotAFolder() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("file.bin")
        try Data(repeating: 1, count: 10).write(to: file)

        #expect(FolderSize.allocatedBytes(of: file.path) == nil)
        #expect(FolderSize.allocatedBytes(of: root.appendingPathComponent("missing").path) == nil)
    }

    @Test func anEmptyFolderIsZero() throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        #expect(FolderSize.allocatedBytes(of: root.path) == 0)
    }
}
