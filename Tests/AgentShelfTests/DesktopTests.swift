import XCTest
import AppKit
@testable import AgentShelf

final class DesktopTests: XCTestCase {
    func testACPLabelsDescribeTransportIndependentlyOfLaunchArguments() throws {
        for (kind, adapter) in [(AgentKind.codex, "codex-acp"), (.pi, "pi-acp"), (.claude, "claude-agent-acp")] {
            XCTAssertEqual(Agent(kind).acp, .adapter(adapter))
        }
        for kind in [AgentKind.hermes, .antigravity, .dsh] {
            var agent = Agent(kind)
            agent.binary = "/fixture path/" + kind.binary
            let command = Shell.path(agent.binary) + (kind == .dsh ? " --profile acp" : " acp")
            XCTAssertEqual(agent.acp, .builtIn(command))
            XCTAssertFalse(try Shell.launch(agent, model: nil).contains(" acp"))
        }
        XCTAssertEqual(Agent(.custom).acp, .unknown)
    }

    func testClaudeMigrationOnlyAddsOneLocalPresetAndHonorsRemoval() throws {
        var library = Library()
        library.presetRevision = nil
        library.computers[0].agents.removeAll { $0.kind == .claude }
        let data = try JSONEncoder().encode(library)
        var old = try JSONDecoder().decode(Library.self, from: data)
        XCTAssertNil(old.presetRevision)
        old.migratePresets()
        old.migratePresets()
        XCTAssertEqual(old.computers[0].agents.filter { $0.kind == .claude }.count, 1)
        old.computers[0].agents.removeAll { $0.kind == .claude }
        old.migratePresets()
        XCTAssertEqual(old.computers, library.computers)
        var custom = Agent(.custom)
        custom.binary = "/opt/bin/claude"
        library.computers[0].agents.append(custom)
        library.migratePresets()
        XCTAssertFalse(library.computers[0].agents.contains { $0.kind == .claude })
    }

    func testClaudeAdapterProbeDoesNotStartAConversation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let adapter = directory.appendingPathComponent("claude-agent-acp")
        let cli = directory.appendingPathComponent("claude")
        try Data("#!/bin/sh\n[ \"$1\" = --version ] && echo '2.1.353 (Claude Code)'\n".utf8).write(to: cli)
        try Data("#!/bin/sh\necho never-run\n".utf8).write(to: adapter)
        for file in [cli, adapter] {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let agent = Agent(.claude)
        let script = "export PATH=" + Shell.quote(directory.path) + ":/usr/bin:/bin\n" + (try Shell.probe(agent))
        let command = Invocation(executable: "/bin/sh", arguments: ["-c", script])
        let result = await command.run(timeout: 4)
        let found = try XCTUnwrap(Detection.parse(result, for: agent).found)
        XCTAssertEqual(found.version, "2.1.353")
        XCTAssertEqual(found.adapterPath, adapter.path)
        XCTAssertFalse(result.output.contains("never-run"))
        try FileManager.default.removeItem(at: adapter)
        let second = await command.run(timeout: 4)
        XCTAssertNil(Detection.parse(second, for: agent).found?.adapterPath)
        XCTAssertEqual(try Shell.launch(agent, model: ModelEntry(model: "sonnet")), "exec 'claude' '--model' 'sonnet'")
    }

    func testEditingSavedPresetUsesItsOwnSheetState() {
        let host = Computer(name: "Fixture", local: true)
        let agent = Agent(.hermes)
        XCTAssertNotEqual(Panel.agent(host, nil).id, Panel.agent(host, agent).id)
    }

    func testDiscoveryAndManualManagementNeverModifyCLI() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func bundle(_ name: String, _ id: String) throws -> URL {
            let url = dir.appendingPathComponent(name + ".app")
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": id,
                        "CFBundleName": name, "CFBundleShortVersionString": "1.2.3"]
            try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
            return url
        }
        let chat = try bundle("ChatGPT", "com.openai.codex")
        let other = try bundle("Fixture", "local.fixture")
        let file = LibraryFile(directory: dir)
        var library = Library()
        try file.write(library)
        let old = try file.read()
        XCTAssertNil(old.desktop)
        var prefs = DesktopPreferences()
        let apps = DesktopApp.discover(prefs, directories: [dir])
        XCTAssertEqual(apps.map(\.title), ["Codex · ChatGPT"])
        XCTAssertEqual(apps.first?.version, "1.2.3")
        prefs.add(chat.path)
        prefs.add(other.path)
        XCTAssertEqual(DesktopApp.discover(prefs, directories: [dir]).count, 2)
        prefs.remove(chat.path)
        library.desktop = prefs
        try file.write(library)
        let saved = try file.read()
        XCTAssertEqual(saved.computers, old.computers)
        XCTAssertEqual(DesktopApp.discover(try XCTUnwrap(saved.desktop), directories: [dir]).map(\.name), ["Fixture"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: chat.path))
        prefs.add(chat.path)
        XCTAssertEqual(DesktopApp.discover(prefs, directories: [dir]).count, 2)
    }

    @MainActor
    func testStatusMenuOffersRestartOnBothMouseButtonsAndDisablesWhenBusy() async throws {
        _ = NSApplication.shared
        XCTAssertTrue(ShelfMenu.mouseEvents.contains(.leftMouseDown))
        XCTAssertTrue(ShelfMenu.mouseEvents.contains(.rightMouseDown))
        let controller = ShelfMenu()
        for allowed in [true, false] {
            let menu = controller.makeMenu(canRestart: allowed)
            let restart = try XCTUnwrap(menu.item(withTitle: "重新启动 AgentShelf"))
            XCTAssertEqual(restart.isEnabled, allowed)
            XCTAssertTrue(restart.target === controller)
            XCTAssertTrue(controller.responds(to: try XCTUnwrap(restart.action)))
            XCTAssertEqual(menu.item(withTitle: "退出 AgentShelf")?.isEnabled, allowed)
            XCTAssertEqual(menu.item(withTitle: "打开 AgentShelf")?.isEnabled, true)
        }
    }

    @MainActor
    func testMenuBarImageIsATemplate() async {
        XCTAssertTrue(ShelfMenu.icon.isTemplate)
        XCTAssertEqual(ShelfMenu.icon.size.height, 18)
        XCTAssertNotNil(ShelfMenu.icon.tiffRepresentation)
    }
}
