import CoreGraphics
import Foundation

/// A shake while dragging: the pointer turning back and forth sideways,
/// at least `minimumTurns` times within `window`, each leg `minimumTravel`
/// points or more. Small wobbles and slow drags never count.
public struct ShakeDetector: Sendable {
    public static let minimumTravel: CGFloat = 30
    public static let minimumTurns = 4
    public static let window: TimeInterval = 0.6

    private var extreme: CGFloat?
    private var direction: CGFloat = 0
    private var turns: [TimeInterval] = []

    public init() {}

    /// Feeds one pointer position; true once the moves so far make a shake.
    public mutating func add(x: CGFloat, at time: TimeInterval) -> Bool {
        guard let last = extreme else {
            extreme = x
            return false
        }
        let travel = x - last
        if direction == 0 {
            if abs(travel) >= Self.minimumTravel {
                direction = travel > 0 ? 1 : -1
                extreme = x
            }
        } else if travel * direction > 0 {
            extreme = x
        } else if abs(travel) >= Self.minimumTravel {
            direction = -direction
            extreme = x
            turns = turns.filter { time - $0 < Self.window } + [time]
        }
        return turns.count >= Self.minimumTurns
    }
}

/// Where dragging a file onto the top of a screen opens the Drop Zone: the
/// notch, or on a screen without one a stretch of the same width in the
/// middle of its top edge, where the menu bar usually has nothing.
public enum DropZoneHotZone {
    public static let edgeDepth: CGFloat = 4
    public static let width: CGFloat = 200

    /// In AppKit's coordinates (origin at the bottom left). `notch` is the
    /// gap between the screen's two auxiliary top areas, when it has them.
    public static func rect(screen: CGRect, notch: CGRect?) -> CGRect {
        if let notch { return notch }
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - edgeDepth, width: width, height: edgeDepth)
    }
}

/// What the Drop Zone holds.
public enum ShelfItem: Hashable, Sendable {
    /// A file or folder, by its path when it was dropped.
    case file(String)
    /// A web link.
    case link(String)
    case text(String)
}

/// What is dragged out of VS Code and the editors built on it. The pasteboard
/// offers a copy of the first file only; the addresses of everything dragged
/// sit in the data Chromium keeps for a page's own types.
public enum EditorDrag {
    public static let pasteboardType = "org.chromium.web-custom-data"
    private static let addressesType = "application/vnd.code.uri-list"

    /// The paths of the files and folders on this Mac, in the order given.
    /// Files on another machine or not saved yet have other addresses.
    public static func paths(in data: Data) -> [String] {
        guard let addresses = value(of: addressesType, in: [UInt8](data)) else { return [] }
        return addresses.split(whereSeparator: \.isNewline).compactMap { line in
            guard let url = URL(string: String(line)), url.isFileURL, (url.host() ?? "").isEmpty else { return nil }
            return url.path
        }
    }

    /// Chromium's layout: the size of what follows, the number of types,
    /// then each type and its value. Numbers are 32-bit little-endian, texts
    /// are UTF-16 after their length and filled up to a multiple of four.
    private static func value(of wanted: String, in bytes: [UInt8]) -> String? {
        var offset = 4
        func number() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            defer { offset += 4 }
            return (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        func text() -> String? {
            guard let length = number(), length <= (bytes.count - offset) / 2 else { return nil }
            defer { offset += (length * 2 + 3) / 4 * 4 }
            return String(decoding: (0..<length).map { UInt16(bytes[offset + $0 * 2]) | UInt16(bytes[offset + $0 * 2 + 1]) << 8 }, as: UTF16.self)
        }
        guard let count = number() else { return nil }
        for _ in 0..<count {
            guard let type = text(), let value = text() else { return nil }
            if type == wanted { return value }
        }
        return nil
    }
}

/// The Drop Zone's items, oldest first, without repeats and up to `limit`.
public struct DropShelf: Equatable, Sendable {
    public static let limit = 50
    public private(set) var items: [ShelfItem] = []

    public init(items: [ShelfItem] = []) {
        self.items = []
        _ = add(items)
    }

    /// Adds what isn't there yet; returns the oldest items pushed out to
    /// stay within the limit.
    public mutating func add(_ new: [ShelfItem]) -> [ShelfItem] {
        for item in new where !items.contains(item) {
            items.append(item)
        }
        let overflow = max(0, items.count - Self.limit)
        let dropped = Array(items.prefix(overflow))
        items.removeFirst(overflow)
        return dropped
    }

    public mutating func remove(_ removed: [ShelfItem]) {
        items.removeAll { removed.contains($0) }
    }

    /// A file that was moved: same place in the list, new path.
    public mutating func replace(_ old: ShelfItem, with new: ShelfItem) {
        guard let index = items.firstIndex(of: old) else { return }
        if items.contains(new) {
            items.remove(at: index)
        } else {
            items[index] = new
        }
    }
}
