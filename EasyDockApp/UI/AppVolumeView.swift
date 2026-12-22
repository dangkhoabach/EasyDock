import EasyDockCore
import SwiftUI

/// The App Volume tab of the main window: every app that plays, with a
/// volume of its own.
struct AppVolumeView: View {
    private let engine = AppVolumeEngine.shared
    private let permissions = Permissions.shared

    var body: some View {
        Form {
            Section { MasterVolumeRow() }
            if AppVolumeNotice.isNeeded {
                Section { AppVolumeNotice() }
            }
            Section {
                if engine.rows.isEmpty {
                    Text("No app is playing sound.").foregroundStyle(Theme.muted)
                } else {
                    ForEach(engine.rows) { AppVolumeRow(row: $0) }
                }
            } header: {
                Text("Apps")
            } footer: {
                Text("An app at 100% is left alone. One you turn down or mute keeps that volume the next time it opens. EasyDock takes that app's sound and plays it back quieter, about a hundredth of a second later; macOS shows its recording indicator in the menu bar while such an app plays. Nothing is recorded, stored on disk or sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            if AppVolumeControls.isShown {
                Section { AppVolumeControls() }
            }
        }
        .cardForm()
        .page("App Volume")
        .onAppear { engine.viewAppeared() }
        .onDisappear { engine.viewDisappeared() }
    }
}

/// The same list in the menu bar panel, which tells the engine itself when
/// it opens and closes.
struct AppVolumeTab: View {
    private let engine = AppVolumeEngine.shared

    var body: some View {
        VStack(spacing: 0) {
            MasterVolumeRow().padding(14)
            Divider()
            if AppVolumeNotice.isNeeded {
                AppVolumeNotice().padding(14)
                Divider()
            }
            if engine.rows.isEmpty {
                Text("No app is playing sound.")
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(engine.rows) { AppVolumeRow(row: $0) }
                    }
                    .padding(14)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if AppVolumeControls.isShown {
                Divider()
                AppVolumeControls()
                    .controlSize(.small)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
    }
}

/// Why the sliders do nothing yet, and what to do about it.
private struct AppVolumeNotice: View {
    private let engine = AppVolumeEngine.shared
    private let permissions = Permissions.shared

    @MainActor static var isNeeded: Bool {
        !AppVolumeEngine.isSupported || Permissions.shared.systemAudio != .granted || AppVolumeEngine.shared.isPaused
    }

    var body: some View {
        if !AppVolumeEngine.isSupported {
            Label("App Volume needs macOS 14.4 or later.", systemImage: "info.circle")
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if permissions.systemAudio == .undetermined {
            notice(
                "To give an app a volume of its own, EasyDock takes that app's sound and plays it back quieter. macOS asks for the System Audio Recording permission for this. Nothing is recorded, stored on disk or sent anywhere.",
                button: "Allow…", action: permissions.requestSystemAudio
            )
        } else if permissions.systemAudio == .denied {
            notice(
                "EasyDock is not allowed to take the sound of other apps. Allow it in System Settings under Privacy & Security › Screen & System Audio Recording, then quit EasyDock and open it again.",
                button: "Open System Settings", action: permissions.requestSystemAudio
            )
        } else if permissions.systemAudio == nil {
            Label("This version of macOS does not let EasyDock ask for the permission App Volume needs.", systemImage: "info.circle")
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if engine.isPaused {
            Label("Paused: every app plays at its own volume.", systemImage: "pause.circle")
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func notice(_ text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pause and Reset All, once the permission is there.
private struct AppVolumeControls: View {
    private let engine = AppVolumeEngine.shared

    @MainActor static var isShown: Bool {
        AppVolumeEngine.isSupported && Permissions.shared.systemAudio == .granted
    }

    var body: some View {
        // Typed, or the literals of a conditional become plain strings that
        // the String Catalog never sees.
        let pauseTitle: LocalizedStringKey = engine.isPaused ? "Resume" : "Pause"
        HStack {
            Button(pauseTitle) { engine.setPaused(!engine.isPaused) }
                .help("Paused, every app plays at its own volume and the volumes you set are kept.")
            Spacer()
            Button("Reset All") { engine.resetAll() }
                .disabled(engine.rows.allSatisfy(\.volume.isFull))
                .help("Put every app back to 100%")
        }
    }
}

/// The volume of the whole output, above the apps: always there to read,
/// whatever App Volume is allowed or paused.
private struct MasterVolumeRow: View {
    private let master = MasterVolume.shared

    var body: some View {
        let muteTitle: LocalizedStringKey = master.muted ? "Unmute" : "Mute"
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "hifispeaker.fill").foregroundStyle(Theme.accent).frame(width: 18, height: 18)
                Text("Master Volume").fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                if let name = master.deviceName {
                    Text(verbatim: name)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .help(Text(verbatim: name))
                }
                Spacer()
                if let level = master.level {
                    Text(verbatim: "\(Int((level * 100).rounded()))%")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                }
            }
            if master.deviceName == nil {
                Text("No sound output.").font(.caption).foregroundStyle(Theme.muted)
            } else if let level = master.level {
                HStack(spacing: 8) {
                    Button {
                        master.setMuted(!master.muted)
                    } label: {
                        Image(systemName: master.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 20)
                            .foregroundStyle(master.muted ? Theme.critical : Theme.muted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!master.canMute)
                    .help(muteTitle)
                    .accessibilityLabel(muteTitle)
                    Slider(value: Binding(get: { level }, set: { master.setLevel($0) }), in: 0...1)
                        .tint(Theme.accent)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Master Volume"))
                }
            } else {
                Text("The volume of this output is set on the device itself.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .onAppear { master.start() }
    }
}

/// One app: its name, its volume in percent, a mute button and the slider.
private struct AppVolumeRow: View {
    let row: AppVolumeEngine.Row
    private let engine = AppVolumeEngine.shared
    private let permissions = Permissions.shared

    private var canAdjust: Bool {
        AppVolumeEngine.isSupported && permissions.systemAudio == .granted && !engine.isPaused
    }

    var body: some View {
        let muteTitle: LocalizedStringKey = row.volume.muted ? "Unmute" : "Mute"
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "app.dashed").frame(width: 18, height: 18)
                }
                Text(verbatim: row.name).lineLimit(1)
                if row.isPlaying {
                    Image(systemName: "waveform")
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                        .accessibilityLabel("Playing")
                }
                if row.failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .help("macOS did not let EasyDock change this app's volume on the current output, so it plays at full volume.")
                }
                Spacer()
                Text(verbatim: "\(Int((row.volume.level * 100).rounded()))%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Button {
                    engine.setVolume(AppVolume(level: row.volume.level, muted: !row.volume.muted), for: row.bundleID)
                } label: {
                    Image(systemName: row.volume.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 20)
                        .foregroundStyle(row.volume.muted ? Theme.critical : Theme.muted)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(muteTitle)
                .accessibilityLabel(muteTitle)
                Slider(
                    value: Binding(
                        get: { row.volume.level },
                        // Moving the slider of a muted app is asking to hear it.
                        set: { engine.setVolume(AppVolume(level: $0, muted: false), for: row.bundleID, commit: false) }
                    ),
                    in: 0...1
                ) { editing in
                    // Only where the slider is let go of is stored.
                    guard !editing, let volume = engine.rows.first(where: { $0.bundleID == row.bundleID })?.volume else { return }
                    engine.setVolume(volume, for: row.bundleID)
                }
                // In a form a slider otherwise keeps half the row for a label.
                .labelsHidden()
                .tint(Theme.accent)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(verbatim: row.name))
            }
        }
        // An app that is closed keeps its row while it has a volume stored.
        .opacity(row.isRunning ? 1 : 0.55)
        .disabled(!canAdjust)
    }
}
