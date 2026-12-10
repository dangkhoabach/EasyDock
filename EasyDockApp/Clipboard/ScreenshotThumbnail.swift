import AppKit
import os

/// EasyDock's own thumbnail of a new screenshot, for when macOS's is turned
/// off so the file is written, and copied, at once. It shows for a few
/// seconds in the corner of the screen with the pointer, longer while the
/// pointer is on it. A click opens the screenshot, a drag takes the file
/// into another app, a swipe to the right puts it away.
@MainActor
final class ScreenshotThumbnail {
    static let shared = ScreenshotThumbnail()

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    /// Counts the shows, so the end of an earlier hide doesn't take away a
    /// thumbnail shown since.
    private var shown = 0
    private let log = Logger(subsystem: "com.dangkhoabach.easydock", category: "clipboard")

    private static let largest = CGSize(width: 200, height: 140)
    private static let margin: CGFloat = 16
    private static let slide: CGFloat = 40

    private init() {}

    /// A newer screenshot takes the place of the one showing.
    func show(_ url: URL, image: NSImage) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let scale = min(Self.largest.width / max(image.size.width, 1), Self.largest.height / max(image.size.height, 1), 1)
        let size = CGSize(width: max(image.size.width * scale, 40), height: max(image.size.height * scale, 40))
        let frame = CGRect(
            x: screen.visibleFrame.maxX - size.width - Self.margin,
            y: screen.visibleFrame.minY + Self.margin,
            width: size.width, height: size.height
        )

        panel?.orderOut(nil)
        let panel = makePanel(frame: frame)
        panel.contentView = ThumbnailView(url: url, image: image, size: size)
        self.panel = panel
        shown += 1

        panel.alphaValue = 0
        panel.setFrame(frame.offsetBy(dx: Self.slide, dy: 0), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
        hideLater()
        log.info("thumbnail shown")
    }

    /// Slides out to the right.
    func hide() {
        hideTask?.cancel()
        guard let panel else { return }
        let showing = shown
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().setFrame(panel.frame.offsetBy(dx: Self.slide, dy: 0), display: true)
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                guard ScreenshotThumbnail.shared.shown == showing else { return }
                panel.orderOut(nil)
                ScreenshotThumbnail.shared.panel = nil
            }
        }
    }

    func hideLater() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            hide()
        }
    }

    /// Stays while the pointer is on it.
    func keep() {
        hideTask?.cancel()
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}

/// The picture, with the click, the drag and the swipe.
private final class ThumbnailView: NSView, NSDraggingSource {
    private let url: URL
    private let image: NSImage
    private var mouseDownAt: CGPoint?
    private var isDragging = false
    private var swiped: CGFloat = 0

    init(url: URL, image: NSImage, size: CGSize) {
        self.url = url
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor
        let picture = NSImageView(frame: bounds)
        picture.image = image
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "Screenshot", bundle: AppLocale.bundle))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The picture view would take the clicks otherwise.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) { ScreenshotThumbnail.shared.keep() }
    override func mouseExited(with event: NSEvent) { if !isDragging { ScreenshotThumbnail.shared.hideLater() } }

    override func mouseDown(with event: NSEvent) {
        mouseDownAt = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownAt, !isDragging,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4
        else { return }
        isDragging = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
        window?.alphaValue = 0
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownAt = nil }
        guard mouseDownAt != nil, !isDragging else { return }
        NSWorkspace.shared.open(url)
        ScreenshotThumbnail.shared.hide()
    }

    /// Two fingers to the right, whichever way the scrolling is set.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        if event.phase == .began { swiped = 0 }
        swiped += event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        if swiped > 30 {
            swiped = -.infinity
            ScreenshotThumbnail.shared.hide()
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    /// Dropped somewhere: done. Dropped nowhere: back in its corner.
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        mouseDownAt = nil
        if operation.isEmpty {
            window?.alphaValue = 1
            ScreenshotThumbnail.shared.hideLater()
        } else {
            ScreenshotThumbnail.shared.hide()
        }
    }
}
