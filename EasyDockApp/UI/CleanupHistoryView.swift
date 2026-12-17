import EasyDockCore
import SwiftUI

/// What each clean took and left, newest first: the cleans done by hand and
/// the ones the schedule ran unseen.
struct CleanupHistoryView: View {
    let runs: [CleanupHistory.Run]
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Cleanup History")
                .font(.headline)
                .padding(.vertical, 10)
            Divider()
            if runs.isEmpty {
                ContentUnavailableView("No Cleans Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Each clean shows here with what it took and what it left."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(runs) { run in
                    row(run)
                }
            }
            Divider()
            HStack {
                Text("The last \(CleanupHistory.limit) cleans are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 620, height: 480)
        // A sheet doesn't get the window's language override.
        .environment(\.locale, AppLocale.selected.locale)
    }

    private func row(_ run: CleanupHistory.Run) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.title(of: run.kind)).font(.callout.weight(.medium))
                Text(run.at.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if run.bytes > 0 {
                    Text(CleanupViewModel.formatBytes(run.bytes)).monospacedDigit()
                }
            }
            if !run.items.isEmpty {
                Text(Self.names(run.items, of: run.kind))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !run.left.isEmpty {
                Text("Left: \(Self.names(run.left, of: run.kind))")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    static func title(of kind: CleanupHistory.Run.Kind) -> LocalizedStringKey {
        switch kind {
        case .junk: "Junk Files"
        case .scheduled: "Scheduled Cleanup"
        case .files: "Files"
        case .uninstall: "Uninstall"
        case .projects: "Project Build Folders"
        case .tool: "Developer Tools"
        case .deleted: "Deleted for Good"
        }
    }

    /// The names in one line. Locations and tools are the app's own names,
    /// shown in the app's language; apps and files keep theirs.
    static func names(_ names: [String], of kind: CleanupHistory.Run.Kind) -> String {
        let ownNames: Set<CleanupHistory.Run.Kind> = [.junk, .scheduled, .tool]
        return names.map { name in
            ownNames.contains(kind) ? String(localized: String.LocalizationValue(name), bundle: AppLocale.bundle) : name
        }
        .joined(separator: ", ")
    }
}
