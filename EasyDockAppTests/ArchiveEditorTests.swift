import CryptoKit
import Darwin
import EasyDockCore
import Foundation
import os
import Testing
@testable import EasyDock

/// Adding to real archives and deleting from them, through the real 7-Zip
/// helper in its sandbox. The archives are made here; the Trash is a
/// folder of the test's.
@Suite(.serialized, .timeLimit(.minutes(1))) struct ArchiveEditorTests {
    private final class Token {}

    private func folder(with fixtures: [String] = []) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in fixtures {
            let source = try #require(Bundle(for: Token.self).url(forResource: name, withExtension: nil), "fixture \(name)")
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        }
        return folder
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String], in folder: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(tool) \(arguments)")
        return String(decoding: data, as: UTF8.self)
    }

    /// Every path the archive holds, the ones the window hides included.
    private func paths(in archive: URL) throws -> [String] {
        try run(SevenZipProcess.helper.path, ["l", "-slt", "-sccUTF-8", archive.path], in: archive.deletingLastPathComponent())
            .components(separatedBy: "\n----------\n").dropFirst().joined()
            .split(separator: "\n").filter { $0.hasPrefix("Path = ") }.map { String($0.dropFirst(7)) }.sorted()
    }

    /// `source` holds what goes in: files with names 7-Zip would read as
    /// patterns, a folder two deep, a name with Vietnamese accents.
    private func source(in folder: URL) throws -> URL {
        let source = folder.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("dir/deep"), withIntermediateDirectories: true)
        for name in ["a*b.txt", "aXb.txt", "top.txt", "dir/keep.txt", "dir/deep/inner.txt", "dir/deep/more.txt", "Bộ ảnh.txt"] {
            try Data(name.utf8).write(to: source.appendingPathComponent(name))
        }
        return source
    }

    private static let held = ["Bộ ảnh.txt", "a*b.txt", "aXb.txt", "dir", "dir/deep", "dir/deep/inner.txt", "dir/deep/more.txt", "dir/keep.txt", "top.txt"]

    /// An archive of `source`'s contents, of the kind its ending names.
    private func archive(_ kind: String, in folder: URL) throws -> URL {
        let source = try source(in: folder)
        let url = folder.appendingPathComponent("made." + kind)
        let items = try FileManager.default.contentsOfDirectory(atPath: source.path).sorted()
        try run(SevenZipProcess.helper.path, ["a", "-t" + kind, url.path, "--"] + items.map { "./" + $0 }, in: source)
        #expect(try paths(in: url).map(\.precomposedStringWithCanonicalMapping) == Self.held.map(\.precomposedStringWithCanonicalMapping))
        return url
    }

    private func open(_ archive: URL, password: String? = nil) async throws -> OpenedArchive {
        try await ArchiveReader.open(archive) { password }
    }

    private func sha256(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    /// A Trash for one test: a folder beside the archive's own.
    private func trash(in folder: URL) throws -> (folder: URL, move: ArchiveEditor.Trash) {
        let bin = folder.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        return (bin, { url in
            let to = bin.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: to)
            return to
        })
    }

    private func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func selectors(_ paths: [String], in archive: OpenedArchive) throws -> [String] {
        try paths.map { path in
            let id = try #require(archive.tree.nodes.indices.first { archive.tree.outputPath(of: $0).precomposedStringWithCanonicalMapping == path },
                                  "not in the archive: \(path)")
            return archive.tree.nodes[id].selector
        }
    }

    private func attribute(_ name: String, of url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        var value = Data(count: size)
        _ = value.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return value
    }

    // MARK: - Deleting

    @Test(arguments: ["zip", "7z", "tar"])
    func deletingTakesOutWhatWasChosenAndNothingElse(_ kind: String) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive(kind, in: folder)
        let before = try sha256(url)
        let bin = try trash(in: folder)
        let opened = try await open(url)

        // "a*b.txt" is a name, not a pattern: "aXb.txt" stays.
        let result = try await ArchiveEditor.delete(try selectors(["a*b.txt", "dir/deep"], in: opened), from: opened, trash: bin.move) { _, _ in }
        #expect(result.leftOut.isEmpty)
        #expect(try paths(in: url).map(\.precomposedStringWithCanonicalMapping)
            == ["Bộ ảnh.txt", "aXb.txt", "dir", "dir/keep.txt", "top.txt"].map(\.precomposedStringWithCanonicalMapping))
        #expect(try await ArchiveReader.test(try await open(url), progress: { _, _ in }, password: { nil }))

        // The archive as it was is in the Trash, whole; nothing else is left.
        let trashed = names(bin.folder)
        #expect(trashed.count == 1)
        #expect(try sha256(bin.folder.appendingPathComponent(try #require(trashed.first))) == before)
        #expect(names(folder) == ["made." + kind, "source", "trash"])
    }

    @Test func findersAttributeFilesGoWithTheItemTheyBelongTo() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try source(in: folder)
        for name in ["top.txt", "dir/keep.txt"] {
            let path = source.appendingPathComponent(name).path
            #expect(setxattr(path, "com.example.note", "kept", 4, 0, 0) == 0)
        }
        let url = folder.appendingPathComponent("finder.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", "source", url.path], in: folder)
        try #require(try paths(in: url).contains("__MACOSX/source/._top.txt"))
        let bin = try trash(in: folder)
        let opened = try await open(url)

        _ = try await ArchiveEditor.delete(try selectors(["source/top.txt"], in: opened), from: opened, trash: bin.move) { _, _ in }
        let left = try paths(in: url)
        #expect(!left.contains("source/top.txt"))
        #expect(!left.contains("__MACOSX/source/._top.txt"))
        // The other file keeps its own.
        #expect(left.contains("source/dir/keep.txt"))
        #expect(left.contains("__MACOSX/source/dir/._keep.txt"))
    }

    // MARK: - Adding

    @Test(arguments: ["zip", "7z", "tar"])
    func addingPutsItemsIntoTheFolderWithLinksKeptAndFindersFilesLeftOut(_ kind: String) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive(kind, in: folder)
        let bin = try trash(in: folder)

        let new = folder.appendingPathComponent("new")
        try FileManager.default.createDirectory(at: new.appendingPathComponent("album"), withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: folder.appendingPathComponent("outside.txt"))
        try Data("photo".utf8).write(to: new.appendingPathComponent("album/photo.jpg"))
        try Data("finder".utf8).write(to: new.appendingPathComponent("album/.DS_Store"))
        try Data("double".utf8).write(to: new.appendingPathComponent("album/._photo.jpg"))
        try FileManager.default.createSymbolicLink(atPath: new.appendingPathComponent("album/way out").path,
                                                   withDestinationPath: folder.appendingPathComponent("outside.txt").path)
        let awkward = ["st*r.txt", "stXr.txt", "-dash.txt", "@at.txt", "two words.txt"]
        for name in awkward { try Data(name.utf8).write(to: new.appendingPathComponent(name)) }
        // "stXr.txt" is not added: the pattern in "st*r.txt" must not bring it.
        let items = (["album"] + awkward.filter { $0 != "stXr.txt" }).map { new.appendingPathComponent($0) }

        let opened = try await open(url)
        let result = try await ArchiveEditor.add(items, to: try #require(try selectors(["dir/deep"], in: opened).first), replacing: [],
                                                 in: opened, trash: bin.move) { _, _ in }
        #expect(result.leftOut.isEmpty)
        let added = ["dir/deep/-dash.txt", "dir/deep/@at.txt", "dir/deep/album", "dir/deep/album/photo.jpg", "dir/deep/album/way out",
                     "dir/deep/st*r.txt", "dir/deep/two words.txt"]
        #expect(try paths(in: url).map(\.precomposedStringWithCanonicalMapping)
            == (Self.held + added).map(\.precomposedStringWithCanonicalMapping).sorted())

        let after = try await open(url)
        #expect(try await ArchiveReader.test(after, progress: { _, _ in }, password: { nil }))
        let link = try #require(after.tree.nodes.first { $0.name == "way out" })
        // The link itself, not the file it leads to.
        #expect(link.isLink)
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let ids = ["dir/deep/st*r.txt", "dir/deep/album/photo.jpg", "dir/deep/inner.txt"].compactMap { path in
            after.tree.nodes.indices.first { after.tree.outputPath(of: $0) == path }
        }
        let taken = try await ArchiveExtractor.extract(after.chosen(ids), from: after, into: out, progress: { _, _ in }) { nil }
        #expect(taken.missing.isEmpty)
        #expect(try String(contentsOf: out.appendingPathComponent("st*r.txt"), encoding: .utf8) == "st*r.txt")
        #expect(try String(contentsOf: out.appendingPathComponent("photo.jpg"), encoding: .utf8) == "photo")
        #expect(try String(contentsOf: out.appendingPathComponent("inner.txt"), encoding: .utf8) == "dir/deep/inner.txt")
        #expect(names(bin.folder).count == 1)
        #expect(!names(folder).contains { $0.hasPrefix(".EasyDock-") })
    }

    @Test(arguments: ["zip", "7z"])
    func namesWithSeparateAccentMarksAreAddedTheWayWindowsWritesThem(_ kind: String) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive(kind, in: folder)
        let bin = try trash(in: folder)
        let name = "tiếng việt"
        let new = folder.appendingPathComponent(name.decomposedStringWithCanonicalMapping)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: new.appendingPathComponent("ảnh.txt".decomposedStringWithCanonicalMapping))

        let opened = try await open(url)
        _ = try await ArchiveEditor.add([new], to: "dir", replacing: [], in: opened, trash: bin.move) { _, _ in }
        let held = try paths(in: url)
        for expected in ["dir/" + name, "dir/" + name + "/ảnh.txt"].map(\.precomposedStringWithCanonicalMapping) {
            #expect(held.contains { $0.unicodeScalars.elementsEqual(expected.unicodeScalars) }, "\(expected) in \(held)")
        }
        #expect(held.count == Self.held.count + 2)
    }

    @Test func itemsOfTheSameNameAreNotAddedTogether() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive("zip", in: folder)
        let before = try sha256(url)
        let bin = try trash(in: folder)
        var items: [URL] = []
        for parent in ["one", "two"] {
            let item = folder.appendingPathComponent(parent + "/same.txt")
            try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(parent.utf8).write(to: item)
            items.append(item)
        }
        let opened = try await open(url)
        await #expect(throws: ArchiveEditor.Failure.clashingNames(["same.txt"])) {
            _ = try await ArchiveEditor.add(items, to: "", replacing: [], in: opened, trash: bin.move) { _, _ in }
        }
        #expect(try sha256(url) == before)
        #expect(names(bin.folder).isEmpty)
    }

    // MARK: - When it doesn't go through

    @Test func aStopLeavesTheArchiveAsItWas() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive("zip", in: folder)
        let before = try sha256(url)
        let bin = try trash(in: folder)
        let opened = try await open(url)
        let chosen = try selectors(["top.txt"], in: opened)

        let task = Task { try await ArchiveEditor.delete(chosen, from: opened, trash: bin.move) { _, _ in } }
        task.cancel()
        await #expect(throws: ArchiveEditor.Failure.cancelled) { _ = try await task.value }
        #expect(try sha256(url) == before)
        #expect(names(bin.folder).isEmpty)
        #expect(names(folder) == ["made.zip", "source", "trash"])
    }

    @Test func anArchiveTheTrashWontTakeStays() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive("7z", in: folder)
        let before = try sha256(url)
        let opened = try await open(url)
        struct NoTrash: Error {}

        await #expect(throws: ArchiveEditor.Failure.cannotTrash) {
            _ = try await ArchiveEditor.delete(try selectors(["top.txt"], in: opened), from: opened, trash: { _ in throw NoTrash() }) { _, _ in }
        }
        #expect(try sha256(url) == before)
        #expect(names(folder) == ["made.7z", "source"])
    }

    @Test func aTarSevenZipCannotWriteIsLeftAlone() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try source(in: folder)
        let url = folder.appendingPathComponent("pax.tar")
        try run("/usr/bin/tar", ["--format", "pax", "-cf", url.path, "source"], in: folder)
        let before = try sha256(url)
        let bin = try trash(in: folder)
        let opened = try await open(url)
        #expect(opened.editRefusal == nil)

        await #expect(throws: ArchiveEditor.Failure.sevenZip(.notWritable)) {
            _ = try await ArchiveEditor.delete(try selectors(["source/top.txt"], in: opened), from: opened, trash: bin.move) { _, _ in }
        }
        #expect(try sha256(url) == before)
        #expect(names(bin.folder).isEmpty)
        #expect(names(folder) == ["pax.tar", "source", "trash"])
    }

    @Test(arguments: [
        ("plain.rar", ArchiveEditing.Refusal.format, String?.none),
        ("macos.tar.gz", .format, nil),
        ("split.7z.001", .split, nil),
        ("password.zip", .encrypted, nil),
        ("password.7z", .encrypted, "Secret"),
        ("windows-vietnamese.zip", .oldNames, nil),
    ])
    func archivesThatAreOnlyReadSayWhy(_ name: String, _ refusal: ArchiveEditing.Refusal, _ password: String?) async throws {
        let all = ["plain.rar", "macos.tar.gz", "split.7z.001", "split.7z.002", "split.7z.003", "password.zip", "password.7z", "windows-vietnamese.zip"]
        let folder = try folder(with: all.filter { $0.prefix(5) == name.prefix(5) })
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        let before = try sha256(url)
        let opened = try await open(url, password: password)
        #expect(opened.editRefusal == refusal)
        // The editor itself doesn't try either.
        let first = try #require(opened.tree.nodes.dropFirst().first)
        await #expect(throws: ArchiveEditor.Failure.sevenZip(.notWritable)) {
            _ = try await ArchiveEditor.delete([first.selector], from: opened, trash: { _ in nil }) { _, _ in }
        }
        #expect(try sha256(url) == before)
    }

    @Test func aDownloadedArchiveIsStillOneAfterAChange() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive("zip", in: folder)
        let mark = Data("0081;00000000;Browser;".utf8)
        #expect(mark.withUnsafeBytes { setxattr(url.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0) } == 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let bin = try trash(in: folder)
        let opened = try await open(url)

        _ = try await ArchiveEditor.delete(try selectors(["top.txt"], in: opened), from: opened, trash: bin.move) { _, _ in }
        #expect(attribute("com.apple.quarantine", of: url) == mark)
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) == 0o600)
    }

    // MARK: - In the window

    @MainActor
    @Test func theWindowShowsTheArchiveAsItIsAfterAChange() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try archive("zip", in: folder)
        let bin = try trash(in: folder)
        let model = ArchiveBrowserModel(url: url)
        model.trash = bin.move
        model.load()
        for _ in 0..<400 where model.phase != .ready { try await Task.sleep(for: .milliseconds(25)) }
        try #require(model.phase == .ready)
        #expect(model.editRefusal == nil)
        func shown() -> [String] { model.rows.compactMap { model.tree?.nodes[$0].name } }
        func id(_ name: String) throws -> Int { try #require(model.rows.first { model.tree?.nodes[$0].name == name }) }

        model.open(try id("dir"))
        #expect(shown() == ["deep", "keep.txt"])
        await model.delete([try id("deep")])
        #expect(model.notice == .deleted(1))
        // Still in the folder it was in.
        #expect(model.breadcrumb.map(\.name) == ["dir"])
        #expect(shown() == ["keep.txt"])
        #expect(model.activity == nil)

        // A folder of the same name takes the place of a file, whatever its case.
        let new = folder.appendingPathComponent("new/KEEP.txt")
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: new.appendingPathComponent("note.txt"))
        let other = folder.appendingPathComponent("new/other.txt")
        try Data("other".utf8).write(to: other)
        await model.add([new, other, url], to: model.folder)
        #expect(model.notice == .added(2))
        #expect(shown() == ["KEEP.txt", "other.txt"])
        #expect(try paths(in: url).filter { $0.hasPrefix("dir/") } == ["dir/KEEP.txt", "dir/KEEP.txt/note.txt", "dir/other.txt"])
        #expect(names(bin.folder).count == 2)
        model.close()
    }
}
