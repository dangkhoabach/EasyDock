import Foundation

/// The command a process was started with, out of what the kernel keeps
/// for it (`KERN_PROCARGS2`): a count, the program's file, some zero bytes,
/// then that many arguments, each ended by a zero byte. The environment
/// follows, and is left unread.
public enum ProcessArguments {
    public static func parse(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard count > 0, count < 4096 else { return nil }
        var index = 4
        // The program's file, and the zero bytes that pad it.
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < count, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            arguments.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments.count == count ? arguments : nil
    }
}
