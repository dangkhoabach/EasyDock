import AppKit
import EasyDockCore

/// Opens and closes the grid of all apps, and holds what outlives one
/// showing of it: the model with the layout, and the icons of the first
/// page. The window and its views are made when the grid opens and let go
/// when it closes, so a closed grid takes no time from the Mac.
@MainActor
final class LauncherController {
    static let shared = LauncherController()

    /// The helper in the Dock asks the app to show or hide the grid.
    static let toggleNotification = Notification.Name((Bundle.main.bundleIdentifier ?? "com.dangkhoabach.easydock") + ".allapps.toggle")
    /// The old arrangement has been offered once; it is not offered again.
    static let askedKey = "launcher.legacyOffered"
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    private(set) var model: LauncherModel?
    private var panel: LauncherPanel?
    private var root: LauncherRootView?
    private let icons = IconThumbnails.shared
    private var observers: [NSObjectProtocol] = []
    private var loading: Task<Void, Never>?
    private var closing = false
    var layering = LauncherPanel.Layering.belowDock
    /// Opens an app. Tests put their own in its place: they never open one.
    var opener: (LauncherApp) -> Void = { app in
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
    }
    /// Finds the apps. Tests give made-up ones.
    var scan: @Sendable () -> [LauncherApp] = { AppScanner.scan() }
    /// Where the layout is kept. Tests keep it in memory.
    var makeStore: () -> LauncherStore? = { AppDatabase.shared.map { LauncherStore(dbQueue: $0.dbQueue) } }
    var defaults = UserDefaults.standard
    var legacyFolder: URL? = LegacyLayoutImporter.sourceFolder()
    /// The switch in Settings.
    var isEnabled: () -> Bool = {
        SettingsViewModel.shared.loadIfNeeded()
        return SettingsViewModel.shared.settings.launcherEnabled
    }
    /// Off in tests: the window and its views are made, and never put on
    /// a screen.
    var showsOnScreen = true
    private let toggleName: Notification.Name

    init(toggleName: Notification.Name = LauncherController.toggleNotification) {
        self.toggleName = toggleName
    }

    var isOpen: Bool { panel != nil }

    /// The small app that is All Apps' icon for the Dock, inside EasyDock.
    static var dockIcon: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/All Apps.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: toggleName, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
        }
        guard !Self.isTesting else { return }
        TrackpadPinch.shared.onGesture = { [weak self] in self?.pinched($0) }
        followPinchSwitch()
        // Opened by the icon in the Dock while EasyDock wasn't running.
        if CommandLine.arguments.contains("--show-all-apps") {
            DispatchQueue.main.async { [weak self] in self?.show() }
            return
        }
        // The first page is got ready a moment after launch, not at it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.isEnabled(), self.panel == nil, let screen = NSScreen.main else { return }
            Task { await self.prepare(for: screen) }
        }
    }

    /// The trackpad is read only while the grid and the pinch are both
    /// switched on in Settings.
    func followPinchSwitch() {
        guard !Self.isTesting else { return }
        TrackpadPinch.shared.isOn = isEnabled() && SettingsViewModel.shared.settings.launcherPinch
    }

    /// A pinch on the trackpad opens the grid, and the spread closes it.
    func pinched(_ gesture: PinchRecognizer.Gesture) {
        switch gesture {
        case .pinch: show()
        case .spread: close()
        }
    }

    // MARK: - The model

    private static var utilitiesFolderName: String { String(localized: "Other", bundle: AppLocale.bundle) }

    private func makeModel() -> LauncherModel {
        let model = LauncherModel()
        model.store = makeStore()
        model.newFolderName = String(localized: "Untitled", bundle: AppLocale.bundle)
        // The model closes the grid before it opens an app.
        model.open = { [weak self] app in self?.opener(app) }
        model.onClose = { [weak self] in self?.close() }
        model.onChange = { [weak self] in self?.root?.sync(animated: true) }
        return model
    }

    /// The model, with the apps found on the Mac. The first time the search
    /// is waited for: there is nothing to show before it.
    private func loadedModel() -> LauncherModel {
        if let model { return model }
        let model = makeModel()
        model.load(scan(), utilitiesFolderName: Self.utilitiesFolderName)
        self.model = model
        return model
    }

    private func gridSize(on screen: NSScreen) -> LauncherGrid {
        let chrome = chrome(of: screen)
        let insets = LauncherRootView.insets(for: chrome)
        let size = CGSize(width: screen.frame.width - chrome.left - chrome.right, height: screen.frame.height)
        let model = loadedModel()
        return LauncherGrid(size: size, columns: model.columns, rows: model.rows, top: insets.top, bottom: insets.bottom)
    }

    private func chrome(of screen: NSScreen) -> LauncherRootView.Chrome {
        let frame = screen.frame
        let visible = screen.visibleFrame
        var chrome = LauncherRootView.Chrome(top: frame.maxY - visible.maxY)
        if layering == .belowDock {
            chrome.bottom = visible.minY - frame.minY
            chrome.left = visible.minX - frame.minX
            chrome.right = frame.maxX - visible.maxX
        }
        return chrome
    }

    /// The paths whose icons the page shown needs, then all the others.
    private func iconOrder(_ model: LauncherModel) -> (first: [String], rest: [String]) {
        var first: [String] = []
        for tile in model.tiles(onPage: model.page) {
            switch tile {
            case .app(let app): first.append(app.path)
            case .folder(let folder): first += folder.apps.prefix(9)
            }
        }
        let known = Set(first)
        return (first, model.layout.apps.filter { !known.contains($0) })
    }

    private func prepare(for screen: NSScreen) async {
        // Off the main thread: reading a hundred apps' names takes a tenth
        // of a second.
        if model == nil {
            let scan = scan
            let found = await Task.detached(priority: .utility) { scan() }.value
            if model == nil {
                let fresh = makeModel()
                fresh.load(found, utilitiesFolderName: Self.utilitiesFolderName)
                model = fresh
            }
        }
        guard panel == nil else { return }
        let model = loadedModel()
        let pixels = Int(gridSize(on: screen).iconSize * screen.backingScaleFactor)
        await icons.prepare(iconOrder(model).first, pixels: pixels)
    }

    // MARK: - Opening and closing

    func toggle() {
        if isOpen {
            close()
        } else {
            show()
        }
    }

    func show() {
        guard panel == nil, isEnabled() else { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let isFirstLoad = model == nil
        let model = loadedModel()
        model.clearSelection()

        let panel = LauncherPanel(screen: screen, layering: layering)
        let root = LauncherRootView(model: model, icons: icons)
        root.chrome = chrome(of: screen)
        root.frame = NSRect(origin: .zero, size: screen.frame.size)
        panel.contentView = root
        panel.onClickOutside = { [weak self] in self?.close() }
        root.layoutSubtreeIfNeeded()
        self.panel = panel
        self.root = root
        closing = false

        let pixels = Int(root.grid.grid.iconSize * screen.backingScaleFactor)
        let order = iconOrder(model)
        loading?.cancel()
        loading = Task { [weak self, icons] in
            await icons.prepare(order.first, pixels: pixels) { _ in self?.root?.refreshIcons() }
            await icons.prepare(order.rest, pixels: pixels) { _ in self?.root?.refreshIcons() }
            // Apps put on the Mac or taken off it since the grid last opened.
            guard let self, !isFirstLoad, !Task.isCancelled else { return }
            let scan = self.scan
            let found = await Task.detached(priority: .userInitiated) { scan() }.value
            guard !Task.isCancelled, self.panel != nil else { return }
            self.model?.update(found)
            if let model = self.model {
                await icons.prepare(model.layout.apps, pixels: pixels) { _ in self.root?.refreshIcons() }
                icons.prune(keeping: model.layout.apps)
            }
        }

        watch()
        present(panel, root)
        offerOldArrangement()
        closeByItselfIfAsked()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func present(_ panel: LauncherPanel, _ root: LauncherRootView) {
        panel.makeFirstResponder(root.search)
        guard showsOnScreen else { return }
        panel.setAlpha(0, animated: false)
        panel.showAll()
        if !reduceMotion { root.zoom(from: 1.12, to: 1, duration: 0.24) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.setAlpha(1, animated: true)
        }
    }

    func close(animated: Bool = true) {
        guard let panel, let root, !closing else { return }
        closing = true
        loading?.cancel()
        loading = nil
        unwatch()
        root.cancelDrags()
        guard animated, showsOnScreen else {
            finishClosing()
            return
        }
        if !reduceMotion { root.zoom(from: 1, to: 1.08, duration: 0.16) }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0.1 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.setAlpha(0, animated: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.finishClosing() }
        })
    }

    /// The window and its views go; the model and the first page's icons stay.
    private func finishClosing() {
        panel?.hideAll()
        panel?.contentView = nil
        panel = nil
        root = nil
        closing = false
        guard let model else { return }
        model.reset()
        icons.keep(only: iconOrder(model).first)
    }

    // MARK: - What closes the grid

    private func watch() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            // Another app comes to the front: by the Dock, by ⌘Tab, by itself.
            workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { self?.appCameToFront(pid) }
            },
            workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(animated: false) }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(animated: false) }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            },
        ]
    }

    /// The grid stands aside for any app but EasyDock itself.
    func appCameToFront(_ pid: pid_t?) {
        if pid != ProcessInfo.processInfo.processIdentifier { close() }
    }

    private func unwatch() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    /// A trial run on a screen someone is working at closes by itself.
    private func closeByItselfIfAsked() {
        guard let text = ProcessInfo.processInfo.environment["EASYDOCK_LAUNCHER_CLOSE_AFTER"], let seconds = Double(text), seconds > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.close() }
    }

    // MARK: - The arrangement

    var canImportOldArrangement: Bool { LegacyLayoutImporter.exists(in: legacyFolder) }

    /// Offered when the grid opens, until it has been answered once.
    private func offerOldArrangement() {
        guard !defaults.bool(forKey: Self.askedKey), canImportOldArrangement, let root else { return }
        root.ask(String(localized: "Arrange the apps the way macOS had them before?", bundle: AppLocale.bundle),
                 yes: String(localized: "Use That Arrangement", bundle: AppLocale.bundle),
                 no: String(localized: "Not Now", bundle: AppLocale.bundle)) { [weak self] accepted in
            guard let self else { return }
            self.defaults.set(true, forKey: Self.askedKey)
            if accepted { _ = self.importOldArrangement() }
            self.root?.focusSearch()
        }
    }

    /// The arrangement of the grid macOS had takes the place of the one
    /// shown. False when its file is missing or can't be read.
    @discardableResult
    func importOldArrangement() -> Bool {
        let model = loadedModel()
        guard let layout = try? LegacyLayoutImporter.layout(of: Array(model.apps.values), capacity: model.capacity, in: legacyFolder) else { return false }
        model.replace(with: layout)
        return true
    }

    /// Back to the arrangement a new grid starts with.
    func arrangeAfresh() {
        let model = loadedModel()
        let catalog = scan()
        model.replace(with: LauncherLayout.initial(catalog, capacity: model.capacity, utilitiesFolderName: Self.utilitiesFolderName))
    }
}
