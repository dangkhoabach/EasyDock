import Foundation

/// What a double-click on an archive does.
public enum ArchiveOpenAction: String, Sendable, CaseIterable {
    /// Extracts it next to itself, at once.
    case extract
    /// Shows what is inside, extracting nothing.
    case browse

    /// With ⌥ held while opening, the other one.
    public func resolved(optionHeld: Bool) -> ArchiveOpenAction {
        guard optionHeld else { return self }
        return self == .extract ? .browse : .extract
    }
}
