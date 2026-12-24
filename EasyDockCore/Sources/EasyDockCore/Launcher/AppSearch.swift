import Foundation

/// Finding an app by what is typed.
///
/// A name that begins with the text comes first, then one with a word that
/// begins with it, then one whose words begin with its letters ("vsc" for
/// Visual Studio Code), then one that has it anywhere. Accents and case
/// don't count: "may tinh" finds "Máy tính". An app is also found by the
/// name of its bundle, which is the English one on a Mac set to another
/// language.
public struct AppSearch: Sendable {
    private struct Entry: Sendable {
        let id: String
        /// Each name folded, with the words it has.
        let names: [(text: String, words: [Substring], initials: String)]
    }

    private let entries: [Entry]

    /// `apps`: in the order of the grid, which is the order of equals.
    public init(_ apps: [(id: String, names: [String])]) {
        entries = apps.map { app in
            Entry(id: app.id, names: app.names.map { name in
                let text = Self.fold(name)
                let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                return (text, words, String(words.compactMap(\.first)))
            })
        }
    }

    public init(_ apps: [LauncherApp]) {
        self.init(apps.map { ($0.path, $0.name == $0.fileName ? [$0.name] : [$0.name, $0.fileName]) })
    }

    /// Lowercase, without accents; "đ" is a letter of its own that folds to "d".
    public static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "đ", with: "d")
    }

    /// The apps that match, best first. Empty text matches nothing.
    public func results(for text: String) -> [String] {
        let query = Self.fold(text.trimmingCharacters(in: .whitespaces))
        guard !query.isEmpty else { return [] }
        var scored: [(id: String, score: Int, order: Int)] = []
        for (order, entry) in entries.enumerated() {
            if let score = entry.names.compactMap({ Self.score(query, $0.text, $0.words, $0.initials) }).max() {
                scored.append((entry.id, score, order))
            }
        }
        return scored.sorted { ($0.score, $1.order) > ($1.score, $0.order) }.map(\.id)
    }

    private static func score(_ query: String, _ text: String, _ words: [Substring], _ initials: String) -> Int? {
        if text.hasPrefix(query) { return 4 }
        if words.dropFirst().contains(where: { $0.hasPrefix(query) }) { return 3 }
        if query.count > 1, initials.hasPrefix(query) { return 2 }
        if text.contains(query) { return 1 }
        return nil
    }
}
