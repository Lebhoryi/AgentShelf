import AppKit
import SwiftUI
import XCTest
@testable import AgentShelf

@MainActor
final class VisualPreviewTests: XCTestCase {
    /// Opt in on a Mac with a WindowServer. Normal CI can run every logic test headlessly.
    func testModelPanelPreviewAcrossThemes() async throws {
        guard let output = ProcessInfo.processInfo.environment["AGENTSHELF_RENDER_PREVIEW"] else {
            throw XCTSkip("Set AGENTSHELF_RENDER_PREVIEW to render the isolated SwiftUI theme preview.")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AgentShelf visual \(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(file: LibraryFile(directory: folder))
        let host = store.library.computers[0]
        let agent = host.agents.first { $0.kind == .pi }!
        store.modelCatalogs[agent.id] = .loaded([
            DiscoveredModel(id: "fixture-alpha", model: "model-alpha", name: "Model Alpha", provider: "provider-a"),
            DiscoveredModel(id: "fixture-beta", model: "model-beta", name: "Model Beta", provider: "provider-a"),
            DiscoveredModel(id: "fixture-gamma", model: "model-gamma", name: "Model Gamma", provider: "provider-b")
        ], source: "隔离界面样例")
        let content = LazyVGrid(columns: [GridItem(.fixed(620)), GridItem(.fixed(620))], spacing: 18) {
            ForEach(Theme.allCases) { theme in
                VStack(alignment: .leading, spacing: 12) {
                    Text(theme.label).font(.system(size: 18, weight: .semibold)).foregroundStyle(theme.palette.text)
                    AgentModelsView(host: host, agent: agent)
                        .background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(20)
                .frame(width: 620, height: 330, alignment: .topLeading)
                .background(theme.palette.canvas, in: RoundedRectangle(cornerRadius: 18))
                .environment(\.palette, theme.palette)
                .environment(\.colorScheme, theme.palette.dark ? .dark : .light)
            }
        }
        .padding(20)
        .background(Color.gray.opacity(0.15))
        .environmentObject(store)
        try await snapshot(content, width: 1_300, height: 1_080, output: output)

        for agent in host.agents {
            store.results[agent.id] = .installed(Detection(path: "/fixture/bin/" + agent.binary,
                version: "0.1.0-dev", source: .other, link: ""))
        }
        let hermes = try XCTUnwrap(host.agents.first { $0.kind == .hermes })
        store.results[hermes.id] = .missing
        XCTAssertEqual(store.visibleAgents(on: host).count, host.agents.count - 1)
        let selected = ModelEntry(name: "Model Alpha Extended", model: "model-alpha", provider: "provider-a")
        try store.save(selected, assign: host.agents[0].id)
        let dashboard = Dashboard()
            .environmentObject(store)
            .environment(\.palette, Theme.aurora.palette)
            .environment(\.colorScheme, .dark)
            .frame(width: 925, height: 625)
        let dashboardPath = URL(fileURLWithPath: output).deletingPathExtension().path + "-dashboard.png"
        try await snapshot(dashboard, width: 925, height: 625, output: dashboardPath)
    }

    private func snapshot<Content: View>(_ content: Content, width: CGFloat, height: CGFloat, output: String) async throws {
        // Hosting native views preserves TextField and ScrollView content in the image.
        let hosting = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: output))
        XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, Int(width))
        XCTAssertGreaterThanOrEqual(bitmap.pixelsHigh, Int(height))

    }
}
