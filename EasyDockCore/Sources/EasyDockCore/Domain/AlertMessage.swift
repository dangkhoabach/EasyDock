import Foundation

/// Every alert the scheduler sends, as data rather than text. The app turns
/// it into a title and body in the language picked in Settings
/// (`AlertTextLocalizing`); Core has no string catalog of its own, so it
/// only knows the English text (`EnglishAlertText`).
public enum AlertMessage: Sendable, Equatable {
    case systemHot(celsius: Int, thresholdCelsius: Int)
    case batteryLow(percent: Int)
    /// A drive's health got worse; `name` is its model.
    case driveHealth(name: String, condition: DriveCondition)
}

/// Turns an alert into the title and body of a notification.
public protocol AlertTextLocalizing: Sendable {
    func text(for message: AlertMessage) -> (title: String, body: String)
}

/// The English text, used wherever the host injects nothing else (tests).
public struct EnglishAlertText: AlertTextLocalizing {
    public init() {}

    public func text(for message: AlertMessage) -> (title: String, body: String) {
        switch message {
        case .systemHot(let celsius, let thresholdCelsius):
            ("Your Mac is running hot", "\(celsius)°C (threshold \(thresholdCelsius)°C)")
        case .batteryLow(let percent):
            ("Battery low", "\(percent)% left — plug in the charger")
        case .driveHealth(let name, let condition):
            condition == .backUpNow
                ? ("Back up \(name) now", "The drive reports a problem that can cost data.")
                : ("\(name) is worth a look", "The drive reports wear or errors. Its details are on the System page.")
        }
    }
}
