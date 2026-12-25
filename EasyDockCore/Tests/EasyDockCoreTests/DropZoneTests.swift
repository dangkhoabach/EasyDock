import CoreGraphics
import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ShakeDetectorTests {
    /// Points every `step` seconds along the given x positions.
    private func feed(_ xs: [CGFloat], step: TimeInterval) -> Bool {
        var detector = ShakeDetector()
        var shook = false
        for (index, x) in xs.enumerated() where detector.add(x: x, at: Double(index) * step) {
            shook = true
        }
        return shook
    }

    @Test func aQuickShakeCounts() {
        #expect(feed([0, 40, 0, 40, 0, 40, 0], step: 0.1))
    }

    /// The same moves spread over two seconds are a slow drag, not a shake.
    @Test func aSlowBackAndForthDoesNot() {
        #expect(!feed([0, 40, 0, 40, 0, 40, 0], step: 0.35))
    }

    @Test func smallWobblesDoNot() {
        #expect(!feed([0, 20, 0, 20, 0, 20, 0, 20, 0], step: 0.05))
    }

    /// A drag that only goes one way, however far and fast.
    @Test func aStraightDragDoesNot() {
        #expect(!feed(Array(stride(from: 0, through: 800, by: 40)), step: 0.02))
    }

    /// Steps in between the turning points don't count as turns.
    @Test func intermediatePointsAreFine() {
        #expect(feed([0, 20, 40, 60, 30, 0, 30, 60, 30, 0, 30, 60], step: 0.04))
    }
}

@Suite struct DropZoneHotZoneTests {
    @Test func theNotchItself() {
        let notch = CGRect(x: 790, y: 1131, width: 220, height: 38)
        #expect(DropZoneHotZone.rect(screen: CGRect(x: 0, y: 0, width: 1800, height: 1169), notch: notch) == notch)
    }

    /// A screen to the right of the built-in one, without a notch.
    @Test func theMiddleOfTheTopEdgeElsewhere() {
        let rect = DropZoneHotZone.rect(screen: CGRect(x: 1800, y: 0, width: 2560, height: 1440), notch: nil)
        #expect(rect == CGRect(x: 2980, y: 1436, width: 200, height: 4))
    }
}

@Suite struct DropShelfTests {
    @Test func noRepeats() {
        var shelf = DropShelf()
        _ = shelf.add([.file("/a"), .text("hi"), .file("/a")])
        _ = shelf.add([.text("hi"), .link("https://example.com")])
        #expect(shelf.items == [.file("/a"), .text("hi"), .link("https://example.com")])
    }

    @Test func theOldestGoPastTheLimit() {
        var shelf = DropShelf()
        _ = shelf.add((0..<DropShelf.limit).map { .file("/\($0)") })
        #expect(shelf.add([.file("/new"), .file("/newer")]) == [.file("/0"), .file("/1")])
        #expect(shelf.items.count == DropShelf.limit)
        #expect(shelf.items.last == .file("/newer"))
    }

    @Test func aMovedFileKeepsItsPlace() {
        var shelf = DropShelf(items: [.file("/a"), .file("/b"), .file("/c")])
        shelf.replace(.file("/b"), with: .file("/moved/b"))
        #expect(shelf.items == [.file("/a"), .file("/moved/b"), .file("/c")])
        // Moved onto a path already on the shelf: listed once.
        shelf.replace(.file("/a"), with: .file("/c"))
        #expect(shelf.items == [.file("/moved/b"), .file("/c")])
        shelf.remove([.file("/c")])
        #expect(shelf.items == [.file("/moved/b")])
    }
}

@Suite struct EditorDragTests {
    /// Chromium's layout, written the way Chromium writes it.
    private func data(_ entries: [(String, String)]) -> Data {
        func number(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        func text(_ text: String) -> [UInt8] {
            let units = Array(text.utf16)
            let bytes = units.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
            return number(units.count) + bytes + (units.count % 2 == 1 ? [0, 0] : [])
        }
        let body = number(entries.count) + entries.flatMap { text($0.0) + text($0.1) }
        return Data(number(body.count) + body)
    }

    private let type = "application/vnd.code.uri-list"

    @Test func everyFileAndFolderIsFound() {
        let data = data([("CodeEditors", "[{}]"), (type, "file:///Users/me/Project\r\nfile:///Users/me/a.swift\r\nfile:///Users/me/b.swift"), ("ResourceURLs", "[]")])
        #expect(EditorDrag.paths(in: data) == ["/Users/me/Project", "/Users/me/a.swift", "/Users/me/b.swift"])
    }

    /// Spaces, accents and signs come encoded; a tab adds the selected line.
    @Test func namesAreDecodedAndTheLineIsLeftOut() {
        let data = data([(type, "file:///Users/me/C%C3%A0%20ph%C3%AA%20%231.txt#L10,2")])
        #expect(EditorDrag.paths(in: data) == ["/Users/me/Cà phê #1.txt"])
    }

    @Test func whatIsNotOnThisMacIsLeftOut() {
        let data = data([(type, "vscode-remote://ssh-remote%2Bhost/etc/hosts\r\nuntitled:Untitled-1\r\nfile://server/share/a.txt\r\nfile:///Users/me/a.txt")])
        #expect(EditorDrag.paths(in: data) == ["/Users/me/a.txt"])
    }

    @Test func otherDragsHaveNone() {
        #expect(EditorDrag.paths(in: data([("chromium/x-drag-id", "0123")])).isEmpty)
        #expect(EditorDrag.paths(in: data([])).isEmpty)
    }

    /// Cut off anywhere, or with a length past the end: nothing, no crash.
    @Test func brokenDataIsIgnored() {
        let whole = data([(type, "file:///Users/me/a.txt")])
        for length in 0..<whole.count - 4 {
            #expect(EditorDrag.paths(in: whole.prefix(length)).isEmpty)
        }
        #expect(EditorDrag.paths(in: Data(repeating: 0xFF, count: 64)).isEmpty)
    }
}
