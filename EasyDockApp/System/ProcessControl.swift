import AppKit
import Darwin
import EasyDockCore
import Foundation

/// Quit, Force Quit, Suspend and Resume for a row of the Processes page.
@MainActor
enum ProcessControl {
    enum Action {
        case quit, forceQuit, suspend, resume
    }

    /// What a row stands for: one process, or an app with its helpers.
    struct Target {
        var name: String
        /// The leader first.
        var processes: [ProcessUsage]
        /// The app behind the leader, which can be asked to quit the polite
        /// way, saving its work first.
        var application: NSRunningApplication?

        var leader: ProcessUsage? { processes.first }
        var isSuspended: Bool { leader?.isSuspended ?? false }
    }

    /// macOS takes a signal only for the user's own processes. `launchd`,
    /// `loginwindow`, whose end logs the user out, and EasyDock itself are
    /// left alone as well.
    static func canControl(_ process: ProcessUsage) -> Bool {
        process.belongsToUser && process.pid > 1 && process.pid != getpid() && process.name != "loginwindow"
    }

    static func canControl(_ target: Target) -> Bool {
        target.leader.map(canControl) ?? false
    }

    /// Asks first, except to resume. Quit and Force Quit go to the leader,
    /// whose helpers end with it; Suspend and Resume go to all of them, or
    /// the helpers would work on.
    static func perform(_ action: Action, on target: Target) {
        guard let leader = target.leader, canControl(leader) else { return }
        guard action == .resume || confirm(action, target) else { return }
        switch action {
        case .quit:
            if let application = target.application { application.terminate() } else { send(SIGTERM, to: leader) }
        case .forceQuit:
            if let application = target.application { application.forceTerminate() } else { send(SIGKILL, to: leader) }
        case .suspend:
            target.processes.filter(canControl).forEach { send(SIGSTOP, to: $0) }
        case .resume:
            target.processes.filter(canControl).forEach { send(SIGCONT, to: $0) }
        }
    }

    /// Nothing is sent when the process has ended meanwhile: the row can be
    /// two seconds old and the user takes their time to answer, and by then
    /// the pid may belong to another process, which started at another time.
    private static func send(_ signal: Int32, to process: ProcessUsage) {
        guard ProcessListService.startTime(of: process.pid) == process.startTime else { return }
        kill(process.pid, signal)
    }

    private static func confirm(_ action: Action, _ target: Target) -> Bool {
        guard let leader = target.leader else { return false }
        let bundle = AppLocale.bundle
        let name = target.name
        let pid = leader.pid
        let isApp = target.application != nil
        let alert = NSAlert()
        alert.alertStyle = .warning
        switch action {
        case .quit:
            alert.messageText = isApp ? String(localized: "Quit “\(name)”?", bundle: bundle)
                : String(localized: "Quit “\(name)” (pid \(pid))?", bundle: bundle)
            alert.informativeText = String(localized: "It is asked to quit, and may save its work first.", bundle: bundle)
            alert.addButton(withTitle: String(localized: "Quit", bundle: bundle))
        case .forceQuit:
            alert.messageText = isApp ? String(localized: "Force quit “\(name)”?", bundle: bundle)
                : String(localized: "Force quit “\(name)” (pid \(pid))?", bundle: bundle)
            alert.informativeText = String(localized: "It stops at once, and anything it hasn't saved is lost.", bundle: bundle)
            alert.addButton(withTitle: String(localized: "Force Quit", bundle: bundle))
        case .suspend:
            alert.messageText = isApp ? String(localized: "Suspend “\(name)”?", bundle: bundle)
                : String(localized: "Suspend “\(name)” (pid \(pid))?", bundle: bundle)
            alert.informativeText = String(
                localized: "It stops where it is and uses no processor until you resume it. Its windows don't answer meanwhile.",
                bundle: bundle
            )
            alert.addButton(withTitle: String(localized: "Suspend", bundle: bundle))
        case .resume:
            return true
        }
        alert.addButton(withTitle: String(localized: "Cancel", bundle: bundle))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
