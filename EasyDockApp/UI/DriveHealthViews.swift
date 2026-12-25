import EasyDockCore
import SwiftUI

extension DriveCondition {
    var label: LocalizedStringKey {
        switch self {
        case .good: "Good"
        case .worthALook: "Worth a look"
        case .backUpNow: "Back up now"
        }
    }

    var tone: Tone {
        switch self {
        case .good: .good
        case .worthALook: .warning
        case .backUpNow: .critical
        }
    }
}

extension DriveConcern {
    /// What the drive's flag means, as a sentence about the drive.
    var explanation: LocalizedStringKey {
        switch self {
        case .spareBelowThreshold: "Its spare capacity has fallen below the drive's own limit."
        case .temperature: "It is hotter or colder than it should be."
        case .reliabilityDegraded: "It reports that it has become less reliable."
        case .readOnly: "It has made itself read-only."
        case .memoryBackupFailed: "The backup of its memory has failed."
        case .persistentMemoryUnreliable: "Its persistent memory is read-only or unreliable."
        case .lifeUsedUp: "It has reached the life its maker estimated. It may go on working, but back it up now."
        case .lifeMostlyUsed: "Most of the life its maker estimated is used."
        case .mediaErrors: "It has found data it could not read back correctly."
        }
    }
}

extension SystemFormat {
    /// "20.6 TB" or "512 GB", in the decimal units drives are sold in.
    func driveBytes(_ bytes: Double) -> String {
        bytes >= 1e12 ? "\(decimal(bytes / 1e12, digits: 1)) TB" : "\(decimal(bytes / 1e9, digits: 0)) GB"
    }

    /// 255 stands for "more than 254" in a drive's record.
    func lifeUsed(_ percent: Int) -> String {
        percent >= 255 ? ">254%" : "\(percent)%"
    }
}

/// One physical drive in the Storage card: its model and what its own
/// health record says, or why there is no record.
struct DriveRow: View {
    let drive: DriveHealth
    let format: SystemFormat
    @State private var showsDetails = false
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: drive.isInternal ? "internaldrive" : "externaldrive")
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                name.foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                if let condition = drive.condition { StatusBadge(condition.label, tone: condition.tone) }
            }
            if let log = drive.log {
                HStack(spacing: 4) {
                    Text("\(format.lifeUsed(log.percentageUsed)) of its life used")
                    if let celsius = log.temperatureCelsius {
                        Text(verbatim: "·")
                        Text(verbatim: "\(celsius)°C")
                    }
                    Spacer(minLength: 6)
                    Button("Details") { showsDetails = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .popover(isPresented: $showsDetails, arrowEdge: .trailing) {
                            DriveDetails(drive: drive, log: log, format: format)
                                .environment(\.locale, locale)
                        }
                }
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            } else {
                // The whole reason, on as many lines as it takes: cut short it
                // says nothing.
                unreadable.foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
    }

    private var name: Text {
        drive.name.isEmpty ? Text("Drive") : Text(verbatim: drive.name)
    }

    private var unreadable: Text {
        switch drive.unreadable {
        case .usb: Text("macOS doesn't let an app read the health of a drive connected by USB without a kernel extension. EasyDock doesn't install one.")
        case .busy: Text("Another app is reading this drive's health. EasyDock will try again.")
        default: Text("EasyDock can't read the health of this kind of drive yet.")
        }
    }
}

/// Everything the drive's record holds, in words and figures.
struct DriveDetails: View {
    let drive: DriveHealth
    let log: NVMeHealthLog
    let format: SystemFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                (drive.name.isEmpty ? Text("Drive") : Text(verbatim: drive.name))
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                Spacer(minLength: 8)
                StatusBadge(log.condition.label, tone: log.condition.tone)
            }
            if !log.concerns.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(log.concerns.enumerated()), id: \.offset) { _, concern in
                        Label {
                            Text(concern.explanation)
                        } icon: {
                            Image(systemName: concern.condition.tone.systemImage ?? "exclamationmark.triangle")
                                .foregroundStyle(concern.condition.tone.color)
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(Theme.text)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                figure("Life used", format.lifeUsed(log.percentageUsed))
                GridRow {
                    Text("Spare capacity")
                    Text("\(log.availableSpare)% (the drive's limit is \(log.spareThreshold)%)").foregroundStyle(Theme.text)
                }
                if let celsius = log.temperatureCelsius { figure("Temperature", "\(celsius)°C") }
                figure("Powered on", hours)
                figure("Power cycles", count(log.powerCycles))
                figure("Unsafe shutdowns", count(log.unsafeShutdowns))
                figure("Written", log.bytesWritten.map(format.driveBytes) ?? "–")
                figure("Read", log.bytesRead.map(format.driveBytes) ?? "–")
                figure("Media errors", count(log.mediaErrors))
                figure("Error log entries", count(log.errorLogEntries))
            }
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(Theme.muted)
            Divider()
            Text("“Good” only says that the drive reports no problem. A drive can still fail without warning, so keep a backup.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
        .padding(16)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func figure(_ label: LocalizedStringKey, _ value: String) -> GridRow<some View> {
        GridRow {
            Text(label)
            Text(verbatim: value).foregroundStyle(Theme.text)
        }
    }

    private func count(_ value: UInt64) -> String {
        format.decimal(Double(value), digits: 0)
    }

    private var hours: String {
        String(localized: "\(count(log.powerOnHours)) hours", bundle: AppLocale.bundle)
    }
}
