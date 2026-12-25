import Foundation

/// Finds the command that opens a new window among an app's menu items.
/// macOS has no such command of its own: each app names it as it likes, and
/// ⌘N alone won't do, since in some apps it makes a note or a message.
public enum NewWindowCommand {
    public struct Item: Sendable, Equatable {
        public var title: String
        /// AppKit gives the name of the method an item calls, where it knows it.
        public var identifier: String
        /// The key pressed with ⌘, empty for none.
        public var key: String
        /// The Accessibility bits beside ⌘: 1 Shift, 2 Option, 4 Control, 8 no ⌘.
        public var modifiers: Int

        public init(title: String, identifier: String, key: String, modifiers: Int) {
            self.title = title
            self.identifier = identifier
            self.key = key
            self.modifiers = modifiers
        }

        var isCommandN: Bool { key.uppercased() == "N" && modifiers == 0 }
    }

    /// "Window" in the languages macOS comes in, as the menus have it.
    static let windowWords = [
        "window", "cửa sổ", "fenster", "fenêtre", "ventana", "finestra", "janela", "venster", "vindue", "vindu", "fönster",
        "ikkun", "okno", "okna", "ablak", "fereastr", "prozor", "παράθυρο", "окно", "вікно", "pencere", "חלון", "نافذة",
        "विंडो", "หน้าต่าง", "jendela", "tetingkap", "ウインドウ", "ウィンドウ", "窗口", "視窗", "윈도우", "창",
    ]

    /// The place of the command in `items`, nil when the app has none.
    ///
    /// "New Window", "New Finder Window" and "New Window with Profile" are
    /// all on ⌘N; an editor whose ⌘N is a new file has its "New Window" on
    /// another key with N. The shortest title is taken there, so that a
    /// private window is never the one. Last, an app that works on
    /// documents, whose new document is a new window.
    public static func index(in items: [Item]) -> Int? {
        let windows = items.indices.filter { index in
            items[index].key.uppercased() == "N" && windowWords.contains { items[index].title.localizedCaseInsensitiveContains($0) }
        }
        return windows.first { items[$0].isCommandN }
            ?? windows.min { items[$0].title.count < items[$1].title.count }
            ?? items.firstIndex { $0.isCommandN && $0.identifier == "newDocument:" }
    }
}
