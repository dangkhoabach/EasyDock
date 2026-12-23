import Foundation
import IOKit

/// How long the graphics processor has worked for each process, as its
/// driver keeps count: every connection a process holds to it is an entry
/// under the accelerator, named after the process ("pid 501, Safari") and
/// with the time it has used so far. Apple's own chips keep the count; where
/// a driver doesn't, nothing comes back.
enum ProcessGraphics {
    /// Nanoseconds by pid. The count of a connection goes with it when it
    /// closes, so a process's sum can fall.
    static func times() -> [pid_t: UInt64] {
        var times: [pid_t: UInt64] = [:]
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(accelerators) }
        while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &clients) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(clients) }
            while case let client = IOIteratorNext(clients), client != 0 {
                defer { IOObjectRelease(client) }
                guard let creator = property("IOUserClientCreator", of: client) as? String, creator.hasPrefix("pid "),
                      let pid = pid_t(creator.dropFirst(4).prefix(while: \.isNumber)),
                      let usage = property("AppUsage", of: client) as? [[String: Any]]
                else { continue }
                times[pid, default: 0] += usage.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
            }
        }
        return times
    }

    private static func property(_ name: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
