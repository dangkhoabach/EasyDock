import Foundation
import Testing
@testable import EasyDockCore

private func parse(_ text: String, chunk: Int? = nil) -> ArchiveListingParser {
    var parser = ArchiveListingParser()
    let data = Data(text.utf8)
    if let chunk {
        // In pieces that cut lines and letters in two, as a pipe delivers them.
        var start = 0
        while start < data.count {
            parser.append(data.subdata(in: start..<min(start + chunk, data.count)))
            start += chunk
        }
    } else {
        parser.append(data)
    }
    parser.finish()
    return parser
}

/// What `7zz l -slt` printed for archives made for this, cut to the lines
/// that matter and a few more.
private enum Sample {
    static let zip = """

    7-Zip (z) 26.06 (arm64) : Copyright (c) 1999-2026 Igor Pavlov : 2026-11-06
     64-bit arm_v:8-A locale=C UTF8=- Threads:11 OPEN_MAX:1048576, ASM

    Scanning the drive for archives:
    1 file, 21007 bytes (21 KiB)

    Listing archive: /tmp/Enter password.zip

    --
    Path = /tmp/Enter password.zip
    Type = zip
    Physical Size = 21007
    Comment = 
    {
    Made-up comment
    line two — tiếng Việt
    }

    ----------
    Path = Bộ ảnh
    Folder = +
    Size = 0
    Packed Size = 0
    Modified = 2026-11-06 01:14:26.5035307
    Created = 
    Accessed = 
    Attributes = D drwxr-xr-x
    Encrypted = -
    Comment = 
    CRC = 
    Method = Store
    Characteristics = NTFS : UTF8
    Host OS = Unix
    Version = 20
    Volume Index = 0
    Offset = 0

    Path = Bộ ảnh/run.sh
    Folder = -
    Size = 18
    Packed Size = 46
    Modified = 2026-11-06 01:14:26.5035899
    Created = 
    Accessed = 
    Attributes =  -rwxr-xr-x
    Encrypted = +
    Comment = 
    CRC = 
    Method = AES-256 Store
    Characteristics = NTFS WzAES : Encrypt UTF8
    Host OS = Unix
    Version = 51
    Volume Index = 0
    Offset = 41

    Path = Path = fake.txt
    Folder = -
    Size = 3
    Packed Size = 3
    Modified = 1980-01-01 00:00:00
    Created = 
    Accessed = 
    Attributes = V 01800000 0rw-------
    Encrypted = -
    """

    static let sevenZipWithHiddenNames = """

    Listing archive: /tmp/a.7z


    Enter password:
    --
    Path = /tmp/a.7z
    Type = 7z
    Physical Size = 270
    Headers Size = 254
    Method = LZMA2:12 7zAES
    Solid = +
    Blocks = 1

    ----------
    Path = dir
    Size = 0
    Packed Size = 0
    Modified = 2026-12-24 16:01:48.9972090
    Attributes = D drwxr-xr-x
    CRC = 
    Encrypted = -
    Method = 
    Block = 

    Path = dir/inner.txt
    Size = 3
    Packed Size = 16
    Modified = 2026-12-24 16:01:48.9972351
    Attributes = A -rw-r--r--
    CRC = A3EC868A
    Encrypted = +
    Method = LZMA2:12 7zAES:19
    Block = 0

    """

    static let split = """
    Listing archive: /tmp/split.7z.001

    --
    Path = /tmp/split.7z.001
    Type = Split
    Physical Size = 8192
    Volumes = 3
    Total Physical Size = 20309
    ----
    Path = split.7z
    Size = 20309
    --
    Path = split.7z
    Type = 7z
    Physical Size = 20309
    Headers Size = 264
    Method = LZMA2:24k
    Solid = +
    Blocks = 1

    ----------
    Path = Bộ ảnh
    Size = 0
    Packed Size = 0
    Modified = 2026-11-06 01:14:26.5035307
    Attributes = D drwxr-xr-x

    """

    static let tar = """
    Listing archive: 

    --
    Path = 
    Type = tar
    WARNINGS:
    Headers Error
    Physical Size = 8704
    Code Page = UTF-8
    Characteristics = POSIX PAX ASCII

    ----------
    Path = ._.
    Folder = -
    Size = 163
    Packed Size = 512
    Modified = 2026-12-24 23:01:48
    Mode = -rwxr-xr-x
    Symbolic Link = 

    Path = .
    Folder = +
    Size = 0
    Packed Size = 0
    Modified = 2026-12-24 23:01:48
    Mode = drwxr-xr-x
    Symbolic Link = 

    Path = ./links/inner.txt
    Folder = -
    Size = 6
    Packed Size = 512
    Modified = 1970-01-01 07:00:00
    Mode = -rw-r--r--
    Symbolic Link = 
    Hard Link = 

    Path = ./links/same-folder
    Folder = -
    Size = 9
    Packed Size = 0
    Modified = 1970-01-01 07:00:00
    Mode = lrw-r--r--
    Symbolic Link = inner.txt
    Hard Link = 
    """
}

@Suite struct ArchiveListingTests {
    @Test func aZipIsReadItemByItem() {
        let parsed = parse(Sample.zip)
        #expect(parsed.info.type == "zip")
        #expect(parsed.info.physicalSize == 21007)
        #expect(parsed.info.comment == "Made-up comment\nline two — tiếng Việt")
        #expect(parsed.entries.map(\.path) == ["Bộ ảnh", "Bộ ảnh/run.sh", "Path = fake.txt"])
        #expect(parsed.entries.map(\.isFolder) == [true, false, false])
        #expect(parsed.entries.map(\.isEncrypted) == [false, true, false])
        #expect(parsed.entries[1].size == 18)
        #expect(parsed.entries[1].packedSize == 46)
    }

    /// A pipe hands the output over in pieces of any size.
    @Test(arguments: [1, 7, 64, 4096])
    func piecesOfAnySizeReadTheSame(chunk: Int) {
        #expect(parse(Sample.zip, chunk: chunk).entries == parse(Sample.zip).entries)
        #expect(parse(Sample.zip, chunk: chunk).info == parse(Sample.zip).info)
    }

    /// 2026-11-06 01:14:26 as a clock showed it, whatever the time zone.
    @Test func theDateIsWhatTheClockShowed() throws {
        let seconds = try #require(parse(Sample.zip).entries[0].modifiedWallSeconds)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        #expect([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second] == [2026, 11, 6, 1, 14, 26])

        // On a Mac seven hours ahead of UTC that clock time was seven hours earlier in UTC.
        let hanoi = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        #expect(ArchiveEntry.date(wallSeconds: seconds, in: hanoi).timeIntervalSince1970 == TimeInterval(seconds - 7 * 3600))
        #expect(parse(Sample.zip).entries[2].modifiedWallSeconds == 315_532_800) // 1980-01-01 00:00:00
    }

    @Test func a7zWithoutFolderLinesKnowsItsFoldersByTheirAttributes() {
        let parsed = parse(Sample.sevenZipWithHiddenNames)
        #expect(parsed.info.type == "7z")
        #expect(parsed.info.isSolid == true)
        #expect(parsed.info.method == "LZMA2:12 7zAES")
        #expect(parsed.entries.map(\.path) == ["dir", "dir/inner.txt"])
        #expect(parsed.entries.map(\.isFolder) == [true, false])
        #expect(parsed.entries[1].isEncrypted)
    }

    @Test func aSplitArchiveIsDescribedByWhatItHolds() {
        let parsed = parse(Sample.split)
        #expect(parsed.info.type == "7z")
        #expect(parsed.info.volumes == 3)
        #expect(parsed.info.physicalSize == 20309)
        #expect(parsed.entries.map(\.path) == ["Bộ ảnh"])
        #expect(parsed.entries[0].isFolder)
    }

    @Test func aTarKeepsItsWarningAndItsLinks() {
        let parsed = parse(Sample.tar)
        #expect(parsed.info.type == "tar")
        #expect(parsed.info.warnings == ["Headers Error"])
        #expect(parsed.entries.map(\.path) == ["._.", ".", "./links/inner.txt", "./links/same-folder"])
        #expect(parsed.entries.map(\.isLink) == [false, false, false, true])
        #expect(parsed.entries[1].isFolder)
    }

    @Test func thePromptIsToldFromAPathThatSaysTheSame() {
        #expect(SevenZip.passwordPrompts(inListing: Sample.zip) == 0)
        #expect(SevenZip.passwordPrompts(inListing: Sample.sevenZipWithHiddenNames) == 1)
        // Still waiting: nothing follows the prompt, not even a line break.
        #expect(SevenZip.passwordPrompts(inListing: "Listing archive: /tmp/a.7z\n\n\nEnter password:") == 1)
        // A comment that reads like the prompt, and a file named like it.
        let comment = "--\nPath = /tmp/a.zip\nComment = \n{\nEnter password: 1234\n}\n\n----------\nPath = x\n\nEnter password\n"
        #expect(SevenZip.passwordPrompts(inListing: comment) == 0)
        #expect(SevenZip.listingHasBegun(comment))
        #expect(!SevenZip.listingHasBegun(Sample.sevenZipWithHiddenNames.components(separatedBy: "----------")[0]))
    }

    @Test func optionTurnsADoubleClickIntoTheOtherAction() {
        #expect(ArchiveOpenAction.extract.resolved(optionHeld: false) == .extract)
        #expect(ArchiveOpenAction.extract.resolved(optionHeld: true) == .browse)
        #expect(ArchiveOpenAction.browse.resolved(optionHeld: true) == .extract)
        #expect(AppSettings.defaults.archiveOpenAction == .extract)
    }

    @Test func nothingListedIsAnEmptyArchiveNotAnError() {
        let parsed = parse("--\nPath = /tmp/empty.zip\nType = zip\nPhysical Size = 22\n\n----------\n")
        #expect(parsed.entries.isEmpty)
        #expect(parsed.info.type == "zip")
    }

    @Test func thirtyThousandItemsAreReadQuickly() {
        var text = "--\nPath = /tmp/big.zip\nType = zip\n\n----------\n"
        for index in 0..<30_301 {
            text += """
            Path = project/module-\(index % 400)/file-\(index)-tài liệu.txt
            Folder = -
            Size = \(index)
            Packed Size = \(index / 2)
            Modified = 2026-12-24 23:03:04
            Created = 
            Accessed = 
            Attributes =  -rw-r--r--
            Encrypted = -
            Comment = 
            CRC = 8BA6E6AB
            Method = Store
            Characteristics = UTF8
            Host OS = Unix
            Version = 20
            Volume Index = 0
            Offset = 0


            """
        }
        let data = Data(text.utf8)
        let start = Date()
        var parser = ArchiveListingParser()
        parser.append(data)
        parser.finish()
        let tree = ArchiveTree(entries: parser.entries)
        let seconds = Date().timeIntervalSince(start)
        #expect(parser.entries.count == 30_301)
        #expect(tree.nodes[ArchiveTree.root].fileCount == 30_301)
        // Measured: 0.1 s optimized, about 1 s in the unoptimized build tests
        // usually run in, where the limit only catches a change that makes
        // it several times slower.
        #if DEBUG
        let limit = 6.0
        #else
        let limit = 0.3
        #endif
        #expect(seconds < limit, "took \(seconds) s")
    }

    @Test func theSandboxForListingMayReadTheTimeZone() {
        let profile = SevenZip.sandboxProfile(helper: "/h", readable: ["/d/a.zip"], writable: nil, readsClock: true)
        #expect(profile.contains("(subpath \"/private/var/db/timezone\")"))
        #expect(profile.contains("com.apple.system.notification_center"))
        #expect(!profile.contains("(allow file-read* )"))
        #expect(!profile.contains("file-write"))
        // Extracting is as closed as it was.
        #expect(!SevenZip.sandboxProfile(helper: "/h", readable: ["/d/a.zip"], writable: "/d/.t").contains("notification_center"))
    }

    @Test func itemsAreAskedForByExactNameFromAListFile() {
        let arguments = SevenZip.selectionArguments(type: "zip", archive: "/d/a.zip", output: "/d/.t", listFile: "/t/list", threads: 2)
        #expect(arguments.first == "x")
        #expect(arguments.contains("-spd"))
        #expect(arguments.contains("-i@/t/list"))
        #expect(arguments.suffix(2) == ["--", "/d/a.zip"])
        #expect(SevenZip.tarSelectionArguments(output: "/d/.t", listFile: "/t/list").contains("-spd"))
        #expect(SevenZip.listArguments(type: "Rar5", archive: "/d/a.rar") == ["l", "-slt", "-sccUTF-8", "-bsp0", "-tRar5", "--", "/d/a.rar"])
        #expect(SevenZip.testArguments(type: "zip", archive: "/d/a.zip", threads: 2).first == "t")
    }
}

@Suite struct ArchiveTreeTests {
    private func entry(_ path: String, folder: Bool = false, size: UInt64 = 0, packed: UInt64 = 0, encrypted: Bool = false,
                       modified: Int64? = nil) -> ArchiveEntry {
        var entry = ArchiveEntry(path: path)
        entry.isFolder = folder
        entry.size = size
        entry.packedSize = packed
        entry.isEncrypted = encrypted
        entry.modifiedWallSeconds = modified
        return entry
    }

    private func names(_ tree: ArchiveTree, _ ids: [Int]) -> [String] { ids.map { tree.nodes[$0].name } }

    @Test func foldersTheArchiveDoesNotListAreAdded() {
        let tree = ArchiveTree(entries: [entry("a/b/one.txt", size: 10, packed: 4), entry("a/two.txt", size: 5, packed: 5)])
        let root = tree.nodes[ArchiveTree.root]
        #expect(names(tree, root.children) == ["a"])
        let a = tree.nodes[root.children[0]]
        #expect(a.isFolder)
        #expect(a.selector == "a")
        #expect(a.size == 15)
        #expect(a.packedSize == 9)
        #expect(a.fileCount == 2)
        #expect(Set(names(tree, a.children)) == ["b", "two.txt"])
        #expect(root.fileCount == 2)
        #expect(root.size == 15)
    }

    @Test func aFolderListedAfterItsContentsIsStillOneFolder() {
        let tree = ArchiveTree(entries: [entry("a/one.txt", size: 1), entry("a", folder: true, modified: 99)])
        #expect(tree.nodes.count == 3)
        let a = tree.nodes[tree.nodes[ArchiveTree.root].children[0]]
        #expect(a.isFolder)
        #expect(a.modifiedWallSeconds == 99)
        #expect(a.size == 1)
    }

    @Test func aTarFromMacOSKeepsItsDotSlashForAskingAndDropsItForShowing() {
        let tree = ArchiveTree(entries: [entry(".", folder: true), entry("./dir/inner.txt", size: 3), entry("./a*b.txt", size: 5)])
        let top = tree.nodes[ArchiveTree.root].children
        #expect(Set(names(tree, top)) == ["dir", "a*b.txt"])
        let dir = tree.nodes[top.first { tree.nodes[$0].name == "dir" }!]
        #expect(dir.selector == "./dir")
        #expect(tree.nodes[dir.children[0]].selector == "./dir/inner.txt")
        #expect(tree.outputPath(of: dir.children[0]) == "dir/inner.txt")
    }

    @Test func whatExtractLeavesOutIsNotShown() {
        let tree = ArchiveTree(entries: [
            entry("__MACOSX/._photo.jpg"), entry("photo.jpg", size: 2), entry("._photo.jpg"), entry(".DS_Store"),
            entry("docs/.DS_Store"), entry("docs/__MACOSX/x"), entry("docs/note.txt", size: 1),
        ])
        #expect(tree.nodes.dropFirst().map(\.name).sorted() == ["docs", "note.txt", "photo.jpg"])
        #expect(tree.nodes[ArchiveTree.root].fileCount == 2)
    }

    @Test func aFolderHoldingAnEncryptedFileSaysSo() {
        let tree = ArchiveTree(entries: [entry("a/secret.txt", encrypted: true), entry("b/plain.txt")])
        let top = tree.nodes[ArchiveTree.root].children
        #expect(top.map { tree.nodes[$0].isEncrypted } == [true, false])
    }

    /// 7-Zip reads the bytes of an old Windows ZIP as DOS Latin; the tree
    /// shows what was meant and still asks 7-Zip for what it listed.
    @Test func zipNamesFromOldWindowsToolsAreShownAsMeant() throws {
        let stored = try #require(String(data: Data([0x83, 0x65, 0x83, 0x58, 0x83, 0x67, 0x2E, 0x74, 0x78, 0x74]), encoding: ZipNames.cp437))
        let encoding = try #require(ZipNames.encoding(of: [stored], preferredLanguages: ["ja"]))
        let tree = ArchiveTree(entries: [entry(stored, size: 1)], nameEncoding: encoding)
        let node = tree.nodes[1]
        #expect(node.name == "テスト.txt")
        #expect(node.selector == stored)
        #expect(tree.outputPath(of: 1) == "テスト.txt")
    }

    @Test func foldersComeFirstAndNamesGoAsInFinder() {
        let tree = ArchiveTree(entries: [
            entry("file10.txt", size: 1, modified: 30), entry("file2.txt", size: 9, modified: 10), entry("Zeta", folder: true),
            entry("alpha", folder: true), entry("Ảnh.png", size: 5, modified: 20),
        ])
        let top = tree.nodes[ArchiveTree.root].children
        #expect(names(tree, tree.sorted(top, by: .name, ascending: true)) == ["alpha", "Zeta", "Ảnh.png", "file2.txt", "file10.txt"])
        #expect(names(tree, tree.sorted(top, by: .name, ascending: false)) == ["Zeta", "alpha", "file10.txt", "file2.txt", "Ảnh.png"])
        #expect(names(tree, tree.sorted(top, by: .size, ascending: false)).suffix(3) == ["file2.txt", "Ảnh.png", "file10.txt"])
        #expect(names(tree, tree.sorted(top, by: .modified, ascending: true)).suffix(3) == ["file2.txt", "Ảnh.png", "file10.txt"])
        #expect(names(tree, tree.sorted(top, by: .kind, ascending: true)).suffix(3) == ["Ảnh.png", "file2.txt", "file10.txt"])
    }

    @Test func searchLooksEverywhereWhateverTheCaseAndAccents() {
        let tree = ArchiveTree(entries: [entry("Tài liệu/Báo cáo.pdf"), entry("src/main.swift"), entry("src/deep/bao-cao-cu.txt")])
        #expect(Set(names(tree, tree.search("bao"))) == ["Báo cáo.pdf", "bao-cao-cu.txt"])
        #expect(names(tree, tree.search("TÀI")) == ["Tài liệu"])
        #expect(tree.search("  ").isEmpty)
        let src = tree.nodes[ArchiveTree.root].children.first { tree.nodes[$0].name == "src" }!
        #expect(names(tree, tree.search("bao", in: src)) == ["bao-cao-cu.txt"])
    }

    @Test func aFolderStandsForWhatIsInIt() {
        let tree = ArchiveTree(entries: [entry("a/b/one.txt"), entry("a/two.txt"), entry("c.txt")])
        let ids = Dictionary(uniqueKeysWithValues: tree.nodes.indices.dropFirst().map { (tree.outputPath(of: $0), $0) })
        let chosen = [ids["a/b/one.txt"]!, ids["a"]!, ids["c.txt"]!, ids["a/b"]!]
        #expect(tree.withoutNested(chosen).map { tree.outputPath(of: $0) } == ["a", "c.txt"])
        #expect(tree.path(to: ids["a/b/one.txt"]!).map { tree.nodes[$0].name } == ["a", "b", "one.txt"])
    }
}

@Suite struct ArchiveSelectionTests {
    /// Names 7-Zip would read as something else on its command line are
    /// plain lines in the list file.
    @Test func everyNameIsOneLineAsItIs() {
        let names = ["a*b.txt", "a?b.txt", "@list.txt", "-dash.txt", "[x].txt", "with space.txt", "./dir", "Tiếng Việt.txt"]
        #expect(ArchiveSelection.listFile(names) == names.joined(separator: "\n") + "\n")
    }

    /// The accents of a name stay as the archive has them, composed or not:
    /// 7-Zip compares bytes.
    @Test func accentsKeepTheFormTheArchiveUses() {
        let composed = "caf\u{E9}.txt", decomposed = "cafe\u{301}.txt"
        let text = ArchiveSelection.listFile([composed, decomposed])
        #expect(Array(text.utf8) == Array(composed.utf8) + [0x0A] + Array(decomposed.utf8) + [0x0A])
    }

    @Test func whatDidNotComeOutIsNamed() {
        let onDisk: Set<String> = ["dir/inner.txt", "a*b.txt"]
        #expect(ArchiveSelection.missing(["a*b.txt", "new_line.txt", "dir/inner.txt"], exists: onDisk.contains) == ["new_line.txt"])
        #expect(ArchiveSelection.missing(["a*b.txt"], exists: onDisk.contains).isEmpty)
    }
}

@Suite struct ArchiveEditingTests {
    @Test func onlyPlainUnsplitZipSevenZipAndTarAreChanged() {
        func refusal(_ format: ArchiveFormat, stream: Bool = false, split: Bool = false, encrypted: Bool = false,
                     oldNames: Bool = false) -> ArchiveEditing.Refusal? {
            ArchiveEditing.refusal(format: format, isTarInStream: stream, isSplit: split, isEncrypted: encrypted, hasOldNames: oldNames)
        }
        for format in [ArchiveFormat.zip, .sevenZip, .tar] {
            #expect(refusal(format) == nil)
            #expect(refusal(format, split: true) == .split)
            #expect(refusal(format, encrypted: true) == .encrypted)
        }
        for format in ArchiveFormat.allCases where ![.zip, .sevenZip, .tar].contains(format) {
            #expect(refusal(format) == .format, "\(format)")
        }
        // A .tar.gz is a gzip that holds a tar.
        #expect(refusal(.gzip, stream: true) == .format)
        #expect(refusal(.zip, oldNames: true) == .oldNames)
        // The reason that can't be got around comes first.
        #expect(refusal(.rar5, split: true, encrypted: true) == .format)
    }

    @Test func aDeleteTakesFindersAttributeFilesAlong() {
        let list = ArchiveEditing.deleteList(["docs/a*.txt", "top.txt", "./kept/as listed"])
        #expect(list == [
            "docs/a*.txt", "docs/._a*.txt", "__MACOSX/docs/a*.txt", "__MACOSX/docs/._a*.txt",
            "top.txt", "._top.txt", "__MACOSX/top.txt", "__MACOSX/._top.txt",
            "./kept/as listed", "kept/._as listed", "./kept/._as listed", "__MACOSX/kept/as listed", "__MACOSX/kept/._as listed",
        ].joined(separator: "\n") + "\n")
    }

    @Test func aFolderNameThatLeadsElsewhereIsNotMadeOnDisk() {
        #expect(ArchiveEditing.components(ofFolder: "") == [])
        #expect(ArchiveEditing.components(ofFolder: "docs/sub dir") == ["docs", "sub dir"])
        #expect(ArchiveEditing.components(ofFolder: "./docs") == ["docs"])
        #expect(ArchiveEditing.components(ofFolder: "..") == nil)
        #expect(ArchiveEditing.components(ofFolder: "docs/../../outside") == nil)
        #expect(ArchiveEditing.components(ofFolder: "/etc") == nil)
        #expect(ArchiveEditing.components(ofFolder: "docs//sub") == nil)
        #expect(ArchiveEditing.components(ofFolder: "docs/./sub") == nil)
    }

    @Test func theSameNameInAnotherCaseOrSpellingIsReplaced() {
        let composed = "Ảnh.txt".precomposedStringWithCanonicalMapping
        let decomposed = "Ảnh.txt".decomposedStringWithCanonicalMapping
        #expect(!composed.unicodeScalars.elementsEqual(decomposed.unicodeScalars))
        #expect(ArchiveEditing.replaced(by: [composed, "README.md"], among: [decomposed, "readme.MD", "other.txt"]) == [decomposed, "readme.MD"])
        #expect(ArchiveEditing.replaced(by: ["new.txt"], among: ["old.txt"]).isEmpty)
    }

    @Test func addedNamesAreMadeNFCUnderTheFolderAsItIsNamed() {
        let folder = "Thư mục".decomposedStringWithCanonicalMapping
        let name = "tiếng việt.txt".decomposedStringWithCanonicalMapping
        let renames = ArchiveEditing.nfcRenames(["plain.txt", name], in: folder)
        #expect(renames.count == 1)
        #expect(renames.first?.from.unicodeScalars.elementsEqual((folder + "/" + name).unicodeScalars) == true)
        // The folder was in the archive before: its own name stays.
        #expect(renames.first?.to.unicodeScalars.elementsEqual((folder + "/" + name.precomposedStringWithCanonicalMapping).unicodeScalars) == true)
        #expect(ArchiveEditing.nfcRenames([name], in: "").first?.from.unicodeScalars.elementsEqual(name.unicodeScalars) == true)
    }

    @Test func deletingMatchesExactNamesAndAddingKeepsLinksAndLeavesFindersFilesOut() {
        let delete = SevenZip.deleteArguments(format: .zip, archive: "/a/x.zip", listFile: "/a/.names")
        #expect(delete.first == "d")
        #expect(delete.contains("-spd"))
        #expect(delete.contains("-i@/a/.names"))
        #expect(delete.suffix(2) == ["--", "/a/x.zip"])

        let add = SevenZip.addArguments(format: .sevenZip, threads: 4, archive: "/a/x.7z", listFile: "/a/.names")
        #expect(add.prefix(2) == ["a", "-t7z"])
        #expect(add.contains("-snl"))
        // `._*` is left out by a pattern, so patterns stay on.
        #expect(!add.contains("-spd"))
        for name in CompressNaming.excluded { #expect(add.contains("-xr!" + name)) }
        #expect(add.suffix(3) == ["-i@/a/.names", "--", "/a/x.7z"])
        // A tar isn't compressed: no level.
        #expect(!SevenZip.addArguments(format: .tar, threads: 4, archive: "/a/x.tar", listFile: "/l").contains { $0.hasPrefix("-mx") })
    }

    @Test func whatSevenZipSaysOfAChangeIsRead() {
        #expect(SevenZip.editFailure(status: 0, stderr: "") == nil)
        // Files it couldn't read are a warning.
        #expect(SevenZip.editFailure(status: 1, stderr: "WARNINGS for files:\n\nx : errno=13 : Permission denied\n") == nil)
        #expect(SevenZip.editFailure(status: 2, stderr: "\nSystem ERROR:\nE_NOTIMPL : Not implemented\n") == .notWritable)
        #expect(SevenZip.editFailure(status: 2, stderr: "ERROR:\nerrno=28 : No space left on device\n") == .noSpace)
        #expect(SevenZip.editFailure(status: 2, stderr: "ERROR:\nCannot open the file as archive\n") == .other("Cannot open the file as archive"))
    }
}
