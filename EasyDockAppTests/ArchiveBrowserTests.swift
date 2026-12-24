import CryptoKit
import Darwin
import EasyDockCore
import Foundation
import os
import SwiftUI
import Testing
@testable import EasyDock

/// Looking inside real archives through the real 7-Zip helper in its
/// sandbox. The fixtures are the ones `ArchiveExtractorTests` describes;
/// archives with awkward names are made here with macOS's `zip` and `tar`.
@Suite(.serialized, .timeLimit(.minutes(1))) struct ArchiveBrowserTests {
    private final class Token {}
    private static let dataSHA256 = "774deab1066bd4d367cb45c68300df8cdf4b015baedb04c337145fc263e1971c"

    private func folder(with fixtures: [String] = []) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("browse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bundle = Bundle(for: Token.self)
        for name in fixtures {
            let source = try #require(bundle.url(forResource: name, withExtension: nil), "fixture \(name)")
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        }
        return folder
    }

    private func open(_ archive: URL, password: String? = nil,
                      asked: OSAllocatedUnfairLock<Int> = .init(initialState: 0)) async throws(ArchiveReader.Failure) -> OpenedArchive {
        try await ArchiveReader.open(archive) {
            asked.withLock { $0 += 1 }
            return password
        }
    }

    private func take(_ paths: [String], from archive: OpenedArchive, into destination: URL,
                      password: String? = nil) async throws(ArchiveExtractor.Failure) -> ArchiveExtractor.SelectionResult {
        let ids = paths.compactMap { path in archive.tree.nodes.indices.first { archive.tree.outputPath(of: $0) == path } }
        #expect(ids.count == paths.count, "not in the archive: \(paths)")
        return try await ArchiveExtractor.extract(archive.chosen(ids), from: archive, into: destination, progress: { _, _ in }) { password }
    }

    /// Runs one of macOS's own tools in `folder`.
    private func run(_ tool: String, _ arguments: [String], in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(tool) \(arguments)")
    }

    /// Files whose names 7-Zip would read as wildcards, a list file or a
    /// switch if they stood on its command line.
    private static let awkward = ["a*b.txt", "a?b.txt", "aXb.txt", "@at.txt", "-dash.txt", "[x].txt", "two words.txt", "Path = fake.txt"]

    private func awkwardSource(in folder: URL) throws -> URL {
        let source = folder.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("dir/deep"), withIntermediateDirectories: true)
        for name in Self.awkward {
            try Data(name.utf8).write(to: source.appendingPathComponent(name))
        }
        try Data("inner".utf8).write(to: source.appendingPathComponent("dir/deep/inner.txt"))
        return source
    }

    private func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func children(of path: String, in archive: OpenedArchive) -> [String] {
        let tree = archive.tree
        let id = path.isEmpty ? ArchiveTree.root : tree.nodes.indices.first { tree.outputPath(of: $0) == path }
        return id.map { tree.nodes[$0].children.map { tree.nodes[$0].name }.sorted() } ?? []
    }

    // MARK: - Listing

    @Test(arguments: ["plain.rar", "volumes.part2.rar", "split.7z.003", "macos.tar.gz", "plain.tar.zst"])
    func everyKindOfArchiveShowsTheSameTree(_ name: String) async throws {
        let all = ["plain.rar", "volumes.part1.rar", "volumes.part2.rar", "volumes.part3.rar", "split.7z.001", "split.7z.002", "split.7z.003",
                   "macos.tar.gz", "plain.tar.zst"]
        let folder = try folder(with: all.filter { $0.prefix(5) == name.prefix(5) })
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = try await open(folder.appendingPathComponent(name))
        #expect(children(of: "", in: archive) == ["Bộ ảnh"])
        #expect(children(of: "Bộ ảnh", in: archive) == ["run.sh", "thư mục con", "tiếng việt.txt"])
        #expect(children(of: "Bộ ảnh/thư mục con", in: archive) == ["data.bin"])
        let root = archive.tree.nodes[ArchiveTree.root]
        // Finder's `._` files in the tar are not files of the user's.
        #expect(root.fileCount == 3)
        #expect(root.size == 20_000 + 18 + 23)
        let text = try #require(archive.tree.nodes.first { $0.name == "tiếng việt.txt" })
        let modified = try #require(text.modifiedWallSeconds)
        #expect(Calendar.current.component(.year, from: ArchiveEntry.date(wallSeconds: modified, in: .current)) == 2020)
        #expect(archive.parts.count == (name.hasPrefix("volumes") || name.hasPrefix("split") ? 3 : 1))
    }

    @Test(arguments: ["headers.rar", "password.7z"])
    func hiddenNamesNeedThePasswordBeforeAnythingIsShown(_ name: String) async throws {
        let folder = try folder(with: [name])
        defer { try? FileManager.default.removeItem(at: folder) }
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let archive = try await open(folder.appendingPathComponent(name), password: "Secret", asked: asked)
        #expect(asked.withLock { $0 } == 1)
        #expect(children(of: "Bộ ảnh", in: archive) == ["run.sh", "thư mục con", "tiếng việt.txt"])

        await #expect(throws: ArchiveReader.Failure.sevenZip(.wrongPassword)) {
            _ = try await open(folder.appendingPathComponent(name), password: "not it")
        }
        await #expect(throws: ArchiveReader.Failure.cancelled) {
            _ = try await open(folder.appendingPathComponent(name), password: nil)
        }
    }

    @Test(arguments: ["password.rar", "password.zip"])
    func aPasswordOnTheContentsOnlyStillShowsTheNames(_ name: String) async throws {
        let folder = try folder(with: [name])
        defer { try? FileManager.default.removeItem(at: folder) }
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let archive = try await open(folder.appendingPathComponent(name), asked: asked)
        #expect(asked.withLock { $0 } == 0)
        #expect(archive.tree.nodes.first { $0.name == "data.bin" }?.isEncrypted == true)
        #expect(archive.tree.nodes[ArchiveTree.root].isEncrypted)
    }

    @Test func testingTellsADamagedArchiveFromASoundOne() async throws {
        let folder = try folder(with: ["plain.rar", "damaged.rar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let sound = try await open(folder.appendingPathComponent("plain.rar"))
        #expect(try await ArchiveReader.test(sound, progress: { _, _ in }, password: { nil }))
        let damaged = try await open(folder.appendingPathComponent("damaged.rar"))
        #expect(try await ArchiveReader.test(damaged, progress: { _, _ in }, password: { nil }) == false)
    }

    @Test func whatIsNoArchiveOrLacksAPartIsSaidSo() async throws {
        let folder = try folder(with: ["not-an-archive.rar", "volumes.part2.rar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: ArchiveReader.Failure.sevenZip(.notAnArchive)) {
            _ = try await open(folder.appendingPathComponent("not-an-archive.rar"))
        }
        await #expect(throws: ArchiveReader.Failure.sevenZip(.missingPart("volumes.part1.rar"))) {
            _ = try await open(folder.appendingPathComponent("volumes.part2.rar"))
        }
    }

    @Test(arguments: [
        ("windows-vietnamese.zip", ["Tài liệu tiếng Việt.txt", "Thư mục", "Thư mục/Ảnh đẹp.txt"]),
        ("windows-japanese.zip", ["日本語のファイル.txt", "フォルダ", "フォルダ/写真.jpg"]),
        ("windows-western.zip", ["Café résumé.txt", "Über Größe.txt"]),
    ])
    func zipNamesFromOldWindowsToolsAreShownAndExtractedAsMeant(_ name: String, _ expected: [String]) async throws {
        let folder = try folder(with: [name])
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = try await open(folder.appendingPathComponent(name))
        let shown = archive.tree.nodes.indices.dropFirst().map { archive.tree.outputPath(of: $0).precomposedStringWithCanonicalMapping }.sorted()
        #expect(shown == expected.map(\.precomposedStringWithCanonicalMapping).sorted())

        // Asked for by the name 7-Zip listed, taken out under the name shown.
        let file = try #require(expected.last)
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await take([archive.tree.nodes.indices.dropFirst().map { archive.tree.outputPath(of: $0) }
            .first { $0.precomposedStringWithCanonicalMapping == file.precomposedStringWithCanonicalMapping } ?? file], from: archive, into: out)
        #expect(result.missing.isEmpty)
        #expect(names(out).map(\.precomposedStringWithCanonicalMapping) == [(file as NSString).lastPathComponent.precomposedStringWithCanonicalMapping])
    }

    // MARK: - Taking items out

    @Test func oneFileAndOneFolderComeOutWhereAskedAndNothingElse() async throws {
        let folder = try folder(with: ["plain.rar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let archive = try await open(folder.appendingPathComponent("plain.rar"))
        let result = try await take(["Bộ ảnh/tiếng việt.txt", "Bộ ảnh/thư mục con"], from: archive, into: out)
        #expect(result.missing.isEmpty)
        #expect(!result.damaged)
        #expect(result.placed.map(\.path) == ["Bộ ảnh/tiếng việt.txt", "Bộ ảnh/thư mục con"])
        #expect(names(out) == ["thư mục con", "tiếng việt.txt"])
        #expect(try String(contentsOf: out.appendingPathComponent("tiếng việt.txt"), encoding: .utf8) == "xin chào thế giới\n")
        let data = try Data(contentsOf: out.appendingPathComponent("thư mục con/data.bin"))
        #expect(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == Self.dataSHA256)

        // A second time: beside the first, never over it.
        let again = try await take(["Bộ ảnh/tiếng việt.txt"], from: archive, into: out)
        #expect(again.items.map(\.lastPathComponent) == ["tiếng việt 2.txt"])
        #expect(names(out) == ["thư mục con", "tiếng việt 2.txt", "tiếng việt.txt"])
    }

    /// A folder and something inside it chosen together are one item.
    @Test func aFolderChosenWithItsContentsComesOutOnce() async throws {
        let folder = try folder(with: ["plain.rar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let archive = try await open(folder.appendingPathComponent("plain.rar"))
        let result = try await take(["Bộ ảnh/thư mục con/data.bin", "Bộ ảnh"], from: archive, into: out)
        #expect(result.placed.map(\.path) == ["Bộ ảnh"])
        #expect(names(out) == ["Bộ ảnh"])
        #expect(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("Bộ ảnh/run.sh").path))
    }

    @Test(arguments: ["zip", "tar", "tar.gz"])
    func aNameThatLooksLikeAPatternTakesOnlyItself(_ kind: String) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try awkwardSource(in: folder)
        switch kind {
        case "zip": try run("/usr/bin/zip", ["-q", "-r", "../made.zip", "."], in: source)
        case "tar": try run("/usr/bin/tar", ["-cf", "../made.tar", "."], in: source)
        default: try run("/usr/bin/tar", ["-czf", "../made.tar.gz", "."], in: source)
        }
        let archive = try await open(folder.appendingPathComponent("made.\(kind)"))
        #expect(children(of: "", in: archive) == (Self.awkward + ["dir"]).sorted())
        #expect(children(of: "dir/deep", in: archive) == ["inner.txt"])

        for name in Self.awkward {
            let out = folder.appendingPathComponent("out-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let result = try await take([name], from: archive, into: out)
            #expect(result.missing.isEmpty, "\(name)")
            #expect(names(out) == [name], "\(name)")
            #expect(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8) == name)
        }
        let out = folder.appendingPathComponent("out-dir")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = try await take(["dir"], from: archive, into: out)
        #expect(try String(contentsOf: out.appendingPathComponent("dir/deep/inner.txt"), encoding: .utf8) == "inner")
    }

    /// 7-Zip lists a line break in a name as "_" and then finds no item of
    /// that name, without saying so. The window must say so.
    @Test func anItemThatDidNotComeOutIsNamed() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: source.appendingPathComponent("two\nlines.txt"))
        try Data("y".utf8).write(to: source.appendingPathComponent("plain.txt"))
        try run("/usr/bin/zip", ["-q", "-r", "../made.zip", "."], in: source)
        let archive = try await open(folder.appendingPathComponent("made.zip"))
        #expect(children(of: "", in: archive) == ["plain.txt", "two_lines.txt"])
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await take(["two_lines.txt", "plain.txt"], from: archive, into: out)
        #expect(result.missing == ["two_lines.txt"])
        #expect(names(out) == ["plain.txt"])
    }

    @Test func aDownloadedArchiveGivesItsQuarantineToWhatIsTakenOut() async throws {
        let folder = try folder(with: ["plain.rar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("plain.rar")
        let quarantine = Data("0083;6727a1b0;Safari;".utf8)
        try #require(quarantine.withUnsafeBytes { setxattr(archive.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0) } == 0)
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = try await take(["Bộ ảnh/run.sh", "Bộ ảnh/thư mục con"], from: try await open(archive), into: out)
        for path in ["run.sh", "thư mục con", "thư mục con/data.bin"] {
            #expect(attribute("com.apple.quarantine", of: out.appendingPathComponent(path)) == quarantine, "\(path)")
        }
    }

    /// Taken out alone, an item has left the rest of the archive behind: a
    /// link in it that leads to the rest leads somewhere else now.
    @Test func linksOutOfAChosenItemAreNotTakenOut() async throws {
        let folder = try folder(with: ["links.tar"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let archive = try await open(folder.appendingPathComponent("links.tar"))
        let result = try await take(["links/sub", "links/same-folder", "links/inner.txt"], from: archive, into: out)
        #expect(result.missing == ["links/same-folder"])
        #expect(names(out) == ["inner.txt", "sub"])
        // `sub/up-inside → ../inner.txt` stayed inside the archive, but not inside `sub`.
        #expect((try? FileManager.default.attributesOfItem(atPath: out.appendingPathComponent("sub/up-inside").path)) == nil)

        // The whole folder keeps the links that stay inside it.
        let whole = folder.appendingPathComponent("whole")
        try FileManager.default.createDirectory(at: whole, withIntermediateDirectories: true)
        _ = try await take(["links"], from: archive, into: whole)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: whole.appendingPathComponent("links/sub/up-inside").path) == "../inner.txt")
        #expect((try? FileManager.default.attributesOfItem(atPath: whole.appendingPathComponent("links/up-outside").path)) == nil)
    }

    @Test func contentsBehindAPasswordComeOutWithIt() async throws {
        let folder = try folder(with: ["password.zip"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let archive = try await open(folder.appendingPathComponent("password.zip"))
        let result = try await take(["Bộ ảnh/tiếng việt.txt"], from: archive, into: out, password: "Secret")
        #expect(result.items.map(\.lastPathComponent) == ["tiếng việt.txt"])
        await #expect(throws: ArchiveExtractor.Failure.sevenZip(.wrongPassword)) {
            _ = try await take(["Bộ ảnh/run.sh"], from: archive, into: out, password: "not it")
        }
        #expect(names(out) == ["tiếng việt.txt"])
    }

    private func attribute(_ name: String, of url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        var value = Data(count: size)
        _ = value.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return value
    }
}

/// The window's model, with no window: it runs the same reader.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1))) struct ArchiveBrowserModelTests {
    private final class Token {}

    private func copy(_ fixture: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("browse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try #require(Bundle(for: Token.self).url(forResource: fixture, withExtension: nil))
        let url = folder.appendingPathComponent(fixture)
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<400 where !done() {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(done(), "waited ten seconds for: \(what)")
    }

    private func names(_ model: ArchiveBrowserModel) -> [String] {
        model.rows.compactMap { model.tree?.nodes[$0].name }
    }

    @Test func foldersAreWalkedSearchedAndSorted() async throws {
        let url = try copy("plain.rar")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        #expect(model.phase == .loading)
        model.load()
        try await wait("the list") { model.phase == .ready }
        #expect(names(model) == ["Bộ ảnh"])
        #expect(!model.canGoUp)

        model.open(model.rows[0])
        // Folders first, then names as Finder orders them.
        #expect(names(model) == ["thư mục con", "run.sh", "tiếng việt.txt"])
        #expect(model.breadcrumb.map(\.name) == ["Bộ ảnh"])
        model.sort(by: .name)
        #expect(names(model) == ["thư mục con", "tiếng việt.txt", "run.sh"])
        model.sort(by: .size)
        #expect(names(model) == ["thư mục con", "tiếng việt.txt", "run.sh"])
        #expect(!model.ascending)

        // Without accents, in any case, at any depth.
        model.searchText = "TIENG"
        #expect(names(model) == ["tiếng việt.txt"])
        model.searchText = "data"
        #expect(names(model) == ["data.bin"])
        model.searchText = ""

        let inner = try #require(model.rows.first { model.tree?.nodes[$0].isFolder == true })
        model.open(inner)
        #expect(names(model) == ["data.bin"])
        model.goUp()
        #expect(model.selection == [inner])
        model.goBack()
        #expect(names(model) == ["data.bin"])
        model.show(folder: ArchiveTree.root)
        #expect(names(model) == ["Bộ ảnh"])
        model.close()
    }

    @Test func thePasswordIsAskedSaidWrongAndThenKeptForTheWindow() async throws {
        let url = try copy("headers.rar")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        model.load()
        try await wait("the first prompt") { model.passwordPrompt != nil }
        #expect(model.passwordPrompt == .init(wrong: false))
        model.answerPassword("not it")
        try await wait("the second prompt") { model.passwordPrompt == .init(wrong: true) }
        model.answerPassword("Secret")
        try await wait("the list") { model.phase == .ready }
        #expect(model.passwordPrompt == nil)

        // The contents are behind the same password: it is not asked again.
        let out = url.deletingLastPathComponent().appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = await model.extract(model.rows, into: out)
        #expect(result?.items.map(\.lastPathComponent) == ["Bộ ảnh"])
        #expect(model.passwordPrompt == nil)
        #expect(model.notice == .extracted(1))
        #expect(model.activity == nil)
        model.close()
    }

    @Test func givingUpOnThePasswordGivesUpOnTheWindow() async throws {
        let url = try copy("password.7z")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        var gaveUp = false
        model.onGiveUp = { gaveUp = true }
        model.load()
        try await wait("the prompt") { model.passwordPrompt != nil }
        model.answerPassword(nil)
        try await wait("the window to close") { gaveUp }
        #expect(model.archive == nil)
    }

    @Test func aFileLookedAtIsGoneWhenTheWindowCloses() async throws {
        let url = try copy("plain.rar")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        var shown: [URL] = []
        model.showPreview = { shown = $0 }
        model.load()
        try await wait("the list") { model.phase == .ready }
        let file = try #require(model.tree?.nodes.firstIndex { $0.name == "tiếng việt.txt" })
        model.preview([file])
        try await wait("the file") { !shown.isEmpty }
        #expect(shown.map(\.lastPathComponent) == ["tiếng việt.txt"])
        #expect(try String(contentsOf: shown[0], encoding: .utf8) == "xin chào thế giới\n")
        #expect(shown[0].path.hasPrefix(ArchiveBrowserModel.previewRoot.path))
        // Nothing was put next to the archive.
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["plain.rar"])
        #expect(model.notice == nil)

        model.close()
        #expect(!FileManager.default.fileExists(atPath: shown[0].path))
        #expect(!FileManager.default.fileExists(atPath: shown[0].deletingLastPathComponent().deletingLastPathComponent().path))
    }

    @Test func aTestSaysWhatItFound() async throws {
        let url = try copy("damaged.rar")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        model.load()
        try await wait("the list") { model.phase == .ready }
        model.test()
        try await wait("the test") { model.notice != nil }
        #expect(model.notice == .damaged)
        #expect(model.activity == nil)
        model.close()
    }

    @Test func whatCannotBeOpenedIsExplained() async throws {
        let url = try copy("not-an-archive.rar")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ArchiveBrowserModel(url: url)
        model.load()
        try await wait("the answer") { model.phase != .loading }
        #expect(model.phase == .failed(ExtractController.message(for: .notAnArchive)))
    }

    /// Only kinds an app reads are opened from inside an archive; anything
    /// that runs, installs or leads elsewhere has to be extracted first.
    @Test func onlyFilesThatAreReadAreOpenedWithTheirApp() {
        for name in ["photo.jpg", "scan.png", "report.pdf", "notes.txt", "readme.md", "song.mp3", "film.mp4", "table.csv", "letter.rtf",
                     "paper.docx", "sheet.xlsx", "slides.pptx"] {
            #expect(ArchiveOpening.isOffered(forFileNamed: name), "\(name)")
        }
        for name in ["Tool.app", "run.command", "install.sh", "script.py", "setup.pkg", "image.dmg", "more.zip", "site.webloc", "link.inetloc",
                     "page.html", "drawing.svg", "macro.scpt", "tool.jar", "Shell.terminal", "Flow.workflow", "profile.mobileconfig",
                     "saved.webarchive", "prog.exe", "noextension", "strange.zzqq"] {
            #expect(!ArchiveOpening.isOffered(forFileNamed: name), "\(name)")
        }
    }

    @Test func anArchiveWindowKeepsTheDockIcon() {
        #expect(WindowPresenter.policy(archiveWindows: true, mainWindowVisible: false) == .regular)
        #expect(WindowPresenter.policy(archiveWindows: false, mainWindowVisible: true) == .regular)
        #expect(WindowPresenter.policy(archiveWindows: false, mainWindowVisible: false) == .accessory)
    }
}

/// Draws the archive window to PNG files for a look at the layout, at its
/// smallest size, in light and dark, English and Vietnamese: run only when
/// asked, with `TEST_RUNNER_EASYDOCK_RENDER_DIR=<folder>`. The archive is
/// made here from made-up files.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"] != nil))
struct ArchiveBrowserRenderTests {
    private func render(_ view: some View, size: NSSize, appearance: NSAppearance.Name, to file: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Theme.window))
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: file)
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<400 where !done() {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(done())
    }

    @Test func renderTheWindow() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"]))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString)")
        let source = work.appendingPathComponent("source")
        defer { try? FileManager.default.removeItem(at: work) }
        for (path, bytes) in [("Holiday photos/beach.jpg", 2_400_000), ("Holiday photos/sunset over the bay, taken from the long pier.jpg", 3_100_000),
                              ("Holiday photos/Ảnh gia đình.png", 5_200_000), ("Invoices/2026/january.pdf", 180_000), ("Invoices/2026/february.pdf", 176_000),
                              ("Notes.txt", 1_200), ("Budget.xlsx", 48_000), ("Presentation for the spring meeting.pptx", 7_800_000),
                              ("Song.mp3", 4_100_000), ("readme.md", 900)] {
            let url = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", "../Family archive 2026.zip", "."]
        zip.currentDirectoryURL = source
        try zip.run()
        zip.waitUntilExit()

        let size = ArchiveBrowserView.minimumSize
        // The column titles and the menus are AppKit's: they follow the
        // language picked in Settings, not the view's locale.
        let picked = UserDefaults.standard.string(forKey: "languagePreference")
        defer { UserDefaults.standard.set(picked, forKey: "languagePreference") }
        for (language, appearance) in [("en", NSAppearance.Name.aqua), ("vi", .darkAqua), ("vi", .aqua), ("en", .darkAqua)] {
            UserDefaults.standard.set(language, forKey: "languagePreference")
            let name = "\(language)-\(appearance == .aqua ? "light" : "dark")"
            let model = ArchiveBrowserModel(url: work.appendingPathComponent("Family archive 2026.zip"))
            model.load()
            try await wait { model.phase == .ready }
            let view = { ArchiveBrowserView(model: model).environment(\.locale, Locale(identifier: language)) }
            try render(view(), size: size, appearance: appearance, to: folder.appendingPathComponent("archive-root-\(name).png"))

            let photos = try #require(model.rows.first { model.tree?.nodes[$0].name == "Holiday photos" })
            model.open(photos)
            model.selection = Set(model.rows.prefix(2))
            try render(view(), size: size, appearance: appearance, to: folder.appendingPathComponent("archive-folder-\(name).png"))
            // The longest line the status bar says, at the smallest window.
            model.selection = []
            model.notice = .deleted(3)
            try render(view(), size: size, appearance: appearance, to: folder.appendingPathComponent("archive-changed-\(name).png"))

            model.show(folder: ArchiveTree.root)
            model.searchText = "a"
            model.notice = .incomplete(["Invoices/2026/january.pdf"], damaged: false)
            try render(view(), size: NSSize(width: 760, height: 480), appearance: appearance, to: folder.appendingPathComponent("archive-search-\(name).png"))
            model.close()
        }

        // The states with no list: reading, a password, a failure.
        let waiting = ArchiveBrowserModel(url: work.appendingPathComponent("Family archive 2026.zip"))
        try render(ArchiveBrowserView(model: waiting).environment(\.locale, Locale(identifier: "vi")), size: size, appearance: .aqua,
                   to: folder.appendingPathComponent("archive-loading.png"))
        let fixture = try #require(Bundle(for: RenderToken.self).url(forResource: "headers.rar", withExtension: nil))
        let locked = ArchiveBrowserModel(url: fixture)
        locked.load()
        try await wait { locked.passwordPrompt != nil }
        try render(ArchiveBrowserView(model: locked).environment(\.locale, Locale(identifier: "vi")), size: size, appearance: .darkAqua,
                   to: folder.appendingPathComponent("archive-password.png"))
        locked.answerPassword(nil)
        let broken = ArchiveBrowserModel(url: try #require(Bundle(for: RenderToken.self).url(forResource: "not-an-archive.rar", withExtension: nil)))
        broken.load()
        try await wait { broken.phase != .loading }
        try render(ArchiveBrowserView(model: broken).environment(\.locale, Locale(identifier: "en")), size: size, appearance: .aqua,
                   to: folder.appendingPathComponent("archive-failed.png"))
    }

    private final class RenderToken {}
}
