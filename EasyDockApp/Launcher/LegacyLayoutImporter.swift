import EasyDockCore
import Foundation

/// Brings over the arrangement the grid of macOS 15 and earlier kept: its
/// pages, folders, folder names and order. macOS no longer shows that grid
/// but still keeps the file on a Mac that was upgraded.
///
/// The file is never opened where it lies. It is copied, with the two files
/// SQLite keeps beside it, to a folder of EasyDock's own; the copy is opened
/// for reading only and deleted afterwards.
enum LegacyLayoutImporter {
    /// The folder macOS keeps the file in: one per user, under the folder
    /// `getconf DARWIN_USER_DIR` names.
    static func sourceFolder() -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent("com.apple.dock.launchpad", isDirectory: true)
            .appendingPathComponent("db", isDirectory: true)
    }

    static func exists(in folder: URL? = sourceFolder()) -> Bool {
        guard let folder else { return false }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("db").path)
    }

    enum Failure: Error {
        case notFound
    }

    /// What the file holds, read from a copy.
    static func arrangement(in folder: URL? = sourceFolder()) throws -> LegacyLayout.Arrangement {
        guard let folder, exists(in: folder) else { throw Failure.notFound }
        let files = FileManager.default
        let copy = files.temporaryDirectory.appendingPathComponent("EasyDock-layout-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: copy) }
        for name in ["db", "db-wal", "db-shm"] {
            let source = folder.appendingPathComponent(name)
            // The two beside it are there only while changes wait to be merged.
            guard files.fileExists(atPath: source.path) else { continue }
            try files.copyItem(at: source, to: copy.appendingPathComponent(name))
        }
        return try LegacyLayout.read(copyAt: copy.appendingPathComponent("db").path)
    }

    /// The old arrangement, of the apps now on the Mac.
    static func layout(of catalog: [LauncherApp], capacity: Int, in folder: URL? = sourceFolder()) throws -> LauncherLayout {
        let arrangement = try arrangement(in: folder)
        return LegacyLayout.layout(from: arrangement, catalog: catalog, capacity: capacity) { bookmark in
            var stale = false
            // Without mounting or asking: an app on a disk that is away is left out.
            let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
            return url?.path
        }
    }
}
