import Foundation

/// Taking chosen items out of an archive by name.
///
/// 7-Zip reads `*` and `?` in a name as wildcards, a leading `@` as a list
/// file and a leading `-` as a switch. The names therefore go in a list
/// file, one to a line, with wildcards turned off (`-spd`): then each line
/// is one exact name, and a folder's name stands for the folder and
/// everything in it.
public enum ArchiveSelection {
    public static func listFile(_ selectors: [String]) -> String {
        selectors.joined(separator: "\n") + "\n"
    }

    /// The chosen items that did not come out, by the path each should have
    /// under the folder 7-Zip wrote into. 7-Zip prints a line break in a
    /// name as "_", so such an item is asked for by a name the archive
    /// doesn't hold; 7-Zip then writes nothing and reports no error. This
    /// check is what notices.
    public static func missing(_ outputPaths: [String], exists: (String) -> Bool) -> [String] {
        outputPaths.filter { !exists($0) }
    }
}
