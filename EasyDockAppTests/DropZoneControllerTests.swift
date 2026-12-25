import AppKit
import EasyDockCore
import Testing
@testable import EasyDock

/// Taking in drops. AppKit hands over promised files only during a real
/// drag, so a receiver of the test's own stands in for it.
@Suite(.timeLimit(.minutes(1))) @MainActor struct DropZoneControllerTests {
    /// Writes its file and reports it on the queue it was given, as AppKit
    /// does with what VS Code and web browsers promise.
    private final class Receiver: NSFilePromiseReceiver {
        override func receivePromisedFiles(atDestination folder: URL, options: [AnyHashable: Any] = [:], operationQueue: OperationQueue,
                                           reader: @escaping (URL, (any Error)?) -> Void) {
            nonisolated(unsafe) let reader = reader
            operationQueue.addOperation {
                let file = folder.appending(path: "promised.txt")
                do {
                    try Data("promised".utf8).write(to: file)
                    reader(file, nil)
                } catch {
                    reader(file, error)
                }
            }
        }
    }

    @Test func aPromisedFileLandsOnTheShelf() async throws {
        let controller = DropZoneController.shared
        let before = Set(controller.shelf.items)

        let folder = DropZoneController.cacheFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        controller.receive([Receiver()], into: folder)

        var added: [ShelfItem] = []
        while added.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            added = controller.shelf.items.filter { !before.contains($0) }
        }
        defer { controller.remove(added) }
        #expect(added.count == 1)
        guard case .file(let path) = added[0] else { Issue.record("not a file: \(added)"); return }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "promised")
    }

    /// A pasteboard as VS Code fills it: its list of addresses, the paths as
    /// text, and an app in front that is or isn't such an editor.
    private func drop(_ files: [URL], from isEditor: Bool) throws -> [ShelfItem] {
        let app = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).app")
        let resources = app.appending(path: "Contents/Resources/app")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        if isEditor { try Data("{}".utf8).write(to: resources.appending(path: "product.json")) }

        func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        func text(_ text: String) -> Data {
            number(text.utf16.count) + (text.data(using: .utf16LittleEndian) ?? Data()) + Data(count: text.utf16.count % 2 * 2)
        }
        let body = number(1) + text("application/vnd.code.uri-list") + text(files.map(\.absoluteString).joined(separator: "\r\n"))
        let item = NSPasteboardItem()
        item.setData(number(body.count) + body, forType: .init(EditorDrag.pasteboardType))
        item.setString(files.map(\.path).joined(separator: "\n"), forType: .string)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))

        let controller = DropZoneController.shared
        let before = Set(controller.shelf.items)
        #expect(controller.accept(pasteboard, from: app))
        let added = controller.shelf.items.filter { !before.contains($0) }
        controller.remove(added)
        return added
    }

    @Test func everyFileDraggedFromAnEditorIsTheOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["one.txt", "Cà phê #2.txt"].map { folder.appending(path: $0) }
        for file in files { try Data("x".utf8).write(to: file) }

        let all = [folder] + files
        #expect(try drop(all, from: true) == all.map { .file($0.path) })
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // The same claim from a web page is only text.
        #expect(try drop(all, from: false) == [.text(all.map(\.path).joined(separator: "\n"))])
        // Files that aren't there are not taken for files.
        let gone = [folder.appending(path: "gone.txt")]
        #expect(try drop(gone, from: true) == [.text(gone[0].path)])
    }
}
