import EasyDockCore
import Foundation

/// The cleanups that only a tool can do: Xcode's simulators whose runtime
/// is gone and the runtimes it downloaded, Homebrew's old versions and
/// downloads, and Docker's build cache. Each is offered only when its tool
/// is installed and answers, and all delete outright, as the tools
/// themselves do.
actor DeveloperToolsCleaner {
    struct Status: Sendable {
        /// Nil when Xcode isn't installed or `simctl` didn't answer.
        var unavailableSimulators: Int?
        var hasHomebrew = false
        /// Nil when Homebrew has nothing to remove.
        var homebrewReclaimable: String?
        /// The simulator runtimes Xcode downloaded that can be deleted.
        var runtimes: [DeveloperCleanup.SimulatorRuntime] = []
        /// What Docker's build cache would give back; nil when Docker
        /// isn't running or there is nothing.
        var dockerReclaimable: String?
    }

    private static let dockerPaths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                                      NSHomeDirectory() + "/.docker/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]

    private var docker: String? {
        Self.dockerPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    private var brew: String? {
        Self.brewPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func status() -> Status {
        var status = Status()
        if hasXcode, let output = Self.run("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "--json"], timeout: 60) {
            status.unavailableSimulators = DeveloperCleanup.unavailableSimulatorCount(fromJSON: Data(output.utf8))
            if let runtimes = Self.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60) {
                let devices = Self.run("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"], timeout: 60)
                status.runtimes = DeveloperCleanup.simulatorRuntimes(fromJSON: Data(runtimes.utf8), devices: devices.map { Data($0.utf8) }) ?? []
            }
        }
        // With Docker not running the tool fails at once, and nothing is offered.
        if let docker, let output = Self.run(docker, ["system", "df", "--format", "json"], timeout: 15) {
            status.dockerReclaimable = DeveloperCleanup.dockerBuildCacheReclaimable(fromSystemDF: output)
        }
        if let brew {
            status.hasHomebrew = true
            status.homebrewReclaimable = Self.run(brew, ["cleanup", "--dry-run"], timeout: 120).flatMap(DeveloperCleanup.brewReclaimable)
        }
        return status
    }

    func deleteUnavailableSimulators() -> Bool {
        Self.run("/usr/bin/xcrun", ["simctl", "delete", "unavailable"], timeout: 300) != nil
    }

    /// Deletes one downloaded simulator runtime, by the identifier `simctl`
    /// listed it under. Xcode downloads it again when asked.
    func deleteRuntime(_ id: String) -> Bool {
        Self.run("/usr/bin/xcrun", ["simctl", "runtime", "delete", id], timeout: 600) != nil
    }

    /// The build cache no build is using: `system df` counts exactly that
    /// as what would come back. Images, containers and volumes stay.
    func pruneDockerBuildCache() -> Bool {
        guard let docker else { return false }
        return Self.run(docker, ["builder", "prune", "--all", "--force"], timeout: 600) != nil
    }

    func cleanUpHomebrew() -> Bool {
        guard let brew else { return false }
        return Self.run(brew, ["cleanup"], timeout: 900) != nil
    }

    /// `xcrun` without Xcode opens the installer prompt, and `simctl` installs
    /// Xcode's system components on its own when they are out of date. So it
    /// runs only when `xcode-select` names an Xcode with `simctl` whose
    /// first-launch install is done.
    private var hasXcode: Bool {
        guard let developer = Self.run("/usr/bin/xcode-select", ["-p"], timeout: 10)?.trimmingCharacters(in: .whitespacesAndNewlines),
              FileManager.default.fileExists(atPath: developer + "/usr/bin/simctl")
        else { return false }
        return Self.run(developer + "/usr/bin/xcodebuild", ["-checkFirstLaunchStatus"], timeout: 30) != nil
    }

    /// Standard output, or nil when the tool failed or ran past `timeout`
    /// seconds; a stuck tool is stopped rather than waited on for good.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) -> String? {
        outcome(path, arguments, timeout: timeout).flatMap { $0.status == 0 ? $0.output : nil }
    }

    /// How the tool ended and what it wrote, for the tools whose exit
    /// status is an answer (`git check-ignore` ends with 1 for "none");
    /// nil when it couldn't start or ran past `timeout` seconds. `input`
    /// is what the tool reads: a short list, written in one go.
    static func outcome(_ path: String, _ arguments: [String], input: String? = nil, timeout: TimeInterval) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        // Homebrew would otherwise update itself first, which takes a while
        // and is not what the user asked for.
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        // git: only read, never wait for a password or take a lock.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // Read as it comes: a long output would otherwise fill the pipe and
        // both sides would wait.
        let output = Output()
        pipe.fileHandleForReading.readabilityHandler = { output.append($0.availableData) }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        let inputPipe = input.map { _ in Pipe() }
        process.standardInput = inputPipe ?? FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        if let input, let inputPipe {
            try? inputPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? inputPipe.fileHandleForWriting.close()
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        output.append(pipe.fileHandleForReading.readDataToEndOfFile())
        return (process.terminationStatus, output.text)
    }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ more: Data) {
            lock.lock()
            data.append(more)
            lock.unlock()
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }
}
