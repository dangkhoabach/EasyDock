import AppKit
import EasyDockCore
import SwiftUI

/// Pages of tiles, drawn with Core Animation layers: each tile is a layer
/// that holds a picture made beforehand, so turning a page or making room
/// for a dragged icon moves layers and draws nothing.
///
/// AppKit, not SwiftUI: a page follows the fingers by the scroll events'
/// phases, and a drag is mouse events a test can send to the view.
@MainActor
final class LauncherGridView: NSView {
    typealias Tile = LauncherModel.Tile

    struct Content: Equatable {
        var pages: [[Tile]] = []
        var page = 0
        /// The tile the arrow keys are on, on the page shown.
        var selection: Int?
        var columns = 7
        var rows = 5
        /// Tiles can be dragged to new places.
        var rearranges = true
    }

    /// What the grid leaves free above and below; `fills`: no side margins.
    var insets: (top: CGFloat, bottom: CGFloat) = (0, 0) { didSet { needsLayout = true } }
    var fills = false
    /// Dropping onto a tile puts apps together; off inside a folder.
    var groups = true

    var icon: (String) -> CGImage? = { _ in nil }
    var appsInFolder: (Int) -> [LauncherApp] = { _ in [] }
    var onActivate: (Tile) -> Void = { _ in }
    /// A click where no tile is.
    var onBackgroundClick: () -> Void = {}
    /// The page shown has changed by a swipe or a drag to the side.
    var onShowPage: (Int) -> Void = { _ in }
    var onDrop: (LauncherLayout.ItemID, LauncherGrid.Drop, _ page: Int) -> Void = { _, _, _ in }
    /// A dragged tile has left this view: the one that takes it over gets
    /// the rest of the drag. Returns the view the events go on to.
    var onDragOut: ((Tile, NSEvent) -> LauncherGridView?)?
    /// The drag that was handed on has ended, there.
    var onHandedDragEnded: () -> Void = {}

    private(set) var content = Content()
    private(set) var grid = LauncherGrid(size: .zero, top: 0, bottom: 0)
    private let pagesLayer = CALayer()
    private let dragLayer = CALayer()
    private var pageLayers: [CALayer] = []
    private var tileLayers: [LauncherLayout.ItemID: TileLayer] = [:]
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(pagesLayer)
        layer?.addSublayer(dragLayer)
        dragLayer.zPosition = 10
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Showing

    func show(_ new: Content, animated: Bool) {
        let turned = new.page != content.page
        content = new
        rebuild(animated: animated && !turned)
        place(animated: animated && turned)
    }

    /// Icons that weren't ready when their tiles were made.
    func refreshIcons() {
        withoutActions {
            for layer in tileLayers.values { layer.setPicture(for: layer.tile, icon: icon, appsInFolder: appsInFolder) }
        }
    }

    override func layout() {
        super.layout()
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let new = LauncherGrid(size: size, columns: content.columns, rows: content.rows, top: insets.top, bottom: insets.bottom, fills: fills)
        guard new != grid || pagesLayer.bounds.size != size else { return }
        grid = new
        rebuild(animated: false)
        place(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutActions {
            for layer in tileLayers.values { layer.setColors(for: effectiveAppearance) }
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuild(animated: false)
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    /// What each page shows right now: the content, or while a tile is
    /// dragged the page without it, with room where it would land.
    private func arrangement(ofPage page: Int) -> [LauncherLayout.ItemID?] {
        guard content.pages.indices.contains(page) else { return [] }
        var ids: [LauncherLayout.ItemID?] = content.pages[page].map(\.id)
        guard let drag else { return ids }
        ids.removeAll { $0 == drag.tile.id }
        if page == drag.page, case .at(let index) = drag.hover { ids.insert(nil, at: min(index, ids.count)) }
        return ids
    }

    private func rebuild(animated: Bool) {
        guard grid.bounds.width > 0 else { return }
        let width = bounds.width
        let pageCount = max(content.pages.count + (drag != nil ? 1 : 0), 1)
        withoutActions {
            while pageLayers.count < pageCount {
                let layer = CALayer()
                pagesLayer.addSublayer(layer)
                pageLayers.append(layer)
            }
            while pageLayers.count > pageCount { pageLayers.removeLast().removeFromSuperlayer() }
            for (index, layer) in pageLayers.enumerated() {
                layer.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
            }
            pagesLayer.bounds.size = CGSize(width: width * CGFloat(pageCount), height: bounds.height)
            pagesLayer.anchorPoint = .zero
        }

        var seen = Set<LauncherLayout.ItemID>()
        var fresh: [TileLayer] = []
        for (page, tiles) in content.pages.enumerated() {
            let byID = Dictionary(tiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (slot, id) in arrangement(ofPage: page).enumerated() {
                guard let id, let tile = byID[id] else { continue }
                seen.insert(id)
                let layer: TileLayer
                if let existing = tileLayers[id] {
                    layer = existing
                } else {
                    layer = TileLayer()
                    tileLayers[id] = layer
                    fresh.append(layer)
                }
                let frame = grid.frame(ofSlot: slot)
                let isNew = fresh.contains { $0 === layer }
                let moves = animated && !isNew && layer.superlayer === pageLayers[page]
                CATransaction.begin()
                CATransaction.setDisableActions(!moves)
                CATransaction.setAnimationDuration(0.24)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                if layer.superlayer !== pageLayers[page] { pageLayers[page].addSublayer(layer) }
                layer.frame = frame
                CATransaction.commit()
                withoutActions {
                    layer.configure(tile, grid: grid, scale: scale, appearance: effectiveAppearance, icon: icon, appsInFolder: appsInFolder)
                    layer.isChosen = page == content.page && content.selection == slot && drag == nil
                    layer.isTarget = page == drag?.page && drag?.hover == .onto(slot)
                }
            }
        }
        if let drag { seen.insert(drag.tile.id) }
        for (id, layer) in tileLayers where !seen.contains(id) {
            layer.removeFromSuperlayer()
            tileLayers[id] = nil
        }
        updateAccessibility()
    }

    /// Puts the page shown in view, pulled aside by `swipe` points.
    private func place(animated: Bool, swipe: CGFloat = 0) {
        let page = drag?.page ?? content.page
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || reduceMotion)
        CATransaction.setAnimationDuration(0.32)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1))
        pagesLayer.position = CGPoint(x: -CGFloat(page) * bounds.width + swipe, y: 0)
        CATransaction.commit()
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: - Hit testing

    /// The tile at a point of the page shown, and its slot.
    func tile(at point: CGPoint) -> (tile: Tile, slot: Int)? {
        let page = drag?.page ?? content.page
        guard content.pages.indices.contains(page), let slot = grid.slot(at: point) else { return nil }
        let ids = arrangement(ofPage: page)
        guard ids.indices.contains(slot), let id = ids[slot], let tile = content.pages[page].first(where: { $0.id == id }) else { return nil }
        // The icon and the name under it, not the empty part of the slot.
        let icon = grid.iconFrame(ofSlot: slot)
        let block = CGRect(x: icon.minX - 10, y: icon.minY - 6, width: icon.width + 20, height: icon.height + LauncherGrid.labelHeight + 6)
        return block.contains(point) ? (tile, slot) : nil
    }

    /// Where a tile's icon is, in this view; for a folder opening out of it.
    func iconFrame(of id: LauncherLayout.ItemID) -> CGRect? {
        guard content.pages.indices.contains(content.page), let slot = content.pages[content.page].firstIndex(where: { $0.id == id }) else { return nil }
        return grid.iconFrame(ofSlot: slot)
    }

    // MARK: - Turning pages

    private var swipe: CGFloat = 0
    private var isSwiping = false
    private var wheel: CGFloat = 0
    private var lastWheelTurn = Date.distantPast

    override func scrollWheel(with event: NSEvent) {
        guard drag == nil else { return }
        if event.phase.isEmpty, event.momentumPhase.isEmpty {
            // A mouse wheel: one page for each firm turn of it.
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            wheel += delta
            guard abs(wheel) >= 3, Date().timeIntervalSince(lastWheelTurn) > 0.25 else { return }
            turn(by: wheel < 0 ? 1 : -1)
            wheel = 0
            lastWheelTurn = Date()
            return
        }
        if event.phase.contains(.began) {
            isSwiping = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
            swipe = 0
        }
        guard isSwiping else { return }
        if event.phase.contains(.changed) {
            swipe += event.scrollingDeltaX
            pull(by: swipe)
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            isSwiping = false
            let pulled = event.phase.contains(.cancelled) ? 0 : swipe
            swipe = 0
            letGo(pulled: pulled, speed: 0)
        }
    }

    /// The page follows the fingers or the pointer by `offset` points.
    /// Past the first and the last page it gives, and goes back.
    private func pull(by offset: CGFloat) {
        let atEnd = (offset > 0 && content.page == 0) || (offset < 0 && content.page >= content.pages.count - 1)
        place(animated: false, swipe: atEnd ? offset / 3 : offset)
    }

    /// Let go after being pulled `pulled` points: far enough, or flicked
    /// (`speed`, points a second), the next page comes; otherwise this one
    /// goes back.
    private func letGo(pulled: CGFloat, speed: CGFloat) {
        let far = abs(pulled) > min(bounds.width * 0.12, 160)
        let flicked = abs(speed) > 600 && abs(pulled) > 24 && (speed < 0) == (pulled < 0)
        if far || flicked {
            turn(by: pulled < 0 ? 1 : -1)
        } else {
            place(animated: true)
        }
    }

    private func turn(by step: Int) {
        let target = content.page + step
        guard content.pages.indices.contains(target) else {
            place(animated: true)
            return
        }
        onShowPage(target)
    }

    // MARK: - Clicking and dragging

    private struct Drag {
        let tile: Tile
        let layer: TileLayer
        /// From the pointer to the middle of the tile.
        let grab: CGSize
        var page: Int
        var hover: LauncherGrid.Drop?
        /// The view the events are passed on to once the tile has left.
        weak var handedTo: LauncherGridView?
    }

    private var drag: Drag?
    private var pressed: (tile: Tile, slot: Int, point: CGPoint)?
    /// Where the button went down beside the tiles. Let go there, it is a
    /// click; dragged sideways, the page comes along, as with a swipe.
    private var pressedBackground: CGPoint?
    private var pagePull: (last: CGFloat, time: TimeInterval, speed: CGFloat)?
    private var edgeTurn: DispatchWorkItem?

    var isDragging: Bool { drag != nil }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = tile(at: point) {
            pressed = (hit.tile, hit.slot, point)
        } else {
            pressedBackground = point
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let handedTo = drag?.handedTo {
            handedTo.mouseDragged(with: event)
            return
        }
        if let start = pressedBackground {
            guard pagePull != nil || abs(point.x - start.x) > 5 else { return }
            var speed = pagePull?.speed ?? 0
            if let pagePull, event.timestamp > pagePull.time { speed = (point.x - pagePull.last) / CGFloat(event.timestamp - pagePull.time) }
            pagePull = (point.x, event.timestamp, speed)
            pull(by: point.x - start.x)
            return
        }
        if drag == nil, let pressed, content.rearranges, hypot(point.x - pressed.point.x, point.y - pressed.point.y) > 5 {
            begin(pressed.tile, slot: pressed.slot, at: point)
        }
        guard drag != nil else { return }
        move(to: point, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        defer {
            pressed = nil
            pressedBackground = nil
            pagePull = nil
        }
        if let handedTo = drag?.handedTo {
            drag = nil
            handedTo.mouseUp(with: event)
            onHandedDragEnded()
            return
        }
        if drag != nil {
            finish(at: point)
        } else if let pressed, tile(at: point)?.tile.id == pressed.tile.id {
            onActivate(pressed.tile)
        } else if let start = pressedBackground, let pagePull {
            letGo(pulled: point.x - start.x, speed: pagePull.speed)
        } else if pressedBackground != nil, tile(at: point) == nil {
            onBackgroundClick()
        }
    }

    private func begin(_ tile: Tile, slot: Int, at point: CGPoint) {
        guard let layer = tileLayers[tile.id] else { return }
        let frame = grid.frame(ofSlot: slot)
        drag = Drag(tile: tile, layer: layer, grab: CGSize(width: frame.midX - point.x, height: frame.midY - point.y), page: content.page,
                    hover: .at(slot))
        withoutActions {
            dragLayer.addSublayer(layer)
            layer.frame = frame
            layer.isChosen = false
        }
        layer.lift(true, animated: !reduceMotion)
        rebuild(animated: false)
    }

    /// Takes over a tile dragged out of another grid, a folder's: the rest
    /// of that drag is this view's.
    func adopt(_ tile: Tile, event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let layer = TileLayer()
        withoutActions {
            layer.frame = CGRect(x: point.x - grid.cellSize.width / 2, y: point.y - grid.cellSize.height / 2,
                                 width: grid.cellSize.width, height: grid.cellSize.height)
            layer.configure(tile, grid: grid, scale: scale, appearance: effectiveAppearance, icon: icon, appsInFolder: appsInFolder)
            dragLayer.addSublayer(layer)
        }
        tileLayers[tile.id]?.removeFromSuperlayer()
        tileLayers[tile.id] = layer
        drag = Drag(tile: tile, layer: layer, grab: .zero, page: content.page, hover: nil)
        layer.lift(true, animated: false)
        move(to: point, event: event)
    }

    private func move(to point: CGPoint, event: NSEvent) {
        guard var drag else { return }
        let cell = grid.cellSize
        withoutActions {
            drag.layer.frame = CGRect(x: point.x + drag.grab.width - cell.width / 2, y: point.y + drag.grab.height - cell.height / 2,
                                      width: cell.width, height: cell.height)
        }
        // Out of a folder's frame: the grid behind takes the tile.
        if let onDragOut, !bounds.insetBy(dx: -24, dy: -24).contains(point), let other = onDragOut(drag.tile, event) {
            edgeTurn?.cancel()
            drag.layer.removeFromSuperlayer()
            tileLayers[drag.tile.id] = nil
            drag.handedTo = other
            drag.hover = nil
            self.drag = drag
            return
        }
        let count = arrangement(ofPage: drag.page).compactMap { $0 }.count
        var hover = grid.drop(at: point, count: count) ?? drag.hover
        if case .onto(let slot) = hover, !groups || !canGroup(drag.tile, ontoSlot: slot, page: drag.page) { hover = .at(slot) }
        if hover != drag.hover {
            drag.hover = hover
            self.drag = drag
            rebuild(animated: !reduceMotion)
        } else {
            self.drag = drag
        }
        watchEdge(point)
    }

    private func canGroup(_ tile: Tile, ontoSlot slot: Int, page: Int) -> Bool {
        guard case .app = tile else { return false }
        return arrangement(ofPage: page).indices.contains(slot)
    }

    /// Held at the side of the screen, a dragged tile goes on to the next
    /// page; past the last page there is a new one.
    private func watchEdge(_ point: CGPoint) {
        let step = point.x < 44 ? -1 : (point.x > bounds.width - 44 ? 1 : 0)
        guard step != 0, onDragOut == nil else {
            edgeTurn?.cancel()
            edgeTurn = nil
            return
        }
        guard edgeTurn == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.edgeTurn = nil
            guard var drag = self.drag else { return }
            let target = drag.page + step
            // One page past the last, and only when this page keeps something.
            let last = self.content.pages.count - 1
            let othersOnLast = self.arrangement(ofPage: last).compactMap { $0 }.count
            guard target >= 0, target <= last + (othersOnLast > 0 || drag.page < last ? 1 : 0) else { return }
            drag.page = target
            drag.hover = .at(self.arrangement(ofPage: target).compactMap { $0 }.count)
            self.drag = drag
            self.rebuild(animated: false)
            self.place(animated: true)
        }
        edgeTurn = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func finish(at point: CGPoint) {
        edgeTurn?.cancel()
        edgeTurn = nil
        guard let drag else { return }
        self.drag = nil
        let count = arrangement(ofPage: drag.page).compactMap { $0 }.count
        let drop = drag.hover ?? .at(count)
        // Back among the pages, where the new layout will find it.
        let page = min(drag.page, pageLayers.count - 1)
        withoutActions {
            let frame = pageLayers[page].convert(drag.layer.frame, from: dragLayer)
            pageLayers[page].addSublayer(drag.layer)
            drag.layer.frame = frame
        }
        drag.layer.lift(false, animated: !reduceMotion)
        let before = content
        onDrop(drag.tile.id, drop, drag.page)
        // Nothing changed: the tile goes back where it was.
        if content == before { rebuild(animated: !reduceMotion) }
        place(animated: true)
    }

    /// The drag ends where it began: Esc, or the grid going away.
    func cancelDrag() {
        edgeTurn?.cancel()
        edgeTurn = nil
        if pagePull != nil {
            pagePull = nil
            pressedBackground = nil
            place(animated: true)
        }
        guard let drag else { return }
        self.drag = nil
        drag.layer.lift(false, animated: false)
        drag.layer.removeFromSuperlayer()
        tileLayers[drag.tile.id] = nil
        rebuild(animated: false)
        place(animated: false)
    }

    // MARK: - VoiceOver

    private func updateAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        let pages = max(content.pages.count, 1)
        setAccessibilityLabel(String(localized: "Page \(content.page + 1) of \(pages)", bundle: AppLocale.bundle))
        guard content.pages.indices.contains(content.page) else {
            setAccessibilityChildren([])
            return
        }
        let elements = content.pages[content.page].enumerated().map { slot, tile -> NSAccessibilityElement in
            let element = TileElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(NSRect(x: grid.frame(ofSlot: slot).minX, y: bounds.height - grid.frame(ofSlot: slot).maxY,
                                                              width: grid.cellSize.width, height: grid.cellSize.height))
            switch tile {
            case .app(let app):
                element.setAccessibilityLabel(app.name)
            case .folder(let folder):
                element.setAccessibilityLabel(String(localized: "\(folder.name), folder, \(folder.apps.count) apps", bundle: AppLocale.bundle))
            }
            element.press = { [weak self] in self?.onActivate(tile) }
            return element
        }
        setAccessibilityChildren(elements)
    }
}

private final class TileElement: NSAccessibilityElement {
    var press: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}

/// One tile: its picture, its name, and the mark of the arrow keys or of a
/// tile dragged onto it.
final class TileLayer: CALayer {
    private let mark = CALayer()
    /// The plate a folder's small icons lie on, and what stands in for an
    /// icon that isn't ready. As large as the body of an app's icon, which
    /// leaves a margin in its picture.
    private let plate = CALayer()
    private let picture = CALayer()
    private let label = CATextLayer()
    private(set) var tile: LauncherModel.Tile?
    private var drawn: (id: LauncherLayout.ItemID, name: String, size: CGFloat, apps: [String])?

    var isChosen = false { didSet { updateMark() } }
    var isTarget = false { didSet { updateMark() } }

    override init() {
        super.init()
        mark.cornerCurve = .continuous
        mark.isHidden = true
        label.alignmentMode = .center
        label.truncationMode = .end
        label.isWrapped = false
        picture.contentsGravity = .resizeAspect
        plate.cornerCurve = .continuous
        plate.isHidden = true
        addSublayer(mark)
        addSublayer(plate)
        addSublayer(picture)
        addSublayer(label)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @MainActor
    func configure(_ tile: LauncherModel.Tile, grid: LauncherGrid, scale: CGFloat, appearance: NSAppearance,
                   icon: (String) -> CGImage?, appsInFolder: (Int) -> [LauncherApp]) {
        self.tile = tile
        let size = grid.iconSize
        let cell = grid.cellSize
        let block = size + LauncherGrid.labelHeight
        let top = max(0, (cell.height - block) / 2).rounded()
        picture.frame = CGRect(x: ((cell.width - size) / 2).rounded(), y: top, width: size, height: size)
        plate.frame = picture.frame.insetBy(dx: (size * 0.09).rounded(), dy: (size * 0.09).rounded())
        plate.cornerRadius = plate.frame.width * 0.225
        mark.frame = picture.frame.insetBy(dx: -10, dy: -8).union(CGRect(x: picture.frame.minX - 10, y: picture.frame.maxY, width: size + 20, height: 26))
        mark.cornerRadius = 16
        let fontSize: CGFloat = size >= 96 ? 13 : 12
        label.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        label.fontSize = fontSize
        label.contentsScale = scale
        label.frame = CGRect(x: 4, y: picture.frame.maxY + 6, width: cell.width - 8, height: fontSize + 5)
        label.string = tile.name
        setColors(for: appearance)
        setPicture(for: tile, icon: icon, appsInFolder: appsInFolder)
    }

    @MainActor
    func setColors(for appearance: NSAppearance) {
        appearance.performAsCurrentDrawingAppearance {
            label.foregroundColor = NSColor(Theme.text).cgColor
            mark.backgroundColor = NSColor(Theme.fill).withAlphaComponent(0.28).cgColor
            mark.borderColor = NSColor(Theme.fill).cgColor
        }
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // Light names on a dark blur need an edge to stand on a bright wallpaper.
        label.shadowOpacity = dark ? 0.6 : 0
        label.shadowRadius = 2
        label.shadowOffset = CGSize(width: 0, height: 1)
        label.shadowColor = NSColor.black.cgColor
        plate.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.10)).cgColor
    }

    /// An app shows its icon, or a soft shape until the icon is ready. A
    /// folder shows up to nine of its apps, small.
    @MainActor
    func setPicture(for tile: LauncherModel.Tile?, icon: (String) -> CGImage?, appsInFolder: (Int) -> [LauncherApp]) {
        guard let tile else { return }
        let size = picture.bounds.width
        switch tile {
        case .app(let app):
            picture.sublayers?.forEach { $0.removeFromSuperlayer() }
            picture.contents = icon(app.path)
            plate.isHidden = picture.contents != nil
            drawn = nil
        case .folder(let folder):
            picture.contents = nil
            plate.isHidden = false
            let apps = appsInFolder(folder.id).prefix(9).map(\.path)
            let ready = apps.filter { icon($0) != nil }
            if let drawn, drawn.id == tile.id, drawn.size == size, drawn.apps == ready, picture.sublayers?.count == apps.count { return }
            picture.sublayers?.forEach { $0.removeFromSuperlayer() }
            let inset = size * 0.17
            let small = (size - inset * 2) / 3
            for (index, path) in apps.enumerated() {
                let layer = CALayer()
                layer.frame = CGRect(x: inset + CGFloat(index % 3) * small, y: inset + CGFloat(index / 3) * small, width: small, height: small)
                    .insetBy(dx: small * 0.02, dy: small * 0.02)
                layer.contents = icon(path)
                layer.contentsGravity = .resizeAspect
                picture.addSublayer(layer)
            }
            drawn = (tile.id, tile.name, size, ready)
        }
    }

    private func updateMark() {
        mark.isHidden = !isChosen && !isTarget
        mark.borderWidth = isTarget ? 2 : 0
    }

    /// Picked up, a tile is a little larger and lets the page show through.
    func lift(_ lifted: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.15)
        transform = lifted ? CATransform3DMakeScale(1.12, 1.12, 1) : CATransform3DIdentity
        opacity = lifted ? 0.86 : 1
        CATransaction.commit()
    }
}
