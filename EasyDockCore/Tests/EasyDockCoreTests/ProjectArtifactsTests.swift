import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ProjectArtifactsTests {
    private func kind(_ name: String, _ siblings: Set<String>, existing: Set<String> = []) -> JunkTarget.Safety? {
        ProjectArtifacts.safety(of: name, siblings: siblings, exists: existing.contains)
    }

    /// A folder is a build folder only next to the file that marks its
    /// project; the name alone says nothing.
    @Test func aBuildFolderNeedsItsProjectFile() {
        #expect(kind("node_modules", ["package.json", "node_modules"]) == .safe)
        #expect(kind(".next", ["package.json"]) == .safe)
        #expect(kind("node_modules", ["README.md"]) == nil)
        #expect(kind(".build", ["Package.swift"]) == .safe)
        #expect(kind(".build", ["package.json"]) == nil)
        #expect(kind("target", ["Cargo.toml"]) == .safe)
        #expect(kind("target", ["pom.xml"]) == .safe)
        #expect(kind("target", ["Makefile"]) == nil)
        #expect(kind("Pods", ["Podfile"]) == .safe)
        #expect(kind("build", ["pubspec.yaml"]) == .safe)
        #expect(kind("build", ["build.gradle"]) == nil)
        #expect(kind(".dart_tool", ["pubspec.yaml"]) == .safe)
        #expect(kind("src", ["package.json"]) == nil)
        #expect(kind("dist", ["package.json"]) == nil)
    }

    /// A `bin` beside a .NET project counts only once a restore has
    /// written its marker: a `bin` of scripts never has one.
    @Test func dotNetFoldersNeedARestoredProject() {
        let restored: Set<String> = ["obj/project.assets.json"]
        #expect(kind("bin", ["App.csproj", "bin", "obj"], existing: restored) == .safe)
        #expect(kind("obj", ["Lib.fsproj", "obj"], existing: restored) == .safe)
        #expect(kind("bin", ["App.csproj", "bin"]) == nil)
        #expect(kind("bin", ["deploy.sh", "bin", "obj"], existing: restored) == nil)
        #expect(kind("bin", ["App.csproj.bak", "bin", "obj"], existing: restored) == nil)
    }

    /// A Python environment is offered, to check first: it is made again
    /// by hand. A folder merely called `venv` is not one.
    @Test func aPythonEnvironmentIsForReview() {
        #expect(kind(".venv", ["pyproject.toml"], existing: [".venv/pyvenv.cfg"]) == .review)
        #expect(kind("venv", ["requirements.txt"], existing: ["venv/pyvenv.cfg"]) == .review)
        #expect(kind("venv", ["requirements.txt"]) == nil)
        #expect(kind("venv", ["notes.txt"], existing: ["venv/pyvenv.cfg"]) == nil)
    }

    /// A made-up home folder with projects at several depths.
    private func tree() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("ProjectArtifactsTests-\(UUID().uuidString)")
        let fileManager = FileManager.default
        func folder(_ path: String) throws {
            try fileManager.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        func file(_ path: String) throws {
            try folder((path as NSString).deletingLastPathComponent)
            try Data("x".utf8).write(to: root.appendingPathComponent(path))
        }
        // A web project in a repository, with a package of its own inside.
        try folder("Code/web/.git")
        try file("Code/web/package.json")
        try file("Code/web/node_modules/left-pad/package.json")
        try file("Code/web/node_modules/left-pad/node_modules/deep/index.js")
        try file("Code/web/.next/cache/data")
        try file("Code/web/packages/ui/package.json")
        try file("Code/web/packages/ui/node_modules/x/index.js")
        // A Swift package without a repository, and a .NET solution of two projects.
        try file("Code/tool/Package.swift")
        try file("Code/tool/.build/debug/tool")
        try file("Work/shop/Shop.sln")
        try file("Work/shop/Api/Api.csproj")
        try file("Work/shop/Api/obj/project.assets.json")
        try file("Work/shop/Api/bin/Debug/Api.dll")
        try file("Work/shop/Web/Web.csproj")
        try file("Work/shop/Web/bin/tool.sh")
        // What only has the name, what is hidden, a package, the Library, and a link.
        try file("Scripts/bin/backup.sh")
        try file("Old/node_modules/x/index.js")
        try file(".hidden/app/package.json")
        try file(".hidden/app/node_modules/x/index.js")
        try file("Things.app/Contents/package.json")
        try file("Things.app/Contents/node_modules/x/index.js")
        try file("Library/Caches/app/package.json")
        try file("Library/Caches/app/node_modules/x/index.js")
        try file("a/b/c/d/e/package.json")
        try file("a/b/c/d/e/node_modules/x/index.js")
        try file("a/b/c/d/e/f/package.json")
        try file("a/b/c/d/e/f/node_modules/x/index.js")
        try fileManager.createSymbolicLink(at: root.appendingPathComponent("Code/linked"), withDestinationURL: root.appendingPathComponent("Code/web"))
        return root
    }

    @Test func findsBuildFoldersAndLeavesTheRest() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }

        let found = ProjectArtifacts.find(under: root.path, skipping: ProjectArtifacts.skippedFolders(homeDirectory: root.path))
        let relative = found.map { String($0.path.dropFirst(root.path.count + 1)) }

        #expect(relative == [
            "Code/tool/.build",
            "Code/web/.next",
            "Code/web/node_modules",
            "Code/web/packages/ui/node_modules",
            "Work/shop/Api/bin",
            "Work/shop/Api/obj",
            // Six folders down is the deepest looked at.
            "a/b/c/d/e/node_modules",
        ])
        #expect(found.allSatisfy { $0.safety == .safe })
    }

    @Test func stopsWhenCancelled() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ProjectArtifacts.find(under: root.path, isCancelled: { true }).isEmpty)
    }

    /// A repository is one project with everything below it; without one,
    /// the topmost folder with a build folder of its own takes the rest.
    @Test func groupsBuildFoldersByProject() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }
        let found = ProjectArtifacts.find(under: root.path, skipping: ProjectArtifacts.skippedFolders(homeDirectory: root.path))
            + [ProjectArtifacts.Found(path: root.path + "/Work/shop/obj", safety: .safe)]

        let projects = ProjectArtifacts.projects(from: found) { folder in
            ProjectArtifacts.repository(of: folder, notAbove: root.path) { FileManager.default.fileExists(atPath: $0) }
        }
        let summary = projects.map { project in
            "\(project.root.dropFirst(root.path.count + 1)) \(project.hasRepository) \(project.artifacts.count)"
        }
        #expect(summary == ["Code/tool false 1", "Code/web true 3", "Work/shop false 3", "a/b/c/d/e false 1"])
    }

    @Test func aRepositoryIsNotLookedForAboveTheScannedFolder() {
        let existing: Set<String> = ["/Users/me/.git", "/Users/me/Code/app/.git"]
        #expect(ProjectArtifacts.repository(of: "/Users/me/Code/app/packages/ui", notAbove: "/Users/me/Code", exists: existing.contains) == "/Users/me/Code/app")
        #expect(ProjectArtifacts.repository(of: "/Users/me/Code/other", notAbove: "/Users/me/Code", exists: existing.contains) == nil)
        #expect(ProjectArtifacts.repository(of: "/Users/me/Code/other", notAbove: "/Users/me", exists: existing.contains) == "/Users/me")
        #expect(ProjectArtifacts.repository(of: "/Users/meow/x", notAbove: "/Users/me", exists: { _ in true }) == nil)
    }

    /// The newest change counts wherever it is, except where a build
    /// writes and in git's own folder apart from the files that record use.
    @Test func activityIsTheNewestChangeOutsideBuildFolders() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileManager = FileManager.default
        let project = root.appendingPathComponent("Code/web").path
        let old = Date(timeIntervalSinceNow: -200 * 86_400), source = Date(timeIntervalSinceNow: -90 * 86_400)
        let built = Date(timeIntervalSinceNow: -3_600)
        func touch(_ path: String, _ date: Date) throws {
            try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: project + "/" + path)
        }
        try Data("x".utf8).write(to: URL(fileURLWithPath: project + "/.git/objects"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: project + "/.DS_Store"))
        for path in ["packages/ui/package.json", ".git", "packages/ui", "packages", ""] { try touch(path, old) }
        try touch("package.json", source)
        for path in ["node_modules/left-pad/package.json", ".next/cache/data", "packages/ui/node_modules/x/index.js", ".git/objects", ".DS_Store"] {
            try touch(path, built)
        }
        try touch("", old)
        let artifacts: Set<String> = [project + "/node_modules", project + "/.next", project + "/packages/ui/node_modules"]

        let activity = ProjectArtifacts.activity(ofProjectAt: project, artifacts: artifacts)
        #expect(activity.isComplete)
        #expect(abs(try #require(activity.lastTouched).timeIntervalSince(source)) < 2)

        // A fetch on a timer, by an editor or a git client, is not use.
        try Data("x".utf8).write(to: URL(fileURLWithPath: project + "/.git/FETCH_HEAD"))
        try touch("", old)
        let fetched = ProjectArtifacts.activity(ofProjectAt: project, artifacts: artifacts)
        #expect(abs(try #require(fetched.lastTouched).timeIntervalSince(source)) < 2)

        // A commit or a stage is, even when no file of the project changed.
        try Data("x".utf8).write(to: URL(fileURLWithPath: project + "/.git/index"))
        try touch("", old)
        let committed = ProjectArtifacts.activity(ofProjectAt: project, artifacts: artifacts)
        #expect(abs(try #require(committed.lastTouched).timeIntervalSinceNow) < 60)

        // More files than are looked at: what was found is not the whole answer.
        let cut = ProjectArtifacts.activity(ofProjectAt: project, artifacts: artifacts, limit: 1)
        #expect(!cut.isComplete)
    }

    @Test func aProjectIsInUseWhenAProgramWorksInIt() {
        let root = "/Users/me/Code/app"
        #expect(ProjectArtifacts.isInUse(projectAt: root, workingDirectories: ["/", "/Users/me/Code/app"]))
        #expect(ProjectArtifacts.isInUse(projectAt: root, workingDirectories: ["/Users/me/Code/app/src/ui"]))
        #expect(!ProjectArtifacts.isInUse(projectAt: root, workingDirectories: ["/Users/me/Code/app-two", "/Users/me/Code", "/"]))
        #expect(!ProjectArtifacts.isInUse(projectAt: root, workingDirectories: []))
    }

    @Test func ageDecidesWhichProjectsAreOffered() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func touched(daysAgo days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        #expect(ProjectArtifacts.Age.month.includes(lastTouched: touched(daysAgo: 31), now: now))
        #expect(!ProjectArtifacts.Age.month.includes(lastTouched: touched(daysAgo: 29), now: now))
        #expect(ProjectArtifacts.Age.week.includes(lastTouched: touched(daysAgo: 7), now: now))
        #expect(!ProjectArtifacts.Age.sixMonths.includes(lastTouched: touched(daysAgo: 100), now: now))
        #expect(ProjectArtifacts.Age.all.includes(lastTouched: touched(daysAgo: 0), now: now))
        #expect(ProjectArtifacts.Age.all.includes(lastTouched: nil, now: now))
        #expect(!ProjectArtifacts.Age.week.includes(lastTouched: nil, now: now))
    }

    @Test func aProjectIsForReviewWhenLittleIsKnownOrItIsNew() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = ProjectArtifacts.Activity(lastTouched: now.addingTimeInterval(-60 * 86_400), isComplete: true)
        let new = ProjectArtifacts.Activity(lastTouched: now.addingTimeInterval(-86_400), isComplete: true)
        let cut = ProjectArtifacts.Activity(lastTouched: now.addingTimeInterval(-60 * 86_400), isComplete: false)
        #expect(!ProjectArtifacts.needsReview(hasRepository: true, activity: old, now: now))
        #expect(ProjectArtifacts.needsReview(hasRepository: false, activity: old, now: now))
        #expect(ProjectArtifacts.needsReview(hasRepository: true, activity: new, now: now))
        #expect(ProjectArtifacts.needsReview(hasRepository: true, activity: cut, now: now))
        #expect(ProjectArtifacts.needsReview(hasRepository: true, activity: .init(lastTouched: nil, isComplete: true), now: now))
    }

    @Test func readsWhatGitAnswers() {
        #expect(ProjectArtifacts.gitArguments(in: "/repo", ["check-ignore", "-z", "--stdin"])
                == ["-C", "/repo", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "check-ignore", "-z", "--stdin"])
        #expect(ProjectArtifacts.ignoredPaths(fromCheckIgnore: "node_modules\0Api/bin/\0") == ["node_modules", "Api/bin"])
        #expect(ProjectArtifacts.ignoredPaths(fromCheckIgnore: "").isEmpty)
        let tracked = ProjectArtifacts.trackedPaths(fromListFiles: "bin/deploy.sh\0binary/file\0Api/obj/x\0", among: ["bin", "Api/bin", "Api/obj", "node_modules"])
        #expect(tracked == ["bin", "Api/obj"])
    }
}
