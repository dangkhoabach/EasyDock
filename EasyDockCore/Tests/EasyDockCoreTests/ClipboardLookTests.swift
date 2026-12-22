import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ClipboardLookTests {
    private func look(_ text: String, kind: ClipboardKind = .text, from sourceApp: String? = nil) -> ClipboardLook {
        ClipboardItem(id: 1, kind: kind, lastUsed: Date(), sourceApp: sourceApp, isPinned: false,
                      byteCount: 0, preview: ClipboardPreview(text: text)).look
    }

    @Test func everyFormatOfThePickerReadsBack() {
        let color = PickedColor(red: 182, green: 120, blue: 251)
        for format in ColorFormat.allCases where format != .hsl {
            #expect(PickedColor(text: color.string(format)) == color)
        }
        // HSL is rounded to whole percents, so it reads back close, not equal.
        let hsl = PickedColor(text: color.string(.hsl))
        #expect(hsl.map { abs($0.red - 182) <= 3 && abs($0.green - 120) <= 3 && abs($0.blue - 251) <= 3 } == true)
        #expect(PickedColor(text: "hsl(120, 100%, 50%)") == PickedColor(red: 0, green: 255, blue: 0))
    }

    @Test func shortHexAndSurroundingSpace() {
        #expect(look(" #fff\n") == .color(PickedColor(red: 255, green: 255, blue: 255)))
        #expect(look("rgba(1, 2, 3, 0.5)") == .color(PickedColor(red: 1, green: 2, blue: 3)))
    }

    @Test func notColors() {
        for text in ["123456", "#12345", "#GGGGGG", "rgb(300, 0, 0)", "the color #B678FB", "NSColor(hue: 0.5, saturation: 1, brightness: 1)", "rgb()"] {
            #expect(look(text) == .text, "\(text)")
        }
    }

    @Test func links() {
        for text in ["https://example.com", "HTTP://example.com/a?b=c", "www.example.com", "apps.example.com/easydock"] {
            #expect(look(text) == .link, "\(text)")
        }
        for text in ["notes.txt", "example.com", "see https://example.com", "https://", "hello@example.com", "a/b"] {
            #expect(look(text) == .text, "\(text)")
        }
    }

    @Test func codeByWhereItCameFrom() {
        #expect(look("git status", from: "com.apple.Terminal") == .code)
        #expect(look("git status", from: "com.apple.Notes") == .text)
        #expect(look("https://example.com", from: "com.apple.Terminal") == .link)
    }

    @Test func picturesAndFilesByTheirKind() {
        #expect(look("1024 × 1024", kind: .image) == .image)
        #expect(look("#FFFFFF", kind: .files) == .files)
    }
}
