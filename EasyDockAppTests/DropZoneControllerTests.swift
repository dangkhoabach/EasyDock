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
}
