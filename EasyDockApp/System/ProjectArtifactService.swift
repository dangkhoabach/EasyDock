import Darwin
import EasyDockCore
import Foundation

/// Finds the build folders of the projects under a folder
/// (`ProjectArtifacts`) and moves the chosen ones to the Trash.
///
/// What is offered is proved twice where it can be: by the project file
/// next to the folder, and by git, which must ignore the folder and track
/// nothing in it. Both are asked again right before a folder moves, with
/// whether a program is working in the project: the list may be minutes old.
actor ProjectArtifactService {
    struct Artifact: Sendable, Identifiable, Equatable {
        var id: String { path }
        var path: String
        var safety: JunkTarget.Safety
        /// Nil until measured.
        var bytes: Int64?

        var name: String { (path as NSString).lastPathComponent }
    }

    struct Project: Sendable, Identifiable, Equatable {
        var id: String { root }
        var root: String
        /// git ignores every folder listed and tracks nothing in them.
        var isVerifiedByGit: Bool
        var artifacts: [Artifact]
        var lastTouched: Date?
        /// Worked on lately, too large to know, or not verified by git.
        var needsReview: Bool
        /// A program is working in it now: nothing of it can be picked.
        var isInUse: Bool

        var name: String { (root as NSString).lastPathComponent }
        var bytes: Int64 { artifacts.reduce(0) { $0 + ($1.bytes ?? 0) } }
    }

    struct TrashResult: Sendable {
        var freedBytes: Int64 = 0
        var trashedPaths: Set<String> = []
        /// The projects left because a program is working in them.
        var inUse: [String] = []
        /// The folders left because they are no longer what was listed, or
        /// could not be moved.
        var left: [String] = []
    }

    private let git: String?
    private let workingDirectories: @Sendable () -> [String]
    private let discard: @Sendable (URL) throws -> URL?
    private let ledger: TrashLedger?

    init(git: String? = ProjectArtifactService.gitPath(),
         workingDirectories: @escaping @Sendable () -> [String] = ProjectArtifactService.workingDirectories,
         discard: @escaping @Sendable (URL) throws -> URL? = JunkCleanerService.moveToTrash,
         ledger: TrashLedger? = AppDatabase.shared.map { TrashLedger(dbQueue: $0.dbQueue) }) {
        self.git = git
        self.workingDirectories = workingDirectories
        self.discard = discard
        self.ledger = ledger
    }

    /// A git that can be run as it is. `/usr/bin/git` is left out on
    /// purpose: without the developer tools it is a stand-in that asks to
    /// install them.
    nonisolated static func gitPath() -> String? {
        let selected = DeveloperToolsCleaner.run("/usr/bin/xcode-select", ["-p"], timeout: 10)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = [selected.map { $0 + "/usr/bin/git" }, "/Library/Developer/CommandLineTools/usr/bin/git",
                          "/opt/homebrew/bin/git", "/usr/local/bin/git"].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The working folder of each of the user's running programs.
    @Sendable nonisolated static func workingDirectories() -> [String] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        var found: Set<String> = []
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.stride) where pid > 0 {
            var info = proc_vnodepathinfo()
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            // Most programs sit at the root: that is no project.
            if path.count > 1 { found.insert(path) }
        }
        return Array(found)
    }

    /// The projects under `root` with build folders, sizes not yet measured.
    func projects(under root: String, homeDirectory: String = NSHomeDirectory(), now: Date = Date()) -> [Project] {
        let fileManager = FileManager.default
        let found = ProjectArtifacts.find(under: root, skipping: ProjectArtifacts.skippedFolders(homeDirectory: homeDirectory),
                                          isCancelled: { Task.isCancelled })
        let grouped = ProjectArtifacts.projects(from: found) { folder in
            ProjectArtifacts.repository(of: folder, notAbove: root) { fileManager.fileExists(atPath: $0) }
        }
        let directories = workingDirectories()
        return grouped.compactMap { project in
            guard !Task.isCancelled else { return nil }
            var artifacts = project.artifacts
            var isVerified = false
            // In a repository, only what git ignores and tracks nothing in.
            // Where git can't answer, the project file is all there is.
            if project.hasRepository, let ignored = ignoredAndUntracked(artifacts.map(\.path), in: project.root) {
                artifacts.removeAll { !ignored.contains($0.path) }
                isVerified = true
            }
            guard !artifacts.isEmpty else { return nil }
            let activity = ProjectArtifacts.activity(ofProjectAt: project.root, artifacts: Set(artifacts.map(\.path)))
            return Project(
                root: project.root, isVerifiedByGit: isVerified,
                artifacts: artifacts.map { Artifact(path: $0.path, safety: $0.safety) },
                lastTouched: activity.lastTouched,
                needsReview: ProjectArtifacts.needsReview(hasRepository: isVerified, activity: activity, now: now),
                isInUse: Self.isInUse(project.root, workingDirectories: directories)
            )
        }
    }

    /// A program works in the project, or git is in the middle of writing
    /// its index.
    nonisolated static func isInUse(_ root: String, workingDirectories: [String]) -> Bool {
        ProjectArtifacts.isInUse(projectAt: root, workingDirectories: workingDirectories)
            || FileManager.default.fileExists(atPath: root + "/.git/index.lock")
    }

    /// Which of `paths` git, in the repository at `root`, ignores and
    /// tracks nothing in; nil when there is no git to ask or it failed.
    func ignoredAndUntracked(_ paths: [String], in root: String) -> Set<String>? {
        guard let git else { return nil }
        let relative = paths.filter { $0.hasPrefix(root + "/") }.map { String($0.dropFirst(root.count + 1)) }
        var kept: Set<String> = []
        // In batches: a repository can have hundreds of build folders.
        for start in stride(from: 0, to: relative.count, by: 200) {
            let batch = Array(relative[start..<min(start + 200, relative.count)])
            // The paths go in and come out separated by NUL: a name can hold anything else.
            guard let ignored = DeveloperToolsCleaner.outcome(git, ProjectArtifacts.gitArguments(in: root, ["check-ignore", "-z", "--stdin"]),
                                                              input: batch.map { $0 + "\0" }.joined(), timeout: 30),
                  ignored.status == 0 || ignored.status == 1,
                  let listed = DeveloperToolsCleaner.outcome(git, ProjectArtifacts.gitArguments(in: root, ["ls-files", "-z", "--"] + batch), timeout: 60),
                  listed.status == 0
            else { return nil }
            let tracked = ProjectArtifacts.trackedPaths(fromListFiles: listed.output, among: batch)
            kept.formUnion(ProjectArtifacts.ignoredPaths(fromCheckIgnore: ignored.output).subtracting(tracked))
        }
        return Set(kept.map { root + "/" + $0 })
    }

    /// The size of each build folder, a few at a time, handed over as each
    /// one is measured.
    func measure(_ projects: [Project], onEach: @escaping @Sendable (String, Int64) async -> Void) async {
        let paths = projects.flatMap { $0.artifacts.filter { $0.bytes == nil }.map(\.path) }
        await withTaskGroup(of: Void.self) { group in
            var pending = paths.makeIterator()
            func add(_ path: String) {
                group.addTask {
                    guard !Task.isCancelled else { return }
                    await onEach(path, JunkCleanerService.directorySize(at: path))
                }
            }
            for _ in 0..<4 { if let path = pending.next() { add(path) } }
            while await group.next() != nil {
                if let path = pending.next() { add(path) }
            }
        }
    }

    /// Moves the build folders at `paths` to the Trash, each looked at
    /// again first: still a folder of its own and no link, the project
    /// file still next to it, git still ignoring it where git verified it,
    /// and no program working in its project.
    func moveToTrash(_ paths: Set<String>, of projects: [Project]) -> TrashResult {
        var result = TrashResult()
        var entries: [TrashLedger.Entry] = []
        let fileManager = FileManager.default
        let directories = workingDirectories()
        for project in projects {
            let chosen = project.artifacts.filter { paths.contains($0.path) && $0.path.hasPrefix(project.root + "/") }
            guard !chosen.isEmpty else { continue }
            guard !Self.isInUse(project.root, workingDirectories: directories) else {
                result.inUse.append(project.name)
                continue
            }
            let verified = project.isVerifiedByGit ? ignoredAndUntracked(chosen.map(\.path), in: project.root) : nil
            for artifact in chosen {
                let folder = (artifact.path as NSString).deletingLastPathComponent
                let siblings = Set((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
                let isFolder = (try? URL(fileURLWithPath: artifact.path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
                    .map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false
                let isStillBuilt = ProjectArtifacts.safety(of: artifact.name, siblings: siblings) { fileManager.fileExists(atPath: folder + "/" + $0) } != nil
                guard isFolder, isStillBuilt, !JunkCleanerService.isRelocated(artifact.path),
                      !project.isVerifiedByGit || verified?.contains(artifact.path) == true
                else {
                    result.left.append(Self.label(artifact, in: project))
                    continue
                }
                let bytes = JunkCleanerService.directorySize(at: artifact.path)
                do {
                    let trashURL = try discard(URL(fileURLWithPath: artifact.path))
                    result.freedBytes += bytes
                    result.trashedPaths.insert(artifact.path)
                    if let trashURL, let identity = TrashLedger.identity(of: trashURL.path) {
                        entries.append(.init(trashPath: trashURL.path, bytes: bytes, movedAt: Date(), identity: identity))
                    }
                } catch {
                    result.left.append(Self.label(artifact, in: project))
                }
            }
        }
        try? ledger?.record(entries)
        return result
    }

    /// "shop/Api/bin": the project and where in it the folder is.
    nonisolated static func label(_ artifact: Artifact, in project: Project) -> String {
        project.name + "/" + artifact.path.dropFirst(project.root.count + 1)
    }
}
