import AppKit
import Carbon.HIToolbox
import EasyDockCore
import Foundation
import GRDB
import Testing
@testable import EasyDock

/// Made-up apps: nothing here reads the apps of the Mac the tests run on,
/// and nothing opens one.
@MainActor
private enum Fixture {
    static let names = ["Atlas", "Birch", "Cedar", "Dune", "Ember", "Fjord", "Grove", "Harbor", "Iris", "Juniper", "Kelp", "Lumen",
                        "Maple", "Nimbus", "Orchid", "Pebble", "Quill", "Reed", "Sable", "Tundra"]

    static func apps(_ count: Int) -> [LauncherApp] {
        (0..<count).map { index in
            let name = index < names.count ? names[index] : "\(names[index % names.count]) \(index / names.count + 1)"
            let path = "/Applications/\(name).app"
            return LauncherApp(path: path, resolvedPath: path, bundleID: "com.example.\(name.lowercased().replacingOccurrences(of: " ", with: "-"))", name: name)
        }
    }

    /// A model over `count` apps, one after another, no folders.
    static func model(_ count: Int, columns: Int = 7, rows: Int = 5, store: LauncherStore? = nil) -> LauncherModel {
        let model = LauncherModel(columns: columns, rows: rows)
        model.store = store
        model.load(apps(count), utilitiesFolderName: "Other")
        return model
    }

    static func store() throws -> LauncherStore {
        LauncherStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
    }

    static func path(_ name: String) -> String { "/Applications/\(name).app" }

    static func names(_ tiles: [LauncherModel.Tile]) -> [String] { tiles.map(\.name) }

    /// A layout without the numbers of its folders: a stored layout gives
    /// its folders new ones when it is read back.
    static func shape(_ layout: LauncherLayout?) -> [[String]]? {
        layout?.pages.map { page in
            page.map { item in
                switch item {
                case .app(let path): path
                case .folder(let folder): "\(folder.name): \(folder.apps.joined(separator: ", "))"
                }
            }
        }
    }
}

@MainActor
@Suite struct LauncherModelTests {
    @Test func aFirstLoadArrangesTheAppsAndKeepsTheLayout() throws {
        let store = try Fixture.store()
        let model = Fixture.model(40, store: store)
        #expect(model.pageCount == 2)
        #expect(model.tiles(onPage: 0).count == 35)
        #expect(model.tiles(onPage: 1).count == 5)
        let kept = try #require(try store.load(capacity: 35))
        #expect(kept.layout == model.layout)

        // The next start takes the kept layout, with its changes.
        model.drop(.app(Fixture.path("Atlas")), .at(3), onPage: 1)
        let again = Fixture.model(40, store: store)
        #expect(again.layout == model.layout)
        #expect(Fixture.names(again.tiles(onPage: 1)).prefix(4).last == "Atlas")
    }

    @Test func escTakesTheTextThenTheFolderThenTheGrid() {
        let model = Fixture.model(12)
        var closed = 0
        model.onClose = { closed += 1 }
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        let folder = try! #require(model.layout.folders.first)
        model.activate(.folder(folder))
        model.searchText = "ce"
        #expect(model.isSearching)

        model.escape()
        #expect(model.searchText.isEmpty && !model.isSearching && model.openFolder == folder.id && closed == 0)
        model.escape()
        #expect(model.openFolder == nil && closed == 0)
        model.escape()
        #expect(closed == 1)
    }

    @Test func anAppOpensThroughTheHookAndAFolderOpensInPlace() {
        let model = Fixture.model(12)
        var opened: [String] = []
        var closed = 0
        model.open = { opened.append($0.name) }
        model.onClose = { closed += 1 }
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        let folder = try! #require(model.layout.folders.first)
        #expect(folder.name == "Untitled" && folder.apps == [Fixture.path("Birch"), Fixture.path("Atlas")])

        // An app: the grid closes and the app opens.
        model.activate(model.tiles(onPage: 0)[1])
        #expect(opened == ["Cedar"] && closed == 1)
        model.activate(.folder(folder))
        #expect(opened == ["Cedar"] && closed == 1 && model.openFolder == folder.id)
        #expect(Fixture.names(model.shownTiles) == ["Birch", "Atlas"])
        model.activate(model.shownTiles[1])
        #expect(opened == ["Cedar", "Atlas"])
    }

    @Test func typingFindsAppsAndReturnOpensTheFirst() {
        let model = Fixture.model(20)
        var opened: [String] = []
        model.open = { opened.append($0.name) }
        model.searchText = "ju"
        #expect(Fixture.names(model.shownTiles) == ["Juniper"])
        #expect(model.selection == 0)
        model.activateSelection()
        #expect(opened == ["Juniper"])

        model.searchText = "zzz"
        #expect(model.shownTiles.isEmpty && model.selection == nil)
        model.activateSelection()
        #expect(opened == ["Juniper"])

        // An app inside a folder is found as well.
        model.searchText = ""
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        model.searchText = "atl"
        #expect(Fixture.names(model.shownTiles) == ["Atlas"])
    }

    @Test func theArrowKeysMoveOverThePageAndOnToTheNext() {
        let model = Fixture.model(40)
        model.moveSelection(right: 1, down: 0)
        #expect(model.selection == 0)
        model.moveSelection(right: 1, down: 0)
        model.moveSelection(right: 0, down: 1)
        #expect(model.selection == 8)
        model.moveSelection(right: 0, down: -1)
        model.moveSelection(right: 0, down: -1)
        #expect(model.selection == 1)

        #expect(model.turnPage(by: 1))
        #expect(model.page == 1)
        #expect(!model.turnPage(by: 1))
        #expect(model.page == 1)
        #expect(model.turnPage(by: -1))
        #expect(model.page == 0)
    }

    @Test func droppingMovesMakesFoldersAndFillsThem() throws {
        let store = try Fixture.store()
        let model = Fixture.model(10, store: store)
        // Between icons: the others make room.
        model.drop(.app(Fixture.path("Atlas")), .at(2), onPage: 0)
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(4) == ["Birch", "Cedar", "Atlas", "Dune"])
        // Onto an app: a folder of the two, where that app was.
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        let folder = try #require(model.layout.folders.first)
        #expect(folder.apps == [Fixture.path("Birch"), Fixture.path("Atlas")])
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(2) == ["Untitled", "Cedar"])
        // Onto the folder: into it.
        model.drop(.app(Fixture.path("Cedar")), .onto(0), onPage: 0)
        #expect(model.layout.folder(folder.id)?.apps.count == 3)
        // A page past the last: a new one.
        model.drop(.app(Fixture.path("Dune")), .at(0), onPage: 1)
        #expect(model.pageCount == 2 && model.page == 1)
        #expect(Fixture.names(model.tiles(onPage: 1)) == ["Dune"])

        model.renameFolder(folder.id, to: "  Work  ")
        model.renameFolder(folder.id, to: "   ")
        #expect(model.layout.folder(folder.id)?.name == "Work")
        #expect(Fixture.shape(try store.load(capacity: 35)?.layout) == Fixture.shape(model.layout))
        #expect(try store.load(capacity: 35)?.layout.folders.map(\.name) == ["Work"])

        // Out of the folder one by one: with the last app the folder goes.
        for name in ["Birch", "Atlas", "Cedar"] { model.drop(.app(Fixture.path(name)), .at(0), onPage: 0) }
        #expect(model.layout.folders.isEmpty)
        #expect(Set(model.layout.apps) == Set(Fixture.apps(10).map(\.path)))
    }

    @Test func aClosedGridForgetsAllButThePage() {
        let model = Fixture.model(40)
        var changes = 0
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        model.showPage(1)
        model.searchText = "a"
        model.onChange = { changes += 1 }
        model.reset()
        #expect(model.searchText.isEmpty && !model.isSearching && model.openFolder == nil && model.selection == nil)
        #expect(model.page == 1)
        #expect(changes == 0)
    }

    @Test func appsThatComeAndGoWhileTheGridIsOpen() {
        let model = Fixture.model(6)
        var catalog = Fixture.apps(6)
        catalog.removeFirst()
        catalog.append(LauncherApp(path: "/Applications/Zephyr.app", resolvedPath: "/Applications/Zephyr.app", bundleID: "com.example.zephyr", name: "Zephyr"))
        model.update(catalog)
        #expect(Fixture.names(model.tiles(onPage: 0)) == ["Birch", "Cedar", "Dune", "Ember", "Fjord", "Zephyr"])
    }
}

/// The grid's view and its window's content, in a window that is never put
/// on a screen, with mouse events made here.
@Suite struct IconThumbnailsTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func bytes(_ image: CGImage?) -> Data? { image?.dataProvider?.data as Data? }

    @Test func anAppBehindALinkGetsItsOwnIconWithoutTheArrow() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // An app every Mac has, and a link to it as Safari is one in /Applications.
        let app = "/System/Applications/Calculator.app"
        let link = folder.appendingPathComponent("Linked.app").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: app)
        let own = try #require(bytes(IconThumbnails.icon(of: app, pixels: 64, look: "", in: folder.appendingPathComponent("own"))))
        let linked = try #require(bytes(IconThumbnails.icon(of: link, pixels: 64, look: "", in: folder.appendingPathComponent("linked"))))
        #expect(own == linked)
    }

    @Test func anIconDrawnInOneStyleIsNotReadBackInAnother() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = "/System/Applications/Calculator.app"
        func files() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count }
        #expect(IconThumbnails.file(for: app, pixels: 64, look: "dark") != IconThumbnails.file(for: app, pixels: 64, look: "tinted"))
        #expect(IconThumbnails.file(for: app, pixels: 64, look: "dark") == IconThumbnails.file(for: app, pixels: 64, look: "dark"))
        #expect(IconThumbnails.icon(of: app, pixels: 64, look: "dark", in: folder) != nil && files() == 1)
        #expect(IconThumbnails.icon(of: app, pixels: 64, look: "tinted", in: folder) != nil && files() == 2)
        // The first style again: its file is there already.
        #expect(IconThumbnails.icon(of: app, pixels: 64, look: "dark", in: folder) != nil && files() == 2)
    }
}

@MainActor
@Suite(.serialized) struct LauncherGridViewTests {
    private func window(_ view: NSView, size: CGSize = CGSize(width: 1280, height: 800)) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = NSRect(origin: .zero, size: size)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func event(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, time: TimeInterval = 0) throws -> NSEvent {
        let window = try #require(view.window)
        return try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: time,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func click(_ point: CGPoint, in view: NSView) throws {
        view.mouseDown(with: try event(.leftMouseDown, at: point, in: view))
        view.mouseUp(with: try event(.leftMouseUp, at: point, in: view))
    }

    /// Down at `start`, over the points on the way, up at the last.
    private func drag(from start: CGPoint, over points: [CGPoint], in view: NSView) throws {
        view.mouseDown(with: try event(.leftMouseDown, at: start, in: view))
        for point in points { view.mouseDragged(with: try event(.leftMouseDragged, at: point, in: view)) }
        view.mouseUp(with: try event(.leftMouseUp, at: try #require(points.last), in: view))
    }

    private func middle(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// A grid view that shows `model`, as the window's content does.
    private func gridView(_ model: LauncherModel) -> (LauncherGridView, NSWindow) {
        let view = LauncherGridView()
        view.insets = (80, 60)
        view.onShowPage = { model.showPage($0) }
        view.onDrop = { id, drop, page in model.drop(id, drop, onPage: page) }
        let show = {
            var content = LauncherGridView.Content(columns: model.columns, rows: model.rows)
            content.pages = (0..<model.pageCount).map { model.tiles(onPage: $0) }
            content.page = model.page
            view.show(content, animated: false)
        }
        model.onChange = show
        let window = window(view)
        show()
        return (view, window)
    }

    @Test func aClickOnATileActivatesItAndBesideItClosesNothingElse() throws {
        let model = Fixture.model(12)
        let (view, window) = gridView(model)
        defer { window.close() }
        var activated: [String] = []
        var background = 0
        view.onActivate = { activated.append($0.name) }
        view.onBackgroundClick = { background += 1 }

        try click(middle(view.grid.iconFrame(ofSlot: 3)), in: view)
        #expect(activated == ["Dune"])
        // The empty part of a slot that holds a tile, and a slot without one.
        let slot = view.grid.frame(ofSlot: 3)
        try click(CGPoint(x: slot.minX + 2, y: slot.minY + 2), in: view)
        try click(middle(view.grid.frame(ofSlot: 30)), in: view)
        #expect(activated == ["Dune"] && background == 2)
        // Down on one tile and up on another is no click.
        view.mouseDown(with: try event(.leftMouseDown, at: middle(view.grid.iconFrame(ofSlot: 0)), in: view))
        view.mouseUp(with: try event(.leftMouseUp, at: middle(view.grid.iconFrame(ofSlot: 5)), in: view))
        #expect(activated == ["Dune"] && background == 2)
    }

    @Test func aSmallMoveOfThePointerIsStillAClick() throws {
        let model = Fixture.model(12)
        let (view, window) = gridView(model)
        defer { window.close() }
        var activated: [String] = []
        view.onActivate = { activated.append($0.name) }
        let start = middle(view.grid.iconFrame(ofSlot: 2))
        try drag(from: start, over: [CGPoint(x: start.x + 3, y: start.y + 2)], in: view)
        #expect(activated == ["Cedar"])
        #expect(!view.isDragging)
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(3) == ["Atlas", "Birch", "Cedar"])
    }

    @Test func draggingBetweenIconsMovesTheTile() throws {
        let model = Fixture.model(12)
        let (view, window) = gridView(model)
        defer { window.close() }
        let start = middle(view.grid.iconFrame(ofSlot: 0))
        // To the left edge of the fifth slot: before the app that is there.
        let target = view.grid.frame(ofSlot: 4)
        let end = CGPoint(x: target.minX + 3, y: target.midY)
        view.mouseDown(with: try event(.leftMouseDown, at: start, in: view))
        view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: start.x + 20, y: start.y), in: view))
        #expect(view.isDragging)
        view.mouseDragged(with: try event(.leftMouseDragged, at: end, in: view))
        view.mouseUp(with: try event(.leftMouseUp, at: end, in: view))
        #expect(!view.isDragging)
        // Without Atlas the fifth slot held Fjord; Atlas now stands before it.
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(6) == ["Birch", "Cedar", "Dune", "Ember", "Atlas", "Fjord"])
    }

    @Test func draggingOntoAnAppMakesAFolderAndOntoTheFolderAddsToIt() throws {
        let model = Fixture.model(12)
        let (view, window) = gridView(model)
        defer { window.close() }
        // With Atlas picked up, Birch is in the first slot.
        try drag(from: middle(view.grid.iconFrame(ofSlot: 0)),
                 over: [middle(view.grid.iconFrame(ofSlot: 1)), middle(view.grid.iconFrame(ofSlot: 0))], in: view)
        let folder = try #require(model.layout.folders.first)
        #expect(folder.apps == [Fixture.path("Birch"), Fixture.path("Atlas")])
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(2) == ["Untitled", "Cedar"])

        try drag(from: middle(view.grid.iconFrame(ofSlot: 1)),
                 over: [middle(view.grid.iconFrame(ofSlot: 2)), middle(view.grid.iconFrame(ofSlot: 0))], in: view)
        #expect(model.layout.folder(folder.id)?.apps.count == 3)

        // A folder dragged onto an app makes no folder of folders: it moves.
        try drag(from: middle(view.grid.iconFrame(ofSlot: 0)),
                 over: [middle(view.grid.iconFrame(ofSlot: 1)), middle(view.grid.iconFrame(ofSlot: 2))], in: view)
        #expect(model.layout.folders.count == 1)
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(4) == ["Dune", "Ember", "Untitled", "Fjord"])
    }

    @Test func aDragThatIsCancelledChangesNothing() throws {
        let model = Fixture.model(12)
        let (view, window) = gridView(model)
        defer { window.close() }
        let before = model.layout
        let start = middle(view.grid.iconFrame(ofSlot: 0))
        view.mouseDown(with: try event(.leftMouseDown, at: start, in: view))
        view.mouseDragged(with: try event(.leftMouseDragged, at: middle(view.grid.iconFrame(ofSlot: 6)), in: view))
        #expect(view.isDragging)
        view.cancelDrag()
        #expect(!view.isDragging)
        view.mouseUp(with: try event(.leftMouseUp, at: middle(view.grid.iconFrame(ofSlot: 6)), in: view))
        #expect(model.layout == before)
        #expect(view.tile(at: start)?.tile.name == "Atlas")
    }

    @Test func aSearchResultCannotBeDragged() throws {
        let model = Fixture.model(12)
        let view = LauncherGridView()
        var dropped = 0
        view.onDrop = { _, _, _ in dropped += 1 }
        let window = window(view)
        defer { window.close() }
        var content = LauncherGridView.Content(pages: [model.tiles(onPage: 0)], rearranges: false)
        content.columns = 7
        view.show(content, animated: false)
        try drag(from: middle(view.grid.iconFrame(ofSlot: 0)), over: [middle(view.grid.frame(ofSlot: 5))], in: view)
        #expect(dropped == 0 && !view.isDragging)
    }

    @Test func draggingTheBackgroundWithTheMouseTurnsThePage() throws {
        let model = Fixture.model(80)
        let (view, window) = gridView(model)
        defer { window.close() }
        var background = 0
        view.onBackgroundClick = { background += 1 }
        // Beside the tiles: under the last row of a page with 35 of them
        // there is none, so the left margin of the grid.
        let start = CGPoint(x: 600, y: view.grid.frame(ofSlot: 0).minY - 20)
        #expect(view.tile(at: start) == nil)

        // Far enough to the left: the next page. It is not a click.
        try drag(from: start, over: [CGPoint(x: 560, y: start.y), CGPoint(x: 380, y: start.y + 30)], in: view)
        #expect(model.page == 1 && background == 0)
        // To the right: back again.
        try drag(from: start, over: [CGPoint(x: 700, y: start.y), CGPoint(x: 820, y: start.y)], in: view)
        #expect(model.page == 0)
        // Not far enough: the page stays. Nor is that a click.
        try drag(from: start, over: [CGPoint(x: 540, y: start.y)], in: view)
        #expect(model.page == 0 && background == 0)
        // Before the first page and after the last there is nothing to turn to.
        try drag(from: start, over: [CGPoint(x: 900, y: start.y)], in: view)
        #expect(model.page == 0)
        model.showPage(2)
        try drag(from: start, over: [CGPoint(x: 300, y: start.y)], in: view)
        #expect(model.page == 2)

        // A quick flick turns the page though it is short.
        view.mouseDown(with: try event(.leftMouseDown, at: start, in: view, time: 10))
        view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 620, y: start.y), in: view, time: 10.02))
        view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 660, y: start.y), in: view, time: 10.04))
        view.mouseUp(with: try event(.leftMouseUp, at: CGPoint(x: 660, y: start.y), in: view, time: 10.05))
        #expect(model.page == 1)
        // The same short way, slowly, does not.
        view.mouseDown(with: try event(.leftMouseDown, at: start, in: view, time: 20))
        view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 620, y: start.y), in: view, time: 20.5))
        view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 660, y: start.y), in: view, time: 21))
        view.mouseUp(with: try event(.leftMouseUp, at: CGPoint(x: 660, y: start.y), in: view, time: 21.1))
        #expect(model.page == 1)

        // A press and release in one place is still a click beside the tiles.
        try click(start, in: view)
        #expect(background == 1)
        // So is a press that moved a little up or down and not sideways.
        try drag(from: start, over: [CGPoint(x: start.x + 2, y: start.y + 8)], in: view)
        #expect(model.page == 1 && background == 2)
    }

    @Test func theWheelOfAMouseTurnsThePage() throws {
        let model = Fixture.model(80)
        let (view, window) = gridView(model)
        defer { window.close() }
        func wheel(_ lines: Int32) throws -> NSEvent {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
            return try #require(NSEvent(cgEvent: event))
        }
        view.scrollWheel(with: try wheel(-5))
        #expect(model.page == 1)
        // Turns of the wheel that follow at once belong to the same push.
        view.scrollWheel(with: try wheel(-5))
        #expect(model.page == 1)
    }

    // MARK: - The whole content of the window

    private func root(_ model: LauncherModel) -> (LauncherRootView, NSWindow) {
        let root = LauncherRootView(model: model, icons: IconThumbnails(folder: FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString)")))
        root.chrome = .init(top: 24, bottom: 70)
        model.onChange = { [weak root] in root?.sync(animated: false) }
        let window = window(root)
        root.sync(animated: false)
        root.layoutSubtreeIfNeeded()
        return (root, window)
    }

    @Test func onlyTheDotsThemselvesKeepThePointerFromThePages() throws {
        let model = Fixture.model(80)
        let (root, window) = root(model)
        defer { window.close() }
        // The line of the dots, as the root view lays it out.
        let line = root.bounds.height - 70 - 44 + 12
        func hit(_ x: CGFloat) -> NSView? { root.hitTest(root.convert(CGPoint(x: x, y: line), to: root.superview)) }

        // In the middle there is a dot: a click on it picks its page.
        let dot = try #require(hit(root.bounds.midX) as? PageDotsView)
        dot.mouseUp(with: try event(.leftMouseUp, at: dot.convert(CGPoint(x: root.bounds.midX, y: line), from: root), in: dot))
        #expect(model.page == 1)
        // Beside the dots the press is the grid's, which can then be dragged from there.
        #expect(hit(root.bounds.midX - 300) === root.grid)
        try drag(from: root.grid.convert(CGPoint(x: root.bounds.midX - 300, y: line), from: root),
                 over: [root.grid.convert(CGPoint(x: root.bounds.midX + 100, y: line), from: root)], in: root.grid)
        #expect(model.page == 0)
    }

    @Test func aFolderOpensOverThePagesAndAClickBesideItClosesIt() throws {
        let model = Fixture.model(12)
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        let (root, window) = root(model)
        defer { window.close() }
        var closed = 0
        var opened: [String] = []
        model.onClose = { closed += 1 }
        model.open = { opened.append($0.name) }
        #expect(root.folderGrid == nil)

        try click(middle(root.grid.grid.iconFrame(ofSlot: 0)), in: root.grid)
        let folderGrid = try #require(root.folderGrid)
        root.layoutSubtreeIfNeeded()
        #expect(Fixture.names(folderGrid.content.pages.first ?? []) == ["Birch", "Atlas"])
        // The folder lies over the pages: a click where it is reaches it,
        // and a click beside it reaches what closes it, not the page below.
        let inFolder = folderGrid.convert(middle(folderGrid.grid.iconFrame(ofSlot: 1)), to: root)
        #expect(root.hitTest(root.convert(inFolder, to: root.superview)) === folderGrid)
        let beside = root.grid.convert(middle(root.grid.grid.iconFrame(ofSlot: 30)), to: root)
        let hit = try #require(root.hitTest(root.convert(beside, to: root.superview)))
        #expect(hit !== root.grid && hit === folderGrid.superview?.superview)
        try click(middle(folderGrid.grid.iconFrame(ofSlot: 1)), in: folderGrid)
        #expect(opened == ["Atlas"] && closed == 1)

        // Beside the folder's frame: the folder closes, the grid stays.
        let overlay = try #require(folderGrid.superview?.superview)
        overlay.mouseDown(with: try event(.leftMouseDown, at: CGPoint(x: 8, y: 8), in: overlay))
        #expect(model.openFolder == nil && root.folderGrid == nil && closed == 1)
    }

    @Test func anAppDraggedOutOfAFolderLandsOnThePage() throws {
        let model = Fixture.model(12)
        model.drop(.app(Fixture.path("Atlas")), .onto(0), onPage: 0)
        model.drop(.app(Fixture.path("Cedar")), .onto(0), onPage: 0)
        let folder = try #require(model.layout.folders.first)
        let (root, window) = root(model)
        defer { window.close() }
        model.activate(.folder(folder))
        let folderGrid = try #require(root.folderGrid)
        root.layoutSubtreeIfNeeded()

        // Picked up inside the folder, carried out of its frame, and let go
        // on the page before the app in the fourth slot.
        let start = middle(folderGrid.grid.iconFrame(ofSlot: 0))
        let target = root.grid.grid.frame(ofSlot: 3)
        let end = folderGrid.convert(CGPoint(x: target.minX + 3, y: target.midY), from: root.grid)
        let outside = CGPoint(x: -60, y: start.y)
        folderGrid.mouseDown(with: try event(.leftMouseDown, at: start, in: folderGrid))
        folderGrid.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: start.x + 12, y: start.y), in: folderGrid))
        #expect(folderGrid.isDragging)
        folderGrid.mouseDragged(with: try event(.leftMouseDragged, at: outside, in: folderGrid))
        #expect(model.openFolder == nil)
        #expect(root.grid.isDragging)
        folderGrid.mouseDragged(with: try event(.leftMouseDragged, at: end, in: folderGrid))
        folderGrid.mouseUp(with: try event(.leftMouseUp, at: end, in: folderGrid))

        #expect(!root.grid.isDragging)
        #expect(model.layout.folder(folder.id)?.apps == [Fixture.path("Atlas"), Fixture.path("Cedar")])
        #expect(Fixture.names(model.tiles(onPage: 0)).prefix(5) == ["Untitled", "Dune", "Ember", "Birch", "Fjord"])
        #expect(root.folderGrid == nil)
        #expect(!root.subviews.contains { $0 === folderGrid.superview?.superview })
    }

    @Test func theKeysOfTheSearchFieldGoToTheGrid() throws {
        let model = Fixture.model(40)
        let (root, window) = root(model)
        defer { window.close() }
        var closed = 0
        var opened: [String] = []
        model.onClose = { closed += 1 }
        model.open = { opened.append($0.name) }
        let editor = NSTextView()
        func press(_ selector: Selector) -> Bool { root.control(root.search, textView: editor, doCommandBy: selector) }

        #expect(press(#selector(NSResponder.moveRight(_:))))
        #expect(press(#selector(NSResponder.moveDown(_:))))
        #expect(model.selection == 7)
        #expect(press(#selector(NSResponder.insertNewline(_:))))
        #expect(opened == [model.tiles(onPage: 0)[7].name] && closed == 1)
        #expect(press(#selector(NSResponder.moveToEndOfLine(_:))))
        #expect(model.page == 1)
        #expect(press(#selector(NSResponder.moveToBeginningOfLine(_:))))
        #expect(model.page == 0)
        // Keys that only edit the text stay the field's.
        #expect(!press(#selector(NSResponder.deleteBackward(_:))))

        root.search.stringValue = "junip"
        root.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: root.search))
        #expect(Fixture.names(root.grid.content.pages.first ?? []) == ["Juniper", "Juniper 2"])
        #expect(!root.grid.content.rearranges && root.grid.content.selection == 0)
        // Esc empties the field first; only the next one closes the grid.
        #expect(press(#selector(NSResponder.cancelOperation(_:))))
        #expect(root.search.stringValue.isEmpty && closed == 1)
        #expect(root.grid.content.pages.count == 2 && root.grid.content.rearranges)
        #expect(press(#selector(NSResponder.cancelOperation(_:))))
        #expect(closed == 2)
    }

    @Test func theQuestionAboutTheOldArrangementIsAnsweredOnce() throws {
        let model = Fixture.model(12)
        let (root, window) = root(model)
        defer { window.close() }
        var answers: [Bool] = []
        root.ask("Arrange?", yes: "Yes", no: "No") { answers.append($0) }
        #expect(root.isAsking)
        func buttons(in view: NSView) -> [NSButton] { view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) } }
        let yes = try #require(buttons(in: root).first { $0.title == "Yes" })
        yes.performClick(nil)
        #expect(answers == [true] && !root.isAsking)
        #expect(!buttons(in: root).contains { $0.title == "Yes" || $0.title == "No" })
    }
}

@MainActor
@Suite(.serialized) struct LegacyLayoutImporterTests {
    /// A file with the tables the old grid kept, in a folder of its own:
    /// two pages, the second with a folder, and one app that is gone.
    private func oldFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("old-grid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: folder.appendingPathComponent("db").path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE dbinfo (key VARCHAR, value VARCHAR);
                CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
                CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR, category_id INTEGER, moddate REAL, bookmark BLOB);
                CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR);
                INSERT INTO dbinfo VALUES ('launchpad_root', '1');
                """)
            func item(_ id: Int, _ type: Int, _ parent: Int, _ order: Int) throws {
                try db.execute(sql: "INSERT INTO items (rowid, uuid, flags, type, parent_id, ordering) VALUES (?, ?, 0, ?, ?, ?)",
                               arguments: [id, UUID().uuidString, type, parent, order])
            }
            func app(_ id: Int, _ parent: Int, _ order: Int, _ name: String) throws {
                try item(id, 4, parent, order)
                try db.execute(sql: "INSERT INTO apps (item_id, title, bundleid) VALUES (?, ?, ?)", arguments: [id, name, "com.example.\(name.lowercased())"])
            }
            try item(1, 1, 0, 0)
            try item(2, 3, 1, 0)
            try item(3, 3, 1, 1)
            try app(10, 2, 0, "Cedar")
            try app(11, 2, 1, "Atlas")
            try app(12, 2, 2, "Vanished")
            try item(20, 2, 3, 0)
            try db.execute(sql: "INSERT INTO groups (item_id, title) VALUES (20, 'Tools')")
            try item(21, 3, 20, 0)
            try app(22, 21, 0, "Ember")
            try app(23, 21, 1, "Birch")
            try app(24, 3, 1, "Dune")
        }
        try queue.close()
        return folder
    }

    private func copies() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("EasyDock-layout-") }
    }

    @Test func theOldArrangementComesOverAndItsFileIsLeftAsItWas() throws {
        let folder = try oldFile()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("db")
        let before = try Data(contentsOf: file)
        let dateBefore = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let copiesBefore = copies()
        #expect(LegacyLayoutImporter.exists(in: folder))

        let layout = try LegacyLayoutImporter.layout(of: Fixture.apps(7), capacity: 35, in: folder)
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0] == [.app(Fixture.path("Cedar")), .app(Fixture.path("Atlas"))])
        let tools = try #require(layout.folders.first)
        #expect(tools.name == "Tools" && tools.apps == [Fixture.path("Ember"), Fixture.path("Birch")])
        // Apps the old grid didn't have come after its last item.
        #expect(Array(layout.pages[1].dropFirst()) == [.app(Fixture.path("Dune")), .app(Fixture.path("Fjord")), .app(Fixture.path("Grove"))])

        #expect(try Data(contentsOf: file) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == dateBefore)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["db"])
        #expect(copies() == copiesBefore)
    }

    @Test func aMacWithoutTheFileHasNothingToBringOver() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID().uuidString)")
        #expect(!LegacyLayoutImporter.exists(in: folder))
        #expect(!LegacyLayoutImporter.exists(in: nil))
        #expect(throws: LegacyLayoutImporter.Failure.self) { try LegacyLayoutImporter.layout(of: Fixture.apps(3), capacity: 35, in: folder) }
    }

    @Test func aFileThatIsNotTheOldGridsIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("broken-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("not a database".utf8).write(to: folder.appendingPathComponent("db"))
        let copiesBefore = copies()
        #expect(throws: (any Error).self) { try LegacyLayoutImporter.layout(of: Fixture.apps(3), capacity: 35, in: folder) }
        #expect(copies() == copiesBefore)
    }

    /// A controller of made-up apps that never shows its window, listening
    /// for a notification of its own: the app the tests run in has the
    /// real controller, which must not hear any of this.
    private func controller(named name: Notification.Name = Notification.Name("test.allapps.\(UUID().uuidString)")) throws -> LauncherController {
        let store = try Fixture.store()
        let controller = LauncherController(toggleName: name)
        controller.makeStore = { store }
        controller.scan = { MainActor.assumeIsolated { Fixture.apps(7) } }
        controller.legacyFolder = nil
        controller.isEnabled = { true }
        controller.showsOnScreen = false
        return controller
    }

    @Test func aPinchShowsTheGridAndASpreadHidesIt() throws {
        let controller = try controller()
        controller.pinched(.spread)
        #expect(!controller.isOpen)
        controller.pinched(.pinch)
        #expect(controller.isOpen)
        // A second pinch leaves it as it is.
        controller.pinched(.pinch)
        #expect(controller.isOpen)
        controller.pinched(.spread)
        #expect(!controller.isOpen)

        controller.isEnabled = { false }
        controller.pinched(.pinch)
        #expect(!controller.isOpen)
    }

    @Test func onlyTheFingersPressingATrackpadAreRead() {
        // Three touches as a trackpad hands them over, 96 bytes each: one
        // pressing, one coming down, one only near the pad.
        let touches = UnsafeMutableRawPointer.allocate(byteCount: 96 * 3, alignment: 8)
        defer { touches.deallocate() }
        touches.initializeMemory(as: UInt8.self, repeating: 0, count: 96 * 3)
        let made: [(state: Int32, x: Float, y: Float)] = [(4, 0.25, 0.5), (3, 0.75, 1), (2, 0.5, 0.5)]
        for (index, touch) in made.enumerated() {
            (touches + index * 96).storeBytes(of: touch.state, toByteOffset: 20, as: Int32.self)
            (touches + index * 96).storeBytes(of: touch.x, toByteOffset: 32, as: Float.self)
            (touches + index * 96).storeBytes(of: touch.y, toByteOffset: 36, as: Float.self)
        }
        #expect(PrivateAPIs.fingersDown(touches, count: 3) == [.init(x: 0.25, y: 0.5), .init(x: 0.75, y: 1)])
        #expect(PrivateAPIs.fingersDown(touches, count: 0).isEmpty)
    }

    @Test func theDockIconsNotificationShowsTheGridAndTheNextOneHidesIt() async throws {
        let name = Notification.Name("test.allapps.\(UUID().uuidString)")
        let controller = try controller(named: name)
        controller.start()
        func post() async throws {
            DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
            try await Task.sleep(for: .milliseconds(300))
        }
        try await post()
        #expect(controller.isOpen)
        try await post()
        #expect(!controller.isOpen)

        // Turned off in Settings, nothing shows it.
        controller.isEnabled = { false }
        try await post()
        controller.toggle()
        #expect(!controller.isOpen)
    }

    @Test func openingAnAppOrAnotherAppComingForwardClosesTheGrid() throws {
        let controller = try controller()
        var opened: [String] = []
        controller.opener = { opened.append($0.name) }
        controller.show()
        let model = try #require(controller.model)
        #expect(controller.isOpen)
        model.activate(model.tiles(onPage: 0)[2])
        #expect(opened == ["Cedar"] && !controller.isOpen)

        controller.show()
        controller.appCameToFront(ProcessInfo.processInfo.processIdentifier)
        #expect(controller.isOpen)
        controller.appCameToFront(1)
        #expect(!controller.isOpen)

        // A closed grid has let go of its window; what was typed is gone.
        controller.show()
        model.searchText = "ce"
        model.escape()
        #expect(controller.isOpen && model.searchText.isEmpty)
        model.escape()
        #expect(!controller.isOpen)
        #expect(opened == ["Cedar"])
    }

    @Test func theDockIconIsNotOneOfTheApps() {
        let helper = LauncherApp(path: "/Applications/Example.app/Contents/Helpers/All Apps.app", resolvedPath: "/Applications/Example.app/Contents/Helpers/All Apps.app",
                                 bundleID: AppScanner.helperBundleID, name: "All Apps")
        let catalog = AppCatalog.catalog(Fixture.apps(3) + [helper], excluding: [AppScanner.helperBundleID])
        #expect(catalog.map(\.name) == ["Atlas", "Birch", "Cedar"])
        #expect(AppScanner.helperBundleID == (Bundle.main.bundleIdentifier ?? "") + ".allapps")
        #expect(LauncherController.toggleNotification.rawValue == AppScanner.helperBundleID + ".toggle")
    }

    @Test func theControllerBringsItOverAndArrangesAfresh() throws {
        let folder = try oldFile()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Fixture.store()
        let controller = LauncherController()
        controller.makeStore = { store }
        controller.scan = { MainActor.assumeIsolated { Fixture.apps(7) } }
        controller.legacyFolder = folder
        var opened = 0
        controller.opener = { _ in opened += 1 }
        #expect(controller.canImportOldArrangement)
        #expect(controller.importOldArrangement())
        let model = try #require(controller.model)
        #expect(model.layout.folders.map(\.name) == ["Tools"])
        #expect(Fixture.shape(try store.load(capacity: 35)?.layout) == Fixture.shape(model.layout))

        controller.arrangeAfresh()
        #expect(model.layout.folders.isEmpty)
        #expect(Fixture.names(model.tiles(onPage: 0)) == ["Atlas", "Birch", "Cedar", "Dune", "Ember", "Fjord", "Grove"])

        controller.legacyFolder = nil
        #expect(!controller.canImportOldArrangement && !controller.importOldArrangement())
        // Nothing here shows the grid or opens an app.
        #expect(!controller.isOpen && opened == 0)
    }
}

@MainActor
@Suite struct LauncherHotKeyTests {
    /// Carbon knows a shortcut by its action's place in the list: a new
    /// action must not move the old ones.
    @Test func theOldShortcutsKeepTheirNumbers() {
        let expected: [(HotKeyAction, UInt32)] = [(.togglePanel, 1), (.clipboardPanel, 2), (.keepAwake, 3), (.pickColor, 4), (.pinWindow, 5),
                                                 (.dropZone, 6), (.scanCode, 7), (.launcher, 8)]
        for (action, id) in expected { #expect(action.carbonID == id) }
        #expect(HotKeyAction.allCases.count == expected.count)
    }

    @Test func theGridsShortcutIsItsOwn() {
        let launcher = HotKeyAction.launcher.defaultHotKey
        #expect(launcher == HotKey(keyCode: UInt32(kVK_ANSI_L), carbonModifiers: UInt32(controlKey | optionKey)))
        #expect(launcher.displayString == "⌃⌥L")
        let defaults = HotKeyAction.allCases.map(\.defaultHotKey)
        for (index, hotKey) in defaults.enumerated() { #expect(!defaults[(index + 1)...].contains(hotKey)) }
        #expect(HotKeyAction.launcher.keyCodeSetting == "hotkey.launcher.keyCode")
    }
}

/// Draws the grid to PNG files for a look at the layout, on three screen
/// sizes, in light and dark, English and Vietnamese: run only when asked,
/// with `TEST_RUNNER_EASYDOCK_RENDER_DIR=<folder>`. The apps and their
/// icons are made up here; no window is put on a screen, so the desktop
/// behind the grid is a picture drawn here and not a blur.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"] != nil))
struct LauncherRenderTests {
    private static let english = ["Atlas", "Birch Notes", "Cedar Mail", "Dune", "Ember Music", "Fjord Maps", "Grove", "Harbor Photos", "Iris", "Juniper Calendar",
                                  "Kelp", "Lumen Reader", "Maple", "Nimbus Weather", "Orchid", "Pebble Tasks", "Quill Writer", "Reed", "Sable Terminal",
                                  "Tundra Backup and Restore Assistant", "Umber", "Vale Clock", "Willow", "Xenia Contacts", "Yarrow", "Zephyr Player"]
    private static let vietnamese = ["Bản đồ", "Ghi chú nhanh", "Thư", "Lịch", "Nhạc", "Ảnh gia đình", "Máy tính", "Thời tiết", "Danh bạ", "Nhắc việc",
                                     "Đồng hồ", "Sách", "Từ điển", "Trình soạn thảo văn bản đa ngôn ngữ", "Tệp", "Cài đặt"]
    private static let symbols = ["map.fill", "note.text", "envelope.fill", "calendar", "music.note", "photo.fill", "plus.forwardslash.minus", "cloud.sun.fill",
                                  "person.crop.circle.fill", "checklist", "clock.fill", "book.fill", "character.book.closed.fill", "doc.text.fill", "folder.fill",
                                  "gearshape.fill", "terminal.fill", "paintbrush.fill", "gamecontroller.fill", "globe", "cart.fill", "camera.fill", "mic.fill",
                                  "film.fill", "leaf.fill", "bolt.fill"]
    private static let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.20, 0.55, 0.95), (0.98, 0.62, 0.16), (0.24, 0.72, 0.45), (0.92, 0.30, 0.36), (0.56, 0.42, 0.90),
                                                                 (0.12, 0.70, 0.74), (0.36, 0.40, 0.48), (0.95, 0.44, 0.62), (0.80, 0.68, 0.20)]

    /// A made-up icon: a rounded square of one colour with a white symbol.
    private func icon(_ index: Int, pixels: Int) -> CGImage? {
        let image = NSImage(size: NSSize(width: pixels, height: pixels), flipped: false) { rect in
            let color = Self.colors[index % Self.colors.count]
            let inset = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
            let path = NSBezierPath(roundedRect: inset, xRadius: inset.width * 0.225, yRadius: inset.width * 0.225)
            NSGradient(starting: NSColor(srgbRed: min(color.0 + 0.12, 1), green: min(color.1 + 0.12, 1), blue: min(color.2 + 0.12, 1), alpha: 1),
                       ending: NSColor(srgbRed: color.0 * 0.82, green: color.1 * 0.82, blue: color.2 * 0.82, alpha: 1))?.draw(in: path, angle: -90)
            let configuration = NSImage.SymbolConfiguration(pointSize: rect.width * 0.34, weight: .semibold).applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: Self.symbols[index % Self.symbols.count], accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = symbol.size
                symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
            return true
        }
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func apps(_ names: [String], count: Int) -> [LauncherApp] {
        (0..<count).map { index in
            let name = index < names.count ? names[index] : "\(names[index % names.count]) \(index / names.count + 1)"
            return LauncherApp(path: "/Applications/Made up \(index).app", resolvedPath: "/Applications/Made up \(index).app", bundleID: "com.example.app\(index)", name: name)
        }
    }

    /// Stands in for the desktop the real window blurs.
    private final class Desktop: NSView {
        var dark = false
        override func draw(_ dirtyRect: NSRect) {
            let colors = dark ? [NSColor(srgbRed: 0.10, green: 0.12, blue: 0.20, alpha: 1), NSColor(srgbRed: 0.20, green: 0.16, blue: 0.28, alpha: 1)]
                : [NSColor(srgbRed: 0.72, green: 0.80, blue: 0.90, alpha: 1), NSColor(srgbRed: 0.90, green: 0.86, blue: 0.82, alpha: 1)]
            NSGradient(colors: colors)?.draw(in: bounds, angle: 60)
        }
    }

    private func write(_ view: NSView, to file: URL) throws {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: file)
    }

    @Test func renderTheGrid() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["EASYDOCK_RENDER_DIR"]))
        let picked = UserDefaults.standard.string(forKey: "languagePreference")
        defer { UserDefaults.standard.set(picked, forKey: "languagePreference") }
        let runs: [(String, NSAppearance.Name, CGSize)] = [("en", .aqua, CGSize(width: 1800, height: 1169)), ("vi", .darkAqua, CGSize(width: 1800, height: 1169)),
                                                           ("vi", .aqua, CGSize(width: 1280, height: 720)), ("en", .darkAqua, CGSize(width: 2560, height: 1440))]
        for (language, appearance, size) in runs {
            UserDefaults.standard.set(language, forKey: "languagePreference")
            let dark = appearance == .darkAqua
            let name = "\(language)-\(dark ? "dark" : "light")-\(Int(size.width))"
            let catalog = apps(language == "vi" ? Self.vietnamese + Self.english : Self.english + Self.vietnamese, count: 58)
            let model = LauncherModel()
            model.newFolderName = language == "vi" ? "Chưa đặt tên" : "Untitled"
            model.load(catalog, utilitiesFolderName: language == "vi" ? "Khác" : "Other")
            // Two folders on the first page: one of two apps, one of many.
            let first = model.tiles(onPage: 0)
            model.drop(first[3].id, .onto(1), onPage: 0)
            for tile in model.tiles(onPage: 1).prefix(11) { model.drop(tile.id, .onto(5), onPage: 0) }
            model.showPage(0)

            let icons = IconThumbnails(folder: FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString)"))
            let grid = LauncherGrid(size: size, top: 98, bottom: 126)
            for (index, app) in catalog.enumerated() {
                if let image = icon(index, pixels: Int(grid.iconSize * 2)) { icons.insert(image, for: app.path) }
            }
            let root = LauncherRootView(model: model, icons: icons)
            root.chrome = .init(top: 24, bottom: 70)
            model.onChange = { [weak root] in root?.sync(animated: false) }
            let desktop = Desktop(frame: NSRect(origin: .zero, size: size))
            desktop.dark = dark
            root.frame = desktop.bounds
            desktop.addSubview(root)
            let window = NSWindow(contentRect: desktop.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = desktop
            defer { window.close() }
            root.sync(animated: false)

            try write(desktop, to: folder.appendingPathComponent("grid-pages-\(name).png"))
            model.moveSelection(right: 1, down: 0)
            model.moveSelection(right: 1, down: 0)
            try write(desktop, to: folder.appendingPathComponent("grid-keys-\(name).png"))
            model.clearSelection()

            let big = try #require(model.layout.folders.max { $0.apps.count < $1.apps.count })
            model.activate(.folder(big))
            try write(desktop, to: folder.appendingPathComponent("grid-folder-\(name).png"))
            model.closeFolder()
            model.clearSelection()

            model.searchText = language == "vi" ? "ban" : "ma"
            try write(desktop, to: folder.appendingPathComponent("grid-search-\(name).png"))
            model.searchText = "qqqq"
            try write(desktop, to: folder.appendingPathComponent("grid-nothing-\(name).png"))
            model.searchText = ""

            root.ask(language == "vi" ? "Xếp app theo cách macOS từng xếp trước đây?" : "Arrange the apps the way macOS had them before?",
                     yes: language == "vi" ? "Dùng cách xếp đó" : "Use That Arrangement", no: language == "vi" ? "Để sau" : "Not Now") { _ in }
            try write(desktop, to: folder.appendingPathComponent("grid-question-\(name).png"))
        }
    }
}
