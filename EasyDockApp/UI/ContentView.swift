import SwiftUI

/// Sidebar + content. The sidebar draws its own rows rather than a `List`'s,
/// whose selection is a solid block of the accent color; it takes the focus
/// back after every switch, so ↑ and ↓ keep moving through the pages.
struct ContentView: View {
    @Bindable private var navigationState = AppNavigationState.shared
    @FocusState private var sidebarFocused: Bool

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            Group {
                switch navigationState.sidebarSelection {
                case .settings:
                    SettingsView()
                case .dockWindows:
                    DockWindowsView()
                case .snap:
                    SnapView()
                case .clipboard:
                    ClipboardSettingsView()
                case .tools:
                    ToolsView()
                case .mouse:
                    MouseTrackpadView()
                case .appVolume:
                    AppVolumeView()
                case .system:
                    SystemView()
                case .processes:
                    ProcessesView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { CleanupMovedBanner() }
        }
        .toggleStyle(AccentSwitch())
        .frame(minWidth: 760, minHeight: 480)
        .onAppear { sidebarFocused = true }
        .onChange(of: navigationState.sidebarSelection) { _, _ in sidebarFocused = true }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(SidebarSection.groups, id: \.sections) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.sections) { row($0) }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Divider()
                row(.settings)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .background(Theme.sidebar.opacity(0.7))
        .focusable()
        .focusEffectDisabled()
        .focused($sidebarFocused)
        .onMoveCommand { direction in
            let sections = SidebarSection.groups.flatMap(\.sections) + [.settings]
            guard let index = sections.firstIndex(of: navigationState.sidebarSelection) else { return }
            switch direction {
            case .up where index > 0: navigationState.sidebarSelection = sections[index - 1]
            case .down where index < sections.count - 1: navigationState.sidebarSelection = sections[index + 1]
            default: break
            }
        }
    }

    private func row(_ section: SidebarSection) -> some View {
        SidebarRow(section: section, isSelected: section == navigationState.sidebarSelection) {
            navigationState.sidebarSelection = section
        }
    }
}

private struct SidebarRow: View {
    let section: SidebarSection
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.muted)
                    .frame(width: 20)
                Text(section.title)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Theme.text : Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
            .background(isSelected ? Theme.selection : isHovered ? Theme.muted.opacity(0.1) : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
