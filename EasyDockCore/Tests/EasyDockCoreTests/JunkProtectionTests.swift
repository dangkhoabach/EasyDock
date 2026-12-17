import Foundation
import Testing
@testable import EasyDockCore

@Suite struct JunkProtectionTests {
    private let caches = "/Users/example/Library/Caches"

    /// The entries found in a real `~/Library/Caches` that sign-in, iCloud
    /// and payments depend on: without them macOS asks for the login
    /// keychain over and over.
    @Test(arguments: [
        "CloudKit", "FamilyCircle", "PassKit", "com.apple.akd", "com.apple.amsaccountsd", "com.apple.appleaccountd",
        "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent", "com.apple.containermanagerd",
        "com.apple.iCloudNotificationAgent", "com.apple.iTunesCloud", "com.apple.itunescloudd",
    ])
    func keepsTheCachesOfSignInAndICloud(entry: String) {
        #expect(JunkProtection.isProtected(entry, inTargetAt: caches))
    }

    @Test(arguments: ["com.apple.finder", "com.apple.dock", "com.apple.controlcenter", "com.1password.1password",
                      "com.apple.inputmethod.Kotoeri", "com.crowdstrike.falcon.Agent"])
    func keepsSystemInterfaceAndSecurityCaches(entry: String) {
        #expect(JunkProtection.isProtected(entry, inTargetAt: caches))
    }

    /// Models and test browsers are downloads: nothing fetches them again
    /// the next time they are needed.
    @Test func keepsDownloadsThatAreNotCaches() {
        #expect(JunkProtection.isProtected("huggingface", inTargetAt: caches))
        #expect(JunkProtection.isProtected("ms-playwright", inTargetAt: caches))
        #expect(JunkProtection.isProtected("huggingface", inTargetAt: "/Users/example/.cache"))
        #expect(JunkProtection.isProtected("codex-runtimes", inTargetAt: "/Users/example/.cache"))
    }

    /// A download can go when someone picks it by itself; what sign-in
    /// depends on never can.
    @Test func onlyDownloadsCanBePickedByThemselves() {
        #expect(JunkProtection.needsReview("ms-playwright", inTargetAt: caches))
        #expect(JunkProtection.needsReview("huggingface", inTargetAt: "/Users/example/.cache"))
        #expect(!JunkProtection.needsReview("CloudKit", inTargetAt: caches))
        #expect(!JunkProtection.needsReview("com.apple.akd", inTargetAt: caches))
        #expect(!JunkProtection.needsReview("com.example.App", inTargetAt: caches))
        #expect(!JunkProtection.needsReview("huggingface", inTargetAt: "/Users/example/Library/Developer/Xcode/DerivedData"))
    }

    @Test(arguments: ["com.apple.Music", "Microsoft", "com.example.Author", "org.swift.swiftpm", "Homebrew", "GeoServices"])
    func leavesOrdinaryCachesToBeCleaned(entry: String) {
        #expect(!JunkProtection.isProtected(entry, inTargetAt: caches))
    }

    /// `~/.cache` keeps only the downloads: a tool's folder there named
    /// after an account is still a cache.
    @Test func theToolCacheFolderKeepsOnlyDownloads() {
        #expect(!JunkProtection.isProtected("gh", inTargetAt: "/Users/example/.cache"))
        #expect(!JunkProtection.isProtected("account-tool", inTargetAt: "/Users/example/.cache"))
    }

    @Test func keepsTheLogFolderMacOSRefusesToLetGo() {
        #expect(JunkProtection.isProtected("DiagnosticReportsForNewHardware", inTargetAt: "/Users/example/Library/Logs"))
        #expect(!JunkProtection.isProtected("DiagnosticReports", inTargetAt: "/Users/example/Library/Logs"))
    }

    /// Other locations hold build output named after projects, which can
    /// be named anything.
    @Test func otherLocationsKeepNothing() {
        #expect(!JunkProtection.isProtected("CloudKit", inTargetAt: "/Users/example/Library/Developer/Xcode/DerivedData"))
        #expect(!JunkProtection.isProtected("huggingface", inTargetAt: "/Users/example/.npm/_cacache"))
    }
}

@Suite struct JunkSafetyTests {
    private let targets = JunkTarget.defaults(homeDirectory: "/Users/example")

    /// Archives hold the symbols of released builds: nothing rebuilds them.
    @Test func onlyArchivesNeedALookFirst() {
        #expect(targets.filter { $0.safety == .review }.map(\.name) == ["Xcode Archives"])
    }

    @Test func aScheduleNeverTakesWhatNeedsALookFirst() {
        let archives = targets.first { $0.name == "Xcode Archives" }!
        #expect(!archives.isEligibleForScheduledCleaning)
        // A selection saved before Archives needed a look.
        let chosen = JunkTarget.scheduledCleaningTargets(
            from: [archives.path, "/Users/example/Library/Logs"], available: targets
        )
        #expect(chosen.map(\.name) == ["Logs"])
    }
}

@Suite struct JunkBuildToolsTests {
    private let home = "/Users/example"

    @Test func knowsTheToolsOfALocationAndOfWhatIsInside() {
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Developer/Xcode/DerivedData").contains("xcodebuild"))
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Developer/Xcode/DerivedData/App-abc").contains("swift-frontend"))
        #expect(JunkBuildTools.tools(writingTo: "/var/folders/ab/cd/C/clang/ModuleCache").contains("clang"))
        #expect(JunkBuildTools.tools(writingTo: home + "/.nuget/packages/newtonsoft.json") == ["dotnet", "msbuild", "nuget"])
    }

    /// Emptying all of `~/Library/Caches` meets the package caches inside
    /// it one by one.
    @Test func knowsAToolCacheInsideTheAppCaches() {
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Caches/org.swift.swiftpm").contains("swift-build"))
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Caches/Homebrew") == ["brew"])
    }

    @Test func anAppCacheOrANameThatOnlyStartsTheSameHasNoTools() {
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Caches/com.example.App").isEmpty)
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Caches/pipenv").isEmpty)
        #expect(JunkBuildTools.tools(writingTo: home + "/Library/Logs").isEmpty)
    }

    @Test func readsTheProgramBehindAnInterpreter() {
        #expect(JunkBuildTools.programNames(arguments: ["node", "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js", "install"]).contains("npm"))
        #expect(JunkBuildTools.programNames(arguments: ["/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby", "/opt/homebrew/Library/Homebrew/brew.rb", "upgrade"]).contains("brew"))
        #expect(JunkBuildTools.programNames(arguments: ["/usr/bin/python3", "-m", "pip", "install", "requests"]).contains("pip"))
        #expect(JunkBuildTools.programNames(arguments: ["npm install react"]).contains("npm"))
        #expect(JunkBuildTools.programNames(arguments: ["/usr/bin/java", "-Xmx64m", "-cp", "/x/lib.jar", "a", "b", "c", "org.gradle.launcher.daemon.bootstrap.GradleDaemon"]).contains("gradle"))
        #expect(JunkBuildTools.programNames(arguments: ["/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", "build"]).contains("xcodebuild"))
    }

    @Test func aLocationIsBusyOnlyWhileOneOfItsToolsRuns() {
        let derivedData = home + "/Library/Developer/Xcode/DerivedData/App-abc"
        #expect(JunkBuildTools.isBusy(derivedData, running: ["finder", "swift-frontend"]))
        #expect(!JunkBuildTools.isBusy(derivedData, running: ["finder", "npm"]))
        #expect(!JunkBuildTools.isBusy(home + "/Library/Caches/com.example.App", running: ["xcodebuild", "npm"]))
    }

    /// The kernel's layout: the count, the program's path, zero padding,
    /// the arguments, then the environment.
    @Test func readsArgumentsFromTheKernelsLayout() {
        var bytes = withUnsafeBytes(of: Int32(3)) { Array($0) }
        for part in ["/usr/bin/node", "", "", "node", "/tools/npm-cli.js", "install", "HOME=/Users/example"] {
            bytes += Array(part.utf8) + [0]
        }
        #expect(JunkBuildTools.arguments(fromProcArgs: bytes) == ["node", "/tools/npm-cli.js", "install"])
        #expect(JunkBuildTools.arguments(fromProcArgs: []).isEmpty)
    }
}
