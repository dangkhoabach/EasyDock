import AppKit

/// The grid's window: the whole of one screen, without a frame. It takes the
/// keys without bringing EasyDock to the front, so the app that was in
/// front is still in front when the grid closes.
final class LauncherPanel: NSPanel {
    /// Where the window lies among those of macOS.
    enum Layering: String {
        /// Under the Dock, which stays in view and in use, with a strip of
        /// its own over the menu bar: as the grid of macOS 15 had it.
        case belowDock
        /// Over the Dock and the menu bar.
        case overEverything
    }

    /// Covers the menu bar when the window itself lies under it.
    private(set) var menuBarCover: NSPanel?
    var onClickOutside: () -> Void = {}

    init(screen: NSScreen, layering: Layering) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        let dock = Int(CGWindowLevelForKey(.dockWindow))
        switch layering {
        case .belowDock: level = NSWindow.Level(rawValue: dock - 1)
        case .overEverything: level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        }
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        isMovable = false
        setFrame(screen.frame, display: false)

        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        if layering == .belowDock, menuBar > 0 {
            let frame = NSRect(x: screen.frame.minX, y: screen.frame.maxY - menuBar, width: screen.frame.width, height: menuBar)
            let cover = MenuBarCover(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            cover.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
            cover.collectionBehavior = collectionBehavior
            cover.hidesOnDeactivate = false
            cover.isReleasedWhenClosed = false
            cover.backgroundColor = .clear
            cover.isOpaque = false
            cover.hasShadow = false
            cover.animationBehavior = .none
            let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
            blur.material = .fullScreenUI
            blur.blendingMode = .behindWindow
            blur.state = .active
            cover.contentView = blur
            cover.onClick = { [weak self] in self?.onClickOutside() }
            menuBarCover = cover
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func showAll() {
        menuBarCover?.orderFrontRegardless()
        orderFrontRegardless()
        makeKey()
    }

    func hideAll() {
        menuBarCover?.orderOut(nil)
        orderOut(nil)
    }

    func setAlpha(_ alpha: CGFloat, animated: Bool) {
        if animated {
            animator().alphaValue = alpha
            menuBarCover?.animator().alphaValue = alpha
        } else {
            alphaValue = alpha
            menuBarCover?.alphaValue = alpha
        }
    }
}

/// A click on the strip over the menu bar closes the grid, as a click on
/// any other empty part of it does.
private final class MenuBarCover: NSPanel {
    var onClick: () -> Void = {}

    override var canBecomeKey: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }
}
