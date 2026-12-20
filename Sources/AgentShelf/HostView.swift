import SwiftUI

struct HostView: View {
    @EnvironmentObject var store: Store
    @Environment(\.palette) private var p
    let host: Computer
    @State private var search = ""
    enum Filter { case all, cli, app }
    @State private var mode = Filter.all
    var scanning: Bool { host.agents.contains { store.state($0) == .scanning } }
    var locked: Bool { host.agents.contains { store.busy[$0.id] != nil } }
    var visible: [Agent] { store.visibleAgents(on: host) }
    var updateable: Int { store.updateCandidates(on: host).count }
    var failure: String? { host.agents.compactMap { store.state($0).errorText }.first }
    var apps: [DesktopApp] { host.local ? store.desktopApps : [] }
    var filteredApps: [DesktopApp] {
        guard mode != .cli else { return [] }
        return apps.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
    }
    var filtered: [Agent] {
        guard mode != .app else { return [] }
        return visible.filter { agent in
            search.isEmpty || agent.name.localizedCaseInsensitiveContains(search) ||
                agent.binary.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: 3) {
                filter(.all, host.local ? "全部" : "CLI", visible.count + apps.count)
                if host.local {
                    filter(.cli, "CLI", visible.count)
                    filter(.app, "App", apps.count)
                }
                Spacer(minLength: 6)
                if visible.count + apps.count >= 5 || !search.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(p.muted)
                        TextField("搜索 Agent", text: $search).textFieldStyle(.plain)
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(p.muted) }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 9).frame(width: 160, height: 30)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line))
                }
                Menu {
                    Button("添加 CLI…") { store.panel = .agent(host, nil) }
                    if host.local {
                        Button("添加 App…") { store.chooseApps() }
                    }
                } label: {
                    Image(systemName: "plus.circle").frame(width: 24, height: 28)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("添加入口")
                Button { store.scan(host) } label: {
                    HStack(spacing: 6) {
                        if scanning { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise").fontWeight(.medium) }
                        Text(scanning ? "检测中" : "刷新").font(.system(size: 12))
                    }.foregroundStyle(p.secondary).padding(.horizontal, 9).frame(height: 29).contentShape(Rectangle())
                }
                .buttonStyle(HoverStyle()).disabled(scanning).help("刷新状态  ⌘R")
            }.padding(.top, 13).padding(.bottom, 14)
            if let error = failure, !scanning {
                HStack {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(p.red)
                    Text(host.local ? "部分命令检测失败" : "SSH 检测失败，请检查密钥和主机指纹。").font(.callout)
                    Spacer()
                    Button("详情") { store.panel = .info(Activity(title: "检测失败", detail: error, failed: true)) }
                    if !host.local { Button("连接终端") { store.sshLogin(host) } }
                }.padding(10).background(p.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 12)
            }
            if scanning && filtered.isEmpty && filteredApps.isEmpty && mode != .app {
                ProgressView("正在检测 CLI…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty && filteredApps.isEmpty {
                ContentUnavailableView {
                    Label(mode == .app ? "没有匹配的 App" : "没有匹配的 Agent", systemImage: mode == .app ? "app" : "terminal")
                } actions: {
                    if !search.isEmpty {
                        Button("显示全部") { search = ""; mode = .all }
                    } else if mode == .app {
                        Button("添加 App…") { store.chooseApps() }
                    } else if !host.local && host.agents.contains(where: { store.state($0) == .unknown }) {
                        Button("检测 CLI") { store.scan(host) }
                    } else {
                        Button("添加 CLI…") { store.panel = .agent(host, nil) }
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredApps) { app in
                            DesktopRow(app: app)
                            if filteredApps.last?.id != app.id || !filtered.isEmpty {
                                Rectangle().fill(p.line).frame(height: 1).padding(.horizontal, 18)
                            }
                        }
                        ForEach(filtered) { agent in
                            AgentRow(host: host, agent: agent)
                            if filtered.last?.id != agent.id { Rectangle().fill(p.line).frame(height: 1).padding(.horizontal,18) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(p.line))
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                }.scrollBounceBehavior(.basedOnSize)
            }
            HStack {
                Label(mode == .app ? "桌面 App 自行管理模型和版本" : "模型选择仅在下次启动 CLI 时生效", systemImage: "info.circle")
                Spacer()
                if let date = store.lastCheck[host.id] {
                    Text("上次检测  " + date.formatted(date: .omitted, time: .standard)).monospacedDigit()
                }
            }.font(.system(size: 11)).foregroundStyle(p.muted).padding(.top, 11)
        }.padding(.horizontal, 25).padding(.bottom, 18)
        .onAppear {
            if !host.local && host.agents.contains(where: { store.state($0) == .unknown }) {
                store.scan(host)
            }
        }
        .onChange(of: apps.count) { before, after in
            if after > before {
                if mode != .app { mode = .all }
                search = ""
            }
        }
        .onChange(of: host.agents.count) { before, after in
            if after > before { mode = .all; search = "" }
        }
    }
    func filter(_ id: Filter, _ title: String, _ count: Int) -> some View {
        let selected = id == mode
        return Button { mode = id } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Text(String(count)).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
            }.foregroundStyle(selected ? p.accent : p.secondary)
                .padding(.horizontal, 11).frame(height: 30)
                .background(selected ? p.accent.opacity(0.125) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(HoverStyle())
    }
    var header: some View {
        HStack(spacing: 13) {
            VStack(alignment: .leading,spacing: 9) {
                HStack(spacing: 10) {
                    Text(host.name).lineLimit(1).font(.system(size: 26, weight: .semibold))
                    if !host.local {
                        Menu {
                            Button("打开 SSH 终端") { store.sshLogin(host) }
                            Button("编辑设备…") { store.panel = .computer(host) }.disabled(locked)
                            Button("移除设备…", role: .destructive) { store.panel = .remove(.computer(host)) }.disabled(locked)
                        } label: { Image(systemName: "chevron.down.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("设备选项")
                    }
                }
                HStack(spacing: 7) {
                    Image(systemName: host.local ? "laptopcomputer" : "server.rack").font(.system(size: 13))
                    Text(host.local ? host.detail : "SSH  ·  " + host.detail).lineLimit(1).truncationMode(.middle)
                    if !scanning && !host.agents.isEmpty && store.lastCheck[host.id] != nil {
                        Text("·")
                        Text("\(visible.count) 个 CLI 可用").fixedSize()
                    }
                }.foregroundStyle(p.secondary).font(.system(size: 12))
            }
            Spacer()
            HStack(spacing: 8) {
                if host.agents.contains(where: { store.busy[$0.id] == .update }) {
                    Button { store.cancelUpdates(on: host) } label: {
                        Label("取消全部更新", systemImage: "stop.circle")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(p.red)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(p.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                    .disabled(!host.agents.contains { store.busy[$0.id] == .update && !store.isCancelling($0) })
                    .help("只取消当前设备的更新，已完成的更改不会回滚")
                } else if updateable > 0 {
                    Button {
                        store.updateAll(host)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line").font(.system(size: 11, weight: .bold))
                            Text("一键更新").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(p.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.accent.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    .disabled(scanning || locked)
                    .help("立即在后台并行执行可用的更新命令")
                }
                AddButton(title: "扫描 Agent", symbol: "magnifyingglass") {
                    store.scanEnvironment(host)
                }
                .disabled(scanning || locked)
            }
        }
        .padding(.horizontal, 1).frame(height: 99)
        .background(alignment: .trailing) {
            WaveArt().frame(maxWidth: 465).frame(height: 117).opacity(p.dark ? 0.8 : 0.59).offset(x: 26, y: -2)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(p.line).frame(height: 1) }
    }
}

private struct AgentRow: View {
    @EnvironmentObject var store: Store
    @Environment(\.palette) private var p
    @State private var showModels = false
    @State private var showModelCatalog = false
    @State private var hover = false
    let host: Computer
    let agent: Agent
    var state: AgentState { store.state(agent) }
    var active: Bool { store.busy[agent.id] != nil }
    var acp: ACPSupport {
        guard let path = state.found?.adapterPath else { return agent.acp }
        return .installedAdapter(path)
    }
    var updateReport: Activity? { active ? nil : store.updateReports[agent.id] }
    var updateConfirmation: String? {
        active ? nil : store.updateBadge(agent)
    }
    var body: some View {
        VStack(spacing: 0) {
            summary
            if showModelCatalog {
                Rectangle().fill(p.line).frame(height: 1).padding(.horizontal, 18)
                AgentModelsView(host: host, agent: agent)
            }
        }
    }
    private var summary: some View {
        HStack(spacing: 10) {
            Button {
                showModelCatalog.toggle()
            } label: {
                Image(systemName: showModelCatalog ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(p.muted)
                    .frame(width: 14, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(active)
            .accessibilityLabel(showModelCatalog ? "收起 \(agent.name) 模型列表" : "展开 \(agent.name) 模型列表")
            .help(showModelCatalog ? "收起模型列表" : "按需读取并查看 Agent 模型")
            AgentEmblem(kind: agent.kind)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text(agent.name).lineLimit(1).minimumScaleFactor(0.83).font(.system(size: 14, weight: .semibold))
                    EntryBadge(title: "CLI")
                    Button {
                        store.panel = .info(Activity(title: agent.name + " · " + acp.label,
                            detail: acp.explanation + "\n\nAgentShelf 只检测可执行文件，不发起 ACP 会话。「启动」仍打开普通 CLI。"))
                    } label: { EntryBadge(title: acp.label) }
                    .buttonStyle(.plain).help(acp.explanation)
                }
                HStack(spacing: 6) {
                    if let task = store.busy[agent.id] {
                        ProgressView().controlSize(.mini)
                        Text(store.isCancelling(agent) ? "正在取消…" : "正在\(task.rawValue)…")
                    } else {
                        switch state {
                        case .unknown: Text("待检测")
                        case .scanning: Text("检测中…")
                        case .missing: EmptyView()
                        case .error: dot(p.red); Text("检测失败").foregroundStyle(p.red)
                        case .installed(let d):
                            dot(p.green)
                            Text(d.version).font(.system(size: 11,design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Text("·")
                            Text(d.source.rawValue).fixedSize()
                        }
                    }
                }.font(.system(size: 11)).foregroundStyle(p.muted).frame(height: 14)
                if let report = updateReport {
                    updateResult(report)
                }
            }
            .help(state.found?.path ?? agent.binary)
            .frame(minWidth: 118, maxWidth: .infinity, alignment: .leading)
            modelPicker
                .containerRelativeFrame(.horizontal) { width, _ in
                    min(192, max(118, width - 575))
                }
            HStack(spacing: 8) {
                if store.busy[agent.id] == .update {
                    Button { store.cancelUpdate(agent) } label: {
                        Label(store.isCancelling(agent) ? "正在取消…" : "取消更新", systemImage: "stop.circle")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(p.red)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(p.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(store.isCancelling(agent))
                    .help("停止本次更新并重新检测版本，已完成的更改不会回滚")
                } else if state.found != nil {
                    if let updateConfirmation {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .medium))
                            Text(updateConfirmation)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(p.green)
                        .frame(width: 79, height: 30)
                        .accessibilityLabel("更新已确认，\(updateConfirmation)")
                    } else if state.found?.source == .app && agent.updateCommand.isEmpty {
                        Button("随应用") { store.requestUpdate(agent, on: host) }
                            .buttonStyle(HoverStyle()).font(.system(size: 12)).foregroundStyle(p.muted)
                            .help("由原应用管理版本，点击查看详情")
                    } else if !active {
                        Button { store.requestUpdate(agent, on: host) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down.to.line").font(.system(size: 11, weight: .medium))
                                Text("更新").font(.system(size: 12))
                            }.foregroundStyle(p.secondary).frame(width: 57, height: 30).contentShape(Rectangle())
                        }.buttonStyle(HoverStyle()).help("在后台执行更新命令")
                    }
                    action(host.local ? "启动" : "远程启动", symbol: host.local ? "play.fill" : "network") {
                        store.startAgent(agent, on: host)
                    }
                    .disabled(active)
                    .help(host.local ? "在本机启动" : "在 \(host.name)（\(host.detail)）上通过 SSH 启动")
                }
            }.frame(width: host.local ? 159 : 177, alignment: .trailing)
                .disabled(active && store.busy[agent.id] != .update)
            extraMenu
        }
        .frame(height: updateReport == nil ? 68 : 90).padding(.horizontal, 18)
        .background(p.text.opacity(hover ? 0.025 : 0), in: RoundedRectangle(cornerRadius: 12))
        .onHover { hover = $0 }
    }
    func updateResult(_ report: Activity) -> some View {
        Button { store.panel = .info(report) } label: {
            HStack(spacing: 5) {
                Image(systemName: report.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .medium))
                Text(report.title).font(.system(size: 11, weight: .medium))
                    .lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(report.failed ? p.red : p.green)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看更新详情")
        .accessibilityLabel(report.title + "，查看更新详情")
    }
    func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 6,height: 6).shadow(color: color.opacity(0.2),radius: 3)
    }
    func action(_ label: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(label).font(.system(size: 12,weight: .semibold))
            }.foregroundStyle(p.accent).frame(width: host.local ? 71 : 89,height: 30)
                .background(p.accent.opacity(0.125), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.accent.opacity(0.13)))
        }.buttonStyle(.plain)
    }
    var modelPicker: some View {
        Button { showModels.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "cube").font(.system(size: 12))
                Text(store.model(for: agent)?.title ?? "默认模型").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }.foregroundStyle(agent.modelID == nil ? p.secondary : p.accent)
                .padding(.horizontal, 10).frame(minWidth: 118, idealWidth: 162, maxWidth: 192, minHeight: 31)
                .background(p.raised.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(store.model(for: agent)?.model ?? "沿用 Agent 自身配置")
        .popover(isPresented: $showModels, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(agent.name + " · 模型").font(.callout.weight(.medium)).foregroundStyle(p.muted).padding(7)
                option(nil)
                if !store.library.models.isEmpty {
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(store.library.models) { model in option(model) }
                        }
                    }.frame(height: min(205, CGFloat(store.library.models.count) * 36))
                }
                Divider().padding(.vertical, 3)
                Button { showModels = false; showModelCatalog = true } label: {
                    Label("查看 Agent 模型列表", systemImage: "list.bullet.rectangle")
                        .foregroundStyle(p.accent).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8).contentShape(Rectangle())
                }.buttonStyle(HoverStyle())
                Button { showModels = false; store.panel = .model(nil, agent.id) } label: {
                    Label("添加模型并选用…", systemImage: "plus").foregroundStyle(p.accent)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8).contentShape(Rectangle())
                }.buttonStyle(HoverStyle())
                Button { showModels = false; store.destination = .models } label: {
                    Label("管理模型库", systemImage: "cube").foregroundStyle(p.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8).contentShape(Rectangle())
                }.buttonStyle(HoverStyle())
            }.padding(8).frame(width: 242).background(p.surface)
        }
    }
    func option(_ model: ModelEntry?) -> some View {
        Button { store.select(model, for: agent); showModels = false } label: {
            HStack {
                Text(model?.title ?? "默认模型").lineLimit(1).truncationMode(.middle).foregroundStyle(p.text)
                Spacer()
                if model?.id == agent.modelID { Image(systemName: "checkmark").foregroundStyle(p.accent) }
            }.padding(.horizontal,8).frame(height: 33).contentShape(Rectangle())
        }.buttonStyle(HoverStyle()).help(model?.model ?? "使用默认配置")
    }

    var extraMenu: some View {
        Menu {
            Button(showModelCatalog ? "收起模型列表" : "查看 Agent 模型") { showModelCatalog.toggle() }
            Button("编辑配置…") { store.panel = .agent(host, agent) }
            Button("查看启动命令") { store.startAgent(agent, on: host, preview: true) }
            Button("重新检测") { store.probe(agent, on: host) }
            if let found = state.found {
                Button("查看安装路径") {
                    store.panel = .info(Activity(title: agent.name + " · " + found.source.rawValue, detail: found.path + (found.link.isEmpty ? "" : "\n→ " + found.link)))
                }
                if !Operation.plan(.uninstall, agent, host, found).script.trimmed.isEmpty {
                    Button("卸载程序…", role: .destructive) { store.showOperation(.uninstall, agent: agent, host: host) }
                }
            }
            Divider()
            Button("从列表移除…", role: .destructive) { store.panel = .remove(.agent(host, agent)) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(width: 22, height: 27).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(active).help("更多操作")
    }
}
