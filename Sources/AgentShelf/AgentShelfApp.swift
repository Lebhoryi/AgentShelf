import SwiftUI

@main
struct AgentShelfApp: App {
    @StateObject private var store = Store()
    @NSApplicationDelegateAdaptor(ShelfMenu.self) private var shelfMenu
    @Environment(\.openWindow) private var openWindow
    @AppStorage("appearance") private var theme: Theme = .aurora
    var body: some Scene {
        Window("AgentShelf", id: "main") {
            Dashboard()
                .environmentObject(store)
                .tint(theme.palette.accent)
                .environment(\.palette, theme.palette)
                .preferredColorScheme(theme.palette.dark ? .dark : .light)
                .frame(minWidth: 925, minHeight: 625)
                .onAppear {
                    store.start()
                    shelfMenu.install(store: store) { [openWindow] in openWindow(id: "main") }
                }
        }
        .defaultSize(width: 1060, height: 704)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 AgentShelf") {
                    let version = AppVersion.current
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "AgentShelf",
                        .applicationVersion: version.aboutVersion,
                        .version: version.buildDescription
                    ])
                }
            }
            CommandGroup(before: .appTermination) {
                Button("重新启动 AgentShelf") { store.restartApp() }
                    .disabled(!store.canRestart || AppVersion.current.localBuild)
            }
            CommandMenu("外观") {
                Picker("主题", selection: $theme) {
                    ForEach(Theme.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.inline)
            }
            CommandGroup(replacing: .newItem) {
                Button("添加设备…") { store.panel = .computer(nil) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.panel != nil)
                Button("添加模型…") { store.panel = .model(nil, nil) }
                    .keyboardShortcut("m", modifiers: [.command,.shift]).disabled(store.panel != nil)
                Divider()
                Button("刷新状态") { if let c = store.current { store.scan(c) } }
                    .keyboardShortcut("r").disabled(store.current == nil || store.panel != nil)
            }
        }
    }
}

extension Color {
    static let indigoBlue = Color(red: 0.32, green: 0.35, blue: 0.88)
    static let line = Color.primary.opacity(0.095)
    static let panelFill = Color(nsColor: .controlBackgroundColor)
}

extension AgentKind {
    var tint: Color {
        switch self {
        case .codex: Color(red: 0.04, green: 0.54, blue: 0.55)
        case .claude: Color(red: 0.84, green: 0.46, blue: 0.32)
        case .pi: .purple
        case .dsh: .blue
        case .hermes: .orange
        case .antigravity: .pink
        case .custom: .indigoBlue
        }
    }
}

struct Dashboard: View {
    @Environment(\.palette) private var p
    @EnvironmentObject var store: Store
    var body: some View {
        HStack(spacing: 0) {
            Rail().frame(width: 211)
            Rectangle().fill(p.line).frame(width: 1).ignoresSafeArea()
            Group {
                switch store.destination {
                case .device:
                    if let c = store.current { HostView(host: c).id(c.id) }
                case .models: LibraryView().padding(.horizontal, 28).padding(.vertical, 26)
                case .history: HistoryView().padding(.horizontal, 28).padding(.vertical, 26)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(p.canvas.ignoresSafeArea())
        }
        .foregroundStyle(p.text)
        .sheet(item: $store.panel) { value in
            Group {
                switch value {
                case .computer(let c): ComputerEditor(original: c)
                case .agent(let c, let a): AgentEditor(host: c, original: a)
                case .model(let m, let id): ModelEditor(original: m, assign: id)
                case .remove(let removal): RemovalPane(removal: removal)
                case .operation(let operation): ActionPane(original: operation)
                case .info(let item): DetailPane(item: item)
                }
            }.environmentObject(store).environment(\.palette,p).tint(p.accent)
        }
        .alert("AgentShelf", isPresented: Binding(get: { store.warning != nil }, set: { if !$0 { store.warning = nil } })) {
            Button("好") { store.warning = nil }
        } message: { Text(store.warning ?? "") }
    }
}

