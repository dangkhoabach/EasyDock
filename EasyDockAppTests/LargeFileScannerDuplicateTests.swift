import Foundation
import Testing
@testable import EasyDockCore
@testable import EasyDock

/// Works on made-up files in a temporary folder.
@Suite struct LargeFileScannerDuplicateTests {
    private let fileManager = FileManager.default

    private func scratch() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("LargeFileScannerDuplicateTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
        return root
    }

    private func contents(_ seed: UInt8, megabytes: Int = 2) -> Data {
        Data((0..<(megabytes * 1_048_576)).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(seed)) })
    }

    /// Copies are found whatever they are called and wherever they are; a
    /// second name of one file, a link, a small file, a file inside an app
    /// and a file that only has the size are not copies.
    @Test func findsCopiesAndNothingElse() async throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let film = contents(1)
        try film.write(to: root.appendingPathComponent("film.mov"))
        try film.write(to: root.appendingPathComponent("sub/deeper/film copy.mov"))
        try fileManager.linkItem(at: root.appendingPathComponent("film.mov"), to: root.appendingPathComponent("sub/second name.mov"))
        try fileManager.createSymbolicLink(at: root.appendingPathComponent("sub/link.mov"), withDestinationURL: root.appendingPathComponent("film.mov"))
        var other = film
        other[1_000_000] ^= 0xFF
        try other.write(to: root.appendingPathComponent("sub/same size.mov"))
        try Data(repeating: 3, count: 4_096).write(to: root.appendingPathComponent("small-1.txt"))
        try Data(repeating: 3, count: 4_096).write(to: root.appendingPathComponent("small-2.txt"))
        try fileManager.createDirectory(at: root.appendingPathComponent("Thing.app/Contents"), withIntermediateDirectories: true)
        try film.write(to: root.appendingPathComponent("Thing.app/Contents/film.mov"))
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: root.appendingPathComponent("film.mov").path)

        let outcome = await LargeFileScanner().duplicates(root: root.path, includeHidden: false) { _ in }

        #expect(outcome.errorMessage == nil)
        #expect(outcome.groups.count == 1)
        let names = try #require(outcome.groups.first).files.map(\.name)
        // The older one first; of the two names of one file, one.
        #expect(names.count == 2)
        #expect(names.last == "film copy.mov")
        #expect(["film.mov", "second name.mov"].contains(names[0]))
        #expect(outcome.groups.first?.sharesStorage == false)
        #expect(outcome.groups.first?.reclaimableBytes ?? 0 >= 2_000_000)
    }

    /// A copy made by Finder or `cp -c` shares its storage with the
    /// original: found, and said to give nothing back.
    @Test func aCloneIsACopyStoredOnce() async throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        try contents(9).write(to: root.appendingPathComponent("original.bin"))
        try fileManager.copyItem(at: root.appendingPathComponent("original.bin"), to: root.appendingPathComponent("sub/clone.bin"))

        let outcome = await LargeFileScanner().duplicates(root: root.path, includeHidden: false) { _ in }
        let group = try #require(outcome.groups.first)

        #expect(group.files.count == 2)
        // On a volume that can't clone, the copy is an ordinary one.
        if group.files.allSatisfy({ $0.contentID != nil }) && Set(group.files.map(\.contentID)).count == 1 {
            #expect(group.sharesStorage)
            #expect(group.reclaimableBytes == 0)
        }
    }

    /// A file changed since it was listed as a copy is no longer known to
    /// be one, and stays.
    @Test func aCopyChangedSinceTheScanStays() async throws {
        let root = try scratch()
        defer { try? fileManager.removeItem(at: root) }
        let url = root.appendingPathComponent("copy.bin")
        try contents(4, megabytes: 1).write(to: url)
        let listed = LargeFileEntry(path: url.path, sizeBytes: 1_048_576, modified: Date(timeIntervalSinceNow: -3_600))

        let result = await LargeFileScanner().moveToTrash([listed], unchangedOnly: true)

        #expect(result.trashedPaths.isEmpty)
        #expect(result.failedNames == ["copy.bin"])
        #expect(fileManager.fileExists(atPath: url.path))
    }
}
