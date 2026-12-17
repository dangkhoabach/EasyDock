import Foundation

/// The things that take tens of gigabytes each and are easy to forget:
/// virtual machines, and language models kept by the tools that run them.
/// Each is one row, and always one to look at first: a virtual machine
/// holds a whole system and its files, and nothing makes it again.
public enum HeavyItems {
    public enum Kind: String, Sendable {
        case virtualMachine = "Virtual machine"
        case model = "Model"
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String { paths.first ?? name }
        public var name: String
        public var kind: Kind
        /// The tool that keeps it: "UTM", "Ollama".
        public var tool: String
        /// What goes with it: its bundle or folder; for an Ollama model,
        /// its manifest and the files no other model uses.
        public var paths: [String]
        /// The app that runs it. While that app is open the item is left
        /// out: a running machine writes to its disk.
        public var bundleID: String?

        public init(name: String, kind: Kind, tool: String, paths: [String], bundleID: String? = nil) {
            self.name = name
            self.kind = kind
            self.tool = tool
            self.paths = paths
            self.bundleID = bundleID
        }
    }

    private static var fileManager: FileManager { FileManager.default }

    private static func entries(of folder: String) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    private static func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    private static let machineTools: [String: (tool: String, bundleID: String)] = [
        "utm": ("UTM", "com.utmapp.UTM"),
        "pvm": ("Parallels Desktop", "com.parallels.desktop.console"),
        "vmwarevm": ("VMware Fusion", "com.vmware.fusion"),
    ]

    /// The virtual machines where their apps keep them, and directly in
    /// Documents and "Virtual Machines".
    public static func virtualMachines(homeDirectory home: String) -> [Item] {
        let folders = [
            home + "/Library/Containers/com.utmapp.UTM/Data/Documents", home + "/Parallels",
            home + "/Virtual Machines.localized", home + "/Virtual Machines", home + "/Documents",
            home + "/Documents/Virtual Machines.localized", home + "/Documents/Virtual Machines",
        ]
        var items: [Item] = []
        for folder in folders {
            for entry in entries(of: folder) {
                guard let machine = machineTools[(entry as NSString).pathExtension.lowercased()] else { continue }
                items.append(Item(name: (entry as NSString).deletingPathExtension, kind: .virtualMachine, tool: machine.tool,
                                  paths: [folder + "/" + entry], bundleID: machine.bundleID))
            }
        }
        // Tart keeps each machine as a plain folder.
        let tart = home + "/.tart/vms"
        for entry in entries(of: tart) where isFolder(tart + "/" + entry) {
            items.append(Item(name: entry, kind: .virtualMachine, tool: "Tart", paths: [tart + "/" + entry]))
        }
        return items
    }

    /// The models LM Studio and the Hugging Face cache keep, a folder each.
    public static func modelFolders(homeDirectory home: String) -> [Item] {
        var items: [Item] = []
        for root in [home + "/.lmstudio/models", home + "/.cache/lm-studio/models"] {
            for publisher in entries(of: root) where isFolder(root + "/" + publisher) {
                for model in entries(of: root + "/" + publisher) where isFolder(root + "/" + publisher + "/" + model) {
                    items.append(Item(name: publisher + "/" + model, kind: .model, tool: "LM Studio", paths: [root + "/" + publisher + "/" + model]))
                }
            }
        }
        let hub = home + "/.cache/huggingface/hub"
        for entry in entries(of: hub) where entry.hasPrefix("models--") && isFolder(hub + "/" + entry) {
            let name = entry.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            items.append(Item(name: name, kind: .model, tool: "Hugging Face", paths: [hub + "/" + entry]))
        }
        return items
    }

    /// The files a manifest of Ollama's names, by their digest: the model's
    /// weights and its settings.
    static func ollamaDigests(fromManifest data: Data) -> [String] {
        guard let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let layers = (manifest["layers"] as? [[String: Any]] ?? []) + [manifest["config"] as? [String: Any]].compactMap { $0 }
        return layers.compactMap { $0["digest"] as? String }.filter { $0.hasPrefix("sha256:") }
    }

    /// Ollama's models. Its files are shared: two models built on one set
    /// of weights name the same file. A model takes with it only the files
    /// no other model names, so the others keep working.
    public static func ollamaModels(homeDirectory home: String) -> [Item] {
        let root = home + "/.ollama/models", manifests = root + "/manifests"
        var models: [(name: String, manifest: String, digests: [String])] = []
        for registry in entries(of: manifests) {
            for namespace in entries(of: manifests + "/" + registry) {
                for model in entries(of: manifests + "/" + registry + "/" + namespace) {
                    let folder = manifests + "/" + registry + "/" + namespace + "/" + model
                    for tag in entries(of: folder) {
                        guard let data = fileManager.contents(atPath: folder + "/" + tag) else { continue }
                        let digests = ollamaDigests(fromManifest: data)
                        guard !digests.isEmpty else { continue }
                        // "library" is where Ollama's own models are: left unsaid, as Ollama does.
                        let name = (namespace == "library" ? "" : namespace + "/") + model + ":" + tag
                        models.append((name, folder + "/" + tag, digests))
                    }
                }
            }
        }
        var uses: [String: Int] = [:]
        for digest in models.flatMap({ Set($0.digests) }) { uses[digest, default: 0] += 1 }
        return models.map { model in
            let own = Set(model.digests).filter { uses[$0] == 1 }.sorted()
                .map { root + "/blobs/" + $0.replacingOccurrences(of: ":", with: "-") }
                .filter { fileManager.fileExists(atPath: $0) }
            return Item(name: model.name, kind: .model, tool: "Ollama", paths: [model.manifest] + own)
        }
    }

    /// Everything, without the machines whose app is open (`running`
    /// holds the identifiers of the open apps).
    public static func all(homeDirectory: String, running: Set<String> = []) -> [Item] {
        (virtualMachines(homeDirectory: homeDirectory) + modelFolders(homeDirectory: homeDirectory) + ollamaModels(homeDirectory: homeDirectory))
            .filter { item in item.bundleID.map { !running.contains($0) } ?? true }
    }
}
