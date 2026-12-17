import Foundation
import GRDB
import Testing
@testable import EasyDockCore
@testable import EasyDock

/// Works on made-up projects in a temporary folder, with a real git where
/// the machine has one. A folder of its own stands in for the Trash.
@Suite struct ProjectArtifactServiceTests {
    private let fileManager = FileManager.default

    private func scratch() throws -> (root: URL, trash: URL) {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("ProjectArtifactServiceTests-\(UUID().uuidString)")
        let root = base.appendingPathComponent("home"), trash = base.appendingPathComponent("trash")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
        return (root, trash)
    }

    private func file(_ path: String, in root: URL, _ text: String = "x") throws {
        let url = root.appendingPathComponent(path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @discardableResult
    private func git(_ arguments: [String], in folder: URL) throws -> String {
        let git = try #require(ProjectArtifactService.gitPath())
        let result = try #require(DeveloperToolsCleaner.outcome(git, ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.com",
                                                                     "-c", "commit.gpgsign=false"] + arguments, timeout: 30))
        #expect(result.status == 0, "git \(arguments.joined(separator: " "))")
        return result.output
    }

    /// A web and .NET project in a repository: `node_modules` and `obj`
    /// ignored, a `bin` with a script that is committed, and a `.next`
    /// nobody told git to ignore.
    private func repository(in root: URL) throws -> URL {
        let project = root.appendingPathComponent("Code/shop")
        try file("package.json", in: project)
        try file(".gitignore", in: project, "node_modules/\nbin/\nobj/\n")
        try file("node_modules/left-pad/index.js", in: project, String(repeating: "x", count: 64 * 1024))
        try file(".next/cache/data", in: project)
        try file("Shop.csproj", in: project)
        try file("obj/project.assets.json", in: project)
        try file("bin/deploy.sh", in: project)
        try file("src/main.js", in: project)
        try git(["init", "-q"], in: project)
        try git(["add", "package.json", ".gitignore", "Shop.csproj", "src", ".next"], in: project)
        try git(["add", "-f", "bin/deploy.sh"], in: project)
        try git(["commit", "-q", "-m", "first"], in: project)
        return project
    }

    private func service(trash: URL, git: String? = ProjectArtifactService.gitPath(), working: [String] = [],
                         ledger: TrashLedger? = nil) -> ProjectArtifactService {
        ProjectArtifactService(
            git: git,
            workingDirectories: { working },
            discard: { url in
                let moved = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: moved)
                return moved
            },
            ledger: ledger
        )
    }

    /// git has the last word in a repository: a folder it tracks files
    /// in, or does not ignore, is never offered.
    @Test func offersOnlyWhatGitIgnoresAndDoesNotTrack() async throws {
        guard ProjectArtifactService.gitPath() != nil else { return }
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = try repository(in: root)

        let projects = await service(trash: trash).projects(under: root.path, homeDirectory: root.path)

        #expect(projects.map(\.root) == [project.path])
        #expect(projects.first?.isVerifiedByGit == true)
        #expect(projects.first?.artifacts.map(\.name) == ["node_modules", "obj"])
        #expect(projects.first?.isInUse == false)
        // Committed a moment ago.
        #expect(projects.first?.needsReview == true)
    }

    /// Without git the project file is the only proof: everything it
    /// marks is listed, to be looked at first.
    @Test func withoutGitTheProjectFileDecidesAndAllIsForReview() async throws {
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = root.appendingPathComponent("Code/site")
        try file("package.json", in: project)
        try file("node_modules/x/index.js", in: project)
        try file(".git/HEAD", in: project)
        let old = Date(timeIntervalSinceNow: -90 * 86_400)
        for path in ["package.json", ".git/HEAD", ".git", ""] {
            try fileManager.setAttributes([.modificationDate: old], ofItemAtPath: project.appendingPathComponent(path).path)
        }

        let projects = await service(trash: trash, git: nil).projects(under: root.path, homeDirectory: root.path)

        #expect(projects.first?.artifacts.map(\.name) == ["node_modules"])
        #expect(projects.first?.isVerifiedByGit == false)
        #expect(projects.first?.needsReview == true)
        #expect(abs(try #require(projects.first?.lastTouched).timeIntervalSince(old)) < 2)
    }

    /// A program working in the project, or git writing its index, keeps
    /// every folder of it where it is.
    @Test func leavesAProjectAProgramIsWorkingIn() async throws {
        guard ProjectArtifactService.gitPath() != nil else { return }
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = try repository(in: root)
        let idle = service(trash: trash)
        let found = await idle.projects(under: root.path, homeDirectory: root.path)
        let all = Set(found.flatMap(\.artifacts).map(\.path))

        let busy = service(trash: trash, working: [project.appendingPathComponent("src").path])
        #expect(await busy.projects(under: root.path, homeDirectory: root.path).first?.isInUse == true)
        let result = await busy.moveToTrash(all, of: found)
        #expect(result.inUse == ["shop"])
        #expect(result.trashedPaths.isEmpty)

        try file(".git/index.lock", in: project)
        let locked = await idle.moveToTrash(all, of: found)
        #expect(locked.inUse == ["shop"])
        #expect(try fileManager.contentsOfDirectory(atPath: trash.path).isEmpty)
        #expect(fileManager.fileExists(atPath: project.appendingPathComponent("node_modules/left-pad/index.js").path))
    }

    /// The list may be minutes old: each folder is looked at again before
    /// it moves, and what changed stays.
    @Test func leavesWhatChangedSinceTheScan() async throws {
        guard ProjectArtifactService.gitPath() != nil else { return }
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = try repository(in: root)
        let service = service(trash: trash)
        let found = await service.projects(under: root.path, homeDirectory: root.path)
        let all = Set(found.flatMap(\.artifacts).map(\.path))

        // Someone commits a file kept in `node_modules`, and `obj` becomes a link.
        try git(["add", "-f", "node_modules/left-pad/index.js"], in: project)
        try fileManager.createDirectory(at: root.appendingPathComponent("Elsewhere"), withIntermediateDirectories: true)
        try fileManager.removeItem(at: project.appendingPathComponent("obj"))
        try fileManager.createSymbolicLink(at: project.appendingPathComponent("obj"), withDestinationURL: root.appendingPathComponent("Elsewhere"))

        let result = await service.moveToTrash(all, of: found)

        #expect(result.trashedPaths.isEmpty)
        #expect(result.left.sorted() == ["shop/node_modules", "shop/obj"])
        #expect(result.freedBytes == 0)
        #expect(try fileManager.contentsOfDirectory(atPath: trash.path).isEmpty)

        // A path outside every project listed is not looked at at all.
        let outside = await service.moveToTrash([root.appendingPathComponent("Elsewhere").path, project.appendingPathComponent("src").path], of: found)
        #expect(outside.trashedPaths.isEmpty)
        #expect(fileManager.fileExists(atPath: project.appendingPathComponent("src/main.js").path))
    }

    /// The project file gone, the folder is no longer known to be a build
    /// folder, with or without git.
    @Test func leavesAFolderWhoseProjectFileIsGone() async throws {
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = root.appendingPathComponent("Code/tool")
        try file("Package.swift", in: project)
        try file(".build/debug/tool", in: project)
        let service = service(trash: trash, git: nil)
        let found = await service.projects(under: root.path, homeDirectory: root.path)
        #expect(found.first?.artifacts.map(\.name) == [".build"])

        try fileManager.removeItem(at: project.appendingPathComponent("Package.swift"))
        let result = await service.moveToTrash(Set(found.flatMap(\.artifacts).map(\.path)), of: found)

        #expect(result.left == ["tool/.build"])
        #expect(fileManager.fileExists(atPath: project.appendingPathComponent(".build/debug/tool").path))
    }

    /// What is picked moves, is measured as it goes and recorded where it
    /// went; what was not picked stays.
    @Test func movesThePickedFoldersAndRecordsThem() async throws {
        guard ProjectArtifactService.gitPath() != nil else { return }
        let (root, trash) = try scratch()
        defer { try? fileManager.removeItem(at: root.deletingLastPathComponent()) }
        let project = try repository(in: root)
        let ledger = TrashLedger(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
        let service = service(trash: trash, ledger: ledger)
        let found = await service.projects(under: root.path, homeDirectory: root.path)

        let measured = Measured()
        await service.measure(found) { path, bytes in await measured.set(bytes, for: path) }
        let sizes = await measured.sizes
        #expect(try #require(sizes[project.appendingPathComponent("node_modules").path]) >= 64 * 1024)
        #expect(sizes.count == 2)

        let result = await service.moveToTrash([project.appendingPathComponent("node_modules").path], of: found)

        #expect(result.trashedPaths == [project.appendingPathComponent("node_modules").path])
        #expect(result.left.isEmpty && result.inUse.isEmpty)
        #expect(result.freedBytes >= 64 * 1024)
        #expect(try fileManager.contentsOfDirectory(atPath: trash.path) == ["node_modules"])
        #expect(fileManager.fileExists(atPath: project.appendingPathComponent("obj/project.assets.json").path))
        #expect(try ledger.entries().map(\.trashPath) == [trash.appendingPathComponent("node_modules").path])
        #expect(try ledger.entries().first?.bytes == result.freedBytes)
    }

    /// The working folders come from real processes: this one's is among them.
    @Test func readsTheWorkingFoldersOfRunningPrograms() {
        let current = fileManager.currentDirectoryPath
        let folders = ProjectArtifactService.workingDirectories()
        #expect(current == "/" || folders.contains(current) || folders.contains(URL(fileURLWithPath: current).resolvingSymlinksInPath().path))
        #expect(!folders.contains("/"))
    }

    private actor Measured {
        var sizes: [String: Int64] = [:]
        func set(_ bytes: Int64, for path: String) { sizes[path] = bytes }
    }
}
