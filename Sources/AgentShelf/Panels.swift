import SwiftUI

private struct PanelButtonStyle: ButtonStyle {
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    var fill: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 13).frame(height: 30)
            .foregroundStyle(fill == nil ? p.text : p.onAccent)
            .background(fill ?? p.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(fill == nil ? p.line : .clear))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.47)
    }
}

private struct EmptyPanel<Actions: View>: View {
    @Environment(\.palette) private var p
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().stroke(p.accent.opacity(0.12)).frame(width: 112, height: 112)
                Circle().fill(p.accent.opacity(0.07)).frame(width: 88, height: 88)
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(p.accent)
                    .frame(width: 62, height: 62)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 17))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(p.accent.opacity(0.22)))
                    .shadow(color: p.accent.opacity(0.09), radius: 9, y: 3)
            }.accessibilityHidden(true)
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.top, 15)
            Text(detail).foregroundStyle(p.secondary).font(.system(size: 13))
                .lineSpacing(4).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 345).padding(.top, 8).padding(.bottom, 20)
            actions()
        }
        .padding(.bottom, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LibraryView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PageTitle(title: "模型库", detail: "所有设备共享模型列表，每个 Agent 可以单独选用。") {
                if !store.library.models.isEmpty {
                    AddButton(title: "添加模型") { store.panel = .model(nil, nil) }
                }
            }
            if store.library.models.isEmpty {
                EmptyPanel(symbol: "cube", title: "添加常用模型",
                           detail: "填入 Agent 支持的模型 ID，就能在设备页选用。\n登录和 API 密钥由各设备上的 Agent 管理。") {
                    AddButton(title: "添加第一个模型") { store.panel = .model(nil, nil) }
                }
            } else {
                let ids = store.library.computers.flatMap(\.agents).compactMap(\.modelID)
                let usage = Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +)
                ScrollView {
                    Boxed {
                        ForEach(store.library.models) { model in
                            modelRow(model, uses: usage[model.id, default: 0])
                            if model.id != store.library.models.last?.id {
                                Rectangle().fill(p.line).frame(height: 1).padding(.leading, 67).padding(.trailing, 18)
                            }
                        }
                    }
                }
            }
        }
    }

    private func modelRow(_ model: ModelEntry, uses: Int) -> some View {
        let provider = model.provider.isEmpty ? "默认提供商" : model.provider
        let subtitle = model.name.isEmpty ? provider : model.model + "  ·  " + provider
        return HStack(spacing: 12) {
            Tile(symbol: "cube", color: p.accent)
            VStack(alignment: .leading, spacing: 5) {
                Text(model.title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 12, design: .monospaced)).foregroundStyle(p.secondary)
            }.lineLimit(1).truncationMode(.middle).help(model.model)
            Spacer(minLength: 4)
            Text(uses == 0 ? "未使用" : "\(uses) 个 Agent")
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(uses == 0 ? p.muted : p.accent)
                .padding(.trailing, 6).fixedSize()
            Button("编辑") { store.panel = .model(model, nil) }
                .buttonStyle(PanelButtonStyle())
            Button { store.panel = .remove(.model(model)) } label: {
                Image(systemName: "trash").font(.system(size: 13))
                    .foregroundStyle(p.secondary).frame(width: 30, height: 30).contentShape(Rectangle())
            }.buttonStyle(HoverStyle()).accessibilityLabel("删除模型").help("删除模型")
        }.padding(.horizontal, 18).padding(.vertical, 16)
    }
}

struct HistoryView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageTitle(title: "操作记录", detail: "仅保留本次打开应用后的最近 50 条记录。") {
                Button("清空记录") { store.activity.removeAll() }
                    .buttonStyle(PanelButtonStyle()).disabled(store.activity.isEmpty)
            }
            if store.activeOperationCount > 0 {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("\(store.activeOperationCount) 项操作正在进行，请保持应用打开。").font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(13)
                .background(p.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }
            if store.activity.isEmpty {
                EmptyPanel(symbol: "clock.arrow.circlepath", title: "还没有操作记录",
                           detail: "启动、安装、更新和卸载 Agent 后，\n可以在这里查看操作详情。") {}
            } else {
                ScrollView {
                    Boxed {
                        ForEach(store.activity) { item in
                            Button { store.panel = .info(item) } label: {
                                HStack(spacing: 12) {
                                    Tile(symbol: item.failed ? "exclamationmark.triangle" : "terminal",
                                         color: item.failed ? p.red : p.accent)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).font(.system(size: 13, weight: .semibold))
                                        Text(item.detail).font(.callout).foregroundStyle(item.failed ? p.red : p.secondary)
                                    }.lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(item.time, format: .dateTime.hour().minute().second())
                                        .font(.callout.monospacedDigit()).foregroundStyle(p.muted).fixedSize()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                            }.buttonStyle(HoverStyle()).padding(4)
                            if item.id != store.activity.last?.id {
                                Rectangle().fill(p.line).frame(height: 1).padding(.leading, 67).padding(.trailing, 18)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct PanelMessage: View {
    @Environment(\.palette) private var p
    let text: String
    var warning = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: warning ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(warning ? p.red : p.accent)
            Text(text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(warning ? p.red : p.secondary)
        }
        .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background((warning ? p.red : p.accent).opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct ActionPane: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p
    let original: Operation
    @State private var script: String
    @State private var error: String?
    @FocusState private var editing: Bool

    init(original: Operation) {
        self.original = original
        _script = State(initialValue: original.script)
    }
    private var terminalOnly: Bool {
        guard original.action != .update else { return false }
        return script.contains("curl ") || script.contains("sudo ") || script.contains("hermes") && original.agent.kind == .hermes
    }
    private func go(terminal: Bool) {
        var op = original
        op.script = script.trimmed
        do {
            try store.perform(op, inTerminal: terminal)
            store.panel = nil
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 13) {
                AgentEmblem(kind: original.agent.kind)
                VStack(alignment: .leading, spacing: 4) {
                    Text(original.action.rawValue + " " + original.agent.name)
                        .font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Text(original.host.name + "  ·  " + original.host.detail)
                        .font(.callout).foregroundStyle(p.secondary).lineLimit(1).truncationMode(.middle)
                        .help(original.host.detail)
                }
            }
            if !original.note.isEmpty {
                PanelMessage(text: original.note, warning: original.action == .uninstall)
            }
            if !original.opensChatGPT {
                VStack(alignment: .leading, spacing: 9) {
                    Label("执行命令", systemImage: "terminal").font(.system(size: 12, weight: .medium))
                    TextField("输入\(original.action.rawValue)命令", text: $script, axis: .vertical)
                        .lineLimit(2...5).font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.plain).focused($editing).padding(12)
                        .background(p.canvas, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(editing ? p.accent : p.line))
                    Text(terminalOnly ? "请检查脚本来源。终端执行完成后，返回设备页刷新状态。" : "请核对命令和目标设备。需要交互或密码时，请在终端执行。")
                        .font(.callout).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error { PanelMessage(text: error, warning: true) }
            Rectangle().fill(p.line).frame(height: 1)
            HStack(spacing: 10) {
                Button("取消") { store.panel = nil }.keyboardShortcut(.cancelAction)
                    .buttonStyle(PanelButtonStyle())
                Spacer()
                if original.opensChatGPT {
                    Button("打开 ChatGPT") {
                        let app = URL(fileURLWithPath: "/Applications/ChatGPT.app")
                        let located = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
                        let url = FileManager.default.fileExists(atPath: app.path) ? app : located
                        if let url, NSWorkspace.shared.open(url) {
                            store.panel = nil
                        } else { error = "请手动打开 ChatGPT 检查更新。" }
                    }.buttonStyle(PanelButtonStyle(fill: p.accent))
                } else {
                    let color = original.action == .uninstall ? p.red : p.accent
                    Button("在终端执行") { go(terminal: true) }
                        .buttonStyle(PanelButtonStyle(fill: terminalOnly ? color : nil))
                        .disabled(script.trimmed.isEmpty)
                    if !terminalOnly {
                        Button("确认" + original.action.rawValue) { go(terminal: false) }
                            .buttonStyle(PanelButtonStyle(fill: color))
                            .disabled(script.trimmed.isEmpty)
                    }
                }
            }
        }
        .padding(24).frame(width: 502).foregroundStyle(p.text).background(p.surface)
    }
}

struct RemovalPane: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p
    let removal: Removal
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 13) {
                Tile(symbol: "trash", color: p.red)
                VStack(alignment: .leading, spacing: 7) {
                    Text(removal.title).font(.system(size: 16, weight: .semibold))
                        .lineLimit(3).truncationMode(.middle).help(removal.title)
                    Text(removal.detail).foregroundStyle(p.secondary)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error { PanelMessage(text: error, warning: true) }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { store.panel = nil }.keyboardShortcut(.cancelAction)
                    .buttonStyle(PanelButtonStyle())
                Button("确认移除", role: .destructive) {
                    do { try store.remove(removal); store.panel = nil } catch { self.error = error.localizedDescription }
                }.buttonStyle(PanelButtonStyle(fill: p.red))
            }
        }
        .padding(24).frame(width: 418).foregroundStyle(p.text).background(p.surface)
    }
}

struct DetailPane: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p
    @State private var copied = false
    let item: Activity

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 12) {
                Tile(symbol: item.failed ? "exclamationmark.triangle" : "terminal",
                     color: item.failed ? p.red : p.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                    Text(item.time, format: .dateTime.month().day().hour().minute().second())
                        .font(.callout.monospacedDigit()).foregroundStyle(p.secondary)
                }
            }
            ScrollView {
                Text(verbatim: item.detail).textSelection(.enabled).font(.system(size: 12, design: .monospaced))
                    .lineSpacing(3).frame(maxWidth: .infinity, alignment: .topLeading).padding(14)
            }
            .frame(minHeight: 96, idealHeight: 185, maxHeight: 330)
            .background(p.canvas, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.line))
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(item.detail, forType: .string)
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(PanelButtonStyle())
                Spacer()
                Button("完成") { store.panel = nil }
                    .buttonStyle(PanelButtonStyle(fill: p.accent)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 528).foregroundStyle(p.text).background(p.surface)
    }
}
