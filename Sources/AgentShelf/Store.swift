import SwiftUI
import AppKit

enum Destination: Hashable {
    case device(UUID), models, history
}
enum Removal {
    case computer(Computer), agent(Computer, Agent), model(ModelEntry)
    var title: String {
        switch self {
        case .computer(let c): "移除「\(c.name)」？"
        case .agent(_, let a): "移除「\(a.name)」？"
        case .model(let m): "删除「\(m.title)」？"
        }
    }
    var detail: String {
        switch self {
        case .computer: "仅移除本机保存的连接和对应的 Agent 配置。远端数据不受影响。"
        case .agent: "仅从这台设备的列表移除配置，保留已安装的程序和历史会话。"
        case .model: "所有使用该模型的 Agent 会改回默认模型。已启动的会话不受影响。"
        }
    }
}
struct Activity: Identifiable {
    var id = UUID()
    var time = Date()
    var title: String
    var detail: String
    var failed = false
}
enum Panel: Identifiable {
    case computer(Computer?), agent(Computer, Agent?), model(ModelEntry?, UUID?)
    case operation(Operation), remove(Removal), info(Activity)
    var id: String {
        switch self {
        case .computer: "computer"
        case .agent(_, let agent): "agent-" + (agent?.id.uuidString ?? "new")
        case .model: "model"
        case .operation: "operation"
        case .remove: "remove"
        case .info: "info"
        }
    }
}

@MainActor
final class Store: ObservableObject {
    private var modelIndices: [UUID: Int] = [:]
    @Published private(set) var library: Library {
        didSet {
            if oldValue.models != library.models { indexModels() }
        }
    }

    private func indexModels() {
        modelIndices = Dictionary(uniqueKeysWithValues: library.models.indices.map { (library.models[$0].id, $0) })
    }

    @Published var desktopApps: [DesktopApp] = []
    @Published var destination: Destination
    @Published var panel: Panel?
    @Published var warning: String?
    @Published var activity: [Activity] = []
    @Published var results: [UUID: AgentState] = [:]
    @Published var lastCheck: [UUID: Date] = [:]
    @Published var busy: [UUID: Maintenance] = [:]
    @Published private var cancelling: Set<UUID> = []
    @Published private(set) var updateReports: [UUID: Activity] = [:]
    @Published var modelCatalogs: [UUID: AgentModelCatalogState] = [:]
    var modelTasks: [UUID: Task<Void, Never>] = [:]
    var modelGenerations: [UUID: UUID] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var generations: [UUID: UUID] = [:]
    private var rescanningInstalled: Set<UUID> = []
    private var updateConfirmations: [UUID: UpdateConfirmation] {
        didSet {
            if oldValue != updateConfirmations { file.writeVerifiedVersions(updateConfirmations) }
        }
    }
    private let file: LibraryFile
    private var readFailed = false
    private var started = false
    private var packageRestart: PackageRestart?
    init(file: LibraryFile = .standard) {
        self.file = file
        updateConfirmations = file.readVerifiedVersions()
        var loaded: Library
        var failure: String?
        do { loaded = try file.read() }
        catch {
            failure = "无法读取 \(file.url.path)，为保护原文件，已暂停保存。\n\(error.localizedDescription)"
            loaded = Library()
        }
        library = loaded
        destination = .device(loaded.computers[0].id)
        self.warning = failure
        readFailed = failure != nil
        indexModels()
    }
    var current: Computer? {
        guard case .device(let id) = destination else { return nil }
        return library.computers.first { $0.id == id }
    }
    func start() {
        guard !started else { return }
        started = true
        packageRestart = PackageRestart(store: self)
        if let local = library.computers.first { scan(local) }
    }
    var activeOperationCount: Int { tasks.keys.filter { busy[$0] != nil }.count }
    func model(for agent: Agent) -> ModelEntry? {
        guard let id = agent.modelID, let index = modelIndices[id] else { return nil }
        return library.models[index]
    }
    func state(_ agent: Agent) -> AgentState { results[agent.id] ?? .unknown }
    /// Keep an installed row in place during refresh. Never expose a preset
    /// until its command is found, even briefly during the initial probe.
    func visibleAgents(on host: Computer) -> [Agent] {
        host.agents.filter { agent in
            let status = state(agent)
            return status.found != nil || (status == .scanning && rescanningInstalled.contains(agent.id))
        }
    }

    func log(_ title: String, _ detail: String, failed: Bool = false) {
        activity.insert(Activity(title: title, detail: detail, failed: failed), at: 0)
        if activity.count > 50 { activity.removeLast() }
    }
    func commit(_ change: (inout Library) -> Void) throws {
        if readFailed { throw InputError("当前配置读取失败，保存已暂停。请检查 \(file.url.path)") }
        var copy = library
        change(&copy)
        try file.write(copy)
        library = copy
    }
    func save(_ c: Computer) throws {
        try c.validate()
        try commit { data in
            if let i = data.computers.firstIndex(where: { $0.id == c.id }) { data.computers[i] = c }
            else { data.computers.append(c) }
        }
        invalidate(c)
        destination = .device(c.id)
        scan(c)
    }
    func save(_ agent: Agent, on host: Computer) throws {
        try agent.validate()
        guard let i = library.computers.firstIndex(where: { $0.id == host.id }) else { return }
        try commit { data in
            if let j = data.computers[i].agents.firstIndex(where: { $0.id == agent.id }) {
                data.computers[i].agents[j] = agent
            } else { data.computers[i].agents.append(agent) }
        }
        updateReports[agent.id] = nil
        updateConfirmations[agent.id] = nil
        invalidateModels(for: agent.id)
        probe(agent, on: library.computers[i])
    }
    func save(_ model: ModelEntry, assign: UUID?) throws {
        try model.validate()
        try commit { data in
            if let i = data.models.firstIndex(where: { $0.id == model.id }) { data.models[i] = model }
            else { data.models.append(model) }
            if let id = assign { Self.assign(model.id, to: id, in: &data) }
        }
    }
    private static func assign(_ modelID: UUID?, to id: UUID, in data: inout Library) {
        for i in data.computers.indices {
            if let j = data.computers[i].agents.firstIndex(where: { $0.id == id }) {
                data.computers[i].agents[j].modelID = modelID
                return
            }
        }
    }
    func select(_ model: ModelEntry?, for agent: Agent) {
        do { try commit { Self.assign(model?.id, to: agent.id, in: &$0) } }
        catch { warning = error.localizedDescription }
    }
    func remove(_ item: Removal) throws {
        switch item {
        case .computer(let c):
            guard !c.local else { return }
            try commit { $0.computers.removeAll { $0.id == c.id } }
            invalidate(c)
            if destination == .device(c.id) { destination = .device(library.computers[0].id) }
        case .agent(let c, let a):
            try commit { data in
                if let i = data.computers.firstIndex(where: { $0.id == c.id }) {
                    data.computers[i].agents.removeAll { $0.id == a.id }
                }
            }
            clear(a.id)
        case .model(let m): try commit { $0.deleteModel(m.id) }
        }
    }
    private func clear(_ id: UUID, clearUpdateReport: Bool = true) {
        tasks.removeValue(forKey: id)?.cancel()
        rescanningInstalled.remove(id)
        results[id] = nil
        generations[id] = nil
        busy[id] = nil
        if clearUpdateReport {
            updateReports[id] = nil
            updateConfirmations[id] = nil
            invalidateModels(for: id)
        }
    }
    private func invalidate(_ c: Computer) {
        for a in c.agents { clear(a.id) }
        lastCheck[c.id] = nil
    }
    func scan(_ c: Computer) {
        if c.local { scanApps() }
        for agent in c.agents where busy[agent.id] == nil { probe(agent, on: c) }
    }

    /// Probe every configuration but only report available entries.
    func scanEnvironment(_ c: Computer) {
        if c.local { scanApps() }
        let targets = c.agents.filter { busy[$0.id] == nil }
        guard !targets.isEmpty else {
            panel = .info(Activity(title: "扫描 Agent", detail: "当前没有可扫描的 Agent 配置。"))
            return
        }
        let before = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, state($0)) })
        var remaining = Set(targets.map(\.id))
        var added: [String] = []
        var failed: [String] = []
        for agent in targets {
            probe(agent, on: c) { [weak self] current in
                guard let self else { return }
                if before[agent.id]?.found == nil, current.found != nil { added.append(agent.name) }
                if current.errorText != nil { failed.append(agent.name) }
                remaining.remove(agent.id)
                guard remaining.isEmpty else { return }
                var lines = ["找到 \(self.visibleAgents(on: c).count) 个 CLI。"]
                if c.local { lines.append("找到 \(self.desktopApps.count) 个 App。") }
                if !added.isEmpty { lines.append("新增可用：" + added.joined(separator: "、")) }
                if !failed.isEmpty { lines.append("有 \(failed.count) 个命令检测失败。") }
                let detail = lines.joined(separator: "\n")
                self.log(c.name + " · 扫描 Agent", detail, failed: !failed.isEmpty)
                self.panel = .info(Activity(title: "扫描 Agent", detail: detail, failed: !failed.isEmpty))
            }
        }
    }

    func probe(_ a: Agent, on c: Computer, completion: ((AgentState) -> Void)? = nil) {
        guard busy[a.id] == nil else { return }
        let wasVisible = state(a).found != nil || rescanningInstalled.contains(a.id)
        clear(a.id, clearUpdateReport: false)
        if wasVisible { rescanningInstalled.insert(a.id) }
        let generation = UUID()
        generations[a.id] = generation
        results[a.id] = .scanning
        tasks[a.id] = Task { [weak self] in
            guard let self else { return }
            var final: AgentState?
            defer {
                if self.generations[a.id] == generation {
                    self.rescanningInstalled.remove(a.id)
                    self.tasks[a.id] = nil
                }
                if let final { completion?(final) }
            }
            do {
                let command = try Shell.command(on: c, script: Shell.probe(a))
                guard let result = await ProbeLimiter.shared.run(on: c.id, operation: {
                    await command.run(timeout: c.local ? 10 : 24)
                }) else { return }
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                let parsed = Detection.parse(result, for: a)
                var latest: String?
                if let found = parsed.found {
                    latest = await ReleaseCheck.latest(for: a, on: c, installed: found)
                }
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                self.reconcileUpdateConfirmation(for: a.id, detected: parsed, latest: latest)
                self.results[a.id] = parsed
                self.lastCheck[c.id] = Date()
                final = parsed
            } catch {
                guard self.generations[a.id] == generation else { return }
                let parsed = AgentState.error(error.localizedDescription)
                self.results[a.id] = parsed
                self.reconcileUpdateConfirmation(for: a.id, detected: parsed)
                final = parsed
            }
        }
    }

    func isUpdateConfirmed(_ agent: Agent) -> Bool {
        updateConfirmations[agent.id]?.matches(state(agent).found) == true
    }

    func updateBadge(_ agent: Agent) -> String? {
        guard isUpdateConfirmed(agent) else { return nil }
        return updateConfirmations[agent.id]?.latest == true ? "已是最新" : "已更新"
    }

    func reconcileUpdateConfirmation(for id: UUID, detected: AgentState, latest: String? = nil) {
        let previous = updateConfirmations[id]
        if previous?.matches(detected.found) != true || (latest != nil && latest != detected.found?.version) {
            updateConfirmations[id] = nil
            if updateReports[id]?.failed == false { updateReports[id] = nil }
        }
        if let found = detected.found, latest == found.version {
            updateConfirmations[id] = UpdateConfirmation(installed: found, latest: true)
        }
    }

    func updateCandidates(on c: Computer) -> [Agent] {
        c.agents.filter { agent in
            guard state(agent).found != nil, busy[agent.id] == nil, !isUpdateConfirmed(agent) else { return false }
            let op = Operation.plan(.update, agent, c, state(agent).found)
            return !op.opensChatGPT && !op.script.trimmed.isEmpty
        }
    }

    /// Starts one installed Agent's update command in the app-managed background runner.
    /// App-managed installs and missing update commands keep their explanatory action panel.
    func requestUpdate(_ agent: Agent, on host: Computer) {
        guard let found = state(agent).found else {
            warning = "未检测到已安装的 Agent，请先刷新状态。"
            return
        }
        guard busy[agent.id] == nil, !isUpdateConfirmed(agent) else { return }
        let operation = Operation.plan(.update, agent, host, found)
        guard !operation.opensChatGPT, !operation.script.trimmed.isEmpty else {
            panel = .operation(operation)
            return
        }
        executeBackgroundUpdate(operation)
    }

    /// Starts distinct installed programs concurrently and reports skipped configurations.
    func updateAll(_ c: Computer) {
        let installed = c.agents.filter { state($0).found != nil && busy[$0.id] == nil }
        let confirmed = installed.filter { isUpdateConfirmed($0) }
        let targets = installed.filter { !isUpdateConfirmed($0) }
        guard !targets.isEmpty else {
            if !confirmed.isEmpty {
                log(c.name + " · 一键更新", "已确认以下安装版本的更新结果，本次已跳过。\n" + confirmed.map(\.name).joined(separator: "、"))
            } else { warning = "当前没有已安装且可更新的 Agent。" }
            return
        }
        var runnable = 0
        var appManaged: [String] = []
        var unconfigured: [String] = []
        for agent in targets {
            guard busy[agent.id] == nil else { continue }
            let found = state(agent).found
            let op = Operation.plan(.update, agent, c, found)
            if found?.source == .app && op.script.trimmed.isEmpty {
                appManaged.append(agent.name)
            } else if op.script.trimmed.isEmpty {
                unconfigured.append(agent.name)
            } else if executeBackgroundUpdate(op) {
                runnable += 1
            }
        }
        var lines = ["已启动 \(runnable) 个后台并行更新任务。"]
        if !confirmed.isEmpty { lines.append("已跳过已确认的配置 " + confirmed.map(\.name).joined(separator: "、")) }
        if !appManaged.isEmpty { lines.append("需要在原应用中更新：" + appManaged.joined(separator: "、")) }
        if !unconfigured.isEmpty { lines.append("未配置更新命令，已跳过：" + unconfigured.joined(separator: "、")) }
        log(c.name + " · 一键更新", lines.joined(separator: "\n"))
    }

    private func maintenancePeers(of agent: Agent, on host: Computer) -> [Agent] {
        let installedPath = state(agent).found?.path
        return host.agents.filter { item in
            item.id == agent.id || item.binary == agent.binary ||
                (installedPath != nil && state(item).found?.path == installedPath)
        }
    }

    func isCancelling(_ agent: Agent) -> Bool {
        guard let generation = generations[agent.id] else { return false }
        return cancelling.contains(generation)
    }

    func cancelUpdate(_ agent: Agent) {
        guard busy[agent.id] == .update, let generation = generations[agent.id],
              !cancelling.contains(generation),
              let owner = tasks.keys.first(where: { generations[$0] == generation }),
              let task = tasks[owner] else { return }
        cancelling.insert(generation)
        task.cancel()
    }

    func cancelUpdates(on host: Computer) {
        for agent in host.agents { cancelUpdate(agent) }
    }

    private func finishUpdate(_ operation: Operation, ids: Set<UUID>, generation: UUID) {
        let cancelled = cancelling.remove(generation) != nil
        let currentIDs = ids.filter { generations[$0] == generation }
        for id in currentIDs {
            busy[id] = nil
            tasks[id] = nil
        }
        guard cancelled, let host = library.computers.first(where: { $0.id == operation.host.id }) else { return }
        let note = host.local ? "已停止本次更新任务。" : "已关闭本次 SSH 更新连接，远端独立运行的进程可能仍在执行。"
        log(host.name + " · 已取消更新 " + operation.agent.name,
            note + "已完成的更改不会回滚，正在重新检测版本。")
        // Probe from new tasks, after the cancelled process has exited. Do not
        // let a late result from the original operation mark it successful.
        for agent in host.agents where currentIDs.contains(agent.id) {
            probe(agent, on: host)
        }
    }

    @discardableResult
    private func executeBackgroundUpdate(_ op: Operation) -> Bool {
        let c = op.host, a = op.agent
        let peers = maintenancePeers(of: a, on: c)
        let ids = Set(peers.map(\.id)).union([a.id])
        guard !ids.contains(where: { busy[$0] != nil }) else { return false }
        do {
            let command = try Shell.command(on: c, script: op.script, updating: true)
            let generation = UUID()
            for id in ids {
                tasks.removeValue(forKey: id)?.cancel()
                generations[id] = generation
                busy[id] = .update
                updateReports[id] = nil
                updateConfirmations[id] = nil
                invalidateModels(for: id)
            }
            log(c.name + " · 更新 " + a.name, "已在后台启动更新任务，先检测当前版本。\n" + op.script)
            tasks[a.id] = Task { [weak self] in
                guard let self else { return }
                defer { self.finishUpdate(op, ids: ids, generation: generation) }
                guard !Task.isCancelled else { return }
                let before = await Self.inspect(a, on: c)
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                let result = await command.run(timeout: 300)
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                let latest = self.library.computers.first(where: { $0.id == c.id })
                let refreshAgents = latest?.agents.filter {
                    ids.contains($0.id) && self.generations[$0.id] == generation
                } ?? []
                let refreshed: [UUID: AgentState]
                if let latest {
                    refreshed = await Self.inspect(refreshAgents, on: latest)
                } else { refreshed = [:] }
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                for (id, state) in refreshed where self.generations[id] == generation {
                    self.results[id] = state
                }
                if !refreshed.isEmpty { self.lastCheck[c.id] = Date() }
                var latestVersion: String?
                if result.status == 0, !result.timedOut, let found = refreshed[a.id]?.found {
                    latestVersion = await ReleaseCheck.latest(for: a, on: c, installed: found)
                }
                guard !Task.isCancelled, self.generations[a.id] == generation else { return }
                let outcome = Self.updateOutcome(agent: a, before: before, after: refreshed[a.id],
                                                 result: result, latest: latestVersion)
                let detail = outcome.detail + "\n执行命令\n" + op.script
                    + (result.output.isEmpty ? "" : "\n\n" + result.output)
                let report = Activity(title: outcome.detail.components(separatedBy: "\n").first ?? "更新结果",
                                      detail: detail, failed: outcome.needsAttention)
                for item in refreshAgents where self.generations[item.id] == generation {
                    let itemState = refreshed[item.id]
                    let itemNeedsAttention = outcome.needsAttention || itemState?.found == nil
                    let itemDetail = outcome.detail + "\n执行命令\n" + op.script
                        + (result.output.isEmpty ? "" : "\n\n" + result.output)
                    self.updateReports[item.id] = item.id == a.id ? report : Activity(
                        title: outcome.detail.components(separatedBy: "\n").first ?? "更新结果",
                        detail: itemDetail, failed: itemNeedsAttention
                    )
                    if !itemNeedsAttention, let found = itemState?.found, found == refreshed[a.id]?.found {
                        self.updateConfirmations[item.id] = UpdateConfirmation(
                            installed: found, latest: latestVersion == found.version || before.found?.version == found.version
                        )
                    }
                }
                self.log(c.name + " · 更新 " + a.name, detail, failed: outcome.needsAttention)
                if outcome.needsAttention {
                    self.warning = "\(a.name) 更新结果需要检查。\(outcome.detail.components(separatedBy: "\n").first ?? "")请查看「操作记录」。"
                }
            }
            return true
        } catch {
            log(c.name + " · 更新 " + a.name, error.localizedDescription, failed: true)
            warning = "无法启动 \(a.name) 的后台更新命令。\(error.localizedDescription)"
            return false
        }
    }

    private nonisolated static func inspect(_ agents: [Agent], on host: Computer) async -> [UUID: AgentState] {
        await withTaskGroup(of: (UUID, AgentState).self) { group in
            for agent in agents {
                group.addTask { (agent.id, await Self.inspect(agent, on: host)) }
            }
            var states: [UUID: AgentState] = [:]
            for await (id, state) in group { states[id] = state }
            return states
        }
    }

    private nonisolated static func inspect(_ agent: Agent, on host: Computer) async -> AgentState {
        do {
            let command = try Shell.command(on: host, script: Shell.probe(agent))
            guard let result = await ProbeLimiter.shared.run(on: host.id, operation: {
                await command.run(timeout: host.local ? 10 : 24)
            }) else { return .error("版本检测已取消。") }
            return Detection.parse(result, for: agent)
        } catch { return .error(error.localizedDescription) }
    }

    static func updateOutcome(agent: Agent, before: AgentState, after: AgentState?,
                              result: RunResult, latest: String? = nil) -> (detail: String, needsAttention: Bool) {
        let previous = before.found?.version
        let current = after?.found?.version
        func describe(_ state: AgentState?) -> String {
            if let found = state?.found { return found.version }
            if let error = state?.errorText { return "检测失败（" + error + "）" }
            if state == .missing { return "未找到命令" }
            return "无法读取"
        }
        let versions = "更新前 " + describe(before) + "\n更新后 " + describe(after)
        if result.timedOut || result.status != 0 {
            let status = result.timedOut ? "操作超时" : "命令执行失败，退出码 \(result.status)"
            return (status + "\n" + versions, true)
        }
        guard let previous, previous != "版本未知", !previous.isEmpty,
              let current, current != "版本未知", !current.isEmpty else {
            return ("命令已正常退出，但未能读取更新前后的有效版本，无法确认更新是否生效。\n" + versions, true)
        }
        if let latest, current != latest {
            return ("检测到的版本与发布版本 \(latest) 不一致。\n" + versions, true)
        }
        if previous != current {
            return ("检测到版本变化\n\(agent.name) \(previous) → \(current)", false)
        }
        if current == latest {
            return ("\(agent.name) 已是最新版本，未发生升级。\n" + versions, false)
        }
        if agent.kind == .hermes && result.output.components(separatedBy: .newlines).contains(where: {
            $0.trimmed == "✓ Already up to date." || $0.trimmed.hasPrefix("✓ Up to date with the latest release (")
        }) {
            return ("Hermes 报告当前已是最新版本，未发生升级。\n" + versions, false)
        }
        if agent.kind == .pi && result.output.localizedCaseInsensitiveContains("pi is already up to date") {
            return ("Pi 报告当前已是最新版本，未发生升级。\n" + versions, false)
        }
        return ("命令已正常退出，但检测到的版本没有变化，无法确认是否完成升级。\n" + versions, true)
    }
    func showOperation(_ type: Maintenance, agent: Agent, host: Computer) {
        panel = .operation(.plan(type, agent, host, state(agent).found))
    }
    func perform(_ op: Operation, inTerminal: Bool) throws {
        if op.action == .update && !inTerminal {
            executeBackgroundUpdate(op)
            return
        }
        let c = op.host, a = op.agent
        let ids = Set(maintenancePeers(of: a, on: c).map(\.id)).union([a.id])
        guard !ids.contains(where: { busy[$0] != nil }) else {
            throw InputError("这个安装已有维护任务正在进行，请等待完成。")
        }
        let command = try Shell.command(on: c, script: op.script, interactive: inTerminal)
        let title = "\(c.name) · \(op.action.rawValue) \(a.name)"
        if inTerminal {
            try Terminal.open(command)
            for id in ids {
                updateReports[id] = nil
                updateConfirmations[id] = nil
                invalidateModels(for: id)
            }
            log(title, "已在终端打开。执行结束后请刷新状态。")
            return
        }
        let generation = UUID()
        for id in ids {
            tasks.removeValue(forKey: id)?.cancel()
            generations[id] = generation
            updateReports[id] = nil
            updateConfirmations[id] = nil
            invalidateModels(for: id)
            busy[id] = op.action
        }
        tasks[a.id] = Task { [weak self] in
            guard let self else { return }
            defer {
                for id in ids where self.generations[id] == generation {
                    self.busy[id] = nil
                    self.tasks[id] = nil
                }
            }
            let result = await command.run(timeout: 300)
            guard !Task.isCancelled, self.generations[a.id] == generation else { return }
            let latest = self.library.computers.first { $0.id == c.id }
            let agents = latest?.agents.filter { ids.contains($0.id) && self.generations[$0.id] == generation } ?? []
            let refreshed: [UUID: AgentState]
            if let latest { refreshed = await Self.inspect(agents, on: latest) }
            else { refreshed = [:] }
            guard !Task.isCancelled, self.generations[a.id] == generation else { return }
            for (id, state) in refreshed where self.generations[id] == generation { self.results[id] = state }
            if !refreshed.isEmpty { self.lastCheck[c.id] = Date() }
            var needsAttention = result.timedOut || result.status != 0
            var status = result.timedOut ? "操作超时" : result.status == 0 ? "命令执行成功" : "退出码 \(result.status)"
            if !needsAttention {
                let verified = refreshed[a.id]
                if op.action == .uninstall && verified != .missing {
                    needsAttention = true
                    status = "命令已退出，但未能确认程序已卸载，请检查检测结果。"
                } else if op.action == .install && verified?.found == nil {
                    needsAttention = true
                    status = "命令已退出，但未能确认程序已安装，请检查检测结果。"
                }
            }
            let detectionError = refreshed[a.id]?.errorText.map { "\n" + $0 } ?? ""
            self.log(title, status + detectionError + "\n" + result.output, failed: needsAttention)
            if needsAttention { self.warning = "\(title) 未完成。\(status)，请在「操作记录」中查看详情。" }
        }
    }
    private var checkingDSH = false

    func startAgent(_ a: Agent, on c: Computer, preview: Bool = false) {
        guard current?.id == c.id, current?.agents.contains(a) == true,
              current?.address == c.address, current?.port == c.port, current?.local == c.local else {
            warning = "设备或配置已变更，请重新选择要启动的 Agent。"
            return
        }
        if c.local && a.kind == .dsh {
            guard !checkingDSH else { return }
            checkingDSH = true
            Task {
                defer { checkingDSH = false }
                let selected = model(for: a)
                let route = await LocalDSH.route(for: a, model: selected, installation: state(a).found)
                if route == .existing {
                    let url = LocalDSH.url
                    if preview {
                        panel = .info(Activity(title: a.name + " · 启动方式", detail: "打开已运行的 DSH 服务\n" + url.absoluteString))
                    } else if NSWorkspace.shared.open(url) {
                        log(c.name + " · 打开 " + a.name, "复用已运行的 DSH 服务。\n" + url.absoluteString)
                    } else { warning = "无法打开浏览器，请访问 " + url.absoluteString }
                    return
                }
                var launch = a
                if route == .automatic { launch.arguments += ["--port", "0"] }
                launchAgent(launch, on: c, selected: selected, preview: preview)
            }
        } else {
            launchAgent(a, on: c, selected: model(for: a), preview: preview)
        }
    }

    private func launchAgent(_ a: Agent, on c: Computer, selected: ModelEntry?, preview: Bool) {
        do {
            let port = !c.local && a.kind == .dsh ? Int.random(in: 30000...49000) : nil
            let body = try Shell.launch(a, model: selected, forward: port)
            let invocation = try Shell.command(on: c, script: body, interactive: true, forward: port)
            if preview {
                panel = .info(Activity(title: "\(a.name) · 启动命令", detail: c.local ? body : invocation.display))
            } else {
                try Terminal.open(invocation)
                log("\(c.name) · 启动 \(a.name)", "已发送到终端，模型为 \(selected?.title ?? "默认模型")。" + (port.map { "\n本机转发地址 http://127.0.0.1:\($0)" } ?? ""))
            }
        } catch { warning = error.localizedDescription }
    }
    func sshLogin(_ c: Computer) {
        do { try Terminal.open(Shell.command(on: c, script: #"exec "$SHELL" -l"#, interactive: true)) }
        catch { warning = error.localizedDescription }
    }
}

enum Terminal {
    static func open(_ command: Invocation) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AgentShelf-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let script = folder.appendingPathComponent("AgentShelf.command")
        let text = "#!/bin/sh\n/bin/unlink \"$0\"\n/bin/rmdir \(Shell.quote(folder.path)) 2>/dev/null\nexec \(command.display)\n"
        do {
            try Data(text.utf8).write(to: script, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-b", "com.apple.Terminal", script.path]
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 { throw InputError("无法打开系统终端。") }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
