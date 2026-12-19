import AppKit
import EasyDockCore
import SwiftUI

/// Says once, to someone who used Cleanup, that it moved to CleanAway in
/// 1.12: a schedule they set stopped with the update, and what EasyDock moved
/// to the Trash stays there until they empty it. Gone for good once closed or
/// followed; never shown to someone who did not use Cleanup.
struct CleanupMovedBanner: View {
    @State private var usage: CleanupMovedNotice.Usage?
    @State private var cleanAwayURL: URL?

    var body: some View {
        Group {
            if let usage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shippingbox.and.arrow.backward").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Cleanup is now its own app, CleanAway").font(.callout.weight(.semibold))
                        Text(usage.scheduleWasOn
                             ? "Your scheduled cleanup stopped with this update. What EasyDock moved to the Trash is still there until you empty it. CleanAway is free and brings your settings and history over when it first opens."
                             : "What EasyDock moved to the Trash is still there until you empty it. CleanAway is free and brings your settings and history over when it first opens.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(cleanAwayURL == nil ? "Get CleanAway" : "Open CleanAway") { follow() }
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close")
                        .help("Don't show this again")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.1))
                .overlay(alignment: .bottom) { Divider() }
            }
        }
        .onAppear(perform: refresh)
    }

    static let cleanAwayBundleID = "com.dangkhoabach.cleanaway"
    static let downloadPage = URL(string: "https://apps.dangkhoabach.vn/cleanaway")!

    private func refresh() {
        usage = AppDatabase.shared.flatMap { try? CleanupMovedNotice.usage(in: $0.dbQueue) }
        cleanAwayURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.cleanAwayBundleID)
    }

    private func follow() {
        if let cleanAwayURL {
            NSWorkspace.shared.openApplication(at: cleanAwayURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(Self.downloadPage)
        }
        dismiss()
    }

    private func dismiss() {
        if let database = AppDatabase.shared {
            try? CleanupMovedNotice.dismiss(in: database.dbQueue)
        }
        usage = nil
    }
}
