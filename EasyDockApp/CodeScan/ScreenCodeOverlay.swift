import AppKit
import EasyDockCore
import Observation
import SwiftUI

/// The codes found on screen, shown where they are: one panel over each
/// display with a frame and a number on every code, and the result of the
/// chosen one next to it. With one code its result shows at once; with none,
/// dragging around a code reads that area enlarged.
///
/// The panels don't activate EasyDock, so the app in front stays in front.
@MainActor
@Observable
final class ScreenCodeOverlay {
    static let shared = ScreenCodeOverlay()

    struct Mark: Hashable {
        let shot: Int
        let code: Int
    }

    private(set) var shots: [ScreenShot] = []
    /// Every code, numbered in this order: display by display, top to bottom.
    private(set) var marks: [Mark] = []
    private(set) var selected: (mark: Mark, result: ScanResult)?
    /// The display the hint shows on: the one under the pointer.
    private(set) var hintShot = 0
    private(set) var isReadingArea = false
    private(set) var areaHadNoCode = false
    @ObservationIgnored private var panels: [OverlayPanel] = []

    var isShown: Bool { !panels.isEmpty }

    func show(_ shots: [ScreenShot]) {
        close()
        self.shots = shots
        numberCodes()
        let mouse = NSEvent.mouseLocation
        hintShot = shots.firstIndex { $0.frame.contains(mouse) } ?? 0
        panels = shots.indices.map { index in
            let panel = OverlayPanel(frame: shots[index].frame, rootView: OverlayRoot(index: index))
            panel.onKey = { [weak self] event in self?.key(event) ?? false }
            panel.onEscape = { [weak self] in self?.clickedOutside() }
            panel.orderFrontRegardless()
            return panel
        }
        panels[hintShot].makeKey()
        if marks.count == 1 { select(marks[0]) }
    }

    func close() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        shots = []
        marks = []
        selected = nil
        areaHadNoCode = false
    }

    func select(_ mark: Mark) {
        let result = ScanResult(shots[mark.shot].codes[mark.code])
        CodeScanController.shared.remember([result.code])
        selected = (mark, result)
        areaHadNoCode = false
    }

    /// A click away from the codes: closes the result first when there are
    /// other codes to pick, otherwise everything.
    func clickedOutside() {
        if selected != nil, marks.count > 1 { selected = nil } else { close() }
    }

    /// A number picks that code; Esc goes to `clickedOutside`.
    func key(_ event: NSEvent) -> Bool {
        if let digit = event.charactersIgnoringModifiers.flatMap(Int.init), digit >= 1, digit <= marks.count {
            select(marks[digit - 1])
            return true
        }
        return false
    }

    /// Reads a dragged area of one display (points, from its top left).
    func readArea(_ area: CGRect, on index: Int) {
        guard shots.indices.contains(index) else { return }
        let shot = shots[index]
        let pixels = CGRect(x: area.minX * shot.scale, y: area.minY * shot.scale,
                            width: area.width * shot.scale, height: area.height * shot.scale)
        isReadingArea = true
        Task {
            let found = await Task.detached { CodeReader.read(shot.image, in: pixels) }.value
            isReadingArea = false
            guard isShown, shots.indices.contains(index) else { return }
            let new = found.filter { code in !shots[index].codes.contains { $0.payload == code.payload } }
            guard let first = found.first else {
                areaHadNoCode = true
                return
            }
            shots[index].codes += new
            numberCodes()
            let target = shots[index].codes.firstIndex { $0.payload == first.payload } ?? 0
            select(Mark(shot: index, code: target))
        }
    }

    /// In reading order on each display.
    private func numberCodes() {
        marks = shots.indices.flatMap { shot in
            CodeReader.readingOrder(shots[shot].codes).map { Mark(shot: shot, code: $0) }
        }
    }
}

/// A borderless panel over a whole display, above full-screen apps, that
/// takes the keyboard without activating EasyDock.
final class OverlayPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    var onEscape: (() -> Void)?

    init<Content: View>(frame: CGRect, rootView: Content) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: rootView)
        hosting.safeAreaRegions = []
        contentView = hosting
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private struct OverlayRoot: View {
    let index: Int
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        OverlayView(index: index)
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
    }
}

private struct OverlayView: View {
    let index: Int
    private let overlay = ScreenCodeOverlay.shared
    @State private var dragStart: CGPoint?
    @State private var dragEnd: CGPoint?

    private var shot: ScreenShot? { overlay.shots.indices.contains(index) ? overlay.shots[index] : nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(overlay.selected != nil && overlay.marks.count == 1 ? 0.12 : 0.3)
                .contentShape(Rectangle())
                .gesture(background)
            if let shot {
                ForEach(Array(overlay.marks.enumerated()), id: \.element) { number, mark in
                    if mark.shot == index {
                        outline(rect(shot.codes[mark.code].bounds, shot), number: number + 1,
                                chosen: overlay.selected?.mark == mark)
                            .onTapGesture { overlay.select(mark) }
                    }
                }
                if let area = dragArea {
                    Rectangle().fill(Color.white.opacity(0.08))
                        .overlay(Rectangle().strokeBorder(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                        .frame(width: area.width, height: area.height)
                        .offset(x: area.minX, y: area.minY)
                        .allowsHitTesting(false)
                }
                if let selected = overlay.selected, selected.mark.shot == index {
                    BesideLayout(anchor: rect(shot.codes[selected.mark.code].bounds, shot)) {
                        CodeCard(result: selected.result) { overlay.close() }
                            .id(selected.result.id)
                    }
                }
                if index == overlay.hintShot, let hint {
                    VStack {
                        Text(hint)
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 40)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var hint: LocalizedStringKey? {
        if overlay.isReadingArea { return "Reading…" }
        if overlay.areaHadNoCode { return "No code in that area. Drag around the whole code, or press Esc." }
        if overlay.marks.isEmpty { return "No code found on screen. Drag around a code to read it, or press Esc." }
        if overlay.selected == nil { return "Click a code or press its number. Drag to read another area. Esc closes." }
        return nil
    }

    /// A short click goes to `clickedOutside`; a drag reads the area.
    private var background: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                dragStart = value.startLocation
                dragEnd = value.location
            }
            .onEnded { value in
                defer { (dragStart, dragEnd) = (nil, nil) }
                let area = CGRect(from: value.startLocation, to: value.location)
                if area.width < 8 && area.height < 8 { overlay.clickedOutside() } else { overlay.readArea(area, on: index) }
            }
    }

    private var dragArea: CGRect? {
        guard let dragStart, let dragEnd else { return nil }
        let area = CGRect(from: dragStart, to: dragEnd)
        return area.width < 8 && area.height < 8 ? nil : area
    }

    private func rect(_ pixels: CGRect, _ shot: ScreenShot) -> CGRect {
        CGRect(x: pixels.minX / shot.scale, y: pixels.minY / shot.scale, width: pixels.width / shot.scale, height: pixels.height / shot.scale)
    }

    private func outline(_ rect: CGRect, number: Int, chosen: Bool) -> some View {
        let frame = rect.insetBy(dx: -6, dy: -6)
        return RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.accentColor, lineWidth: chosen ? 4 : 3)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white, lineWidth: chosen ? 7 : 5))
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                if overlay.marks.count > 1 {
                    Text(verbatim: "\(number)")
                        .font(.callout.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 24, minHeight: 24)
                        .background(Color.accentColor, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                        .offset(x: -12, y: -12)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// Places its one view beside `anchor`: to the right, else to the left,
/// else below or above, kept inside the display.
private struct BesideLayout: Layout {
    let anchor: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let size = card.sizeThatFits(.unspecified)
        let gap: CGFloat = 18, margin: CGFloat = 12
        var x = anchor.maxX + gap
        var y = anchor.midY - size.height / 2
        if x + size.width > bounds.width - margin {
            x = anchor.minX - gap - size.width
        }
        if x < margin {
            x = anchor.midX - size.width / 2
            y = anchor.maxY + gap + size.height <= bounds.height - margin ? anchor.maxY + gap : anchor.minY - gap - size.height
        }
        x = min(max(x, margin), bounds.width - size.width - margin)
        y = min(max(y, margin), bounds.height - size.height - margin)
        card.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
    }
}

private extension CGRect {
    init(from start: CGPoint, to end: CGPoint) {
        self.init(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}
