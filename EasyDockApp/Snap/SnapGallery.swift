import AppKit
import EasyDockCore
import SwiftUI

// Choosing a position by its picture: the tiles of every action, and the
// panel that shows the chosen one on a screen and sets its shortcut.

/// The actions of one group as tiles; a click selects one.
struct SnapTileGrid: View {
    let group: SnapAction.Group
    @Binding var selected: SnapAction

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98, maximum: 124), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(SnapAction.allCases.filter { $0.group == group }, id: \.self) { action in
                SnapTile(action: action, isSelected: action == selected) { selected = action }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SnapTile: View {
    let action: SnapAction
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    private var hotKeys: HotKeyManager? { StatusBarController.shared.hotKeys }

    var body: some View {
        let shortcut = hotKeys?.snapHotKey(action.rawValue)?.displayString
        let failed = hotKeys?.snapFailed[action.rawValue] != nil
        Button(action: select) {
            VStack(spacing: 6) {
                SnapAreaIcon(action: action, size: CGSize(width: 60, height: 38), isStrong: isSelected)
                Text(action.shortTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Group {
                    if let shortcut {
                        HStack(spacing: 3) {
                            Keycap(text: shortcut)
                            if failed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning) }
                        }
                    } else {
                        Text("no shortcut").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                .frame(height: 22)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .background(isSelected ? Theme.selection : isHovered ? Theme.muted.opacity(0.08) : .clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isSelected ? Theme.accent : .clear))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: action.title))
        .accessibilityValue(shortcut.map { Text(verbatim: $0) } ?? Text("no shortcut"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The chosen action on this Mac's screen, what it does, and its shortcut.
struct SnapInspector: View {
    let action: SnapAction
    let gap: Int
    /// Wide and short, above the tiles, when there is no room beside them.
    let isCompact: Bool

    var body: some View {
        if isCompact {
            HStack(alignment: .top, spacing: 18) {
                preview.frame(width: 210)
                VStack(alignment: .leading, spacing: 10) {
                    words
                    shortcut
                }
            }
            .padding(14)
            .cardSurface()
        } else {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    preview
                    words
                }
                .padding(16)
                .cardSurface()
                shortcut
                    .padding(16)
                    .cardSurface()
            }
        }
    }

    private var preview: some View {
        SnapPreview(action: action, area: Self.area, gap: gap)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: action.title).font(.title3.bold()).foregroundStyle(Theme.text)
                Spacer(minLength: 6)
                if let unit = SnapGeometry.unitRect(for: action, landscape: SnapGeometry.isLandscape(Self.area)) {
                    let size = SnapGeometry.region(unit, in: Self.area, gap: Double(gap)).size
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .help("In points, on the main display")
                }
            }
            // No fixed height: outside a scroll view that made the page's
            // least height more than the window's, which pushed its top out.
            Text(action.explanation)
                .font(.callout)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var shortcut: some View {
        if let hotKeys = StatusBarController.shared.hotKeys {
            // A recorder of its own for each action: one left listening for
            // keys must not give them to the next.
            HotKeyRecorderView(title: "Shortcut", target: .snap(action.rawValue), manager: hotKeys)
                .id(action)
                .labeledContentStyle(CardRow())
        }
    }

    /// The main display without its menu bar and Dock, at the origin.
    private static var area: CGRect {
        CGRect(origin: .zero, size: NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900))
    }
}

/// A small screen with a window where the action leaves it, worked out by
/// the same geometry that moves real windows; where the window was before is
/// outlined.
private struct SnapPreview: View {
    let action: SnapAction
    let area: CGRect
    let gap: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A window like any other, for the actions that depend on where it is.
    private var sample: CGRect {
        CGRect(x: area.width * 0.32, y: area.height * 0.18, width: area.width * 0.46, height: area.height * 0.52)
    }

    private var frames: (before: CGRect, after: CGRect) {
        func frame(_ action: SnapAction) -> CGRect {
            SnapGeometry.frame(for: action, current: sample, visible: area, gap: Double(gap)) ?? sample
        }
        return action == .restore ? (frame(.leftHalf), sample) : (sample, frame(action))
    }

    var body: some View {
        Group {
            if action.group == .display {
                HStack(spacing: 10) {
                    let isNext = action == .nextDisplay
                    screen(before: isNext ? sample : nil, after: isNext ? nil : sample)
                    Image(systemName: isNext ? "arrow.right" : "arrow.left").foregroundStyle(Theme.accent)
                    screen(before: isNext ? nil : sample, after: isNext ? sample : nil)
                }
            } else {
                screen(before: frames.before, after: frames.after)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: action)
        .accessibilityHidden(true)
    }

    private func screen(before: CGRect?, after: CGRect?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return GeometryReader { geometry in
            let scale = geometry.size.width / area.width
            ZStack(alignment: .topLeading) {
                if let before {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.muted.opacity(0.18))
                        .strokeBorder(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .modifier(Placed(rect: before, scale: scale))
                }
                if let after {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.fill)
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 3) {
                                ForEach(0..<3, id: \.self) { _ in Circle().fill(Theme.onFill.opacity(0.35)).frame(width: 5, height: 5) }
                            }
                            .padding(7)
                        }
                        .modifier(Placed(rect: after, scale: scale))
                }
            }
        }
        .aspectRatio(area.width / max(area.height, 1), contentMode: .fit)
        .padding(4)
        .background(Theme.partOne.opacity(0.2), in: shape)
        .overlay(shape.strokeBorder(.black, lineWidth: 4))
    }

    /// At `rect` on the drawing, half a point in so neighbours stay apart.
    private struct Placed: ViewModifier {
        let rect: CGRect
        let scale: CGFloat

        func body(content: Content) -> some View {
            content
                .padding(1)
                .frame(width: rect.width * scale, height: rect.height * scale)
                .offset(x: rect.minX * scale, y: rect.minY * scale)
        }
    }
}

extension SnapAction {
    /// Under a tile, where the group's title already says "quarter".
    var shortTitle: LocalizedStringKey {
        switch self {
        case .leftHalf: "Left"
        case .rightHalf: "Right"
        case .topHalf: "Top"
        case .bottomHalf: "Bottom"
        case .centerHalf, .center: "Center"
        case .topLeft, .topLeftSixth: "Top left"
        case .topRight, .topRightSixth: "Top right"
        case .bottomLeft, .bottomLeftSixth: "Bottom left"
        case .bottomRight, .bottomRightSixth: "Bottom right"
        case .firstThird: "First"
        case .centerThird: "Middle"
        case .lastThird: "Last"
        case .firstTwoThirds: "First two"
        case .lastTwoThirds: "Last two"
        case .topCenterSixth: "Top middle"
        case .bottomCenterSixth: "Bottom middle"
        case .maximize: "Fill"
        case .almostMaximize: "Nearly"
        case .maximizeHeight: "Full height"
        case .larger: "Larger"
        case .smaller: "Smaller"
        case .moveLeft: "To the left"
        case .moveRight: "To the right"
        case .moveUp: "To the top"
        case .moveDown: "To the bottom"
        case .nextDisplay: "Next"
        case .previousDisplay: "Previous"
        case .restore: "Restore"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .maximizeHeight: "The window in front fills the height of its screen and keeps its width. Restore puts it back."
        case .center: "The window in front goes to the middle of its screen and keeps its size. Restore puts it back."
        case .larger: "The window in front grows a little on each side that has room."
        case .smaller: "The window in front shrinks a little on each side."
        case .moveLeft, .moveRight, .moveUp, .moveDown: "The window in front goes to this edge and keeps its size."
        case .nextDisplay, .previousDisplay: "The window in front goes to another display, to the same place on it."
        case .restore: "The window in front goes back to where it was before EasyDock moved it."
        default: "The window in front takes this part of its screen. Restore puts it back."
        }
    }
}
