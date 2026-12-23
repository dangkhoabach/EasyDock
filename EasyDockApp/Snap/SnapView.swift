import EasyDockCore
import SwiftUI

/// The Window Snapping tab: the positions as pictures with the chosen one
/// previewed beside them, dragging to the screen edges and the zones, custom
/// sizes, layouts and the apps left alone.
struct SnapView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    private let controller = SnapController.shared
    private let permissions = Permissions.shared
    @State private var macTilingOn = MacTiling.edgeDragIsOn()
    @State private var selected: SnapAction = .leftHalf
    /// The preview goes above the tiles when it can't fit beside them.
    @State private var isNarrow = false
    /// A scroll bar that is always there, as with a mouse, sits right against
    /// the preview; one that comes and goes lies over the margin of the tiles.
    @State private var hasFixedScrollBar = NSScroller.preferredScrollerStyle == .legacy

    private var settings: AppSettings { viewModel.settings }

    var body: some View {
        let layout = isNarrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        layout {
            if isNarrow { inspector.padding(.horizontal, 20) }
            positions
            if !isNarrow {
                inspector.frame(width: 312).padding(.leading, hasFixedScrollBar ? 19 : 0).padding(.trailing, 22).padding(.top, 10)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 820 } action: { isNarrow = $0 }
        .page("Window Snapping")
        .toolbar {
            ToolbarGap()
            if #available(macOS 26, *) {
                ToolbarItem(placement: .primaryAction) { snapToggle }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { snapToggle }
            }
        }
        .onAppear {
            viewModel.loadIfNeeded()
            macTilingOn = MacTiling.edgeDragIsOn()
        }
        // The setting is changed in System Settings, while EasyDock is behind it.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            macTilingOn = MacTiling.edgeDragIsOn()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            hasFixedScrollBar = NSScroller.preferredScrollerStyle == .legacy
        }
    }

    private var snapToggle: some View {
        // A toolbar drops a toggle's own label.
        HStack(spacing: 8) {
            Text("Snap windows with shortcuts").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            Toggle("Snap windows with shortcuts", isOn: $viewModel.settings.snapEnabled)
                .labelsHidden()
                .controlSize(.small)
        }
        .fixedSize()
    }

    private var inspector: some View {
        SnapInspector(action: selected, gap: settings.snapGap, isCompact: isNarrow)
            .disabled(!settings.snapEnabled)
            .opacity(settings.snapEnabled ? 1 : 0.55)
    }

    /// The tiles straight on the page, then the options in a form as tall as
    /// it needs, so both scroll as one.
    private var positions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if settings.snapEnabled && !permissions.accessibility {
                    NoticeRow("This needs the Accessibility permission.") { permissions.requestAccessibility() }
                        .padding(14)
                        .cardSurface()
                }
                Group {
                    ForEach(SnapAction.Group.allCases, id: \.self) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                                .padding(.leading, 8)
                                .accessibilityAddTraits(.isHeader)
                            SnapTileGrid(group: group, selected: $selected)
                        }
                    }
                }
                .disabled(!settings.snapEnabled)
                .opacity(settings.snapEnabled ? 1 : 0.55)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            options
        }
    }

    private var options: some View {
        Form {
            Group {
                Section {
                    Toggle("Press a half or a quarter again for two thirds, then one third", isOn: $viewModel.settings.snapCycleSizes)
                    LabeledContent("Gap between windows") {
                        HStack {
                            Text(verbatim: "\(settings.snapGap) pt").monospacedDigit().foregroundStyle(Theme.muted)
                            Stepper("Gap between windows", value: $viewModel.settings.snapGap, in: 0...30, step: 2).labelsHidden()
                        }
                    }
                } header: {
                    Text("Options")
                }

                Section {
                    Toggle("Drop a window at a screen edge to snap it", isOn: $viewModel.settings.snapDragEnabled)
                    Toggle("A snapped window dragged away gets its size back", isOn: $viewModel.settings.snapRestoreOnDrag)
                        .disabled(!settings.snapDragEnabled)
                    if settings.snapDragEnabled && macTilingOn {
                        NoticeRow("macOS also tiles windows dropped at the screen edges, so a window would be placed twice. Turn off “Drag windows to screen edges to tile” and “Drag windows to menu bar to fill screen” in Desktop & Dock.",
                                  button: "Open Desktop & Dock…") { MacTiling.openSettings() }
                    }
                    SnapZonesEditor(zones: $viewModel.settings.snapZones, sizes: controller.sizes)
                        .disabled(!settings.snapDragEnabled)
                } header: {
                    Text("Drag to Screen Edges")
                }

                CustomSizesSection()
                LayoutsSection()

                Section {
                    ExcludedAppsList(bundleIDs: $viewModel.settings.snapExcludedApps)
                    Text("Shortcuts and dragging leave their windows where they are. Layouts still arrange them.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                } header: {
                    Text("Apps Left Alone")
                }
            }
            .disabled(!settings.snapEnabled)
        }
        .cardForm(scrolls: false)
    }
}

extension SnapAction.Group {
    var title: LocalizedStringKey {
        switch self {
        case .halves: "Halves"
        case .quarters: "Quarters"
        case .thirds: "Thirds"
        case .sixths: "Sixths"
        case .maximize: "Fill, Center and Restore"
        case .size: "Size"
        case .move: "Move"
        case .display: "Displays"
        }
    }
}

/// A small screen with the part an action covers filled in, or a symbol for
/// an action that depends on the window.
struct SnapAreaIcon: View {
    let unit: UnitRect?
    let symbol: String
    var size = CGSize(width: 26, height: 17)
    /// In the full accent rather than the quieter one of the tiles at rest.
    var isStrong = true

    init(action: SnapAction, size: CGSize, isStrong: Bool) {
        self.size = size
        self.isStrong = isStrong
        unit = SnapGeometry.unitRect(for: action)
        symbol = switch action {
        case .maximizeHeight: "arrow.up.and.down"
        case .center: "dot.square"
        case .larger: "arrow.up.left.and.arrow.down.right"
        case .smaller: "arrow.down.right.and.arrow.up.left"
        case .moveLeft: "arrow.left.to.line"
        case .moveRight: "arrow.right.to.line"
        case .moveUp: "arrow.up.to.line"
        case .moveDown: "arrow.down.to.line"
        case .nextDisplay: "arrow.right.square"
        case .previousDisplay: "arrow.left.square"
        default: "arrow.uturn.backward"
        }
    }

    init(unit: UnitRect?, symbol: String = "exclamationmark.triangle") {
        self.unit = unit
        self.symbol = symbol
    }

    var body: some View {
        let isSmall = size.height < 24
        let inset: CGFloat = isSmall ? 2 : 3
        RoundedRectangle(cornerRadius: isSmall ? 3 : 7, style: .continuous)
            .fill(Theme.well)
            .strokeBorder(Theme.muted.opacity(0.4))
            .overlay(alignment: .topLeading) {
                if let unit {
                    let inner = CGSize(width: size.width - inset * 2, height: size.height - inset * 2)
                    RoundedRectangle(cornerRadius: isSmall ? 1.5 : 4, style: .continuous)
                        .fill(Theme.fill.opacity(isStrong ? 1 : 0.6))
                        .frame(width: max(2, (unit.x1 - unit.x0) * inner.width), height: max(2, (unit.y1 - unit.y0) * inner.height))
                        .offset(x: inset + unit.x0 * inner.width, y: inset + unit.y0 * inner.height)
                }
            }
            .overlay {
                if unit == nil {
                    Image(systemName: symbol)
                        .font(.system(size: size.height * 0.46, weight: .medium))
                        .foregroundStyle(isStrong ? Theme.accent : Theme.muted)
                }
            }
            .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

// MARK: - Zones

/// A screen with its ten zones: click one, then choose what it does. The
/// part of the screen it gives is shown inside.
struct SnapZonesEditor: View {
    @Binding var zones: [SnapZone: SnapTarget]
    let sizes: [CustomSnapSize]
    @State private var selected: SnapZone = .left

    /// The actions that make sense for a dropped window.
    private static let actions = SnapAction.allCases.filter {
        SnapGeometry.unitRect(for: $0) != nil || $0 == .maximizeHeight || $0 == .center
    }

    private func unit(of target: SnapTarget?) -> UnitRect? {
        switch target {
        case .action(let action): SnapGeometry.unitRect(for: action)
        case .custom(let id): sizes.first { $0.id == id }?.unitRect
        case nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            screen
                .frame(width: 320, height: 200)
                .frame(maxWidth: .infinity)
            LabeledContent {
                Picker(selection: Binding(get: { zones[selected] }, set: { zones[selected] = $0 })) {
                    Text("Nothing").tag(SnapTarget?.none)
                    Divider()
                    ForEach(Self.actions, id: \.self) { action in
                        Text(verbatim: action.title).tag(SnapTarget?.some(.action(action)))
                    }
                    if !sizes.isEmpty {
                        Divider()
                        ForEach(sizes) { size in
                            Text(verbatim: size.name).tag(SnapTarget?.some(.custom(size.id)))
                        }
                    }
                } label: {
                    EmptyView()
                }
                .labelsHidden()
                .frame(maxWidth: 240, alignment: .trailing)
            } label: {
                Text(selected.title)
            }
            Text("Click a zone on the screen above to choose what a window dropped there does. A zone at an edge shared with another display stays free, so windows can still be dragged across.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
    }

    private var screen: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Theme.well)
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Theme.muted.opacity(0.5), lineWidth: 1)
                if let unit = unit(of: zones[selected]) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Theme.fill.opacity(0.3))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5))
                        .frame(width: (unit.x1 - unit.x0) * (size.width - 16), height: (unit.y1 - unit.y0) * (size.height - 16))
                        .offset(x: 8 + unit.x0 * (size.width - 16), y: 8 + unit.y0 * (size.height - 16))
                }
                ForEach(SnapZone.allCases, id: \.self) { zone in
                    zoneButton(zone, in: size)
                }
            }
        }
    }

    private func zoneButton(_ zone: SnapZone, in size: CGSize) -> some View {
        let rect = Self.rect(of: zone, in: size)
        let isSelected = zone == selected
        return Button {
            selected = zone
        } label: {
            RoundedRectangle(cornerRadius: 3)
                .fill(isSelected ? Theme.accent : Theme.muted.opacity(zones[zone] == nil ? 0.25 : 0.65))
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: rect.minX, y: rect.minY)
        .help(Text(zone.title))
        .accessibilityLabel(Text(zone.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Where each zone's handle sits on the drawing.
    private static func rect(of zone: SnapZone, in size: CGSize) -> CGRect {
        let corner: Double = 20, thickness: Double = 9, inset: Double = 3
        let w = size.width, h = size.height
        let edgeLength = h * 0.4, bottomLength = (w - 2 * corner - 6 * inset) / 3
        switch zone {
        case .topLeft: return CGRect(x: inset, y: inset, width: corner, height: corner)
        case .topRight: return CGRect(x: w - inset - corner, y: inset, width: corner, height: corner)
        case .bottomLeft: return CGRect(x: inset, y: h - inset - corner, width: corner, height: corner)
        case .bottomRight: return CGRect(x: w - inset - corner, y: h - inset - corner, width: corner, height: corner)
        case .top: return CGRect(x: w * 0.3, y: inset, width: w * 0.4, height: thickness)
        case .left: return CGRect(x: inset, y: (h - edgeLength) / 2, width: thickness, height: edgeLength)
        case .right: return CGRect(x: w - inset - thickness, y: (h - edgeLength) / 2, width: thickness, height: edgeLength)
        case .bottomLeftThird, .bottomCenterThird, .bottomRightThird:
            let index: Double = zone == .bottomLeftThird ? 0 : zone == .bottomCenterThird ? 1 : 2
            return CGRect(x: inset + corner + inset + index * (bottomLength + inset), y: h - inset - thickness,
                          width: bottomLength, height: thickness)
        }
    }
}

extension SnapZone {
    var title: LocalizedStringKey {
        switch self {
        case .topLeft: "Top left corner"
        case .top: "Top edge"
        case .topRight: "Top right corner"
        case .left: "Left edge"
        case .right: "Right edge"
        case .bottomLeft: "Bottom left corner"
        case .bottomLeftThird: "Bottom edge, left third"
        case .bottomCenterThird: "Bottom edge, middle third"
        case .bottomRightThird: "Bottom edge, right third"
        case .bottomRight: "Bottom right corner"
        }
    }
}

// MARK: - Custom sizes

struct CustomSizesSection: View {
    private let controller = SnapController.shared

    var body: some View {
        Section {
            ForEach(controller.sizes) { size in
                CustomSizeRow(size: size)
            }
            Button("Add a Size") { controller.addSize() }
            Text("In percent of the screen without the menu bar and the Dock, from its top left corner. A size can have a shortcut and be chosen for a zone.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        } header: {
            Text("Custom Sizes")
        }
    }
}

struct CustomSizeRow: View {
    let size: CustomSnapSize
    @State private var draft: CustomSnapSize

    init(size: CustomSnapSize) {
        self.size = size
        _draft = State(initialValue: size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SnapAreaIcon(unit: draft.isValid ? draft.unitRect : nil)
                TextField("Name", text: $draft.name)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Spacer()
                Button {
                    SnapController.shared.deleteSize(size.id)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help(Text("Delete"))
            }
            HStack(spacing: 14) {
                percent("X", $draft.x)
                percent("Y", $draft.y)
                percent("Width", $draft.width)
                percent("Height", $draft.height)
            }
            if !draft.isValid {
                Label("Give it a name and keep it on the screen: X plus Width, and Y plus Height, at most 100.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            }
            if let hotKeys = StatusBarController.shared.hotKeys {
                HotKeyRecorderView(title: "Shortcut", target: .snap(SnapController.key(forSize: size.id)), manager: hotKeys)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: draft) { _, new in SnapController.shared.update(new) }
    }

    private func percent(_ label: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.muted)
            TextField(label, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 52)
            Text(verbatim: "%").foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - Layouts

struct LayoutsSection: View {
    private let controller = SnapController.shared
    private let permissions = Permissions.shared

    var body: some View {
        Section {
            ForEach(controller.layouts) { layout in
                LayoutRow(layout: layout)
            }
            Button("Save the Windows on Screen as a Layout") { controller.saveLayout() }
                .disabled(!permissions.accessibility)
            Text("A layout keeps where the windows of every open app are. Restoring it puts back the windows of the apps that are open, matched by title; apps that aren't open stay closed.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        } header: {
            Text("Layouts")
        }
    }
}

struct LayoutRow: View {
    let layout: WindowLayout
    @State private var name: String

    init(layout: WindowLayout) {
        self.layout = layout
        _name = State(initialValue: layout.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.3.group").foregroundStyle(Theme.muted)
                TextField("Name", text: $name)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .onSubmit { SnapController.shared.rename(layout.id, to: name) }
                Spacer()
                Text("Windows: \(layout.windows.count)")
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                Button("Restore") { SnapController.shared.restore(layout) }
                Menu {
                    Button("Replace with the Windows on Screen") { SnapController.shared.replaceWindows(of: layout.id) }
                    Divider()
                    Button("Delete", role: .destructive) { SnapController.shared.deleteLayout(layout.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            if let hotKeys = StatusBarController.shared.hotKeys {
                HotKeyRecorderView(title: "Shortcut", target: .snap(SnapController.key(forLayout: layout.id)), manager: hotKeys)
            }
        }
        .padding(.vertical, 2)
        // A name typed and left without Return is kept too.
        .onDisappear { SnapController.shared.rename(layout.id, to: name) }
    }
}
