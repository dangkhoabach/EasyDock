import EasyDockCore
import Foundation

/// What every process sends and receives, counted by macOS's own `nettop`,
/// which runs for as long as somebody keeps asking.
///
/// `nettop` writes nothing through a pipe until a large buffer is full, and
/// each block at once on a terminal; `script` gives it one. Both end when
/// EasyDock does, however that happens: `script` at its next line into the
/// closed pipe, `nettop` when its terminal hangs up.
final class ProcessNetworkSampler: @unchecked Sendable {
    /// Seconds between two blocks; the page reads every two.
    private static let interval = 2
    /// Nobody has asked for this long: the page is closed or paused.
    private static let idleSeconds: TimeInterval = 7
    /// After it ended by itself, not started again sooner than this: it
    /// may well end again.
    private static let restartSeconds: TimeInterval = 30

    private let lock = NSLock()
    private var stream = NettopStream()
    private var process: Process?
    /// Which run of `nettop` is the present one: what an earlier one still
    /// writes is not counted.
    private var run = 0
    private var lastFailure = Date.distantPast
    private var lastAsked = Date.distantPast
    private var watchdog: DispatchSourceTimer?

    deinit { stop() }

    /// Bytes received and sent by each process since the count began, the
    /// count started if it isn't running. nil until there is a count; a
    /// process that is not in it has sent and received nothing.
    func totals(alive: Set<Int32>) -> [Int32: NettopStream.Traffic]? {
        lock.lock()
        defer { lock.unlock() }
        lastAsked = Date()
        if process == nil { start() }
        guard stream.isCounting else { return nil }
        stream.keep(alive)
        return stream.totals
    }

    func stop() {
        lock.lock()
        let running = process
        process = nil
        run += 1
        stream = NettopStream()
        watchdog?.cancel()
        watchdog = nil
        lock.unlock()
        running?.terminationHandler = nil
        (running?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        running?.terminate()
    }

    /// With the lock held.
    private func start() {
        guard Date().timeIntervalSince(lastFailure) > Self.restartSeconds else { return }
        run += 1
        let run = run
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/usr/bin/nettop", "-P", "-L", "0", "-s", String(Self.interval), "-x", "-d",
                             "-J", "bytes_in,bytes_out"]
        process.environment = ["LC_ALL": "C", "TERM": "dumb"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Kept open and never written to: at the end of its input `script`
        // turns in circles, a whole core's worth.
        process.standardInput = Pipe()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let self else { return }
            self.lock.lock()
            if self.run == run { self.stream.append(String(decoding: data, as: UTF8.self)) }
            self.lock.unlock()
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            if self.run == run {
                self.process = nil
                self.stream = NettopStream()
                self.lastFailure = Date()
            }
            self.lock.unlock()
        }
        guard (try? process.run()) != nil else {
            output.fileHandleForReading.readabilityHandler = nil
            lastFailure = Date()
            return
        }
        self.process = process
        stream = NettopStream()

        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + Self.idleSeconds, repeating: Self.idleSeconds / 2)
        watchdog.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let idle = Date().timeIntervalSince(self.lastAsked) > Self.idleSeconds
            self.lock.unlock()
            if idle { self.stop() }
        }
        watchdog.resume()
        self.watchdog?.cancel()
        self.watchdog = watchdog
    }
}
