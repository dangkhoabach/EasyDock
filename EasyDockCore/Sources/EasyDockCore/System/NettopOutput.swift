import Foundation

/// What `nettop -P -L 0 -x -d -J bytes_in,bytes_out` prints, block after
/// block: the one way an app without root learns what every process sends
/// and receives. A block is a title line and a line for each process with
/// a connection:
///
///     ,bytes_in,bytes_out,
///     apsd.378,1204,311,
///
/// The first block has the totals so far, each one after it what moved
/// since the block before. This adds the later ones up, so two looks at the
/// sums give what moved between them, wherever in a block the looks fall.
public struct NettopStream: Sendable {
    public struct Traffic: Sendable, Equatable {
        public var received: UInt64
        public var sent: UInt64

        public init(received: UInt64 = 0, sent: UInt64 = 0) {
            self.received = received
            self.sent = sent
        }
    }

    /// The end of the text so far, when it stops inside a line.
    private var unfinished = ""
    private var blocks = 0
    public private(set) var totals: [Int32: Traffic] = [:]

    public init() {}

    /// False until a block of differences has begun: before that nothing is
    /// known, which is not the same as nothing moved.
    public var isCounting: Bool { blocks >= 2 }

    public mutating func append(_ text: String) {
        // A terminal ends its lines with a return and a line feed, which
        // Swift reads as one character and never as "\n".
        var lines = (unfinished + text).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        unfinished = String(lines.removeLast())
        for line in lines {
            if line.contains(",bytes_in,bytes_out") {
                blocks += 1
            } else if isCounting, let (pid, traffic) = Self.row(line) {
                totals[pid, default: Traffic()].received += traffic.received
                totals[pid, default: Traffic()].sent += traffic.sent
            }
        }
    }

    /// Forgets the processes that have ended.
    public mutating func keep(_ alive: Set<Int32>) {
        totals = totals.filter { alive.contains($0.key) }
    }

    /// "name.pid,in,out,", read from the end: a name may hold dots and
    /// commas of its own.
    static func row(_ line: Substring) -> (Int32, Traffic)? {
        var fields = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if fields.last == "" { fields.removeLast() }
        guard fields.count >= 3, let sent = UInt64(fields[fields.count - 1]), let received = UInt64(fields[fields.count - 2]),
              let pid = fields[fields.count - 3].split(separator: ".").last.flatMap({ Int32($0) })
        else { return nil }
        return (pid, Traffic(received: received, sent: sent))
    }
}
