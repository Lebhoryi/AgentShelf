import SwiftUI
import UniformTypeIdentifiers

enum ACPSupport: Equatable {
    case builtIn(String), adapter(String), installedAdapter(String), unknown
    var label: String {
        switch self {
        case .builtIn: "原生 ACP"
        case .adapter: "ACP 需适配器"
        case .installedAdapter: "ACP 已安装"
        case .unknown: "ACP 未知"
        }
    }
    var explanation: String {
        switch self {
        case .builtIn(let command): "此 CLI 提供 ACP 服务端。\n\n接入命令\n" + command
        case .adapter(let command): "可通过 " + command + " 适配器接入 ACP，请在 ACP 客户端配置该适配器。AgentShelf 不会自动安装适配器。"
        case .installedAdapter(let path): "在 ACP 客户端中将启动程序设为以下路径，参数留空。\n\n" + path
        case .unknown: "尚未确定此命令是否支持 ACP。"
        }
    }
}

extension Agent {
    var acp: ACPSupport {
        switch kind {
        case .codex: .adapter("codex-acp")
        case .claude: .adapter("claude-agent-acp")
        case .pi: .adapter("pi-acp")
        case .hermes, .antigravity: .builtIn(Shell.path(binary) + " acp")
        case .dsh: .builtIn(Shell.path(binary) + " --profile acp")
        case .custom: .unknown
        }
    }
}

struct DesktopPreferences: Codable, Equatable {
    var added: Set<String> = []
    var hidden: Set<String> = []

    mutating func add(_ path: String) {
        hidden.remove(path)
        added.insert(path)
    }
    mutating func remove(_ path: String) {
        added.remove(path)
        hidden.insert(path)
    }
}

struct DesktopApp: Identifiable, Equatable {
    let url: URL
    let identifier: String
    let name: String
    let version: String
    var id: String { url.path }
    var title: String { identifier == "com.openai.codex" && name != "Codex" ? "Codex · " + name : name }

    init?(url: URL) {
        let url = url.standardizedFileURL
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL",
              let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty,
              identifier != "local.AgentShelf" else { return nil }
        self.url = url
        self.identifier = identifier
        name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String
            ?? url.deletingPathExtension().lastPathComponent
        version = info["CFBundleShortVersionString"] as? String ?? "版本未知"
    }

    static func discover(_ preferences: DesktopPreferences, directories: [URL] = FileManager.default
        .urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])) -> [DesktopApp] {
        let names = ["Codex", "ChatGPT", "Claude", "Hermes", "Hermes Agent", "Pi", "DeepSeek Harness", "Antigravity",
                     "Antigravity IDE", "Google Antigravity"]
        var candidates = preferences.added
        for directory in directories {
            for name in names { candidates.insert(directory.appendingPathComponent(name + ".app").path) }
        }
        return candidates.subtracting(preferences.hidden).compactMap { path -> DesktopApp? in
            guard path.hasPrefix("/"), let app = DesktopApp(url: URL(fileURLWithPath: path)) else { return nil }
            if !preferences.added.contains(path), app.name == "ChatGPT", app.identifier != "com.openai.codex" { return nil }
            return app
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

extension Store {
    func scanApps() {
        desktopApps = DesktopApp.discover(library.desktop ?? DesktopPreferences())
    }

    func chooseApps() {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = true
        picker.prompt = "添加 App"
        guard picker.runModal() == .OK else { return }
        let apps = picker.urls.compactMap { DesktopApp(url: $0) }
        guard !apps.isEmpty else { warning = "请选择有效的 macOS 应用。"; return }
        do {
            try commit { library in
                var preferences = library.desktop ?? DesktopPreferences()
                for app in apps { preferences.add(app.id) }
                library.desktop = preferences
            }
            scanApps()
        } catch { warning = error.localizedDescription }
    }

    func removeApp(_ app: DesktopApp) {
        do {
            try commit { library in
                var preferences = library.desktop ?? DesktopPreferences()
                preferences.remove(app.id)
                library.desktop = preferences
            }
            scanApps()
        } catch { warning = error.localizedDescription }
    }

    func openApp(_ app: DesktopApp) {
        guard DesktopApp(url: app.url)?.identifier == app.identifier else {
            warning = "应用已移动或被替换，请刷新后重试。"
            scanApps()
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
                log("打开 " + app.title, app.id)
            } catch { warning = error.localizedDescription }
        }
    }
}

struct DesktopRow: View {
    @EnvironmentObject var store: Store
    @Environment(\.palette) private var p
    let app: DesktopApp
    @State private var running = false

    private func refresh() {
        running = NSRunningApplication.runningApplications(withBundleIdentifier: app.identifier)
            .contains { $0.bundleURL?.standardizedFileURL.path == app.id }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.id)).resizable()
                .frame(width: 44, height: 44).padding(.leading, 23)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(app.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    EntryBadge(title: "App")
                }
                HStack(spacing: 6) {
                    Circle().fill(running ? p.green : p.muted).frame(width: 6, height: 6)
                    Text(app.version).monospaced().lineLimit(1)
                    Text(running ? "·  运行中" : "·  已安装")
                }.font(.system(size: 11)).foregroundStyle(p.muted)
            }
            Spacer()
            Text("由 App 管理").font(.system(size: 11)).foregroundStyle(p.muted)
                .help("模型和版本由桌面应用管理，不使用 CLI 配置。")
            Button { store.openApp(app) } label: {
                Label(running ? "打开" : "启动", systemImage: running ? "arrow.up.forward.app" : "play.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(p.accent)
                    .frame(width: 71, height: 30)
                    .background(p.accent.opacity(0.125), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.accent.opacity(0.13)))
            }.buttonStyle(.plain)
            Menu {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                Button("查看应用信息") {
                    store.panel = .info(Activity(title: app.title, detail: [app.version, app.identifier, app.id,
                        "桌面应用独立启动，模型与版本由应用自身管理。ACP 能力见对应的 CLI。"].joined(separator: "\n")))
                }
                Divider()
                Button("从列表移除") { store.removeApp(app) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(width: 22, height: 27)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
        }
        .frame(height: 68).padding(.horizontal, 18).help(app.id)
        .onAppear { refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }
}

struct EntryBadge: View {
    @Environment(\.palette) private var p
    let title: String
    var body: some View {
        Text(title).font(.system(size: 10, weight: .medium)).fixedSize()
            .foregroundStyle(p.accent).padding(.horizontal, 6).frame(height: 17)
            .background(p.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
    }
}
