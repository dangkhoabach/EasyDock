import Foundation

/// The folders a project's tools build and can build again: `node_modules`,
/// `.build`, `bin` and `obj`, `target`. A folder is one only when the file
/// that marks its project sits next to it: a `bin` full of scripts someone
/// wrote has the name and nothing else. Inside a git repository there is a
/// second proof, asked by the app: git ignores the folder and tracks
/// nothing in it.
public enum ProjectArtifacts {
    /// A build folder found on disk.
    public struct Found: Sendable, Equatable {
        public var path: String
        public var safety: JunkTarget.Safety

        public init(path: String, safety: JunkTarget.Safety) {
            self.path = path
            self.safety = safety
        }

        public var name: String { (path as NSString).lastPathComponent }
    }

    /// A project and its build folders.
    public struct Project: Sendable, Equatable {
        public var root: String
        /// The root is a git repository's.
        public var hasRepository: Bool
        public var artifacts: [Found]

        public init(root: String, hasRepository: Bool, artifacts: [Found]) {
            self.root = root
            self.hasRepository = hasRepository
            self.artifacts = artifacts
        }
    }

    private static let nodeFolders: Set<String> = [
        "node_modules", ".next", ".nuxt", ".svelte-kit", ".turbo", ".angular", ".parcel-cache", ".astro",
    ]
    private static let dotNetProjects = [".csproj", ".fsproj", ".vbproj"]

    /// Every folder name a rule knows, so the walk can tell a build folder
    /// that has no project next to it from an ordinary folder.
    public static let names: Set<String> = nodeFolders.union([
        "bin", "obj", ".build", "target", "Pods", ".dart_tool", "build", "venv", ".venv",
    ])

    /// What the folder `name` is, next to `siblings`: nil when no project
    /// file says a tool built it. `exists` answers for a path relative to
    /// the folder holding them.
    ///
    /// `review` is for what does not come back by itself: a Python
    /// environment is made again by hand, with the packages someone chose.
    public static func safety(of name: String, siblings: Set<String>, exists: (String) -> Bool) -> JunkTarget.Safety? {
        switch name {
        case _ where nodeFolders.contains(name):
            return siblings.contains("package.json") ? .safe : nil
        case "bin", "obj":
            // `obj/project.assets.json` is written by a restore: a `bin`
            // beside a project that was never built is somebody's own.
            let hasProject = siblings.contains { file in dotNetProjects.contains(where: file.hasSuffix) }
            return hasProject && exists("obj/project.assets.json") ? .safe : nil
        case ".build":
            return siblings.contains("Package.swift") ? .safe : nil
        case "target":
            return siblings.contains("Cargo.toml") || siblings.contains("pom.xml") ? .safe : nil
        case "Pods":
            return siblings.contains("Podfile") ? .safe : nil
        case ".dart_tool", "build":
            return siblings.contains("pubspec.yaml") ? .safe : nil
        case "venv", ".venv":
            let hasProject = siblings.contains("pyproject.toml") || siblings.contains("requirements.txt")
            return hasProject && exists(name + "/pyvenv.cfg") ? .review : nil
        default:
            return nil
        }
    }

    /// The folders of the home folder that hold no projects, or hold what
    /// must not be walked: the Library, the Trash, the media libraries.
    public static func skippedFolders(homeDirectory: String) -> Set<String> {
        Set(["Library", ".Trash", "Pictures", "Music", "Movies", "Applications"].map { homeDirectory + "/" + $0 })
    }

    /// The build folders under `root`, at most `maximumDepth` folders down.
    ///
    /// Left out of the walk: `skipping`, hidden folders, packages (an app,
    /// a library of photos), links, and the inside of a build folder, found
    /// or not: what is in `node_modules` belongs to it.
    public static func find(under root: String, maximumDepth: Int = 6, skipping: Set<String> = [],
                            isCancelled: () -> Bool = { false }) -> [Found] {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        var found: [Found] = []

        func walk(_ folder: String, depth: Int) {
            guard depth < maximumDepth, !isCancelled(),
                  let entries = try? fileManager.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys)
            else { return }
            let siblings = Set(entries.map(\.lastPathComponent))
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let values = try? entry.resourceValues(forKeys: Set(keys))
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                let name = entry.lastPathComponent, path = folder + "/" + name
                if let kind = Self.safety(of: name, siblings: siblings, exists: { fileManager.fileExists(atPath: folder + "/" + $0) }) {
                    found.append(Found(path: path, safety: kind))
                    continue
                }
                guard !names.contains(name), !name.hasPrefix("."), values?.isPackage != true, !skipping.contains(path) else { continue }
                walk(path, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return found
    }

    /// The git repository a folder is in: the nearest folder at or above
    /// it, not above `root`, that has a `.git`.
    public static func repository(of folder: String, notAbove root: String, exists: (String) -> Bool) -> String? {
        var current = folder
        while current == root || current.hasPrefix(root + "/") {
            if exists(current + "/.git") { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Build folders by project. A project is its git repository; without
    /// one, the folder holding the build folder, or the topmost such folder
    /// when one is inside another (a workspace and its packages).
    public static func projects(from found: [Found], repository: (String) -> String?) -> [Project] {
        var repositories: [String: [Found]] = [:]
        var loose: [String: [Found]] = [:]
        for artifact in found {
            let folder = (artifact.path as NSString).deletingLastPathComponent
            if let root = repository(folder) {
                repositories[root, default: []].append(artifact)
            } else {
                loose[folder, default: []].append(artifact)
            }
        }
        var merged: [String: [Found]] = [:]
        for (folder, artifacts) in loose {
            let top = loose.keys.filter { folder.hasPrefix($0 + "/") }.min { $0.count < $1.count } ?? folder
            merged[top, default: []].append(contentsOf: artifacts)
        }
        let all = repositories.map { Project(root: $0.key, hasRepository: true, artifacts: $0.value) }
            + merged.map { Project(root: $0.key, hasRepository: false, artifacts: $0.value) }
        return all
            .map { Project(root: $0.root, hasRepository: $0.hasRepository, artifacts: $0.artifacts.sorted { $0.path < $1.path }) }
            .sorted { $0.root < $1.root }
    }

    /// When a project was last worked on.
    public struct Activity: Sendable, Equatable {
        /// The newest change found; nil when nothing could be read.
        public var lastTouched: Date?
        /// False when the project has more files than were looked at: a
        /// newer change may be among the rest.
        public var isComplete: Bool

        public init(lastTouched: Date?, isComplete: Bool) {
            self.lastTouched = lastTouched
            self.isComplete = isComplete
        }
    }

    /// The files git writes when someone works in the repository: a
    /// commit, a checkout, a stage. `FETCH_HEAD` is left out on purpose:
    /// editors and git clients fetch every repository they know on a
    /// timer, which would make each of them look used today.
    private static let gitActivityFiles = [".git/index", ".git/HEAD", ".git/logs/HEAD"]

    /// The newest change in the project at `root`: of git's own files, of
    /// the root folder, and of the files in it, its build folders
    /// (`artifacts`) and `.git` aside. At most `limit` files are looked at.
    public static func activity(ofProjectAt root: String, artifacts: Set<String> = [], limit: Int = 20_000) -> Activity {
        let fileManager = FileManager.default
        var newest: Date?
        func note(_ date: Date?) {
            if let date, newest.map({ date > $0 }) ?? true { newest = date }
        }
        func modified(_ path: String) -> Date? {
            (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        }
        note(modified(root))
        gitActivityFiles.forEach { note(modified(root + "/" + $0)) }

        // Paths are built from `root` as given, so they compare with
        // `artifacts` whatever links the root's own path goes through.
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        var looked = 0
        var folders = [root]
        while let folder = folders.popLast() {
            guard let entries = try? fileManager.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent, path = folder + "/" + name
                let values = try? entry.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true, values?.isSymbolicLink != true {
                    // A build writes to its folders; that is not work on the project.
                    if name != ".git", name != "node_modules", !artifacts.contains(path) { folders.append(path) }
                    continue
                }
                // Finder writes this one when the folder is only looked at.
                guard name != ".DS_Store" else { continue }
                looked += 1
                if looked > limit { return Activity(lastTouched: newest, isComplete: false) }
                note(values?.contentModificationDate)
            }
        }
        return Activity(lastTouched: newest, isComplete: true)
    }

    /// Whether a program is working in the project: one of the running
    /// programs' working folders is the project's or inside it.
    public static func isInUse(projectAt root: String, workingDirectories: [String]) -> Bool {
        workingDirectories.contains { $0 == root || $0.hasPrefix(root + "/") }
    }

    /// How long a project has to be left alone before its build folders
    /// are offered.
    public enum Age: Int, CaseIterable, Sendable, Identifiable {
        case week = 7, month = 30, threeMonths = 90, sixMonths = 180
        /// Every project, the ones in use today too.
        case all = 0

        public var id: Int { rawValue }

        /// Whether a project last touched at `lastTouched` is old enough.
        /// One whose last change is not known counts as new.
        public func includes(lastTouched: Date?, now: Date) -> Bool {
            guard self != .all else { return true }
            guard let lastTouched else { return false }
            return now.timeIntervalSince(lastTouched) >= TimeInterval(rawValue) * 86_400
        }
    }

    /// A project to look at before cleaning, whatever its folders are:
    /// worked on within the last week, too large to know when it was last
    /// worked on, or without a git repository to say what it ignores.
    public static func needsReview(hasRepository: Bool, activity: Activity, now: Date) -> Bool {
        !hasRepository || !activity.isComplete || !Age.week.includes(lastTouched: activity.lastTouched, now: now)
    }

    /// The arguments for git, in the repository at `root`, that make it run
    /// nothing the repository's own configuration names: no file system
    /// monitor, no hooks.
    public static func gitArguments(in root: String, _ command: [String]) -> [String] {
        ["-C", root, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"] + command
    }

    /// Which of the paths asked about (relative to the repository) git
    /// ignores, from the output of `check-ignore -z --stdin`.
    public static func ignoredPaths(fromCheckIgnore output: String) -> Set<String> {
        Set(output.split(separator: "\0").map { path in
            path.hasSuffix("/") ? String(path.dropLast()) : String(path)
        })
    }

    /// Which of `paths` hold a file git tracks, from the output of
    /// `ls-files -z` asked about them.
    public static func trackedPaths(fromListFiles output: String, among paths: [String]) -> Set<String> {
        var tracked: Set<String> = []
        for file in output.split(separator: "\0") {
            for path in paths where !tracked.contains(path) && (file == path || file.hasPrefix(path + "/")) {
                tracked.insert(path)
            }
        }
        return tracked
    }
}
