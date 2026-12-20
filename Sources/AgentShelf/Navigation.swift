import SwiftUI

struct Rail: View {
    @EnvironmentObject var store: Store
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    Text("AgentShelf").font(.system(size: 19, weight: .bold, design: .rounded)).tracking(-0.4)
                }
                Text(AppVersion.current.detail)
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(p.muted)
                    .lineLimit(1).help(AppVersion.current.detail)
            }.padding(.horizontal, 5).padding(.bottom, 23)
            HStack {
                Text("我的设备").font(.system(size: 12, weight: .medium)).foregroundStyle(p.muted)
                Spacer()
                Text("\(store.library.computers.count)").font(.caption.monospacedDigit()).foregroundStyle(p.muted)
            }.padding(.horizontal,11).padding(.bottom,10)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.library.computers) { host in
                        let enabled = !host.agents.contains { store.busy[$0.id] != nil }
                        RailItem(symbol: host.local ? "laptopcomputer" : "server.rack", title: host.name,
                                 target: .device(host.id), count: store.visibleAgents(on: host).count + (host.local ? store.desktopApps.count : 0))
                        .contextMenu {
                            if !host.local {
                                Button("连接终端") { store.sshLogin(host) }
                                Button("编辑设备…") { store.panel = .computer(host) }.disabled(!enabled)
                                Button("移除设备…", role: .destructive) { store.panel = .remove(.computer(host)) }.disabled(!enabled)
                            } else {
                                Button("刷新状态") { store.scan(host) }
                            }
                        }
                    }
                    Button { store.panel = .computer(nil) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: 20)
                            Text("添加服务器")
                            Spacer()
                        }.foregroundStyle(p.secondary).padding(.horizontal,11).frame(height: 36)
                            .contentShape(Rectangle())
                    }.buttonStyle(HoverStyle())
                }
            }
            Rectangle().fill(p.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 14)
            RailItem(symbol: "cube", title: "模型库", target: .models, count: store.library.models.count)
            RailItem(symbol: "clock.arrow.circlepath", title: "操作记录", target: .history, count: store.activeOperationCount == 0 ? nil : store.activeOperationCount)
            ThemeMenu().padding(.top, 15)
        }
        .padding(.horizontal, 14).padding(.top, 23).padding(.bottom, 19)
        .background(p.sidebar.ignoresSafeArea())
    }
}

struct HoverStyle: ButtonStyle {
    @State private var inside = false
    @Environment(\.palette) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(RoundedRectangle(cornerRadius: 9).fill(p.text.opacity(inside ? 0.065 : 0)))
            .opacity(configuration.isPressed ? 0.72 : 1).onHover { inside = $0 }
    }
}
private struct RailItem: View {
    @EnvironmentObject var store: Store
    @Environment(\.palette) private var p
    let symbol: String
    let title: String
    let target: Destination
    let count: Int?
    var body: some View {
        let selected = store.destination == target
        Button { store.destination = target } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15,weight: .medium)).frame(width: 20)
                Text(title).font(.system(size: 13,weight: selected ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)").font(.system(size: 11,weight: .medium,design: .rounded))
                        .frame(minWidth: 21,minHeight: 19)
                        .background((selected ? p.accent : p.text).opacity(selected ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .foregroundStyle(selected ? p.accent : p.secondary)
            .padding(.horizontal,11).frame(height: 40).contentShape(Rectangle())
            .background(selected ? p.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(HoverStyle())
    }
}

struct PageTitle<Buttons: View>: View {
    @Environment(\.palette) private var p
    let title: String
    let detail: String
    @ViewBuilder var buttons: () -> Buttons
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 25, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundStyle(p.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            buttons()
        }
    }
}

struct AddButton: View {
    @Environment(\.palette) private var p
    var title: String
    var symbol: String = "plus"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }.foregroundStyle(p.onAccent).padding(.horizontal, 14).frame(height: 34)
                .background(p.accent, in: RoundedRectangle(cornerRadius: 9))
                .shadow(color: p.accent.opacity(0.16), radius: 7, y: 2)
        }.buttonStyle(.plain)
    }
}
struct Tile: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            .frame(width: 37, height: 37).foregroundStyle(color)
            .background(color.opacity(0.115), in: RoundedRectangle(cornerRadius: 10))
    }
}
struct Boxed<Content: View>: View {
    @Environment(\.palette) private var p
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(p.line))
    }
}
