import Foundation

/// Changing an archive: which ones EasyDock changes, and what it has 7-Zip
/// add to one and delete from one. The change is made on a copy that is
/// checked before it takes the archive's place.
public enum ArchiveEditing {
    /// Why an archive is only read.
    public enum Refusal: Equatable, Sendable {
        /// 7-Zip writes ZIP, 7z and TAR. It doesn't write RAR, and a
        /// compressed tar would have to be made again from the start.
        case format
        /// One of several parts.
        case split
        /// Adding would leave the new files without the password, and a 7z
        /// with hidden names can't be written without it.
        case encrypted
        /// A ZIP whose names an older Windows tool stored in its own code
        /// page: 7-Zip would write the new names another way beside them.
        case oldNames
    }

    public static func refusal(format: ArchiveFormat, isTarInStream: Bool = false, isSplit: Bool, isEncrypted: Bool,
                               hasOldNames: Bool) -> Refusal? {
        guard writer(for: format) != nil, !isTarInStream else { return .format }
        if isSplit { return .split }
        if isEncrypted { return .encrypted }
        if hasOldNames { return .oldNames }
        return nil
    }

    /// The format 7-Zip writes `format` as; nil when it can't.
    public static func writer(for format: ArchiveFormat) -> CompressFormat? {
        switch format {
        case .zip: .zip
        case .sevenZip: .sevenZip
        case .tar: .tar
        default: nil
        }
    }

    /// The list file for a delete: the chosen names and, beside each, the
    /// `._` file and the `__MACOSX` entry Finder keeps its attributes in,
    /// which the window doesn't show. A name the archive doesn't hold is
    /// passed over.
    public static func deleteList(_ selectors: [String]) -> String {
        var names: [String] = []
        for selector in selectors {
            names.append(selector)
            let plain = selector.hasPrefix("./") ? String(selector.dropFirst(2)) : selector
            let folder = (plain as NSString).deletingLastPathComponent
            let double = (folder.isEmpty ? "" : folder + "/") + "._" + (plain as NSString).lastPathComponent
            names.append(double)
            if selector.hasPrefix("./") { names.append("./" + double) }
            // A folder's own entry holds the attributes of everything in it.
            names.append("__MACOSX/" + plain)
            names.append("__MACOSX/" + double)
        }
        return ArchiveSelection.listFile(names)
    }

    /// The folders that lead to `folder`, the way 7-Zip names it, as the
    /// folders to make on disk for what goes into it. nil for a name that
    /// would lead out of the folder they are made in.
    public static func components(ofFolder folder: String) -> [String]? {
        let plain = folder.hasPrefix("./") ? String(folder.dropFirst(2)) : folder
        guard !plain.isEmpty else { return [] }
        let parts = plain.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !plain.hasPrefix("/"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else { return nil }
        return parts
    }

    /// Which of `existing`, the names a folder of the archive holds, an
    /// item called one of `added` takes the place of: the same name whatever
    /// its case and whichever way its accents are written, as on a Mac's
    /// disk.
    public static func replaced(by added: [String], among existing: [String]) -> [String] {
        let keys = Set(added.map(key))
        return existing.filter { keys.contains(key($0)) }
    }

    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The renames that make the names of what was added NFC, for
    /// `SevenZip.renameArguments`: `entries` as they are under the added
    /// items, `folder` as the archive names the folder they went into,
    /// which keeps its name.
    public static func nfcRenames(_ entries: [String], in folder: String) -> [(from: String, to: String)] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        return CompressNaming.nfcRenames(entries).map { (prefix + $0.from, prefix + $0.to) }
    }

    /// What went wrong changing an archive.
    public enum Failure: Equatable, Sendable {
        case noSpace
        /// 7-Zip can read this archive and can't write it: a tar in the PAX
        /// form, which `tar` on a Mac makes.
        case notWritable
        /// 7-Zip's own last line.
        case other(String)
    }
}

extension SevenZip {
    /// `7zz d`: exactly the names in `listFile`, a folder with all it holds.
    public static func deleteArguments(format: CompressFormat, archive: String, listFile: String) -> [String] {
        ["d", "-t\(format.sevenZipType)", "-spd", "-scsUTF-8", "-bso2", "-bse2", "-bsp1", "-i@\(listFile)", "--", archive]
    }

    /// `7zz a`, run in a folder that holds what is added and nothing else,
    /// laid out as it goes into the archive; `listFile` names its top
    /// items. A `*` or `?` in a name can so match only other items that are
    /// added too. Links stay links, Finder's own files stay out, as when
    /// EasyDock makes an archive.
    public static func addArguments(format: CompressFormat, threads: Int, archive: String, listFile: String) -> [String] {
        var arguments = ["a", "-t\(format.sevenZipType)"]
        if let mx = format.sevenZipLevel(.balanced) { arguments.append("-mx\(mx)") }
        return arguments + ["-mmt=\(threads)", "-snl", "-scsUTF-8", "-bso2", "-bse2", "-bsp1"]
            + CompressNaming.excluded.map { "-xr!" + $0 } + ["-i@\(listFile)", "--", archive]
    }

    /// What went wrong changing an archive; nil when it was changed. Status
    /// 1 is a warning: files it couldn't read were left out.
    public static func editFailure(status: Int32, stderr: String) -> ArchiveEditing.Failure? {
        if stderr.contains("E_NOTIMPL") { return .notWritable }
        switch compressFailure(status: status, stderr: stderr) {
        case nil: return nil
        case .noSpace: return .noSpace
        case .clashingNames(let names): return .other(names.joined(separator: ", "))
        case .other(let message): return .other(message)
        }
    }
}
