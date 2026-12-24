import Foundation

/// Where the slots of a page are on a screen, and which slot a point is in.
/// Top left is the origin, as in the view that draws it.
public struct LauncherGrid: Equatable, Sendable {
    public let columns: Int
    public let rows: Int
    /// The area the slots share.
    public let bounds: CGRect
    public let iconSize: CGFloat
    /// The room under an icon for its name.
    public static let labelHeight: CGFloat = 34

    /// `size`: the screen. `top`: what the search field takes. `bottom`:
    /// what the page dots and the Dock take. `fills`: the slots take the
    /// whole width, as inside a folder; otherwise a margin stays at each
    /// side, wider on a wide screen, as the grid this follows had.
    public init(size: CGSize, columns: Int = 7, rows: Int = 5, top: CGFloat, bottom: CGFloat, fills: Bool = false) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        let width = fills ? size.width : min(size.width * 0.82, size.width - 80)
        let height = max(0, size.height - top - bottom)
        bounds = CGRect(x: ((size.width - width) / 2).rounded(), y: top, width: max(0, width).rounded(), height: height)
        let cell = CGSize(width: bounds.width / CGFloat(self.columns), height: bounds.height / CGFloat(self.rows))
        let fits = min(cell.width * 0.6, cell.height - Self.labelHeight - 14)
        iconSize = (min(128, max(32, fits)) / 2).rounded(.down) * 2
    }

    public var capacity: Int { columns * rows }
    public var cellSize: CGSize { CGSize(width: bounds.width / CGFloat(columns), height: bounds.height / CGFloat(rows)) }

    public func frame(ofSlot index: Int) -> CGRect {
        let cell = cellSize
        return CGRect(x: bounds.minX + CGFloat(index % columns) * cell.width, y: bounds.minY + CGFloat(index / columns) * cell.height,
                      width: cell.width, height: cell.height)
    }

    /// The icon of a slot: centred, its name under it.
    public func iconFrame(ofSlot index: Int) -> CGRect {
        let slot = frame(ofSlot: index)
        let block = iconSize + Self.labelHeight
        return CGRect(x: (slot.midX - iconSize / 2).rounded(), y: (slot.minY + max(0, (slot.height - block) / 2)).rounded(),
                      width: iconSize, height: iconSize)
    }

    /// The slot a point is in; nil outside the grid.
    public func slot(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        let cell = cellSize
        let column = min(columns - 1, Int((point.x - bounds.minX) / cell.width))
        let row = min(rows - 1, Int((point.y - bounds.minY) / cell.height))
        return row * columns + column
    }

    /// What letting go of a dragged icon at a point means.
    public enum Drop: Equatable, Sendable {
        /// On the icon of a slot: into it, or a folder of the two.
        case onto(Int)
        /// Between icons: it takes this slot, the others make room.
        case at(Int)
    }

    /// `count`: how many items the page shows, the dragged one left out.
    /// Over the middle of an icon is onto it; elsewhere it goes before or
    /// after the icon nearest, and past the last item it goes to the end.
    public func drop(at point: CGPoint, count: Int) -> Drop? {
        guard let slot = slot(at: point) else { return nil }
        guard slot < count else { return .at(count) }
        let icon = iconFrame(ofSlot: slot).insetBy(dx: iconSize * 0.12, dy: iconSize * 0.12)
        if icon.contains(point) { return .onto(slot) }
        return .at(point.x < frame(ofSlot: slot).midX ? slot : min(slot + 1, count))
    }

    /// Moving the selection with an arrow key: the slot reached, or nil at
    /// an edge. `count`: the items on the page.
    public func slot(from index: Int, movingBy columnsRight: Int, rowsDown: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let column = index % columns + columnsRight
        let row = index / columns + rowsDown
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        let target = row * columns + column
        if target < count { return target }
        // Down into a last row that is shorter: its last icon.
        return rowsDown > 0 && row == (count - 1) / columns ? count - 1 : nil
    }
}
