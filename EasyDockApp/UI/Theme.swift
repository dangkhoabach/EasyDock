import AppKit
import SwiftUI

/// EasyDock's colors, taken from the violet of its icon, each with a light
/// and a dark form. Text colors reach 4.5:1 on every surface here.
enum Theme {
    // Surfaces
    static let window = Color(light: 0xFAF8FB, dark: 0x151217)
    static let sidebar = Color(light: 0xF1EEF4, dark: 0x1B171F)
    static let card = Color(light: 0xFFFFFF, dark: 0x201C24)
    static let border = Color(light: 0xE3DEE8, dark: 0x312C35)
    /// The empty part of a bar or a ring.
    static let track = Color(light: 0xDED8E4, dark: 0x39323E)
    /// A quieter fill: key caps, icon tiles, the columns of the cores.
    static let well = Color(light: 0xF0ECF3, dark: 0x2C2730)

    // Text
    static let text = Color(light: 0x1C1622, dark: 0xF3F4F6)
    static let secondary = Color(light: 0x453D4D, dark: 0xCCC8D0)
    static let muted = Color(light: 0x645A6C, dark: 0xA49CAB)

    // Accent
    /// For text, symbols and lines.
    static let accent = Color(light: 0x7A2BC4, dark: 0xCDA3FF)
    /// For filled shapes, with `onFill` on top.
    static let fill = Color(light: 0xB678FB, dark: 0xCDA3FF)
    static let onFill = Color(light: 0x1C1622, dark: 0x1C1622)
    /// For the system's own controls, which write in white on it.
    static let control = Color(light: 0x8B3DDB, dark: 0x9250E0)
    /// Behind what is selected.
    static let selection = Color(light: 0x7A2BC4, dark: 0xCDA3FF).opacity(0.14)

    // States: never alone, always with a word or a symbol.
    static let good = Color(light: 0x136B37, dark: 0x4ADE80)
    static let warning = Color(light: 0x9A4708, dark: 0xFDBA4D)
    static let critical = Color(light: 0xB91C1C, dark: 0xFF8A8A)

    // The parts of a whole, as in the memory ring.
    static let partOne = Color(light: 0x8B3DDB, dark: 0xB678FB)
    static let partTwo = Color(light: 0x4666D8, dark: 0x8AA8FF)
    static let partThree = Color(light: 0xB8379E, dark: 0xF0ABFC)

    static let cardRadius: CGFloat = 16
}

extension NSWindow {
    /// EasyDock's background, title bar included, for a window made here
    /// rather than by a SwiftUI scene.
    func useThemeBackground() {
        backgroundColor = NSColor(Theme.window)
        titlebarAppearsTransparent = true
    }
}

private extension Color {
    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
