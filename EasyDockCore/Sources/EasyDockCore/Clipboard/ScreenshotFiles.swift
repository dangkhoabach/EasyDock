import Foundation
import UniformTypeIdentifiers

/// The screenshots macOS saves as files: where they go, and what tells one
/// just taken from every other file in that folder.
public enum ScreenshotFiles {
    /// macOS puts this extended attribute on what it captured.
    static let marker = "com.apple.metadata:kMDItemIsScreenCapture"
    /// A file created longer ago was not just taken. It was opened, renamed
    /// or moved into the folder, and the clipboard is left alone.
    public static let maxAge: TimeInterval = 600

    /// The folder screenshots are saved in. `location` is what the user chose
    /// in the Screenshot app's options, nil for the Desktop.
    public static func folder(location: String?) -> URL {
        guard let location, !location.isEmpty else {
            return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
        }
        return URL(fileURLWithPath: (location as NSString).expandingTildeInPath)
    }

    /// The file's number when it is a picture macOS captured within
    /// `maxAge`, nil otherwise. The number stays when the file is renamed,
    /// so one screenshot is told from the next by it. Screen recordings
    /// carry the same attribute and are left out.
    public static func newScreenshot(at path: String, now: Date = Date()) -> UInt64? {
        var info = stat()
        guard UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true,
              getxattr(path, marker, nil, 0, 0, 0) >= 0,
              stat(path, &info) == 0
        else { return nil }
        let created = Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
        return now.timeIntervalSince(created) <= maxAge ? UInt64(info.st_ino) : nil
    }
}
