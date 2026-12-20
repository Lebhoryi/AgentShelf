import SwiftUI

/// Loads its catalog only while the parent Agent row is expanded.
struct AgentModelsView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.palette) private var p
    let host: Computer
    let agent: Agent
    @State private var search = ""
    @State private var expandedProviders: Set<String> = []

    private var catalog: AgentModelCatalogState { store.modelCatalogs[agent.id] ?? .idle }
    private var query: String { search.trimmed }
    private var isLoading: Bool {
        if case .loading = catalog { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "cube.transparent").foregroundStyle(p.accent)
                Text("Agent 模型列表").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 8)
                if isLoading {
                    ProgressView().controlSize(.mini)
                    Text("读取中").font(.system(size: 11)).foregroundStyle(p.muted)
                } else {
                    Button {
                        store.loadModels(for: agent, on: host, force: true)
                    } label: {
                        Label("刷新列表", systemImage: "arrow.clockwise")
                            .font(.system(size: 11)).foregroundStyle(p.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("重新读取这台设备上 Agent 报告的模型")
                    .disabled(store.busy[agent.id] != nil)
                }
            }
            content
        }
        .padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 16)
        .background(p.raised.opacity(0.35))
        .task(id: agent) { store.loadModels(for: agent, on: host) }
        .onChange(of: store.busy[agent.id] == nil) { _, idle in
            if idle { store.loadModels(for: agent, on: host) }
        }
    }

    @ViewBuilder private var content: some View {
        switch catalog {
        case .idle:
            status(symbol: "cube", text: "展开后按需读取模型列表。", failed: false)
        case .loading:
            status(symbol: "network", text: "正在读取这台设备上 Agent 报告的模型。", failed: false)
        case .loaded(let models, let source):
            loaded(models, source: source)
        case .unsupported(let reason):
            status(symbol: "info.circle", text: reason, failed: false)
            configuredLibraryLink
        case .failed(let reason):
            status(symbol: "exclamationmark.triangle", text: reason, failed: true)
            configuredLibraryLink
        }
    }

    private func loaded(_ models: [DiscoveredModel], source: String) -> some View {
        let groups = providerGroups(models)
        let visibleCount = groups.reduce(0) { $0 + $1.models.count }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(p.muted)
                    TextField("搜索模型或提供商", text: $search)
                        .textFieldStyle(.plain).font(.system(size: 12))
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(p.muted)
                        }.buttonStyle(.plain).accessibilityLabel("清除模型搜索")
                    }
                }
                .padding(.horizontal, 10).frame(height: 31)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line))
                Text(query.isEmpty ? "\(models.count) 个模型" : "\(visibleCount) / \(models.count)")
                    .font(.system(size: 11)).foregroundStyle(p.muted).monospacedDigit().fixedSize()
            }
            if models.isEmpty {
                status(symbol: "cube", text: "Agent 暂未返回可列出的模型。可先检查该设备的登录和模型配置。", failed: false)
                configuredLibraryLink
            } else if groups.isEmpty {
                status(symbol: "magnifyingglass", text: "没有匹配的模型或提供商。", failed: false)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(groups) { group in
                            providerGroup(group)
                        }
                    }
                    .padding(.trailing, 3)
                }
                .frame(height: listHeight(groups))
                .scrollBounceBehavior(.basedOnSize)
            }
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle").padding(.top, 1)
                Text((source.isEmpty ? "模型列表由 Agent 报告。" : source + "。") + "实际可用性取决于账号权限和提供商配置。选用后将在下次启动生效。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 10)).foregroundStyle(p.muted)
        }
    }

    private func listHeight(_ groups: [ProviderGroup]) -> CGFloat {
        let rows = groups.reduce(CGFloat(0)) { height, group in
            let expanded = !query.isEmpty || expandedProviders.contains(group.id)
            return height + 42 + (expanded ? CGFloat(group.models.count) * 42 + 5 : 0)
        }
        return min(260, rows + CGFloat(max(0, groups.count - 1)) * 7)
    }

    private func providerGroup(_ group: ProviderGroup) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { !query.isEmpty || expandedProviders.contains(group.id) },
            set: { expanded in
                if expanded { expandedProviders.insert(group.id) }
                else { expandedProviders.remove(group.id) }
            }
        )) {
            LazyVStack(spacing: 2) {
                ForEach(group.models) { model in modelRow(model) }
            }
            .padding(.top, 5)
        } label: {
            HStack(spacing: 7) {
                Text(group.label).font(.system(size: 12, weight: .medium))
                Text("\(group.models.count)").font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(p.muted)
                Spacer(minLength: 0)
            }
            .foregroundStyle(p.secondary)
        }
        .padding(9)
        .background(p.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line))
    }

    private func modelRow(_ model: DiscoveredModel) -> some View {
        let selected = isSelected(model)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name.isEmpty ? model.model : model.name)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(p.text)
                    .lineLimit(1).truncationMode(.middle)
                Text(model.model).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(p.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if selected {
                Label("已选用", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(p.green)
            } else {
                Button("选用") { store.chooseModel(model, for: agent, on: host) }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(p.accent)
                    .buttonStyle(.plain).padding(.horizontal, 10).frame(height: 26)
                    .background(p.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("选用模型 " + model.model)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(selected ? p.accent.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .help(model.provider.isEmpty ? model.model : model.provider + " / " + model.model)
    }

    private func isSelected(_ model: DiscoveredModel) -> Bool {
        guard let configured = store.model(for: agent) else { return false }
        return configured.model == model.model && configured.provider == model.provider
    }

    private func status(symbol: String, text: String, failed: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(failed ? p.red : p.muted).padding(.top, 1)
            Text(text).font(.system(size: 11)).foregroundStyle(failed ? p.red : p.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var configuredLibraryLink: some View {
        Button { store.destination = .models } label: {
            Label("查看已配置模型库", systemImage: "square.stack.3d.up")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(p.accent)
        }.buttonStyle(.plain)
    }

    private struct ProviderGroup: Identifiable {
        let id: String
        let label: String
        let models: [DiscoveredModel]
    }

    private func providerGroups(_ models: [DiscoveredModel]) -> [ProviderGroup] {
        let visible = models.filter { model in
            query.isEmpty || model.model.localizedCaseInsensitiveContains(query)
                || model.name.localizedCaseInsensitiveContains(query)
                || model.provider.localizedCaseInsensitiveContains(query)
        }
        return Dictionary(grouping: visible, by: \.provider).map { provider, items in
            ProviderGroup(id: provider, label: provider.isEmpty ? "默认提供商" : provider,
                          models: items.sorted { $0.model.localizedStandardCompare($1.model) == .orderedAscending })
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}
