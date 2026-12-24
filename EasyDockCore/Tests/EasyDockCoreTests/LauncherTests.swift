import Foundation
import GRDB
import Testing
@testable import EasyDockCore

@Suite struct AppCatalogTests {
    /// A made-up disk: folders by their path.
    private let disk: [String: [AppCatalog.Entry]] = [
        "/Applications": [.init(name: "Zeta.app", isDirectory: true), .init(name: "Alpha.app", isDirectory: true),
                          .init(name: "Utilities", isDirectory: true), .init(name: "Suite.localized", isDirectory: true),
                          .init(name: ".hidden.app", isDirectory: true), .init(name: "notes.txt", isDirectory: false)],
        "/Applications/Utilities": [.init(name: "Tool.app", isDirectory: true), .init(name: "Deep", isDirectory: true)],
        "/Applications/Utilities/Deep": [.init(name: "Third.app", isDirectory: true), .init(name: "Deeper", isDirectory: true)],
        "/Applications/Utilities/Deep/Deeper": [.init(name: "Fourth.app", isDirectory: true)],
        "/Applications/Suite.localized": [.init(name: "Member.app", isDirectory: true)],
        // What an app carries inside it is never looked at.
        "/Applications/Alpha.app": [.init(name: "Contents", isDirectory: true)],
        "/Applications/Alpha.app/Contents": [.init(name: "Helper.app", isDirectory: true)],
        "/Users/me/Applications": [.init(name: "Web.app", isDirectory: true)],
    ]

    @Test func appsAreFoundThreeFoldersDeepAndNeverInsideAnApp() {
        let found = AppCatalog.appPaths(under: ["/Applications", "/System/Applications", "/Users/me/Applications"]) { disk[$0] ?? [] }
        #expect(found == [
            "/Applications/Alpha.app", "/Applications/Suite.localized/Member.app", "/Applications/Utilities/Deep/Third.app",
            "/Applications/Utilities/Tool.app", "/Applications/Zeta.app", "/Users/me/Applications/Web.app",
        ])
    }

    @Test func theFoldersLookedInAreTheThreeAUserPutsAppsIn() {
        #expect(AppCatalog.roots(home: "/Users/me") == ["/Applications", "/System/Applications", "/Users/me/Applications"])
    }

    @Test func anAppReachedByALinkAndByItsOwnPathIsOneApp() {
        let link = LauncherApp(path: "/Applications/Browser.app", resolvedPath: "/System/Volumes/Apps/Browser.app", bundleID: "com.example.browser",
                               name: "Browser")
        let itself = LauncherApp(path: "/System/Volumes/Apps/Browser.app", bundleID: "com.example.browser", name: "Browser")
        let twin = LauncherApp(path: "/Applications/Editor Beta.app", bundleID: "com.example.editor", name: "Editor Beta")
        let editor = LauncherApp(path: "/Applications/Editor.app", bundleID: "com.example.editor", name: "Editor")
        let helper = LauncherApp(path: "/Applications/Host.app/Contents/Helpers/Grid.app", bundleID: "com.example.host.grid", name: "Grid")
        let catalog = AppCatalog.catalog([link, itself, twin, editor, helper], excluding: ["com.example.host.grid"])
        // Two apps that share a bundle identifier are both there.
        #expect(catalog.map(\.path) == ["/Applications/Browser.app", "/Applications/Editor Beta.app", "/Applications/Editor.app"])
    }

    @Test func whereAnAppComesFromAndItsEnglishName() {
        #expect(LauncherApp(path: "/System/Applications/Clock.app", name: "Đồng hồ").origin == .system)
        #expect(LauncherApp(path: "/System/Applications/Utilities/Terminal.app", name: "Terminal").origin == .utilities)
        #expect(LauncherApp(path: "/Applications/Utilities/Tool.app", name: "Tool").origin == .utilities)
        #expect(LauncherApp(path: "/Applications/Editor.app", name: "Editor").origin == .other)
        #expect(LauncherApp(path: "/Applications/Browser.app", resolvedPath: "/System/Cryptexes/App/System/Applications/Browser.app",
                            name: "Browser").origin == .system)
        #expect(LauncherApp(path: "/System/Applications/Clock.app", name: "Đồng hồ").fileName == "Clock")
    }
}

@Suite struct LauncherLayoutTests {
    private typealias Item = LauncherLayout.Item

    private func layout(_ pages: [[String]], capacity: Int = 4) -> LauncherLayout {
        LauncherLayout(pages: pages.map { $0.map(Item.app) }, capacity: capacity)
    }

    /// Pages as text: an app by its name, a folder as "name[a b]".
    private func shape(_ layout: LauncherLayout) -> [[String]] {
        layout.pages.map { page in
            page.map { item in
                switch item {
                case .app(let path): path
                case .folder(let folder): "\(folder.name)[\(folder.apps.joined(separator: " "))]"
                }
            }
        }
    }

    /// The promise of the type, checked after every edit below.
    private func expectSound(_ layout: LauncherLayout, _ comment: Comment? = nil) {
        #expect(Set(layout.apps).count == layout.apps.count, comment)
        #expect(layout.pages.allSatisfy { !$0.isEmpty && $0.count <= layout.capacity }, comment)
        #expect(layout.folders.allSatisfy { !$0.apps.isEmpty }, comment)
        #expect(Set(layout.folders.map(\.id)).count == layout.folders.count, comment)
    }

    @Test func whatIsReadInIsMadeSound() {
        let folder = Item.folder(.init(id: 7, name: "F", apps: ["b", "x", "x"]))
        let read = LauncherLayout(pages: [[.app("a"), .app("b"), folder, .app("c"), .app("d"), .app("e")], [], [.app("a"),
                                         .folder(.init(id: 7, name: "twin", apps: ["y"])), .folder(.init(id: 9, name: "empty", apps: []))]],
                                  capacity: 4)
        // "b" stays where it came first; what a page can't hold moves on.
        #expect(shape(read) == [["a", "b", "F[x]", "c"], ["d", "e"]])
        expectSound(read)
    }

    @Test func anItemMovesToASlotAndTheOthersMakeRoom() {
        let start = layout([["a", "b", "c"], ["d", "e"]])
        #expect(shape(start.moving(.app("c"), toPage: 0, index: 0)) == [["c", "a", "b"], ["d", "e"]])
        #expect(shape(start.moving(.app("a"), toPage: 1, index: 1)) == [["b", "c"], ["d", "a", "e"]])
        // Past the end is the end; one past the last page is a new page.
        #expect(shape(start.moving(.app("a"), toPage: 1, index: 99)) == [["b", "c"], ["d", "e", "a"]])
        #expect(shape(start.moving(.app("a"), toPage: 2, index: 0)) == [["b", "c"], ["d", "e"], ["a"]])
        #expect(shape(start.moving(.app("a"), toPage: 9, index: 0)) == [["b", "c"], ["d", "e"], ["a"]])
        // The last one of a page leaves no empty page behind.
        #expect(shape(layout([["a"], ["b"]]).moving(.app("a"), toPage: 1, index: 0)) == [["a", "b"]])
        #expect(start.moving(.app("nothing"), toPage: 0, index: 0) == start)
    }

    @Test func aFullPageSendsItsLastItemOn() {
        let start = layout([["a", "b", "c", "d"], ["e", "f", "g", "h"], ["i"]])
        let moved = start.moving(.app("i"), toPage: 0, index: 1)
        #expect(shape(moved) == [["a", "i", "b", "c"], ["d", "e", "f", "g"], ["h"]])
        expectSound(moved)
        // With no page after it, one is made.
        #expect(shape(layout([["a", "b", "c", "d"], ["e"]]).moving(.app("e"), toPage: 0, index: 0)) == [["e", "a", "b", "c"], ["d"]])
    }

    @Test func droppingAnAppOnAnAppMakesAFolderWhereTheTargetStood() {
        let start = layout([["a", "b", "c"], ["d"]])
        let made = start.makingFolder(named: "New", of: "d", onto: "b")
        #expect(shape(made) == [["a", "New[b d]", "c"]])
        #expect(made.folder(holding: "d")?.name == "New")
        expectSound(made)
        #expect(start.makingFolder(named: "New", of: "a", onto: "a") == start)
        #expect(start.makingFolder(named: "New", of: "a", onto: "nothing") == start)
        // A second folder gets a number of its own.
        let two = made.makingFolder(named: "Two", of: "a", onto: "c")
        #expect(Set(two.folders.map(\.id)).count == 2)
        #expect(shape(two) == [["New[b d]", "Two[c a]"]])
    }

    @Test func appsGoIntoAFolderMoveWithinItAndComeOut() throws {
        let start = layout([["a", "b", "c", "d"]]).makingFolder(named: "F", of: "b", onto: "a")
        let id = try #require(start.folders.first?.id)
        let added = start.adding("c", toFolder: id)
        #expect(shape(added) == [["F[a b c]", "d"]])
        #expect(shape(added.adding("c", toFolder: id, at: 0)) == [["F[c a b]", "d"]])
        // Out of the folder to a slot of the page.
        let out = added.moving(.app("a"), toPage: 0, index: 2)
        #expect(shape(out) == [["F[b c]", "d", "a"]])
        expectSound(out)
        // The folder goes when its last app does, not before.
        let one = out.moving(.app("b"), toPage: 0, index: 0)
        #expect(shape(one) == [["b", "F[c]", "d", "a"]])
        #expect(shape(one.moving(.app("c"), toPage: 0, index: 0)) == [["c", "b", "d", "a"]])
        #expect(start.adding("nothing", toFolder: id) == start)
        #expect(start.adding("c", toFolder: 99) == start)
    }

    @Test func aFolderMovesAsOneAndIsRenamed() throws {
        let start = layout([["a", "b", "c"], ["d"]]).makingFolder(named: "F", of: "b", onto: "a")
        let id = try #require(start.folders.first?.id)
        #expect(shape(start.moving(.folder(id), toPage: 1, index: 1)) == [["c"], ["d", "F[a b]"]])
        #expect(shape(start.renamingFolder(id, to: "Games")) == [["Games[a b]", "c"], ["d"]])
        #expect(start.renamingFolder(99, to: "x") == start)
    }

    @Test func aFoldersAppsAreShownAPageAtATime() throws {
        let start = layout([["a", "b", "c", "d"]], capacity: 2)
        var folder = start.makingFolder(named: "F", of: "b", onto: "a")
        let id = try #require(folder.folders.first?.id)
        folder = folder.adding("c", toFolder: id).adding("d", toFolder: id)
        #expect(folder.pages(ofFolder: id) == [["a", "b"], ["c", "d"]])
        #expect(folder.pages(ofFolder: 99).isEmpty)
    }

    @Test func newAppsComeAfterTheLastItemAndGoneAppsLeave() throws {
        let start = layout([["a", "b", "c", "d"], ["e", "f"]]).makingFolder(named: "F", of: "f", onto: "e")
        #expect(shape(start.appending(["g", "a", "g", "h", "i", "j"])) == [["a", "b", "c", "d"], ["F[e f]", "g", "h", "i"], ["j"]])
        #expect(shape(LauncherLayout(capacity: 4).appending(["a"])) == [["a"]])
        let removed = start.removing(["a", "e", "f"])
        #expect(shape(removed) == [["b", "c", "d"]])
        expectSound(removed)
    }

    @Test func theLayoutFollowsTheAppsOnTheMac() {
        func app(_ path: String, _ bundleID: String? = nil) -> LauncherApp {
            LauncherApp(path: path, bundleID: bundleID, name: (path as NSString).lastPathComponent)
        }
        let start = layout([["/a/Editor.app", "/a/Gone.app", "/a/Twin.app"], ["/a/Stays.app"]])
        let known = ["/a/Editor.app": "com.example.editor", "/a/Gone.app": "com.example.gone", "/a/Twin.app": "com.example.twin"]
        let catalog = [app("/a/Stays.app"), app("/b/Editor.app", "com.example.editor"), app("/b/Twin 1.app", "com.example.twin"),
                       app("/b/Twin 2.app", "com.example.twin"), app("/b/Zebra.app"), app("/b/alpha.app")]
        let now = start.reconciled(with: catalog, bundleIDs: known)
        // The editor moved and keeps its slot, and the pages stay as they were arranged. Which of two twins is the
        // old one can't be told, so both are new: after the last item, by name, on a new page when that one is full.
        #expect(shape(now) == [["/b/Editor.app"], ["/a/Stays.app", "/b/alpha.app", "/b/Twin 1.app", "/b/Twin 2.app"], ["/b/Zebra.app"]])
        expectSound(now)
        #expect(start.reconciled(with: [], bundleIDs: known).pages.isEmpty)
    }

    @Test func aGridStartsWithTheSystemsAppsAFolderOfUtilitiesThenTheRest() {
        let catalog = [
            LauncherApp(path: "/Applications/Zeta.app", name: "Zeta"), LauncherApp(path: "/System/Applications/Notes.app", name: "Ghi chú"),
            LauncherApp(path: "/System/Applications/Utilities/Terminal.app", name: "Terminal"),
            LauncherApp(path: "/System/Applications/Calendar.app", name: "Calendar"), LauncherApp(path: "/Applications/app 10.app", name: "app 10"),
            LauncherApp(path: "/Applications/app 9.app", name: "app 9"),
        ]
        let start = LauncherLayout.initial(catalog, capacity: 35, utilitiesFolderName: "Other")
        #expect(shape(start) == [["/System/Applications/Calendar.app", "/System/Applications/Notes.app",
                                  "Other[/System/Applications/Utilities/Terminal.app]", "/Applications/app 9.app", "/Applications/app 10.app",
                                  "/Applications/Zeta.app"]])
        // No utilities, no folder.
        #expect(LauncherLayout.initial(Array(catalog.prefix(2)), capacity: 35, utilitiesFolderName: "Other").folders.isEmpty)
        #expect(LauncherLayout.initial(catalog, capacity: 2, utilitiesFolderName: "Other").pages.count == 3)
    }

    @Test func noRunOfEditsMakesALayoutThatIsNotSound() throws {
        var layout = layout([(0..<9).map { "app\($0)" }], capacity: 4)
        var random = SystemRandomNumberGenerator()
        for step in 0..<400 {
            let apps = layout.apps
            let app = try #require(apps.randomElement(using: &random))
            switch Int.random(in: 0..<6, using: &random) {
            case 0: layout = layout.moving(.app(app), toPage: Int.random(in: 0...layout.pages.count, using: &random), index: Int.random(in: 0..<6, using: &random))
            case 1: layout = layout.makingFolder(named: "F\(step)", of: app, onto: apps.randomElement(using: &random) ?? app)
            case 2: if let folder = layout.folders.randomElement(using: &random) { layout = layout.adding(app, toFolder: folder.id) }
            case 3: if let folder = layout.folders.randomElement(using: &random) {
                layout = layout.moving(.folder(folder.id), toPage: Int.random(in: 0...layout.pages.count, using: &random), index: 0)
            }
            case 4: layout = layout.appending(["new\(step)"])
            default: if apps.count > 6 { layout = layout.removing([app]) }
            }
            expectSound(layout, "after step \(step)")
        }
    }
}

@Suite struct LauncherGridTests {
    /// The two screens this was measured on, in points.
    private static let screens = [CGSize(width: 2560, height: 1440), CGSize(width: 1800, height: 1169), CGSize(width: 1280, height: 720)]

    @Test(arguments: screens)
    func thirtyFiveSlotsFitTheScreenWithoutOverlapping(_ size: CGSize) {
        let grid = LauncherGrid(size: size, top: 110, bottom: 150)
        #expect(grid.capacity == 35)
        // Smaller on the smallest screen, never larger than an icon is drawn.
        #expect(grid.iconSize >= 40 && grid.iconSize <= 128)
        #expect(grid.iconSize == [2560: 128, 1800: 126, 1280: 44][size.width])
        let all = CGRect(origin: .zero, size: size)
        for slot in 0..<grid.capacity {
            let frame = grid.frame(ofSlot: slot)
            let icon = grid.iconFrame(ofSlot: slot)
            #expect(all.contains(frame))
            #expect(frame.contains(icon))
            // The name fits under the icon, inside the slot.
            #expect(icon.maxY + LauncherGrid.labelHeight <= frame.maxY + 0.5)
            #expect(frame.minY >= 110 && frame.maxY <= size.height - 150 + 0.5)
            if slot % grid.columns > 0 { #expect(grid.iconFrame(ofSlot: slot - 1).maxX < icon.minX) }
        }
        // The same margin on both sides.
        #expect(abs(grid.bounds.minX - (size.width - grid.bounds.maxX)) <= 1)
    }

    @Test(arguments: screens)
    func aSlotsOwnMiddleLeadsBackToTheSlot(_ size: CGSize) {
        let grid = LauncherGrid(size: size, top: 110, bottom: 150)
        for slot in 0..<grid.capacity {
            let frame = grid.frame(ofSlot: slot)
            #expect(grid.slot(at: CGPoint(x: frame.midX, y: frame.midY)) == slot)
            #expect(grid.slot(at: CGPoint(x: frame.minX + 1, y: frame.minY + 1)) == slot)
        }
        #expect(grid.slot(at: CGPoint(x: 2, y: 2)) == nil)
        #expect(grid.slot(at: CGPoint(x: size.width / 2, y: size.height - 10)) == nil)
    }

    @Test func whereADraggedIconIsLetGoSaysWhatHappens() {
        let grid = LauncherGrid(size: CGSize(width: 1800, height: 1169), top: 110, bottom: 150)
        let icon = grid.iconFrame(ofSlot: 3)
        let slot = grid.frame(ofSlot: 3)
        // The middle of an icon: onto it. Its left and right: before and after it.
        #expect(grid.drop(at: CGPoint(x: icon.midX, y: icon.midY), count: 10) == .onto(3))
        #expect(grid.drop(at: CGPoint(x: slot.minX + 2, y: icon.midY), count: 10) == .at(3))
        #expect(grid.drop(at: CGPoint(x: slot.maxX - 2, y: icon.midY), count: 10) == .at(4))
        // Past the last item, wherever: the end.
        let far = grid.frame(ofSlot: 30)
        #expect(grid.drop(at: CGPoint(x: far.midX, y: far.midY), count: 10) == .at(10))
        #expect(grid.drop(at: CGPoint(x: grid.frame(ofSlot: 9).maxX - 2, y: grid.frame(ofSlot: 9).midY), count: 10) == .at(10))
        #expect(grid.drop(at: CGPoint(x: 1, y: 1), count: 10) == nil)
    }

    @Test func arrowKeysStopAtTheEdgesAndAtTheLastIcon() {
        let grid = LauncherGrid(size: CGSize(width: 1800, height: 1169), top: 110, bottom: 150)
        #expect(grid.slot(from: 0, movingBy: 1, rowsDown: 0, count: 10) == 1)
        #expect(grid.slot(from: 0, movingBy: -1, rowsDown: 0, count: 10) == nil)
        #expect(grid.slot(from: 6, movingBy: 1, rowsDown: 0, count: 10) == nil)
        #expect(grid.slot(from: 1, movingBy: 0, rowsDown: 1, count: 10) == 8)
        // Down into a shorter last row lands on its last icon.
        #expect(grid.slot(from: 5, movingBy: 0, rowsDown: 1, count: 10) == 9)
        #expect(grid.slot(from: 8, movingBy: 0, rowsDown: 1, count: 10) == nil)
        #expect(grid.slot(from: 9, movingBy: 1, rowsDown: 0, count: 10) == nil)
        #expect(grid.slot(from: 8, movingBy: 0, rowsDown: -1, count: 10) == 1)
        #expect(grid.slot(from: 0, movingBy: 1, rowsDown: 0, count: 0) == nil)
    }
}

@Suite struct AppSearchTests {
    private let search = AppSearch([
        ("code", ["Visual Studio Code"]), ("calc", ["Máy tính", "Calculator"]), ("cal", ["Lịch", "Calendar"]),
        ("video", ["Video Studio"]), ("notes", ["Ghi chú", "Notes"]), ("maps", ["Bản đồ", "Maps"]), ("disk", ["Đĩa", "Disk Utility"]),
        ("scan", ["Document Scanner"]),
    ])

    @Test func theStartOfANameComesBeforeTheStartOfAWordThenLettersThenAnywhere() {
        // "Visual…" and "Video…" begin with it, in the grid's order; "Disk Utility" doesn't hold it at all.
        #expect(search.results(for: "vi") == ["code", "video"])
        // A word that begins with it, then a name that holds it.
        #expect(search.results(for: "stu") == ["code", "video"])
        #expect(search.results(for: "can") == ["scan"])
        // Names that begin with it, then words that do ("Code", "chú"), then a name that only holds it.
        #expect(search.results(for: "c") == ["calc", "cal", "code", "notes", "scan"])
        #expect(search.results(for: "vsc") == ["code"])
        #expect(search.results(for: "vs") == ["code", "video"])
    }

    @Test func accentsAndCaseDoNotCountAndTheEnglishNameIsFoundToo() {
        #expect(search.results(for: "may tinh") == ["calc"])
        #expect(search.results(for: "MÁY") == ["calc"])
        #expect(search.results(for: "calcu") == ["calc"])
        #expect(search.results(for: "ghi chu") == ["notes"])
        // "đ" is a letter of its own in Vietnamese and still found by "d".
        #expect(search.results(for: "dia") == ["disk"])
        #expect(search.results(for: "ban do") == ["maps"])
        #expect(search.results(for: "  lich ") == ["cal"])
    }

    @Test func nothingTypedFindsNothing() {
        #expect(search.results(for: "").isEmpty)
        #expect(search.results(for: "   ").isEmpty)
        #expect(search.results(for: "qqq").isEmpty)
    }

    @Test func anAppIsSearchedByItsShownNameAndItsBundlesName() {
        let search = AppSearch([LauncherApp(path: "/System/Applications/Calculator.app", name: "Máy tính"),
                                LauncherApp(path: "/Applications/Editor.app", name: "Editor")])
        #expect(search.results(for: "calc") == ["/System/Applications/Calculator.app"])
        #expect(search.results(for: "may") == ["/System/Applications/Calculator.app"])
    }

    @Test func fiveHundredAppsAreSearchedWithinAKeystroke() {
        let words = ["Studio", "Photo", "Máy", "Tính", "Code", "Mail", "Bản", "Đồ", "Player", "Notes"]
        let apps = (0..<500).map { index in
            (id: "app\(index)", names: ["\(words[index % 10]) \(words[(index / 10) % 10]) \(index)", "English \(index)"])
        }
        let search = AppSearch(apps)
        let clock = ContinuousClock()
        var found = 0
        let taken = clock.measure {
            for query in ["s", "st", "stu", "may t", "e", "en", "pm", "zzz", "5", "code 1"] { found += search.results(for: query).count }
        }
        #expect(found > 0)
        // Ten keystrokes; a debug build is several times slower than the app.
        #if DEBUG
        #expect(taken < .milliseconds(500), "\(taken)")
        #else
        #expect(taken < .milliseconds(50), "\(taken)")
        #endif
    }
}

@Suite struct LegacyLayoutTests {
    /// A file with the tables of the old grid's, holding made-up apps.
    private func file(_ fill: (Database) throws -> Void) throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString).db").path
        let queue = try DatabaseQueue(path: path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE dbinfo (key VARCHAR, value VARCHAR);
                CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
                CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR, category_id INTEGER, moddate REAL, bookmark BLOB);
                CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR);
                """)
            try fill(db)
        }
        return path
    }

    private func item(_ db: Database, _ id: Int, type: Int, parent: Int, order: Int) throws {
        try db.execute(sql: "INSERT INTO items (rowid, uuid, flags, type, parent_id, ordering) VALUES (?, ?, 0, ?, ?, ?)",
                       arguments: [id, "u\(id)", type, parent, order])
    }

    private func app(_ db: Database, _ id: Int, parent: Int, order: Int, _ title: String, _ bundleID: String?, bookmark: String? = nil) throws {
        try item(db, id, type: 4, parent: parent, order: order)
        try db.execute(sql: "INSERT INTO apps (item_id, title, bundleid, bookmark) VALUES (?, ?, ?, ?)",
                       arguments: [id, title, bundleID, bookmark.map { Data($0.utf8) }])
    }

    private func sample() throws -> String {
        try file { db in
            try db.execute(sql: "INSERT INTO dbinfo VALUES ('launchpad_root', '1')")
            try item(db, 1, type: 1, parent: 0, order: 0)
            // A second root with an empty page, as the real file has.
            try item(db, 2, type: 1, parent: 0, order: 1)
            try item(db, 3, type: 3, parent: 2, order: 0)
            // Two pages, written out of order.
            try item(db, 11, type: 3, parent: 1, order: 1)
            try item(db, 10, type: 3, parent: 1, order: 0)
            try app(db, 21, parent: 10, order: 1, "Second", "com.example.second")
            try app(db, 20, parent: 10, order: 0, "First", "com.example.first")
            // A folder with two pages of its own.
            try item(db, 30, type: 2, parent: 10, order: 2)
            try db.execute(sql: "INSERT INTO groups (item_id, title) VALUES (30, 'Tools')")
            try item(db, 31, type: 3, parent: 30, order: 0)
            try item(db, 32, type: 3, parent: 30, order: 1)
            try app(db, 33, parent: 31, order: 0, "Wrench", "com.example.wrench")
            try app(db, 34, parent: 32, order: 0, "Hammer", nil, bookmark: "bookmark of hammer")
            try app(db, 40, parent: 11, order: 0, "Removed", "com.example.removed")
            try app(db, 41, parent: 11, order: 1, "Twin", "com.example.twin", bookmark: "bookmark of twin b")
            // An empty page, a kind nobody knows, a page whose parent is gone.
            try item(db, 12, type: 3, parent: 1, order: 2)
            try item(db, 50, type: 9, parent: 10, order: 3)
            try item(db, 60, type: 3, parent: 777, order: 0)
            try app(db, 61, parent: 60, order: 0, "Orphan", "com.example.orphan")
        }
    }

    @Test func pagesFoldersAndOrderAreReadAndWhatHasNoPlaceIsPassedOver() throws {
        let path = try sample()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let read = try LegacyLayout.read(copyAt: path)
        #expect(read.pages.count == 3)
        #expect(read.pages[0] == [
            .app(.init(title: "First", bundleID: "com.example.first")), .app(.init(title: "Second", bundleID: "com.example.second")),
            .folder(name: "Tools", apps: [.init(title: "Wrench", bundleID: "com.example.wrench"),
                                           .init(title: "Hammer", bundleID: nil, bookmark: Data("bookmark of hammer".utf8))]),
        ])
        #expect(read.pages[1].count == 2)
        #expect(read.pages[2].isEmpty)
        #expect(read.appCount == 6)
        // The second root and its page, the unknown kind, the orphaned page and its app.
        #expect(read.skipped == 5)
    }

    @Test func theOldOrderBecomesALayoutOfTheAppsStillThere() throws {
        let path = try sample()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let read = try LegacyLayout.read(copyAt: path)
        let catalog = [
            LauncherApp(path: "/a/Zulu.app", bundleID: "com.example.zulu", name: "Zulu"),
            LauncherApp(path: "/a/First.app", bundleID: "com.example.first", name: "First"),
            LauncherApp(path: "/a/Second.app", bundleID: "com.example.second", name: "Second"),
            LauncherApp(path: "/a/Wrench.app", bundleID: "com.example.wrench", name: "Wrench"),
            LauncherApp(path: "/link/Hammer.app", resolvedPath: "/real/Hammer.app", bundleID: "com.example.hammer", name: "Hammer"),
            LauncherApp(path: "/a/Twin A.app", bundleID: "com.example.twin", name: "Twin A"),
            LauncherApp(path: "/a/Twin B.app", bundleID: "com.example.twin", name: "Twin B"),
            LauncherApp(path: "/a/Alpha.app", bundleID: "com.example.alpha", name: "Alpha"),
        ]
        let layout = LegacyLayout.layout(from: read, catalog: catalog, capacity: 35) { bookmark in
            ["bookmark of hammer": "/real/Hammer.app", "bookmark of twin b": "/a/Twin B.app"][String(decoding: bookmark, as: UTF8.self)]
        }
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0] == [.app("/a/First.app"), .app("/a/Second.app"),
                                    .folder(.init(id: 1, name: "Tools", apps: ["/a/Wrench.app", "/link/Hammer.app"]))])
        // "Removed" is gone; two apps share the twin's identifier, so its bookmark says which; the rest come after, by name.
        #expect(layout.pages[1] == [.app("/a/Twin B.app"), .app("/a/Alpha.app"), .app("/a/Twin A.app"), .app("/a/Zulu.app")])
    }

    @Test func aFileThatIsNotTheOldGridsIsAnErrorNotACrash() throws {
        let other = try file { db in try db.execute(sql: "DROP TABLE items") }
        defer { try? FileManager.default.removeItem(atPath: other) }
        #expect(throws: (any Error).self) { try LegacyLayout.read(copyAt: other) }
        let text = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString).db").path
        try Data("not a database".utf8).write(to: URL(fileURLWithPath: text))
        defer { try? FileManager.default.removeItem(atPath: text) }
        #expect(throws: (any Error).self) { try LegacyLayout.read(copyAt: text) }
        // No root at all: nothing to take over.
        let empty = try file { _ in }
        defer { try? FileManager.default.removeItem(atPath: empty) }
        #expect(try LegacyLayout.read(copyAt: empty).pages.isEmpty)
    }
}

@Suite struct LauncherStoreTests {
    @Test func aLayoutComesBackAsItWasStored() throws {
        let store = LauncherStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
        #expect(try store.load(capacity: 4) == nil)
        let layout = LauncherLayout(pages: [[.app("/a/One.app"), .folder(.init(id: 5, name: "Thư mục", apps: ["/a/In.app", "/a/Also.app"])),
                                             .app("/a/Two.app")], [.app("/a/Three.app")]], capacity: 4)
        let ids = ["/a/One.app": "com.example.one", "/a/In.app": "com.example.in"]
        try store.save(layout, bundleIDs: ids)
        let stored = try #require(try store.load(capacity: 4))
        #expect(stored.bundleIDs == ids)
        // Folders are numbered again by the store; everything else is the same.
        #expect(stored.layout.apps == layout.apps)
        #expect(stored.layout.pages.map(\.count) == [3, 1])
        #expect(stored.layout.folders.map(\.name) == ["Thư mục"])
        #expect(stored.layout.folders.map(\.apps) == [["/a/In.app", "/a/Also.app"]])

        // Stored again, the old rows are gone.
        try store.save(stored.layout.removing(["/a/Two.app"]), bundleIDs: [:])
        #expect(try store.load(capacity: 4)?.layout.apps == ["/a/One.app", "/a/In.app", "/a/Also.app", "/a/Three.app"])
        try store.removeAll()
        #expect(try store.load(capacity: 4) == nil)
    }

    @Test func aLayoutStoredForALargerPageIsSpreadOverSmallerOnes() throws {
        let store = LauncherStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
        try store.save(LauncherLayout(pages: [(0..<6).map { .app("/a/\($0).app") }], capacity: 35), bundleIDs: [:])
        #expect(try store.load(capacity: 4)?.layout.pages.map(\.count) == [4, 2])
    }

    @Test func aDatabaseFromBeforeTheGridGainsItsTableAndLosesNothing() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("easydock-\(UUID().uuidString).db").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        // What 2.0.2 leaves: every migration but the grid's.
        do {
            let queue = try DatabaseQueue(path: path)
            try AppDatabase.migrator.migrate(queue, upTo: "v6_appVolumes")
            let hasTable = try queue.write { db -> Bool in
                try AppSettingsStore.set(db, key: "kept", value: "yes")
                try db.execute(sql: "INSERT INTO app_volumes (bundle_id, level, muted, updated_at) VALUES ('com.example.app', 0.5, 0, 1)")
                return try db.tableExists("launcher_items")
            }
            #expect(!hasTable)
        }
        let upgraded = try AppDatabase(path: path)
        let after = try upgraded.dbQueue.read { db in
            (table: try db.tableExists("launcher_items"), kept: try AppSettingsStore.get(db, key: "kept", default: ""),
             volumes: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM app_volumes"))
        }
        #expect(after.table)
        #expect(after.kept == "yes")
        #expect(after.volumes == 1)
        #expect(try LauncherStore(dbQueue: upgraded.dbQueue).load(capacity: 35) == nil)
    }
}
