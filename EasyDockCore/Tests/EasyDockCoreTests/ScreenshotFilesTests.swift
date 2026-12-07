import Foundation
import Testing
@testable import EasyDockCore

@Suite struct ScreenshotFilesTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("screenshot-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A file as macOS leaves it: the attribute's value is a binary plist of `true`.
    private func makeFile(_ name: String, marked: Bool) throws -> String {
        let path = folder.appendingPathComponent(name).path
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: URL(fileURLWithPath: path))
        if marked {
            let value = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            let result = value.withUnsafeBytes { setxattr(path, ScreenshotFiles.marker, $0.baseAddress, $0.count, 0, 0) }
            #expect(result == 0)
        }
        return path
    }

    @Test func theFolderIsTheDesktopUnlessTheUserChoseAnother() {
        let home = NSHomeDirectory()
        #expect(ScreenshotFiles.folder(location: nil).path == home + "/Desktop")
        #expect(ScreenshotFiles.folder(location: "").path == home + "/Desktop")
        #expect(ScreenshotFiles.folder(location: "~/Pictures/Screenshots").path == home + "/Pictures/Screenshots")
        #expect(ScreenshotFiles.folder(location: "/Volumes/Work/Shots").path == "/Volumes/Work/Shots")
    }

    @Test func onlyAPictureMacOSCapturedIsAScreenshot() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ScreenshotFiles.newScreenshot(at: try makeFile("Screenshot.png", marked: true)) != nil)
        #expect(ScreenshotFiles.newScreenshot(at: try makeFile("Photo.png", marked: false)) == nil)
        #expect(ScreenshotFiles.newScreenshot(at: try makeFile("Screen Recording.mov", marked: true)) == nil)
        #expect(ScreenshotFiles.newScreenshot(at: folder.appendingPathComponent("Gone.png").path) == nil)
    }

    @Test func aScreenshotTakenLongAgoIsNotNew() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try makeFile("Screenshot.png", marked: true)
        #expect(ScreenshotFiles.newScreenshot(at: path, now: Date().addingTimeInterval(ScreenshotFiles.maxAge - 5)) != nil)
        #expect(ScreenshotFiles.newScreenshot(at: path, now: Date().addingTimeInterval(ScreenshotFiles.maxAge + 5)) == nil)
    }

    @Test func aRenamedScreenshotKeepsItsNumber() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try makeFile("Screenshot.png", marked: true)
        let number = try #require(ScreenshotFiles.newScreenshot(at: path))
        let renamed = folder.appendingPathComponent("Invoice.png").path
        try FileManager.default.moveItem(atPath: path, toPath: renamed)
        #expect(ScreenshotFiles.newScreenshot(at: renamed) == number)
        #expect(ScreenshotFiles.newScreenshot(at: try makeFile("Screenshot 2.png", marked: true)) != number)
    }
}
