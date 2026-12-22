import Foundation

/// What an item of the history is, for how the list draws it: a color as a
/// swatch, a link and code with a symbol of their own.
public enum ClipboardLook: Equatable, Sendable {
    case image, files, link, code, text
    case color(PickedColor)
}

extension ClipboardItem {
    public var look: ClipboardLook {
        switch kind {
        case .image: return .image
        case .files: return .files
        case .text:
            let text = preview.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = PickedColor(text: text) { return .color(color) }
            if Self.isLink(text) { return .link }
            if let sourceApp, Self.codeApps.contains(sourceApp) { return .code }
            return .text
        }
    }

    /// Terminals and code editors. Told by where the text came from rather
    /// than by reading it, which takes plain sentences for code.
    private static let codeApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.sublimetext.4", "dev.zed.Zed",
    ]

    /// One web address and nothing else. Without http in front it needs
    /// "www." or a path: "notes.txt" would pass for a domain otherwise.
    static func isLink(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        let lowered = text.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            return URLComponents(string: text)?.host?.isEmpty == false
        }
        return lowered.wholeMatch(of: /(www\.([a-z0-9-]+\.)+[a-z]{2,}(\/.*)?|([a-z0-9-]+\.)+[a-z]{2,}\/.*)/) != nil
    }
}

extension PickedColor {
    /// A color written alone, in any of the forms `string(_:)` gives, or as
    /// "#RGB". The # is needed: "123456" is more often a number.
    public init?(text: String) {
        guard text.count <= 100 else { return nil }
        if text.hasPrefix("#") {
            let digits = text.dropFirst()
            guard digits.allSatisfy(\.isHexDigit) else { return nil }
            self.init(hex: digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits))
            return
        }
        guard let match = text.wholeMatch(of: /(rgba?|hsla?|Color|NSColor)\((.+)\)/) else { return nil }
        let numbers = match.2.matches(of: /[0-9]+(\.[0-9]+)?/).compactMap { Double($0.0) }
        guard numbers.count == 3 || numbers.count == 4 else { return nil }
        switch match.1 {
        case "rgb", "rgba":
            guard numbers.prefix(3).allSatisfy({ $0 <= 255 }) else { return nil }
            self.init(red: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255)
        case "hsl", "hsla":
            guard numbers[0] <= 360, numbers[1] <= 100, numbers[2] <= 100 else { return nil }
            self.init(hue: numbers[0], saturation: numbers[1] / 100, lightness: numbers[2] / 100)
        default:
            // By its labels, so NSColor(hue:…) isn't read as red, green, blue.
            guard match.2.lowercased().contains("red:"), match.2.contains("green:"), match.2.contains("blue:"),
                  numbers.prefix(3).allSatisfy({ $0 <= 1 })
            else { return nil }
            self.init(red: numbers[0], green: numbers[1], blue: numbers[2])
        }
    }

    private init(hue: Double, saturation: Double, lightness: Double) {
        let amplitude = saturation * min(lightness, 1 - lightness)
        func channel(_ offset: Double) -> Double {
            let k = (offset + hue / 30).truncatingRemainder(dividingBy: 12)
            return lightness - amplitude * max(-1, min(k - 3, 9 - k, 1))
        }
        self.init(red: channel(0), green: channel(8), blue: channel(4))
    }
}
