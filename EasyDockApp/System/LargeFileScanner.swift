import AppKit
import EasyDockCore
import Foundation

/// Walks a directory tree for files above a size threshold.
///
/// The walk is synchronous and potentially very long (a full `~` scan visits
/// hundreds of thousands of entries), so it runs detached off the main actor
/// and checks a cancellation flag each iteration — the view cancels it when
/// the user changes root or leaves the tab.
actor LargeFileScanner {
    /// Flipped from outside the walk so it can see a cancel.
    ///
    /// `Task.detached` deliberately does not inherit cancellation, so the
    /// walk never observed the calling task's `Task.isCancelled`: "Stop" only
    /// updated the UI while a full `~` walk ran on to completion, and
    /// rescanning left two walks running over each other.
    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    struct Progress: Sendable {
        var scannedFiles: Int
        var currentFolder: String
    }

    struct Outcome: Sendable {
        var entries: [LargeFileEntry]
        var scannedFiles: Int
        var matchedBytes: Int64
        /// Set when the root itself couldn't be opened — a folder the app has
        /// no permission for (Desktop/Documents without the TCC grant).
        var errorMessage: String?
    }

    /// Caps the result list. The point is to surface the biggest offenders,
    /// and a table of 50,000 rows helps nobody — the total bytes matched is
    /// reported separately so nothing is silently hidden.
    private static let resultLimit = 500

    func scan(
        root: String,
        minimumBytes: Int64,
        includeHidden: Bool,
        onProgress: @escaping @Sendable (Progress) -> Void
    ) async -> Outcome {
        let flag = CancellationFlag()
        let walk = Task.detached(priority: .utility) {
            Self.walk(
                root: root, minimumBytes: minimumBytes, includeHidden: includeHidden,
                isCancelled: { flag.isCancelled }, onProgress: onProgress
            )
        }
        return await withTaskCancellationHandler {
            await walk.value
        } onCancel: {
            flag.cancel()
        }
    }

    private nonisolated static func walk(
        root: String,
        minimumBytes: Int64,
        includeHidden: Bool,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (Progress) -> Void
    ) -> Outcome {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey,
            .contentModificationDateKey, .isSymbolicLinkKey,
        ]
        // `.skipsPackageDescendants` keeps the walk out of `.app`, `.framework`
        // and `.photoslibrary` bundles. `/Applications` is a preset root, and
        // the biggest files under it are all bundle internals — sorted by size
        // they landed at the top of the list, one click from being trashed,
        // which guts a signed app that the Trash can't put back together.
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root),
            includingPropertiesForKeys: keys,
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return Outcome(entries: [], scannedFiles: 0, matchedBytes: 0,
                           errorMessage: String(localized: "Could not open that folder.", bundle: AppLocale.bundle))
        }

        var found: [LargeFileEntry] = []
        var scanned = 0
        var matched: Int64 = 0

        for case let url as URL in enumerator {
            if isCancelled() { break }

            if ScanRoot.isExcluded(url.path) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true
            else { continue }

            scanned += 1
            if values.isRegularFile == true {
                let size = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                if size >= minimumBytes {
                    found.append(LargeFileEntry(
                        path: url.path,
                        sizeBytes: size,
                        modified: values.contentModificationDate ?? .distantPast
                    ))
                    matched += size
                }
            }
            // Reported every few thousand entries rather than per file: a
            // main-actor hop per file would cost more than the walk itself.
            if scanned % 4000 == 0 {
                onProgress(Progress(scannedFiles: scanned, currentFolder: url.deletingLastPathComponent().path))
            }
        }

        // Asked of Spotlight only for the files shown: a question each.
        let shown = found.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(resultLimit).map { entry in
            var entry = entry
            if !isCancelled() {
                entry.lastOpened = NSMetadataItem(url: URL(fileURLWithPath: entry.path))?.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
            }
            return entry
        }
        return Outcome(entries: shown, scannedFiles: scanned, matchedBytes: matched, errorMessage: nil)
    }

    struct DuplicateOutcome: Sendable {
        var groups: [DuplicateFinder.Group]
        var scannedFiles: Int
        var errorMessage: String?
    }

    /// Smaller files are left out: there are too many of them, and their
    /// copies give little back.
    static let duplicateMinimumBytes: Int64 = 1_048_576
    /// The sets shown, the ones that give most back first.
    private static let duplicateGroupLimit = 300

    /// The sets of files under `root` with the same contents
    /// (`DuplicateFinder`), walked like the size scan: no packages, no
    /// links, none of the excluded system folders.
    func duplicates(root: String, includeHidden: Bool, onProgress: @escaping @Sendable (Progress) -> Void) async -> DuplicateOutcome {
        let flag = CancellationFlag()
        let walk = Task.detached(priority: .utility) {
            Self.duplicates(root: root, includeHidden: includeHidden, isCancelled: { flag.isCancelled }, onProgress: onProgress)
        }
        return await withTaskCancellationHandler {
            await walk.value
        } onCancel: {
            flag.cancel()
        }
    }

    private nonisolated static func duplicates(
        root: String, includeHidden: Bool,
        isCancelled: @escaping @Sendable () -> Bool, onProgress: @escaping @Sendable (Progress) -> Void
    ) -> DuplicateOutcome {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey, .fileContentIdentifierKey,
        ]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys, options: options, errorHandler: { _, _ in true }
        ) else {
            return DuplicateOutcome(groups: [], scannedFiles: 0, errorMessage: String(localized: "Could not open that folder.", bundle: AppLocale.bundle))
        }
        var files: [DuplicateFinder.File] = []
        var scanned = 0
        for case let url as URL in enumerator {
            if isCancelled() { return DuplicateOutcome(groups: [], scannedFiles: scanned, errorMessage: nil) }
            if ScanRoot.isExcluded(url.path) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            scanned += 1
            if scanned % 4000 == 0 {
                onProgress(Progress(scannedFiles: scanned, currentFolder: url.deletingLastPathComponent().path))
            }
            guard values.isRegularFile == true, let size = values.fileSize, Int64(size) >= duplicateMinimumBytes else { continue }
            // Two names of one file are told by where it is stored.
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            files.append(DuplicateFinder.File(
                path: url.path, size: Int64(size), allocated: Int64(values.totalFileAllocatedSize ?? size),
                modified: values.contentModificationDate ?? .distantPast,
                device: UInt64(bitPattern: Int64(info.st_dev)), inode: UInt64(info.st_ino), contentID: values.fileContentIdentifier
            ))
        }
        onProgress(Progress(scannedFiles: scanned, currentFolder: String(localized: "Comparing files of the same size…", bundle: AppLocale.bundle)))
        let groups = DuplicateFinder.groups(of: files, isCancelled: isCancelled, fullHashes: { DuplicateFinder.fullHashes(of: $0, isCancelled: isCancelled) })
        return DuplicateOutcome(groups: Array(groups.prefix(duplicateGroupLimit)), scannedFiles: scanned, errorMessage: nil)
    }

    /// What sits directly in `folder` and was added to it more than `days`
    /// ago, oldest first, folders counted whole. `modified` holds the date
    /// the item was added, or its creation date where macOS keeps none.
    func oldItems(in folder: String, olderThanDays days: Int) -> Outcome {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .isDirectoryKey, .totalFileAllocatedSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else {
            return Outcome(entries: [], scannedFiles: 0, matchedBytes: 0, errorMessage: String(localized: "Could not open that folder.", bundle: AppLocale.bundle))
        }
        let entries = urls.compactMap { url -> LargeFileEntry? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let added = values.addedToDirectoryDate ?? values.creationDate,
                  OldDownloads.isOld(addedAt: added, olderThanDays: days)
            else { return nil }
            guard values.isDirectory == true else {
                return LargeFileEntry(path: url.path, sizeBytes: Int64(values.totalFileAllocatedSize ?? 0), modified: added)
            }
            // A folder added long ago but still worked in is not old.
            let folder = Self.folderSummary(at: url)
            if let newest = folder.newest, !OldDownloads.isOld(addedAt: newest, olderThanDays: days) { return nil }
            return LargeFileEntry(path: url.path, sizeBytes: folder.bytes, modified: added)
        }
        return Outcome(
            entries: entries.sorted { $0.modified < $1.modified },
            scannedFiles: urls.count,
            matchedBytes: entries.reduce(0) { $0 + $1.sizeBytes },
            errorMessage: nil
        )
    }

    /// Size and the latest change of anything inside, in one walk.
    private nonisolated static func folderSummary(at url: URL) -> (bytes: Int64, newest: Date?) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return (0, nil) }
        var bytes: Int64 = 0
        var newest: Date?
        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            if let modified = values.contentModificationDate, modified > (newest ?? .distantPast) { newest = modified }
            if values.isRegularFile == true { bytes += Int64(values.totalFileAllocatedSize ?? 0) }
        }
        return (bytes, newest)
    }

    struct TrashResult: Sendable {
        var freedBytes: Int64
        var trashedPaths: Set<String>
        var failedNames: [String]
    }

    /// Moves files to the Trash — never `removeItem`. A size-ranked list
    /// invites fast clicking, so every deletion here has to stay undoable.
    ///
    /// With `unchangedOnly`, a file changed since it was listed stays: it
    /// was offered as a copy of another, and may no longer be one.
    func moveToTrash(_ entries: [LargeFileEntry], unchangedOnly: Bool = false) -> TrashResult {
        var freed: Int64 = 0
        var trashed: Set<String> = []
        var failed: [String] = []

        for entry in entries {
            guard !Self.isInsidePackage(entry.path) else {
                failed.append(entry.name)
                continue
            }
            if unchangedOnly {
                let modified = (try? FileManager.default.attributesOfItem(atPath: entry.path))?[.modificationDate] as? Date
                guard let modified, abs(modified.timeIntervalSince(entry.modified)) < 1 else {
                    failed.append(entry.name)
                    continue
                }
            }
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil)
                freed += entry.sizeBytes
                trashed.insert(entry.path)
            } catch {
                failed.append(entry.name)
            }
        }
        return TrashResult(freedBytes: freed, trashedPaths: trashed, failedNames: failed)
    }

    /// True when any ancestor of `path` is a package — an `.app`, a
    /// `.framework`, a `.photoslibrary`.
    ///
    /// The walk already refuses to descend into packages, so nothing gathered
    /// by a current scan reaches this. It backstops a result list that
    /// outlived the scan that produced it, where one wrong click would break
    /// an installed app rather than free space.
    nonisolated static func isInsidePackage(_ path: String) -> Bool {
        var url = URL(fileURLWithPath: path).deletingLastPathComponent()
        while url.path != "/" {
            if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            url = url.deletingLastPathComponent()
        }
        return false
    }
}
