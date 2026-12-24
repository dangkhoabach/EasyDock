import Foundation

/// A file or folder of an archive, in the tree the browser walks.
public struct ArchiveNode: Sendable, Equatable {
    /// What is shown. A ZIP name an older Windows tool stored in its own
    /// code page is shown as it was meant.
    public var name: String
    /// What 7-Zip is asked for to take this item out.
    public var selector: String
    public var parent: Int
    public var children: [Int] = []
    public var isFolder: Bool
    /// For a folder, everything inside it.
    public var size: UInt64 = 0
    public var packedSize: UInt64 = 0
    public var modifiedWallSeconds: Int64?
    public var isEncrypted = false
    public var isLink = false
    /// The files inside a folder, at any depth; 1 for a file.
    public var fileCount = 0
}

public enum ArchiveSort: String, Sendable, CaseIterable {
    case name, size, packedSize, modified, kind
}

/// The flat list of an archive as folders within folders. An archive need
/// not list its folders (ZIPs from many tools don't): those are added. What
/// Extract leaves out is left out here too: Finder's `__MACOSX`,
/// `.DS_Store`, and the `._` files it merges back into their owners.
public struct ArchiveTree: Sendable {
    /// `nodes[0]` is the archive itself; a node's children come after it.
    public private(set) var nodes: [ArchiveNode]
    public static let root = 0

    private struct Key: Hashable {
        let parent: Int
        let name: String
    }

    /// `nameEncoding`: the code page the names of a ZIP were stored in when
    /// it isn't the one 7-Zip read them as (`ZipNames.encoding`).
    public init(entries: [ArchiveEntry], nameEncoding: String.Encoding? = nil) {
        nodes = [ArchiveNode(name: "", selector: "", parent: -1, isFolder: true)]
        var index: [Key: Int] = [:]
        index.reserveCapacity(entries.count)

        for entry in entries {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
            guard let last = parts.last, !Self.isLeftOut(parts) else { continue }
            let prefix = entry.path.hasPrefix("./") ? "./" : ""
            var parent = Self.root
            for (depth, part) in parts.enumerated() {
                let key = Key(parent: parent, name: String(part))
                let isLast = part.startIndex == last.startIndex
                if let found = index[key] {
                    parent = found
                    // A folder listed after something inside it.
                    if isLast { fill(found, from: entry) }
                    continue
                }
                var node = ArchiveNode(name: nameEncoding.flatMap { ZipNames.recovered(key.name, in: $0) } ?? key.name,
                                       selector: prefix + parts[...depth].joined(separator: "/"),
                                       parent: parent, isFolder: true)
                if isLast {
                    node.isFolder = entry.isFolder
                    node.selector = entry.path
                }
                nodes.append(node)
                let id = nodes.count - 1
                nodes[parent].children.append(id)
                index[key] = id
                if isLast { fill(id, from: entry) }
                parent = id
            }
        }
        // Children come after their parents, so going backwards adds each
        // folder's total to the folder above when it is complete.
        for id in nodes.indices.dropFirst().reversed() {
            if !nodes[id].isFolder { nodes[id].fileCount = 1 }
            let node = nodes[id]
            nodes[node.parent].size += node.size
            nodes[node.parent].packedSize += node.packedSize
            nodes[node.parent].fileCount += node.fileCount
            if node.isEncrypted { nodes[node.parent].isEncrypted = true }
        }
    }

    private mutating func fill(_ id: Int, from entry: ArchiveEntry) {
        nodes[id].selector = entry.path
        nodes[id].modifiedWallSeconds = entry.modifiedWallSeconds
        nodes[id].isLink = entry.isLink
        guard !entry.isFolder, nodes[id].children.isEmpty else { return }
        nodes[id].isFolder = false
        nodes[id].size = entry.size
        nodes[id].packedSize = entry.packedSize ?? 0
        nodes[id].isEncrypted = entry.isEncrypted
    }

    private static func isLeftOut(_ parts: [Substring]) -> Bool {
        guard let last = parts.last else { return true }
        return last == ".DS_Store" || last.hasPrefix("._") || parts.contains("__MACOSX")
    }

    // MARK: - Reading

    /// From the archive down to `id`, the archive itself left out.
    public func path(to id: Int) -> [Int] {
        var path: [Int] = []
        var node = id
        while node > Self.root, nodes.indices.contains(node) {
            path.append(node)
            node = nodes[node].parent
        }
        return path.reversed()
    }

    /// Where the item lands under the folder 7-Zip extracts into, with the
    /// names as they are shown.
    public func outputPath(of id: Int) -> String {
        path(to: id).map { nodes[$0].name }.joined(separator: "/")
    }

    /// Folders first, as in a file manager for Windows; then by `sort`,
    /// names the way Finder orders them ("2" before "10").
    public func sorted(_ ids: [Int], by sort: ArchiveSort, ascending: Bool) -> [Int] {
        func inOrder(_ a: ArchiveNode, _ b: ArchiveNode) -> Bool? {
            switch sort {
            case .name: return nil
            case .size: return a.size == b.size ? nil : a.size < b.size
            case .packedSize: return a.packedSize == b.packedSize ? nil : a.packedSize < b.packedSize
            case .modified:
                let (first, second) = (a.modifiedWallSeconds ?? .min, b.modifiedWallSeconds ?? .min)
                return first == second ? nil : first < second
            case .kind:
                let (first, second) = (Self.kind(a.name), Self.kind(b.name))
                return first == second ? nil : first < second
            }
        }
        return ids.sorted { first, second in
            let (a, b) = (nodes[first], nodes[second])
            if a.isFolder != b.isFolder { return a.isFolder }
            if let decided = inOrder(a, b) { return decided == ascending }
            let names = a.name.localizedStandardCompare(b.name)
            // Equal in every way: by place in the archive, so the order never flickers.
            if names == .orderedSame { return first < second }
            return (names == .orderedAscending) == (sort == .name ? ascending : true)
        }
    }

    private static func kind(_ name: String) -> String {
        (name as NSString).pathExtension.lowercased()
    }

    /// Every item under `folder` whose name holds `text`, whatever the case
    /// and with or without accents.
    public func search(_ text: String, in folder: Int = ArchiveTree.root) -> [Int] {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty, nodes.indices.contains(folder) else { return [] }
        var found: [Int] = []
        var stack = nodes[folder].children
        while let id = stack.popLast() {
            if nodes[id].name.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil { found.append(id) }
            stack.append(contentsOf: nodes[id].children)
        }
        return found
    }

    /// `ids` without the items that sit inside another of them: taking a
    /// folder out takes what is in it.
    public func withoutNested(_ ids: [Int]) -> [Int] {
        let chosen = Set(ids)
        return ids.filter { id in
            var parent = nodes[id].parent
            while parent > Self.root {
                if chosen.contains(parent) { return false }
                parent = nodes[parent].parent
            }
            return true
        }
    }
}
