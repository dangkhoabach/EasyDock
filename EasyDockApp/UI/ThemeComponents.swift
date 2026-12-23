import EasyDockCore
import SwiftUI

// The pieces every page and the menu bar panel are built from.

// MARK: - Cards

/// A titled card. `chart`, when there is one, runs along the bottom to the
/// card's edges, under the padding the rest keeps.
struct Card<Trailing: View, Content: View, Chart: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @ViewBuilder var chart: () -> Chart
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        Group {
            // Inside the card, or the light would sweep its surface too.
            if redactionReasons.contains(.placeholder) { inside.skeleton() } else { inside }
        }
        .cardSurface()
        // Read whole: VoiceOver otherwise goes row by row across two cards.
        .accessibilityElement(children: .contain)
    }

    private var inside: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(title)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    trailing()
                        .font(.callout)
                        .foregroundStyle(Theme.muted)
                }
                .frame(minHeight: 22)
                content()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Spacer(minLength: 0)
            chart()
        }
        // Takes the height of the tallest card beside it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension Card where Chart == EmptyView {
    init(title: LocalizedStringKey, systemImage: String, @ViewBuilder trailing: @escaping () -> Trailing,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, systemImage: systemImage, trailing: trailing, content: content, chart: { EmptyView() })
    }
}

extension View {
    func cardSurface(radius: CGFloat = Theme.cardRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Theme.card, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border))
    }
}

// MARK: - Loading

extension View {
    /// The view itself as grey blocks, for as long as its figures are not in.
    /// For views without a surface; a `Card` does this by itself when redacted.
    @ViewBuilder
    func placeholder(while isLoading: Bool) -> some View {
        if isLoading { redacted(reason: .placeholder).skeleton() } else { self }
    }
}

// MARK: - Forms

extension View {
    /// A form whose sections are EasyDock's cards, as wide as the other
    /// pages. The system's grouped form paints its own gray groups whatever
    /// row background it is given; macOS 14 can't take a form apart, so it
    /// keeps that one.
    @ViewBuilder
    func cardForm(scrolls: Bool = true) -> some View {
        if #available(macOS 15, *) {
            if scrolls {
                ScrollView { formStyle(CardForm()) }
            } else {
                formStyle(CardForm()).fixedSize(horizontal: false, vertical: true)
            }
        } else if scrolls {
            formStyle(.grouped)
        } else {
            formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
        }
    }
}

@available(macOS 15, *)
private struct CardForm: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: 8) {
                    if !section.header.isEmpty {
                        section.header
                            .font(.headline)
                            .foregroundStyle(Theme.secondary)
                            .padding(.leading, 4)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(section.content) { row in
                            row
                                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                                .padding(.vertical, 9)
                            if row.id != section.content.last?.id {
                                Rectangle().fill(Theme.border).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 4)
                    .cardSurface()
                    if !section.footer.isEmpty {
                        section.footer.padding(.horizontal, 4)
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .labeledContentStyle(CardRow())
        .toggleStyle(CardRowSwitch())
        .textFieldStyle(.roundedBorder)
    }
}

/// The name at the start of the line, its value or control at the end. The
/// color is on the name alone: around a menu it darkens the menu's own fill.
struct CardRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.foregroundStyle(Theme.text)
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

private struct CardRowSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            // The switch says it.
            configuration.label.foregroundStyle(Theme.text).accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(configuration).labelsHidden().toggleStyle(AccentSwitch()).controlSize(.small)
        }
    }
}

/// A picker as a form's row; on its own, a picker sits right beside its name.
struct RowPicker<Selection: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Selection
    @ViewBuilder var content: () -> Content

    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        _selection = selection
        self.content = content
    }

    var body: some View {
        LabeledContent {
            // A long choice is cut short before the row's name is.
            ViewThatFits(in: .horizontal) {
                picker.fixedSize()
                picker
            }
        } label: {
            Text(title).fixedSize()
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection, content: content).labelsHidden()
    }
}

// MARK: - States

/// How something is doing, in a color that always comes with words.
enum Tone {
    case good, warning, critical, neutral

    init(_ severity: SystemIssue.Severity) {
        self = severity == .critical ? .critical : .warning
    }

    var color: Color {
        switch self {
        case .good: Theme.good
        case .warning: Theme.warning
        case .critical: Theme.critical
        case .neutral: Theme.muted
        }
    }

    var systemImage: String? {
        switch self {
        case .good: "checkmark"
        case .warning: "exclamationmark.triangle"
        case .critical: "exclamationmark.octagon"
        case .neutral: nil
        }
    }
}

struct StatusBadge: View {
    let text: Text
    let tone: Tone
    /// Only the symbol, where the words don't fit.
    var isCompact = false
    @Environment(\.redactionReasons) private var redactionReasons

    init(_ key: LocalizedStringKey, tone: Tone) {
        text = Text(key)
        self.tone = tone
    }

    var body: some View {
        // No verdict before there is a reading.
        let color = redactionReasons.contains(.placeholder) ? Tone.neutral.color : tone.color
        HStack(spacing: 4) {
            if let systemImage = tone.systemImage {
                Image(systemName: systemImage).imageScale(.small).accessibilityHidden(true)
            }
            if !isCompact { text.lineLimit(1) }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// A warning with the button that deals with it, such as a missing permission.
struct NoticeRow: View {
    let text: LocalizedStringKey
    let button: LocalizedStringKey
    let action: () -> Void

    init(_ text: LocalizedStringKey, button: LocalizedStringKey = "Allow…", action: @escaping () -> Void) {
        self.text = text
        self.button = button
        self.action = action
    }

    var body: some View {
        HStack {
            WarningLabel(text)
            Spacer()
            Button(button, action: action)
        }
    }
}

struct WarningLabel: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
    }
}

// MARK: - Figures

/// A reading set large, with its unit beside it.
struct BigFigure: View {
    let value: String
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: value)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Text(verbatim: unit)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }
}

/// A bar filled to `fraction` of its track. It jumps to a new value: a page
/// has a dozen of them, and easing each every two seconds cost real power.
struct Meter: View {
    let fraction: Double
    var color: Color = Theme.fill
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color)
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
        // The number beside it says the same.
        .accessibilityHidden(true)
    }
}

/// A shortcut, drawn as a key.
struct Keycap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.medium))
            .tracking(1)
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 21)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.border))
    }
}

/// A symbol on a tinted square, before the name of a feature.
struct IconTile: View {
    let systemImage: String
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(Theme.accent)
            .frame(width: size, height: size)
            .background(Theme.selection, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The switch that turns a page's main feature on, larger than the options
/// under it, with what it does below its name.
struct FeatureToggle: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                IconTile(systemImage: systemImage, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Controls

/// The system's switch in EasyDock's purple. Set on switches alone: as the
/// tint of a whole window, it colors the text of buttons and menus too.
struct AccentSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(Theme.accent)
    }
}

extension View {
    /// Segments with white on the chosen one, too pale to read on the accent.
    func segmented() -> some View {
        pickerStyle(.segmented).tint(Theme.control)
    }

    /// The button Return presses, white on the same darker purple.
    func mainButton() -> some View {
        keyboardShortcut(.defaultAction).tint(Theme.control)
    }

    /// Liquid Glass from macOS 26, a quiet outlined fill before it.
    @ViewBuilder
    func glassSurface(_ shape: some InsettableShape = Capsule()) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(Theme.well, in: shape).overlay(shape.strokeBorder(Theme.border))
        }
    }

    /// The system's glass button from macOS 26, a bordered one before it.
    @ViewBuilder
    func glassButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// A page of the main window: its title in the toolbar, with a badge
    /// when it has one, on EasyDock's background.
    func page(_ title: LocalizedStringKey, badge: StatusBadge? = nil) -> some View {
        scrollContentBackground(.hidden)
            // The title bar is clear: without this, what scrolls under it
            // runs through the title.
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(Theme.window, ignoresSafeAreaEdges: .top)
            }
            .background(Theme.window)
            .toolbar {
                if #available(macOS 26, *) {
                    ToolbarItem(placement: .navigation) { PageTitle(title: title, badge: badge) }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .navigation) { PageTitle(title: title, badge: badge) }
                }
            }
    }
}

/// A choice of views in a window's toolbar, like the tabs of the menu bar
/// panel. In a toolbar the system's segments are all as wide as the longest
/// name, which then sits against the end of the glass, and they take no
/// extra width.
struct ToolbarTabs<Value: Hashable>: View {
    let label: LocalizedStringKey
    let tabs: [(value: Value, title: LocalizedStringKey)]
    @Binding var selection: Value

    var body: some View {
        if #available(macOS 26, *) { picker } else { picker.glassSurface() }
    }

    private var picker: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.value) { tab in
                Button {
                    selection = tab.value
                } label: {
                    Text(tab.title)
                        .fontWeight(.medium)
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .foregroundStyle(selection == tab.value ? Theme.text : Theme.muted)
                        .background(selection == tab.value ? Theme.accent.opacity(0.24) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab.value ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// First among a page's own controls, so they go to the far end: with the
/// window's title hidden, nothing else keeps them there.
struct ToolbarGap: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        } else {
            ToolbarItem(placement: .primaryAction) { Spacer() }
        }
    }
}

private struct PageTitle: View {
    let title: LocalizedStringKey
    let badge: StatusBadge?

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(Theme.text)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            badge
        }
        .padding(.leading, 4)
    }
}
