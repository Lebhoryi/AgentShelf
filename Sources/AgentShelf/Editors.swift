import SwiftUI

private struct EditorSheet<Content: View>: View {
    @Environment(\.palette) private var p
    @EnvironmentObject private var store: Store
    @State private var issue: String?
    let title: String
    let symbol: String
    let subtitle: String
    var action = "保存"
    let save: () throws -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(p.accent)
                    .frame(width: 40, height: 40)
                    .background(p.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(p.accent.opacity(0.14)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(p.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).padding(.vertical, 19)
            .background(p.surface)
            Rectangle().fill(p.line).frame(height: 1)
            content()
            Rectangle().fill(p.line).frame(height: 1)
            HStack(spacing: 10) {
                if let issue {
                    Text(issue)
                        .font(.system(size: 13)).foregroundStyle(p.red)
                        .lineLimit(3).help(issue)
                }
                Spacer(minLength: 0)
                Button { store.panel = nil } label: {
                    Text("取消")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.text)
                        .frame(width: 72, height: 33)
                        .background(p.raised, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.line))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Button {
                    do {
                        try save()
                        store.panel = nil
                    } catch {
                        issue = error.localizedDescription
                    }
                } label: {
                    Text(action)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.onAccent)
                        .padding(.horizontal, 17)
                        .frame(minWidth: 78, minHeight: 33)
                        .background(p.accent, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .background(p.surface)
        }
        .frame(width: 498)
        .font(.system(size: 14))
        .tint(p.accent)
        .foregroundStyle(p.text)
        .background(p.canvas)
    }
}

private struct EditorRow<Content: View>: View {
    @Environment(\.palette) private var p
    let label: String
    @ViewBuilder let field: () -> Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.secondary)
                .frame(width: 80, alignment: .leading)
            field().frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct EditorInput: View {
    @Environment(\.palette) private var p
    @FocusState private var focused: Bool
    let hint: String
    @Binding var value: String

    init(_ hint: String, text: Binding<String>) {
        self.hint = hint
        _value = text
    }

    var body: some View {
        TextField("", text: $value, prompt: Text(hint).foregroundColor(p.muted))
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .foregroundStyle(p.text)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(focused ? p.accent : p.line, lineWidth: focused ? 1.5 : 1)
                .allowsHitTesting(false))
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
    }
}

private struct EditorTip: View {
    @Environment(\.palette) private var p
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(p.accent)
            Text(text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13)).foregroundStyle(p.secondary)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(p.accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct ComputerEditor: View {
    @EnvironmentObject private var store: Store
    let original: Computer?
    @State private var host: Computer
    @State private var port: String

    init(original: Computer?) {
        self.original = original
        _host = State(initialValue: original ?? Computer(name: "", local: false))
        _port = State(initialValue: original?.port.map(String.init) ?? "")
    }

    var body: some View {
        EditorSheet(title: original == nil ? "添加设备" : "编辑设备",
                    symbol: host.local ? "laptopcomputer" : "server.rack",
                    subtitle: host.local ? host.detail : "通过系统 SSH 连接远程 Mac 或 Linux 服务器",
                    action: "保存并检测", save: save) {
            VStack(spacing: 14) {
                EditorRow(label: "设备名称") {
                    EditorInput("例如，工作室 Mac", text: $host.name)
                        .accessibilityLabel("设备名称")
                }
                if !host.local {
                    EditorRow(label: "SSH 地址") {
                        EditorInput("user@host 或 SSH 别名", text: $host.address)
                            .accessibilityLabel("SSH 地址")
                    }
                    EditorRow(label: "端口") {
                        EditorInput("留空沿用 SSH 配置", text: $port)
                            .accessibilityLabel("SSH 端口")
                    }
                    EditorTip(symbol: "key", text: "首次连接请先在终端核对主机指纹，确认能用 SSH 密钥登录。保存后自动检测远端 Agent 版本。")
                }
            }.padding(24)
        }
    }

    private func save() throws {
        var value = host
        value.name = host.name.trimmed
        value.address = host.address.trimmed
        let p = port.trimmed
        if !p.isEmpty && Int(p) == nil { throw InputError("请输入 1 至 65535 之间的端口号。") }
        value.port = Int(p)
        try store.save(value)
    }
}

struct ModelEditor: View {
    @EnvironmentObject private var store: Store
    let original: ModelEntry?
    let assign: UUID?
    @State private var entry: ModelEntry

    init(original: ModelEntry?, assign: UUID?) {
        self.original = original
        self.assign = assign
        _entry = State(initialValue: original ?? ModelEntry())
    }

    var body: some View {
        EditorSheet(title: original == nil ? "添加模型" : "编辑模型",
                    symbol: "cube",
                    subtitle: "AgentShelf 不保存 API 密钥；请在目标设备中配置 Agent 认证。",
                    action: assign == nil ? "保存" : "保存并选用", save: save) {
            VStack(spacing: 14) {
                EditorRow(label: "模型 ID") {
                    EditorInput("填写 Agent 支持的模型标识", text: $entry.model)
                        .accessibilityLabel("模型 ID")
                }
                EditorRow(label: "显示名称") {
                    EditorInput("可选，默认显示模型 ID", text: $entry.name)
                        .accessibilityLabel("显示名称")
                }
                EditorRow(label: "提供商 ID") {
                    EditorInput("可选，例如 openrouter", text: $entry.provider)
                        .accessibilityLabel("提供商 ID")
                }
                EditorTip(symbol: "info.circle", text: "提供商 ID 仅用于 Hermes、Pi 和 DeepSeek Harness。留空时，DSH 使用 deepseek-official。")
            }.padding(24)
        }
    }

    private func save() throws {
        var value = entry
        value.name = entry.name.trimmed
        value.model = entry.model.trimmed
        value.provider = entry.provider.trimmed
        try store.save(value, assign: assign)
    }
}

struct AgentEditor: View {
    @Environment(\.palette) private var p
    @FocusState private var editingArguments: Bool
    @EnvironmentObject private var store: Store
    let host: Computer
    let original: Agent?
    @State private var agent: Agent
    @State private var arguments: String
    @State private var uninstallCommand: String
    @State private var modelsCommand: String
    @State private var expanded = false
    @State private var showModelLibrary = false

    init(host: Computer, original: Agent?) {
        self.host = host
        self.original = original
        let kind = AgentKind.allCases.first { kind in !host.agents.contains { $0.kind == kind } } ?? .custom
        _agent = State(initialValue: original ?? Agent(kind))
        _arguments = State(initialValue: original?.arguments.joined(separator: "\n") ?? "")
        _uninstallCommand = State(initialValue: original?.uninstallCommand ?? "")
        _modelsCommand = State(initialValue: original?.modelsCommand ?? "")
    }

    var body: some View {
        EditorSheet(title: original == nil ? "Agent 配置" : "编辑 Agent",
                    symbol: agent.kind.symbol, subtitle: host.name,
                    action: "保存并检测", save: save) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        fields
                        Rectangle().fill(p.line).frame(height: 1).padding(.vertical, 2)
                        DisclosureGroup("高级设置", isExpanded: $expanded) {
                            advanced.padding(.top, 12)
                        }
                        .font(.system(size: 14, weight: .medium))
                        .id("advanced")
                    }.padding(24)
                }
                .frame(height: 365)
                .onChange(of: expanded) { _, show in
                    if show { withAnimation { reader.scrollTo("advanced", anchor: .top) } }
                }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        EditorRow(label: "类型") {
            if original == nil {
                Picker("类型", selection: $agent.kind) {
                    ForEach(AgentKind.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .labelsHidden().controlSize(.large)
                .onChange(of: agent.kind) { previous, kind in
                    if agent.name == previous.title || agent.name.isEmpty { agent.name = kind.title }
                    if agent.binary == previous.binary || agent.binary.isEmpty { agent.binary = kind.binary }
                }
            } else {
                Text(agent.kind.title)
            }
        }
        EditorRow(label: "名称") {
            EditorInput("在设备列表中显示的名称", text: $agent.name).accessibilityLabel("名称")
        }
        EditorRow(label: "命令") {
            EditorInput("命令名或完整路径", text: $agent.binary).accessibilityLabel("命令")
        }
        // A hidden preset can still be managed by explicitly entering its command.
        if original == nil, let existing = host.agents.first(where: {
            $0.binary == agent.binary.trimmed && store.state($0) == .missing
        }) {
            HStack(spacing: 14) {
                Button("编辑已有配置…") { store.panel = .agent(host, existing) }
                Button("安装此 CLI…") { store.showOperation(.install, agent: existing, host: host) }
            }
            .font(.system(size: 12)).padding(.leading, 92)
        }
        EditorRow(label: "工作目录") {
            EditorInput("例如 ~/Projects，留空使用主目录", text: $agent.directory)
                .accessibilityLabel("工作目录")
        }
        EditorRow(label: "模型") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: agent.modelID == nil ? "checkmark.circle.fill" : "cpu")
                        .foregroundStyle(p.accent)
                    Text(selectedModelTitle).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if agent.modelID != nil {
                        Button("使用默认") { agent.modelID = nil }
                            .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(p.accent)
                    }
                }
                .font(.system(size: 13))
                .help("默认选项沿用 Agent 本身配置的模型和登录方式")

                DisclosureGroup("模型库中的模型 · \(store.library.models.count)", isExpanded: $showModelLibrary) {
                    VStack(alignment: .leading, spacing: 3) {
                        if store.library.models.isEmpty {
                            Text("模型库暂时为空。可从主窗口的「模型库」添加模型 ID。")
                                .font(.system(size: 12)).foregroundStyle(p.secondary)
                                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                        } else {
                            ForEach(store.library.models) { model in
                                Button {
                                    agent.modelID = model.id
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: agent.modelID == model.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(agent.modelID == model.id ? p.accent : p.muted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(model.title).lineLimit(1).truncationMode(.middle)
                                            Text(model.model + (model.provider.isEmpty ? "" : " · " + model.provider))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(p.muted).lineLimit(1).truncationMode(.middle)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .font(.system(size: 12)).padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("选择 \(model.model)")
                            }
                        }
                    }
                    .padding(.top, 5)
                }
                .font(.system(size: 12, weight: .medium))
                Text("列表显示已配置的模型。是否受支持取决于所用 Agent 和提供商。")
                    .font(.system(size: 11)).foregroundStyle(p.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    private var selectedModelTitle: String {
        store.library.models.first(where: { $0.id == agent.modelID })?.title ?? "沿用 Agent 默认模型"
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorRow(label: "额外参数") {
                TextEditor(text: $arguments)
                    .font(.system(size: 13, design: .monospaced))
                    .focused($editingArguments)
                    .scrollContentBackground(.hidden)
                    .frame(height: 54).padding(5)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(editingArguments ? p.accent : p.line, lineWidth: editingArguments ? 1.5 : 1)
                        .allowsHitTesting(false))
                    .accessibilityLabel("额外启动参数，每行一个")
            }
            Text("每行一个参数，参数值单独一行，无需引号。")
                .font(.system(size: 13)).foregroundStyle(p.secondary).padding(.leading, 92)
            if agent.kind != .dsh {
                EditorRow(label: "模型参数") {
                    EditorInput("--model", text: $agent.modelFlag).accessibilityLabel("模型参数")
                }
            }
            EditorRow(label: "模型列表命令") {
                EditorInput("可选，只读 JSON 列表命令", text: $modelsCommand)
                    .accessibilityLabel("只读模型列表命令")
            }
            Text(#"输出 JSON 数组 [{"id":"model-id","name":"显示名称","provider":"提供商"}]。展开模型列表时才运行，请勿在命令中放入密钥。"#)
                .font(.system(size: 11)).foregroundStyle(p.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 92)
            EditorRow(label: "更新命令") {
                EditorInput("可选，留空自动判断", text: $agent.updateCommand).accessibilityLabel("更新命令")
            }
            EditorRow(label: "安装命令") {
                EditorInput("可选，留空使用预设", text: $agent.installCommand).accessibilityLabel("安装命令")
            }
            EditorRow(label: "卸载命令") {
                EditorInput("可选，为自定义安装配置", text: $uninstallCommand).accessibilityLabel("卸载命令")
            }
            EditorTip(symbol: "terminal", text: "维护命令会在目标设备的 Shell 中执行。请只填写可信命令，勿填入密码或密钥。")
        }.font(.system(size: 14))
    }

    private func save() throws {
        var value = agent
        value.name = agent.name.trimmed
        value.binary = agent.binary.trimmed
        value.directory = agent.directory.trimmed
        value.arguments = arguments.components(separatedBy: .newlines).filter { !$0.isEmpty }
        value.modelFlag = agent.modelFlag.trimmed
        value.updateCommand = agent.updateCommand.trimmed
        value.installCommand = agent.installCommand.trimmed
        value.uninstallCommand = uninstallCommand.trimmed.isEmpty ? nil : uninstallCommand.trimmed
        value.modelsCommand = modelsCommand.trimmed.isEmpty ? nil : modelsCommand.trimmed
        if value.kind != .dsh && value.modelID != nil && value.modelFlag.isEmpty {
            throw InputError("请在高级设置中填写模型参数。")
        }
        try store.save(value, on: host)
    }
}
