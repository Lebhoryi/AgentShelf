import Foundation

enum AgentKind: String, Codable, CaseIterable, Identifiable {
    case codex, claude, hermes, pi, dsh, antigravity, custom
    var id: Self { self }
    var title: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .hermes: "Hermes"
        case .pi: "Pi"
        case .dsh: "DeepSeek Harness"
        case .antigravity: "Antigravity"
        case .custom: "自定义 Agent"
        }
    }
    var binary: String {
        switch self {
        case .antigravity: "agy"
        case .custom: ""
        default: rawValue
        }
    }
    var symbol: String {
        switch self {
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .claude: "asterisk"
        case .hermes: "paperplane.fill"
        case .pi: "function"
        case .dsh: "water.waves"
        case .antigravity: "triangle"
        case .custom: "command"
        }
    }
    var package: String? {
        switch self {
        case .codex: "@openai/codex"
        case .claude: "@anthropic-ai/claude-code"
        case .pi: "@earendil-works/pi-coding-agent"
        case .dsh: "@deepseek-ai/dsh"
        default: nil
        }
    }
}

struct Agent: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: AgentKind
    var name: String
    var binary: String
    var modelID: UUID?
    var directory = ""
    var updateCommand = ""
    var installCommand = ""
    var uninstallCommand: String?
    var modelsCommand: String?
    var arguments: [String] = []
    var modelFlag = "--model"
    init(_ kind: AgentKind) {
        self.kind = kind
        self.name = kind.title
        self.binary = kind.binary
    }
}

struct Computer: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var local: Bool
    var address = ""
    var port: Int?
    var agents = AgentKind.allCases.filter { $0 != .custom }.map(Agent.init)
    var detail: String {
        if local { return "macOS " + ProcessInfo.processInfo.operatingSystemVersion.shortString }
        return address + (port.map { ":\($0)" } ?? "")
    }
}
private extension OperatingSystemVersion {
    var shortString: String { "\(majorVersion).\(minorVersion)" + (patchVersion == 0 ? "" : ".\(patchVersion)") }
}

struct ModelEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var model = ""
    var provider = ""
    var title: String { name.isEmpty ? model : name }
}

struct Library: Codable, Equatable {
    var computers = [Computer(name: "本机", local: true)]
    var models: [ModelEntry] = []
    var desktop: DesktopPreferences?
    var presetRevision: Int? = 1

    /// Existing libraries predate the Claude preset. Migrate only the local
    /// computer, preserving custom entries and subsequent user removals.
    mutating func migratePresets() {
        guard presetRevision == nil, let index = computers.firstIndex(where: \.local) else { return }
        presetRevision = 1
        guard !computers[index].agents.contains(where: {
            $0.kind == .claude || URL(fileURLWithPath: $0.binary).lastPathComponent == "claude"
        }) else { return }
        computers[index].agents.append(Agent(.claude))
    }
    mutating func deleteModel(_ id: UUID) {
        models.removeAll { $0.id == id }
        for i in computers.indices {
            for j in computers[i].agents.indices where computers[i].agents[j].modelID == id {
                computers[i].agents[j].modelID = nil
            }
        }
    }

    func check() throws {
        let modelIDs = Set(models.map(\.id))
        guard computers.filter(\.local).count == 1, computers.first?.local == true,
              Set(computers.map(\.id)).count == computers.count,
              modelIDs.count == models.count else { throw InputError("设备或模型数据异常。") }
        var ids = Set<UUID>()
        for host in computers {
            try host.validate()
            for agent in host.agents {
                try agent.validate()
                guard ids.insert(agent.id).inserted else { throw InputError("Agent 标识重复。") }
                if let id = agent.modelID, !modelIDs.contains(id) {
                    throw InputError("请重新选择模型。")
                }
            }
        }
        for model in models { try model.validate() }
    }
}

struct InputError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var singleLine: Bool { !unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}

extension Computer {
    func validate() throws {
        guard !name.trimmed.isEmpty, name.singleLine else { throw InputError("请输入设备名称。") }
        guard !local else { return }
        guard address.singleLine, address.count < 320,
              address.matches(#"^(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*@)?(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*|[0-9a-fA-F]*:[0-9a-fA-F:]+)$"#)
        else { throw InputError("请填写 SSH 别名或 user@host，端口请单独填写。") }
        if let port, !(1...65535).contains(port) { throw InputError("端口须在 1–65535 之间。") }
    }
}
extension ModelEntry {
    func validate() throws {
        guard !model.isEmpty, !model.hasPrefix("-"), !model.contains(where: \.isWhitespace),
              title.singleLine, model.singleLine, provider.singleLine, !provider.hasPrefix("-"),
              !provider.contains(where: \.isWhitespace) else { throw InputError("请填写有效的模型 ID 和可选提供商，不含空白字符。") }
    }
}

extension Agent {
    func validate() throws {
        guard !name.trimmed.isEmpty, name.singleLine else { throw InputError("请填写 Agent 名称。") }
        guard binary.singleLine, !binary.isEmpty,
              binary.matches(#"^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$"#) || binary.hasPrefix("/") || binary.hasPrefix("~/")
        else { throw InputError("可执行文件须为命令名或完整路径，启动参数请单独填写。") }
        guard directory.singleLine, directory.isEmpty || directory.hasPrefix("/") || directory == "~" || directory.hasPrefix("~/")
        else { throw InputError("工作目录须为绝对路径或以 ~/ 开头。") }
        guard modelFlag.isEmpty || (modelFlag.singleLine && modelFlag.matches(#"^--?[a-zA-Z0-9][a-zA-Z0-9_-]*$"#))
        else { throw InputError("请使用单个模型参数名，例如 --model。") }
        guard arguments.allSatisfy(\.singleLine), updateCommand.singleLine, installCommand.singleLine,
              uninstallCommand?.singleLine ?? true, modelsCommand?.singleLine ?? true else {
            throw InputError("每个参数或维护命令只能占一行。")
        }
    }
}

struct LibraryFile {
    let directory: URL
    static let standard = LibraryFile(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AgentShelf", isDirectory: true))
    var url: URL { directory.appendingPathComponent("library.json") }
    func read() throws -> Library {
        if !FileManager.default.fileExists(atPath: url.path) { return Library() }
        var library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: url))
        library.migratePresets()
        try library.check()
        return library
    }
    func write(_ library: Library) throws {
        try library.check()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(library).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
