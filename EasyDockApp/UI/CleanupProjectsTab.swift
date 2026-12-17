import EasyDockCore
import SwiftUI

/// The build folders of projects left alone for a while: `node_modules`,
/// `.build`, `bin` and `obj`, `target`. Found on Scan, nothing ticked for
/// the user, and everything goes to the Trash.
struct ProjectsTab: View {
    @Bindable var model = ProjectCleanupModel.shared
    @State private var isConfirming = false
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            results.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { model.cancelScan() }
        .confirmationDialog(
            "Move \(CleanupViewModel.formatBytes(model.selectedBytes)) to the Trash?",
            isPresented: $isConfirming,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) { Task { await model.trashSelected() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The next build or install makes these folders again, which takes time and may need the network. A Python environment has to be made again by hand.")
        }
    }

    private var isHome: Bool { model.rootPath == NSHomeDirectory() }

    private var controls: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Home") {
                    model.rootPath = NSHomeDirectory()
                }
                Button("Choose…") { model.chooseFolder() }
            } label: {
                Label {
                    if isHome { Text("Home") } else { Text(verbatim: (model.rootPath as NSString).lastPathComponent) }
                } icon: {
                    Image(systemName: "folder")
                }
            }
            .frame(maxWidth: 220)
            .fixedSize()
            .help(model.rootPath)

            Picker("Not touched for", selection: $model.age) {
                Text("1 week").tag(ProjectArtifacts.Age.week)
                Text("1 month").tag(ProjectArtifacts.Age.month)
                Text("3 months").tag(ProjectArtifacts.Age.threeMonths)
                Text("6 months").tag(ProjectArtifacts.Age.sixMonths)
                Text("All projects").tag(ProjectArtifacts.Age.all)
            }
            .frame(width: 250)

            Spacer()

            if model.isScanning {
                ProgressView().controlSize(.small)
                Button("Stop") { model.cancelScan() }
            } else {
                Button("Scan") { model.startScan() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var results: some View {
        if model.isScanning {
            VStack(spacing: 8) {
                ProgressView()
                Text("Looking for projects…").font(.callout)
            }
        } else if !model.hasScanned {
            ContentUnavailableView(
                "No scan yet",
                systemImage: "hammer",
                description: Text("Finds the folders your tools build and can build again — node_modules, .build, bin and obj, target — in the projects you have left alone. Press Scan.")
            )
        } else if model.visibleProjects.isEmpty {
            ContentUnavailableView(
                "No build folders",
                systemImage: "hammer",
                description: Text(model.projects.isEmpty
                    ? "No project with build folders was found under that folder."
                    : "Every project found was touched more recently than that. Choose a shorter time.")
            )
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(model.visibleProjects.count) projects · \(CleanupViewModel.formatBytes(model.visibleBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Move to Trash…") { isConfirming = true }
                    .disabled(model.selectedBytes == 0 || model.isMoving)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox {
                        VStack(spacing: 0) {
                            ForEach(model.visibleProjects) { project in
                                projectRow(project)
                                ForEach(project.artifacts) { artifactRow($0, of: project) }
                                if project.id != model.visibleProjects.last?.id { Divider().padding(.top, 4) }
                            }
                        }
                        .padding(10)
                    }
                    Text("Listed only when the project's own file sits next to the folder and, in a git repository, git ignores the folder and tracks nothing in it. Projects a program is working in can't be picked.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    private func badge(_ title: LocalizedStringKey, _ color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func lastTouched(_ project: ProjectCleanupModel.Project) -> Text {
        guard let date = project.lastTouched else { return Text("Last change unknown") }
        let when = date.formatted(Date.RelativeFormatStyle(presentation: .named, capitalizationContext: .middleOfSentence).locale(locale))
        return Text("Last touched \(when)")
    }

    private func projectRow(_ project: ProjectCleanupModel.Project) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { model.isSelected(project) },
                set: { model.select($0, project.artifacts, of: project) }
            ))
            .labelsHidden()
            .disabled(project.isInUse)
            .accessibilityLabel(Text(verbatim: project.name))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: project.name).font(.callout).lineLimit(1)
                    if project.isInUse {
                        badge("In use", .blue)
                    } else if project.needsReview {
                        badge("Check first", .orange)
                    }
                }
                (Text(verbatim: project.root.replacingOccurrences(of: NSHomeDirectory(), with: "~") + " — ") + lastTouched(project))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(CleanupViewModel.formatBytes(project.bytes))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .redacted(reason: project.artifacts.contains { $0.bytes == nil } ? .placeholder : [])
        }
        .padding(.vertical, 5)
        .opacity(project.isInUse ? 0.55 : 1)
        .contentShape(Rectangle())
        .help(project.isInUse
              ? String(localized: "A program is working in this project. Close it, then scan again.", bundle: AppLocale.bundle)
              : project.needsReview
              ? String(localized: "Look before cleaning: touched within the last week, too large to tell, or not checked by git.", bundle: AppLocale.bundle)
              : project.root)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.root)]) }
        }
    }

    private func artifactRow(_ artifact: ProjectCleanupModel.Artifact, of project: ProjectCleanupModel.Project) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { model.isSelected(artifact) },
                set: { model.select($0, [artifact], of: project) }
            ))
            .labelsHidden()
            .controlSize(.small)
            .disabled(project.isInUse)
            .accessibilityLabel(Text(verbatim: artifact.name))

            Image(systemName: "folder").font(.caption).foregroundStyle(.secondary).frame(width: 16)
            Text(verbatim: String(artifact.path.dropFirst(project.root.count + 1)))
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            if artifact.safety == .review { badge("Check first", .orange) }
            Spacer(minLength: 8)
            if let bytes = artifact.bytes {
                Text(CleanupViewModel.formatBytes(bytes)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text("0 KB").font(.caption).redacted(reason: .placeholder)
            }
        }
        .padding(.vertical, 3)
        .padding(.leading, 26)
        .opacity(project.isInUse ? 0.55 : 1)
        .help(artifact.safety == .review
              ? String(localized: "A Python environment: it has to be made again by hand.", bundle: AppLocale.bundle)
              : artifact.path)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: artifact.path)]) }
        }
    }
}
