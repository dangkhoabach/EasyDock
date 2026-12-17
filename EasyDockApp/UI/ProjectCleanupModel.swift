import AppKit
import EasyDockCore
import Foundation
import Observation

/// Drives the Projects tab of Cleanup: the build folders of projects left
/// alone for a while. A model of its own: the tab shares the pane and the
/// status line with the others, and nothing else.
@MainActor
@Observable
final class ProjectCleanupModel {
    typealias Project = ProjectArtifactService.Project
    typealias Artifact = ProjectArtifactService.Artifact

    static let shared = ProjectCleanupModel()

    private let service: ProjectArtifactService

    init(service: ProjectArtifactService = ProjectArtifactService()) {
        self.service = service
    }

    /// The folder scanned; the home folder to begin with.
    var rootPath = NSHomeDirectory()
    /// A month by default: a project not touched for that long is rarely
    /// built again tomorrow, and what was taken comes back with one build.
    var age: ProjectArtifacts.Age = .month {
        didSet { selection.formIntersection(pickablePaths) }
    }
    /// Everything found, whatever its age.
    var projects: [Project] = []
    /// The build folders picked, by path. Nothing is picked for the user.
    private(set) var selection: Set<String> = []
    private(set) var isScanning = false
    var hasScanned = false
    private(set) var isMoving = false
    private var scanTask: Task<Void, Never>?

    /// The projects old enough for the chosen age, largest first.
    var visibleProjects: [Project] {
        let now = Date()
        return projects
            .filter { age.includes(lastTouched: $0.lastTouched, now: now) }
            .sorted { ($0.bytes, $1.root) > ($1.bytes, $0.root) }
    }

    var visibleBytes: Int64 { visibleProjects.reduce(0) { $0 + $1.bytes } }

    var selectedBytes: Int64 {
        visibleProjects.flatMap(\.artifacts).filter { selection.contains($0.path) }.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    /// What can be picked now: the folders of the shown projects no
    /// program is working in.
    private var pickablePaths: Set<String> {
        Set(visibleProjects.filter { !$0.isInUse }.flatMap(\.artifacts).map(\.path))
    }

    func isSelected(_ artifact: Artifact) -> Bool { selection.contains(artifact.path) }

    /// A project is ticked when every folder of it is.
    func isSelected(_ project: Project) -> Bool {
        !project.isInUse && project.artifacts.allSatisfy { selection.contains($0.path) }
    }

    func select(_ isOn: Bool, _ artifacts: [Artifact], of project: Project) {
        guard !project.isInUse else { return }
        if isOn { selection.formUnion(artifacts.map(\.path)) } else { selection.subtract(artifacts.map(\.path)) }
    }

    func startScan() {
        cancelScan()
        isScanning = true
        selection.removeAll()
        let root = rootPath, service = service
        scanTask = Task { [weak self] in
            let found = await service.projects(under: root)
            guard !Task.isCancelled, let self else { return }
            projects = found
            hasScanned = true
            isScanning = false
            // The list shows at once; the sizes fill in as they are measured.
            await service.measure(found) { [weak self] path, bytes in
                await self?.setBytes(bytes, ofArtifactAt: path, scannedUnder: root)
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    private func setBytes(_ bytes: Int64, ofArtifactAt path: String, scannedUnder root: String) {
        // A scan of another folder may have replaced the list meanwhile.
        guard root == rootPath,
              let project = projects.firstIndex(where: { path.hasPrefix($0.root + "/") && $0.artifacts.contains { $0.path == path } }),
              let artifact = projects[project].artifacts.firstIndex(where: { $0.path == path })
        else { return }
        projects[project].artifacts[artifact].bytes = bytes
    }

    /// Called only after the view's confirmation dialog is accepted.
    func trashSelected() async {
        let shown = visibleProjects
        let chosen = selection.intersection(pickablePaths)
        guard !chosen.isEmpty, !isMoving else { return }
        isMoving = true
        defer { isMoving = false }

        let result = await service.moveToTrash(chosen, of: shown)
        let moved = shown.flatMap { project in
            project.artifacts.filter { result.trashedPaths.contains($0.path) }.map { ProjectArtifactService.label($0, in: project) }
        }
        for index in projects.indices {
            projects[index].artifacts.removeAll { result.trashedPaths.contains($0.path) }
            if result.inUse.contains(projects[index].name) { projects[index].isInUse = true }
        }
        projects.removeAll { $0.artifacts.isEmpty }
        selection.removeAll()

        var message = String(localized: "Moved \(CleanupViewModel.formatBytes(result.freedBytes)) to the Trash.", bundle: AppLocale.bundle)
        if !result.inUse.isEmpty {
            message += " " + String(localized: "Left because a program is working in them: \(result.inUse.joined(separator: ", ")).", bundle: AppLocale.bundle)
        }
        if !result.left.isEmpty {
            message += " " + String(localized: "Not moved, they changed since the scan: \(result.left.prefix(3).joined(separator: ", ")).", bundle: AppLocale.bundle)
        }
        await CleanupViewModel.shared.report(message, kind: .projects, bytes: result.freedBytes, items: moved, left: result.inUse + result.left)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: rootPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rootPath = url.path
        projects = []
        hasScanned = false
        selection.removeAll()
    }
}
