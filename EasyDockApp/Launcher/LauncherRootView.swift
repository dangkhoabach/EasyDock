import AppKit
import EasyDockCore
import SwiftUI

/// Everything the grid's window shows: the blurred desktop, the search
/// field that always has the keys, the pages, the dots under them, and a
/// folder opening over them.
@MainActor
final class LauncherRootView: NSView, NSSearchFieldDelegate, NSTextFieldDelegate {
    /// What of the screen macOS keeps for the menu bar and the Dock.
    struct Chrome: Equatable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var left: CGFloat = 0
        var right: CGFloat = 0
    }

    let model: LauncherModel
    let grid = LauncherGridView()
    let search = NSSearchField()
    private let icons: IconThumbnails
    private let background = NSVisualEffectView()
    private let dots = PageDotsView()
    private var folder: FolderOverlay?
    private var question: NSView?
    private let nothing = NSTextField(labelWithString: "")
    var chrome = Chrome() { didSet { needsLayout = true } }

    init(model: LauncherModel, icons: IconThumbnails) {
        self.model = model
        self.icons = icons
        super.init(frame: .zero)
        wantsLayer = true

        background.material = .fullScreenUI
        background.blendingMode = .behindWindow
        background.state = .active
        addSubview(background)

        grid.icon = { [icons] in icons.image(for: $0) }
        grid.appsInFolder = { [model] in model.apps(inFolder: $0) }
        grid.onActivate = { [weak self] tile in self?.activate(tile) }
        grid.onBackgroundClick = { [model] in model.onClose() }
        grid.onShowPage = { [model] in model.showPage($0) }
        grid.onDrop = { [model] id, drop, page in model.drop(id, drop, onPage: page) }
        addSubview(grid)

        search.placeholderString = String(localized: "Search", bundle: AppLocale.bundle)
        search.controlSize = .large
        search.font = .systemFont(ofSize: 15)
        search.focusRingType = .none
        search.sendsWholeSearchString = false
        search.delegate = self
        search.setAccessibilityLabel(String(localized: "Search apps", bundle: AppLocale.bundle))
        addSubview(search)

        dots.onPick = { [model] in model.showPage($0) }
        addSubview(dots)

        nothing.stringValue = String(localized: "No matches.", bundle: AppLocale.bundle)
        nothing.font = .systemFont(ofSize: 17, weight: .medium)
        nothing.textColor = NSColor(Theme.muted)
        nothing.alignment = .center
        nothing.isHidden = true
        addSubview(nothing)
        sync(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    static let searchSize = CGSize(width: 260, height: 32)

    override func layout() {
        super.layout()
        background.frame = bounds
        let area = CGRect(x: chrome.left, y: 0, width: bounds.width - chrome.left - chrome.right, height: bounds.height)
        let searchTop = chrome.top + 24
        search.frame = CGRect(x: (area.midX - Self.searchSize.width / 2).rounded(), y: searchTop, width: Self.searchSize.width, height: Self.searchSize.height)
        grid.frame = area
        grid.insets = Self.insets(for: chrome)
        dots.frame = CGRect(x: area.minX, y: bounds.height - chrome.bottom - 44, width: area.width, height: 24)
        nothing.frame = CGRect(x: area.minX, y: grid.insets.top + 60, width: area.width, height: 24)
        folder?.frame = bounds
        if let question {
            let size = question.fittingSize
            // Where the dots are, which wait until it is answered: there
            // is no other room between the last row and the Dock.
            question.frame = CGRect(x: (area.midX - size.width / 2).rounded(), y: (dots.frame.midY - size.height / 2).rounded(),
                                    width: size.width, height: size.height)
        }
    }

    /// What the search field above and the dots and the Dock below take
    /// from the grid.
    static func insets(for chrome: Chrome) -> (top: CGFloat, bottom: CGFloat) {
        (chrome.top + 24 + searchSize.height + 18, chrome.bottom + 56)
    }

    /// The pages come towards the eye as the grid opens, and go back as it
    /// closes.
    func zoom(from: CGFloat, to: CGFloat, duration: CFTimeInterval) {
        guard let layer = grid.layer else { return }
        let middle = CGPoint(x: grid.bounds.midX, y: grid.bounds.midY)
        func scaled(_ scale: CGFloat) -> CATransform3D {
            var transform = CATransform3DMakeTranslation(middle.x, middle.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            return CATransform3DTranslate(transform, -middle.x, -middle.y, 0)
        }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = scaled(from)
        animation.toValue = scaled(to)
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = to == 1
        layer.add(animation, forKey: "zoom")
    }

    // MARK: - Following the model

    /// Shows what the model now holds.
    func sync(animated: Bool) {
        if search.stringValue != model.searchText, (search.currentEditor() as? NSTextView)?.hasMarkedText() != true { search.stringValue = model.searchText }
        var content = LauncherGridView.Content(columns: model.columns, rows: model.rows)
        if model.isSearching {
            content.pages = [model.shownTiles]
            content.page = 0
            content.selection = model.selection
            content.rearranges = false
        } else {
            content.pages = (0..<model.pageCount).map { model.tiles(onPage: $0) }
            content.page = model.page
            content.selection = model.openFolder == nil ? model.selection : nil
        }
        grid.show(content, animated: animated)
        dots.show(count: model.isSearching ? 0 : model.pageCount, current: model.page)
        dots.isHidden = question != nil
        nothing.isHidden = !(model.isSearching && model.shownTiles.isEmpty)
        // An open folder has the screen to itself, as it had in macOS.
        let behind: CGFloat = model.openFolder != nil && !model.isSearching ? 0 : 1
        if grid.alphaValue != behind {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? 0.2 : 0
                grid.animator().alphaValue = behind
                dots.animator().alphaValue = behind
            }
        }

        if let id = model.openFolder, !model.isSearching {
            if folder?.folderID != id {
                folder?.removeFromSuperview()
                let overlay = FolderOverlay(folderID: id, root: self)
                // Over the pages, under the question if one is being asked.
                if let question {
                    addSubview(overlay, positioned: .below, relativeTo: question)
                } else {
                    addSubview(overlay)
                }
                overlay.frame = bounds
                folder = overlay
                overlay.sync(animated: false)
                overlay.appear(from: grid.iconFrame(of: .folder(id)).map { grid.convert($0, to: self) }, animated: animated)
            } else {
                folder?.sync(animated: animated)
            }
        } else if let overlay = folder, !overlay.keepsUntilDragEnds {
            folder = nil
            overlay.disappear(animated: animated)
        }
    }

    /// A folder that stayed, unseen, for the rest of a drag out of it.
    fileprivate func folderDragEnded(_ overlay: FolderOverlay) {
        overlay.removeFromSuperview()
        if folder === overlay { folder = nil }
        sync(animated: true)
    }

    /// The grid of the folder that is open; nil when none is.
    var folderGrid: LauncherGridView? { folder?.keepsUntilDragEnds == false ? folder?.grid : nil }

    func refreshIcons() {
        grid.refreshIcons()
        folder?.grid.refreshIcons()
    }

    private func activate(_ tile: LauncherModel.Tile) {
        model.activate(tile)
    }

    /// The keys go back to the search field: after a folder is named.
    func focusSearch() {
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectedRange = NSRange(location: search.stringValue.count, length: 0)
    }

    func cancelDrags() {
        grid.cancelDrag()
        folder?.grid.cancelDrag()
    }

    // MARK: - Keys

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === search else { return }
        model.searchText = search.stringValue
    }

    /// Typing goes to the search field; the keys that move go to the grid.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === search else { return false }
        switch selector {
        case #selector(NSResponder.moveLeft(_:)): model.moveSelection(right: -1, down: 0)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.insertTab(_:)): model.moveSelection(right: 1, down: 0)
        case #selector(NSResponder.insertBacktab(_:)): model.moveSelection(right: -1, down: 0)
        case #selector(NSResponder.moveUp(_:)): model.moveSelection(right: 0, down: -1)
        case #selector(NSResponder.moveDown(_:)): model.moveSelection(right: 0, down: 1)
        case #selector(NSResponder.insertNewline(_:)): model.activateSelection()
        case #selector(NSResponder.cancelOperation(_:)):
            if grid.isDragging || folder?.grid.isDragging == true {
                cancelDrags()
            } else {
                model.escape()
            }
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)): model.turnPage(by: -1)
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)): model.turnPage(by: 1)
        default: return false
        }
        return true
    }

    // MARK: - The question about the old arrangement

    /// Asked once, in the window: an alert would take the keys and with
    /// them close the grid.
    func ask(_ text: String, yes: String, no: String, answer: @escaping (Bool) -> Void) {
        question?.removeFromSuperview()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        let accept = NSButton(title: yes, target: nil, action: nil)
        let decline = NSButton(title: no, target: nil, action: nil)
        accept.bezelStyle = .rounded
        decline.bezelStyle = .rounded
        accept.keyEquivalent = ""
        let stack = NSStackView(views: [label, decline, accept])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 12)
        let box = NSVisualEffectView()
        box.material = .popover
        box.blendingMode = .withinWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 14
        box.layer?.cornerCurve = .continuous
        box.layer?.masksToBounds = true
        box.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor), stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor), stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        let handler = QuestionHandler { [weak self, weak box] accepted in
            box?.removeFromSuperview()
            self?.question = nil
            self?.dots.isHidden = false
            answer(accepted)
        }
        accept.target = handler
        accept.action = #selector(QuestionHandler.accept)
        decline.target = handler
        decline.action = #selector(QuestionHandler.decline)
        objc_setAssociatedObject(box, &QuestionHandler.key, handler, .OBJC_ASSOCIATION_RETAIN)
        addSubview(box)
        question = box
        dots.isHidden = true
        needsLayout = true
    }

    var isAsking: Bool { question != nil }
}

private final class QuestionHandler: NSObject {
    nonisolated(unsafe) static var key = 0
    private let answer: (Bool) -> Void

    init(answer: @escaping (Bool) -> Void) {
        self.answer = answer
    }

    @objc func accept() { answer(true) }
    @objc func decline() { answer(false) }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The dots under the pages: one for each, the page shown brighter. A click
/// on one goes to its page.
@MainActor
final class PageDotsView: NSView {
    var onPick: (Int) -> Void = { _ in }
    private var count = 0
    private var current = 0
    private static let dot: CGFloat = 8
    private static let gap: CGFloat = 14

    override var isFlipped: Bool { true }

    func show(count: Int, current: Int) {
        guard count != self.count || current != self.current else { return }
        self.count = count
        self.current = current
        needsDisplay = true
        setAccessibilityElement(count > 1)
        setAccessibilityRole(.pageRole)
        setAccessibilityLabel(String(localized: "Page \(current + 1) of \(max(count, 1))", bundle: AppLocale.bundle))
    }

    private func frame(ofDot index: Int) -> CGRect {
        let width = CGFloat(count) * Self.dot + CGFloat(count - 1) * Self.gap
        return CGRect(x: bounds.midX - width / 2 + CGFloat(index) * (Self.dot + Self.gap), y: bounds.midY - Self.dot / 2, width: Self.dot, height: Self.dot)
    }

    override func draw(_ dirtyRect: NSRect) {
        // One page needs no dots.
        guard count > 1 else { return }
        for index in 0..<count {
            NSColor(Theme.text).withAlphaComponent(index == current ? 0.9 : 0.3).setFill()
            NSBezierPath(ovalIn: frame(ofDot: index)).fill()
        }
    }

    private func dot(at point: CGPoint) -> Int? {
        guard count > 1 else { return nil }
        return (0..<count).first { frame(ofDot: $0).insetBy(dx: -Self.gap / 2, dy: -8).contains(point) }
    }

    /// Only the dots take the pointer. Beside them a press goes to what is
    /// underneath, so the page can be dragged from there too.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, dot(at: convert(point, from: superview)) != nil else { return nil }
        return super.hitTest(point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let index = dot(at: convert(event.locationInWindow, from: nil)) else { return }
        onPick(index)
    }
}

/// A folder open over the pages: its name, which a click lets the user
/// change, and its apps, a page of them at a time. A click beside it closes
/// it; an app dragged out of its frame goes back to the pages.
@MainActor
private final class FolderOverlay: NSView, NSTextFieldDelegate {
    let folderID: Int
    let grid = LauncherGridView()
    private unowned let root: LauncherRootView
    private let frameView = FlippedView()
    private let title = NSTextField()
    private let dots = PageDotsView()
    /// The view stays in the window until a drag that left it has ended:
    /// the mouse events of that drag still arrive here.
    private(set) var keepsUntilDragEnds = false

    init(folderID: Int, root: LauncherRootView) {
        self.folderID = folderID
        self.root = root
        super.init(frame: .zero)
        wantsLayer = true

        // A plate over the blurred desktop, as a folder's tile is: the
        // pages behind are out of view while a folder is open.
        frameView.wantsLayer = true
        frameView.layer?.cornerRadius = 30
        frameView.layer?.cornerCurve = .continuous
        frameView.layer?.masksToBounds = true
        addSubview(frameView)
        tint()

        let model = root.model
        grid.fills = true
        grid.groups = false
        grid.icon = root.grid.icon
        grid.onActivate = { [model] in model.activate($0) }
        grid.onShowPage = { [model] in model.showPage($0) }
        grid.onDrop = { [model] id, drop, _ in
            guard case .app(let path) = id else { return }
            switch drop {
            case .at(let slot), .onto(let slot): model.dropInFolder(path, at: slot)
            }
        }
        grid.onDragOut = { [weak self] tile, event in self?.handOver(tile, event: event) }
        grid.onHandedDragEnded = { [weak self] in
            guard let self else { return }
            self.root.folderDragEnded(self)
        }
        frameView.addSubview(grid)
        frameView.addSubview(dots)
        dots.onPick = { [model] in model.showPage($0) }

        title.isBordered = false
        title.drawsBackground = false
        title.focusRingType = .none
        title.alignment = .center
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        title.textColor = NSColor(Theme.text)
        title.lineBreakMode = .byTruncatingTail
        title.delegate = self
        title.setAccessibilityLabel(String(localized: "Folder name", bundle: AppLocale.bundle))
        addSubview(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func tint() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        frameView.layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.42)).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tint()
    }

    func sync(animated: Bool) {
        let model = root.model
        guard let folder = model.layout.folder(folderID) else { return }
        if title.currentEditor() == nil { title.stringValue = folder.name }
        let pages = model.folderPages
        var content = LauncherGridView.Content(columns: model.shownColumns, rows: shownRows(pages))
        content.pages = pages
        content.page = model.folderPage
        content.selection = model.selection
        grid.show(content, animated: animated)
        dots.show(count: pages.count, current: model.folderPage)
        needsLayout = true
    }

    private func shownRows(_ pages: [[LauncherModel.Tile]]) -> Int {
        let most = pages.map(\.count).max() ?? 1
        let columns = root.model.shownColumns
        return min(root.model.rows, max(1, (most + columns - 1) / columns))
    }

    override func layout() {
        super.layout()
        let cell = root.grid.grid.cellSize
        let content = grid.content
        let hasDots = root.model.folderPages.count > 1
        let size = CGSize(width: CGFloat(content.columns) * cell.width + 40, height: CGFloat(content.rows) * cell.height + 36 + (hasDots ? 22 : 0))
        let origin = CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: max(110, ((bounds.height - size.height) / 2).rounded()))
        frameView.frame = CGRect(origin: origin, size: size)
        grid.frame = CGRect(x: 20, y: 18, width: size.width - 40, height: CGFloat(content.rows) * cell.height)
        dots.frame = CGRect(x: 0, y: size.height - 30, width: size.width, height: 22)
        dots.isHidden = !hasDots
        title.frame = CGRect(x: origin.x + 20, y: origin.y - 46, width: size.width - 40, height: 32)
    }

    // MARK: - Opening and closing

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Out of the folder's icon, or only fading in when motion is reduced.
    func appear(from icon: CGRect?, animated: Bool) {
        guard animated else { return }
        layoutSubtreeIfNeeded()
        alphaValue = 0
        if let icon, !reduceMotion, let layer = frameView.layer {
            let end = frameView.frame
            let scale = max(0.1, icon.width / end.width)
            // From where the folder's tile is, at its size, about the
            // frame's middle: the layer's own anchor is its corner.
            var start = CATransform3DMakeTranslation(icon.midX - end.midX + end.width / 2, icon.midY - end.midY + end.height / 2, 0)
            start = CATransform3DScale(start, scale, scale, 1)
            start = CATransform3DTranslate(start, -end.width / 2, -end.height / 2, 0)
            let animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = start
            animation.toValue = CATransform3DIdentity
            animation.duration = 0.26
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            layer.add(animation, forKey: "open")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            animator().alphaValue = 1
        }
    }

    func disappear(animated: Bool) {
        guard animated else {
            removeFromSuperview()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        })
    }

    // MARK: - Pointer

    override func mouseDown(with event: NSEvent) {
        // Beside the folder: it closes. The frame and the name take their own clicks.
        endNaming()
        root.model.closeFolder()
    }

    /// An app dragged out: the folder closes and the pages take the app.
    private func handOver(_ tile: LauncherModel.Tile, event: NSEvent) -> LauncherGridView? {
        keepsUntilDragEnds = true
        alphaValue = 0
        root.model.closeFolder()
        root.grid.adopt(tile, event: event)
        return root.grid
    }

    // MARK: - The name

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // A click on the name starts changing it.
        if hit === title, title.currentEditor() == nil {
            title.isEditable = true
        }
        return hit
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        root.model.renameFolder(folderID, to: title.stringValue)
        title.isEditable = false
        if let name = root.model.layout.folder(folderID)?.name { title.stringValue = name }
        root.focusSearch()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            // Esc leaves the name as it was.
            title.abortEditing()
            title.isEditable = false
            if let name = root.model.layout.folder(folderID)?.name { title.stringValue = name }
            root.focusSearch()
            return true
        }
        return false
    }

    private func endNaming() {
        if title.currentEditor() != nil { window?.makeFirstResponder(root.search) }
    }
}
