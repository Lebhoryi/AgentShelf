import Foundation

struct DiscoveredModel: Identifiable, Equatable, Sendable {
    let id: String
    let model: String
    let name: String
    let provider: String
    var title: String { name.isEmpty ? model : name }
}

enum AgentModelCatalogState: Equatable {
    case idle
    case loading
    case loaded([DiscoveredModel], source: String)
    case unsupported(String)
    case failed(String)
}

enum ModelCatalog {
    static let maximumModels = 5_000
    static let maximumOutputBytes = 4 * 1_048_576

    static func command(for agent: Agent) -> (script: String, source: String)? {
        if let custom = agent.modelsCommand?.trimmed, !custom.isEmpty {
            return (custom, "自定义模型列表命令")
        }
        switch agent.kind {
        case .pi:
            return ("NO_COLOR=1 \(Shell.path(agent.binary)) --list-models", "Pi CLI 已配置认证的模型")
        case .codex:
            let script = #"""
            cache="${CODEX_HOME:-$HOME/.codex}/models_cache.json"
            [ -r "$cache" ] || exit 66
            cat "$cache"
            """#
            return (script, "Codex 模型缓存（可能已过期）")
        case .claude, .hermes, .dsh, .antigravity, .custom:
            return nil
        }
    }

    static func parse(_ output: String, kind: AgentKind, custom: Bool = false) throws -> [DiscoveredModel] {
        let parsed: [DiscoveredModel]
        if custom || kind == .codex { parsed = try parseJSON(output, codex: kind == .codex && !custom) }
        else if kind == .pi { parsed = parsePiTable(output) }
        else { parsed = try parseJSON(output) }
        var seen = Set<String>()
        let normalized = parsed.filter { item in
            !item.model.isEmpty && item.model.count <= 512 && item.model.singleLine
                && !item.model.hasPrefix("-") && !item.model.contains(where: \.isWhitespace)
                && item.provider.singleLine && !item.provider.hasPrefix("-")
                && !item.provider.contains(where: \.isWhitespace) && item.provider.count <= 128
                && item.name.singleLine && item.name.count <= 256
                && seen.insert(item.provider + "\u{0}" + item.model).inserted
        }
        guard normalized.count <= maximumModels else { throw InputError("模型列表过大，已停止读取。") }
        return normalized
    }

    static func parseJSON(_ output: String, codex: Bool = false) throws -> [DiscoveredModel] {
        guard let data = output.data(using: .utf8) else {
            throw InputError("模型列表不是有效 UTF-8 文本。")
        }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
        catch { throw InputError("模型列表不是有效 JSON。请返回模型对象数组。") }
        let rows: [[String: Any]]
        if let array = root as? [[String: Any]] { rows = array }
        else if let object = root as? [String: Any], let models = object["models"] as? [[String: Any]] { rows = models }
        else { throw InputError("模型列表 JSON 须为数组，或包含 models 数组。") }
        guard rows.count <= maximumModels else { throw InputError("模型列表超过 5000 项限制。") }
        return rows.compactMap { row in
            if codex, let visibility = row["visibility"] as? String, visibility != "list" { return nil }
            let model = (row["id"] as? String) ?? (row["model"] as? String) ?? (row["slug"] as? String) ?? ""
            guard !model.isEmpty else { return nil }
            let name = (row["name"] as? String) ?? (row["display_name"] as? String) ?? model
            let provider = codex ? "" : (row["provider"] as? String) ?? ""
            return DiscoveredModel(id: provider + "\u{0}" + model, model: model, name: name, provider: provider)
        }
    }

    static func parsePiTable(_ output: String) -> [DiscoveredModel] {
        var headerFound = false
        var seen = Set<String>()
        return output.split(whereSeparator: \.isNewline).compactMap { raw in
            let columns = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard columns.count >= 6 else { return nil }
            let lower = columns.map { $0.lowercased() }
            if Array(lower.prefix(6)) == ["provider", "model", "context", "max-out", "thinking", "images"] {
                headerFound = true
                return nil
            }
            let tokenCount = #"^\d+(?:\.\d+)?[KM]?$"#
            guard headerFound, columns[2].matches(tokenCount), columns[3].matches(tokenCount),
                  ["yes", "no"].contains(lower[4]), ["yes", "no"].contains(lower[5]) else { return nil }
            let provider = columns[0], model = columns[1]
            guard seen.insert(provider + "\u{0}" + model).inserted else { return nil }
            return DiscoveredModel(id: provider + "\u{0}" + model, model: model, name: model, provider: provider)
        }
    }

}

@MainActor
extension Store {
    func loadModels(for agent: Agent, on host: Computer, force: Bool = false) {
        guard busy[agent.id] == nil else { return }
        if !force {
            switch modelCatalogs[agent.id] ?? .idle {
            case .loading, .loaded, .unsupported, .failed: return
            case .idle: break
            }
        }
        modelTasks.removeValue(forKey: agent.id)?.cancel()
        let generation = UUID()
        modelGenerations[agent.id] = generation
        guard let request = ModelCatalog.command(for: agent) else {
            modelCatalogs[agent.id] = .unsupported("该 Agent 暂无安全、可靠的模型列表接口。可在编辑配置的高级设置中填写只读 JSON 命令。")
            return
        }
        modelCatalogs[agent.id] = .loading
        modelTasks[agent.id] = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.modelGenerations[agent.id] == generation { self.modelTasks[agent.id] = nil }
            }
            do {
                let invocation = try Shell.command(on: host, script: request.script)
                let result = await invocation.run(timeout: host.local ? 20 : 35, maxOutputBytes: ModelCatalog.maximumOutputBytes)
                guard !Task.isCancelled, self.modelGenerations[agent.id] == generation else { return }
                guard result.status == 0, !result.timedOut else {
                    self.modelCatalogs[agent.id] = .failed(result.timedOut ? "模型列表读取超时。" : "模型列表命令失败，退出码 \(result.status)。请检查安装、登录状态和自定义命令。")
                    return
                }
                guard !result.output.hasSuffix("\n…（输出已截断）") else {
                    self.modelCatalogs[agent.id] = .failed("模型列表超过 4 MiB 读取上限。请缩小自定义命令的输出。")
                    return
                }
                do {
                    let custom = agent.modelsCommand?.trimmed.isEmpty == false
                    let models = try await Task.detached(priority: .utility) {
                        try ModelCatalog.parse(result.output, kind: agent.kind, custom: custom)
                    }.value
                    guard !Task.isCancelled, self.modelGenerations[agent.id] == generation else { return }
                    self.modelCatalogs[agent.id] = .loaded(models, source: request.source)
                } catch {
                    guard !Task.isCancelled, self.modelGenerations[agent.id] == generation else { return }
                    self.modelCatalogs[agent.id] = .failed(error.localizedDescription)
                }
            } catch {
                guard self.modelGenerations[agent.id] == generation else { return }
                self.modelCatalogs[agent.id] = .failed("无法启动模型列表命令。" + error.localizedDescription)
            }
        }
    }

    func chooseModel(_ discovered: DiscoveredModel, for agent: Agent, on host: Computer) {
        guard library.computers.contains(where: { $0.id == host.id && $0.agents.contains(where: { $0.id == agent.id }) }) else { return }
        if let match = library.models.first(where: { $0.model == discovered.model && $0.provider == discovered.provider }) {
            select(match, for: agent)
            return
        }
        let entry = ModelEntry(name: discovered.name, model: discovered.model, provider: discovered.provider)
        do { try save(entry, assign: agent.id) }
        catch { warning = error.localizedDescription }
    }

    func invalidateModels(for id: UUID) {
        modelTasks.removeValue(forKey: id)?.cancel()
        modelGenerations[id] = nil
        modelCatalogs[id] = nil
    }
}
