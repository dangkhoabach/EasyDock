import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// What a large file is, to narrow a long list down: the films, or the
/// installers.
public enum FileKind: String, CaseIterable, Sendable, Identifiable {
    case video = "Video"
    case audio = "Audio"
    case image = "Images"
    case archive = "Archives"
    case diskImage = "Disk Images and Installers"
    case document = "Documents and Text"
    case other = "Other"

    public var id: String { rawValue }

    /// Told by their extension alone: macOS gives several of them no type,
    /// or one that says nothing ("data").
    private static let installers: Set<String> = [
        "dmg", "iso", "img", "pkg", "mpkg", "sparseimage", "sparsebundle", "toast", "cdr", "ipsw", "xip", "exe", "msi",
    ]
    private static let archives: Set<String> = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "lz4", "cab"]
    private static let videos: Set<String> = ["mkv", "webm", "flv", "wmv", "ts", "m2ts", "vob", "rmvb"]
    private static let audios: Set<String> = ["flac", "ogg", "opus", "wma", "ape", "dsf"]
    /// Names that say nothing: macOS takes ".bin" for an old archive format.
    private static let unknown: Set<String> = ["bin", "dat", "data", "raw", "tmp"]
    private static let documents: Set<String> = [
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "epub", "mobi", "psd", "ai", "indd", "sketch", "fig",
    ]

    public static func of(_ path: String) -> FileKind {
        let fileExtension = (path as NSString).pathExtension.lowercased()
        if unknown.contains(fileExtension) { return .other }
        if installers.contains(fileExtension) { return .diskImage }
        if archives.contains(fileExtension) { return .archive }
        if videos.contains(fileExtension) { return .video }
        if audios.contains(fileExtension) { return .audio }
        if documents.contains(fileExtension) { return .document }
        guard let type = UTType(filenameExtension: fileExtension) else { return .other }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .diskImage) { return .diskImage }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) {
            return .document
        }
        return .other
    }
}

/// Files with the same contents, found without reading everything: by
/// size, then by a hash of the two ends, and only then by a hash of the
/// whole file. Two names of one file (hard links) are not copies.
public enum DuplicateFinder {
    public struct File: Sendable, Equatable, Identifiable {
        public var id: String { path }
        public var path: String
        /// The length of the contents, which copies share.
        public var size: Int64
        /// What it takes on disk.
        public var allocated: Int64
        public var modified: Date
        public var device: UInt64
        public var inode: UInt64
        /// APFS's mark of the stored contents: files with the same one are
        /// clones, and share their storage.
        public var contentID: Int64?

        public init(path: String, size: Int64, allocated: Int64, modified: Date, device: UInt64, inode: UInt64, contentID: Int64? = nil) {
            self.path = path
            self.size = size
            self.allocated = allocated
            self.modified = modified
            self.device = device
            self.inode = inode
            self.contentID = contentID
        }

        public var name: String { (path as NSString).lastPathComponent }
    }

    /// Copies of one file, the oldest first: the one most likely to be the
    /// original.
    public struct Group: Sendable, Equatable, Identifiable {
        /// The hash of the contents.
        public var id: String
        public var files: [File]

        public init(id: String, files: [File]) {
            self.id = id
            self.files = files
        }

        public var size: Int64 { files.first?.size ?? 0 }

        /// Every copy is a clone of the others: on disk there is one, and
        /// deleting the rest gives next to nothing back.
        public var sharesStorage: Bool {
            guard let first = files.first?.contentID else { return false }
            return files.allSatisfy { $0.contentID == first }
        }

        /// What deleting all but one copy gives back.
        public var reclaimableBytes: Int64 {
            sharesStorage ? 0 : files.dropFirst().reduce(0) { $0 + $1.allocated }
        }
    }

    /// The part of a file hashed before the whole: enough to tell most
    /// different files of one size apart without reading them.
    public static let edgeBytes = 64 * 1024

    /// The files that may have copies: one path per file, in sets of one
    /// size with more than one member.
    public static func candidates(_ files: [File]) -> [[File]] {
        var seen: Set<[UInt64]> = []
        let distinct = files.sorted { $0.path < $1.path }.filter { seen.insert([$0.device, $0.inode]).inserted }
        return Dictionary(grouping: distinct, by: \.size).values
            .filter { $0.count > 1 }
            .sorted { $0[0].size > $1[0].size }
    }

    /// Splits `files` by `key`, keeping the sets with more than one member.
    /// A file whose key can't be made (unreadable) is in no set.
    static func split(_ files: [File], by key: (File) -> String?) -> [[File]] {
        var sets: [String: [File]] = [:]
        for file in files {
            if let key = key(file) { sets[key, default: []].append(file) }
        }
        return sets.values.filter { $0.count > 1 }
    }

    /// The groups of copies among `files`, the ones that give most back
    /// first. `fullHashes` hashes several whole files, so the caller can
    /// read a few at once; it answers by path.
    public static func groups(
        of files: [File],
        isCancelled: () -> Bool = { false },
        edgeHash: (File) -> String? = { DuplicateFinder.edgeHash(ofFileAt: $0.path, size: $0.size) },
        fullHashes: ([File]) -> [String: String] = { DuplicateFinder.fullHashes(of: $0) }
    ) -> [Group] {
        var groups: [Group] = []
        for sameSize in candidates(files) {
            guard !isCancelled() else { return [] }
            for sameEdges in split(sameSize, by: edgeHash) {
                guard !isCancelled() else { return [] }
                let hashes = fullHashes(sameEdges)
                var byHash: [String: [File]] = [:]
                for file in sameEdges {
                    if let hash = hashes[file.path] { byHash[hash, default: []].append(file) }
                }
                for (hash, copies) in byHash where copies.count > 1 {
                    groups.append(Group(id: hash, files: copies.sorted { ($0.modified, $0.path) < ($1.modified, $1.path) }))
                }
            }
        }
        return groups.sorted { ($0.reclaimableBytes, $0.size, $1.id) > ($1.reclaimableBytes, $1.size, $0.id) }
    }

    /// SHA-256 of the first and last `edgeBytes` of the file; of all of it
    /// when it is no longer than both together.
    public static func edgeHash(ofFileAt path: String, size: Int64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            if size <= Int64(edgeBytes * 2) {
                hasher.update(data: try handle.readToEnd() ?? Data())
            } else {
                hasher.update(data: try handle.read(upToCount: edgeBytes) ?? Data())
                try handle.seek(toOffset: UInt64(size) - UInt64(edgeBytes))
                hasher.update(data: try handle.read(upToCount: edgeBytes) ?? Data())
            }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// SHA-256 of the whole file, read a megabyte at a time.
    public static func fullHash(ofFileAt path: String, isCancelled: () -> Bool = { false }) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            guard !isCancelled() else { return nil }
            do {
                // Nil or empty at the end of the file; an error is a file that can't be read.
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            } catch {
                return nil
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The whole-file hash of each of `files`, three read at a time: more
    /// would only make a disk seek between them.
    public static func fullHashes(of files: [File], isCancelled: @escaping @Sendable () -> Bool = { false }) -> [String: String] {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        let lock = NSLock()
        nonisolated(unsafe) var hashes: [String: String] = [:]
        for file in files {
            queue.addOperation {
                guard let hash = fullHash(ofFileAt: file.path, isCancelled: isCancelled) else { return }
                lock.lock()
                hashes[file.path] = hash
                lock.unlock()
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return hashes
    }
}
