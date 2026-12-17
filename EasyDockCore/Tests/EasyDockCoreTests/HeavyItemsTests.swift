import Foundation
import Testing
@testable import EasyDockCore

/// Works on a made-up home folder.
@Suite struct HeavyItemsTests {
    private func home() throws -> URL {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("HeavyItemsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func file(_ path: String, in home: URL, _ text: String = "x") throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func findsVirtualMachinesWhereTheirAppsKeepThem() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try file("Library/Containers/com.utmapp.UTM/Data/Documents/Windows 11.utm/Data/disk.qcow2", in: home)
        try file("Parallels/Ubuntu.pvm/harddisk.hdd", in: home)
        try file("Virtual Machines.localized/Debian.vmwarevm/Debian.vmdk", in: home)
        try file("Documents/Lab.utm/config.plist", in: home)
        try file("Documents/notes.txt", in: home)
        try file("Documents/Deeper/Hidden.utm/config.plist", in: home)
        try file(".tart/vms/sequoia-base/disk.img", in: home)
        try file(".tart/vms/readme.txt", in: home)

        let machines = HeavyItems.virtualMachines(homeDirectory: home.path)

        #expect(machines.map(\.name) == ["Windows 11", "Ubuntu", "Debian", "Lab", "sequoia-base"])
        #expect(machines.map(\.tool) == ["UTM", "Parallels Desktop", "VMware Fusion", "UTM", "Tart"])
        #expect(machines.allSatisfy { $0.kind == .virtualMachine && $0.paths.count == 1 })
        #expect(machines.first?.paths == [home.path + "/Library/Containers/com.utmapp.UTM/Data/Documents/Windows 11.utm"])

        // A machine whose app is open is running, or may be: left out.
        let whileOpen = HeavyItems.all(homeDirectory: home.path, running: ["com.utmapp.UTM"])
        #expect(whileOpen.map(\.name) == ["Ubuntu", "Debian", "sequoia-base"])
    }

    @Test func findsModelFolders() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try file(".lmstudio/models/acme/tiny-7b-GGUF/tiny-7b.Q4.gguf", in: home)
        try file(".lmstudio/models/acme/readme.txt", in: home)
        try file(".cache/huggingface/hub/models--acme--speech-large/blobs/abc", in: home)
        try file(".cache/huggingface/hub/datasets--acme--words/blobs/abc", in: home)
        try file(".cache/huggingface/hub/version.txt", in: home)

        let models = HeavyItems.modelFolders(homeDirectory: home.path)

        #expect(models.map(\.name) == ["acme/tiny-7b-GGUF", "acme/speech-large"])
        #expect(models.map(\.tool) == ["LM Studio", "Hugging Face"])
        #expect(models.last?.paths == [home.path + "/.cache/huggingface/hub/models--acme--speech-large"])
    }

    /// Two models built on the same weights: each takes only what the
    /// other doesn't name, so removing one leaves the other whole.
    @Test func anOllamaModelTakesOnlyTheFilesNoOtherModelUses() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        func manifest(config: String, layers: [String]) -> String {
            let list = layers.map { #"{"mediaType":"x","digest":"sha256:\#($0)","size":1}"# }.joined(separator: ",")
            return #"{"schemaVersion":2,"config":{"digest":"sha256:\#(config)","size":1},"layers":[\#(list)]}"#
        }
        let manifests = ".ollama/models/manifests/registry.ollama.ai"
        try file(manifests + "/library/tiny/7b", in: home, manifest(config: "c1", layers: ["weights", "template"]))
        try file(manifests + "/library/tiny/7b-chat", in: home, manifest(config: "c2", layers: ["weights", "chat"]))
        try file(manifests + "/someone/other/latest", in: home, manifest(config: "c3", layers: ["else", "missing"]))
        try file(manifests + "/library/broken/latest", in: home, "not json")
        for blob in ["weights", "template", "chat", "c1", "c2", "c3", "else"] {
            try file(".ollama/models/blobs/sha256-" + blob, in: home)
        }

        let models = HeavyItems.ollamaModels(homeDirectory: home.path)
        let blobs = home.path + "/.ollama/models/blobs/sha256-"

        #expect(models.map(\.name) == ["tiny:7b", "tiny:7b-chat", "someone/other:latest"])
        #expect(models[0].paths == [home.path + "/" + manifests + "/library/tiny/7b", blobs + "c1", blobs + "template"])
        #expect(models[1].paths == [home.path + "/" + manifests + "/library/tiny/7b-chat", blobs + "c2", blobs + "chat"])
        // A file the manifest names but the disk doesn't have is not listed.
        #expect(models[2].paths == [home.path + "/" + manifests + "/someone/other/latest", blobs + "c3", blobs + "else"])
        #expect(models.allSatisfy { !$0.paths.contains(blobs + "weights") })
    }

    @Test func nothingIsFoundInAnEmptyHome() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(HeavyItems.all(homeDirectory: home.path).isEmpty)
    }
}
