import XCTest
@testable import AgentShelf

final class CoreTests: XCTestCase {
    private let local = Computer(name: "本机", local: true)
    private let remote = Computer(name: "工作站", local: false, address: "user@build-node", port: 2202)

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AgentShelf ' \(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func fixture(in folder: URL, body: String) throws -> String {
        let file = folder.appendingPathComponent("fake agent")
        try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file.path
    }

    @MainActor
    func testModelLifecycleAcrossHostsAndPersistence() async throws {
        let file = LibraryFile(directory: try temporaryFolder().appendingPathComponent("store"))
        var library = try file.read()
        XCTAssertEqual(library.computers.count, 1)
        XCTAssertTrue(library.computers[0].local)
        library.computers.append(remote)
        try file.write(library)
        let store = Store(file: file)
        let a = library.computers[0].agents[0], b = remote.agents[0]
        var m = ModelEntry(name: "日常", model: "sample-1")
        let other = ModelEntry(model: "sample-2")
        try store.save(m, assign: a.id)
        store.select(m, for: b)
        try store.save(other, assign: remote.agents[1].id)
        m.model = "sample-3"
        try store.save(m, assign: nil)
        XCTAssertEqual(store.library.models.count, 2)
        XCTAssertEqual(store.model(for: store.library.computers[1].agents[0]), m)
        XCTAssertEqual(try file.read(), store.library)
        try store.remove(.model(m))
        let reloaded = try file.read()
        XCTAssertEqual(reloaded.models, [other])
        XCTAssertNil(reloaded.computers[0].agents[0].modelID)
        XCTAssertNil(reloaded.computers[1].agents[0].modelID)
        XCTAssertEqual(reloaded.computers[1].agents[1].modelID, other.id)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.url.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
    }

    @MainActor
    func testInvalidWritesAndUnreadableLibraryNeverClobberExistingData() async throws {
        let file = LibraryFile(directory: try temporaryFolder())
        let saved = Library()
        try file.write(saved)
        var invalid = saved
        invalid.computers[0].agents[0].modelID = UUID()
        XCTAssertThrowsError(try file.write(invalid))
        invalid = saved
        invalid.computers.append(saved.computers[0])
        XCTAssertThrowsError(try file.write(invalid))
        XCTAssertEqual(try file.read(), saved)
        let damaged = Data("{partial".utf8)
        try damaged.write(to: file.url)
        let store = Store(file: file)
        XCTAssertNotNil(store.warning)
        XCTAssertThrowsError(try store.save(ModelEntry(model: "sample"), assign: nil))
        XCTAssertEqual(try Data(contentsOf: file.url), damaged)
    }

    func testSSHSeparatesBackgroundCheckAndInteractiveForward() throws {
        let batch = try Shell.command(on: remote, script: "true", forward: 40123)
        XCTAssertEqual(batch.executable, "/usr/bin/ssh")
        for option in ["-T", "BatchMode=yes", "StrictHostKeyChecking=yes", "ForwardAgent=no", "ClearAllForwardings=yes"] {
            XCTAssertTrue(batch.arguments.contains(option), option)
        }
        XCTAssertFalse(batch.arguments.contains("-L"))
        XCTAssertEqual(Array(batch.arguments.dropLast().suffix(4)), ["-p", "2202", "--", remote.address])
        let tty = try Shell.command(on: remote, script: "true", interactive: true, forward: 40123)
        XCTAssertTrue(tty.arguments.contains("-t"))
        XCTAssertTrue(tty.arguments.contains("ExitOnForwardFailure=yes"))
        XCTAssertTrue(tty.arguments.contains("127.0.0.1:40123:127.0.0.1:40123"))
        XCTAssertFalse(tty.arguments.contains("BatchMode=yes"))
        var host = remote
        for address in ["-oProxyCommand=anything", "user@host;id", "user@host\n", "host -p 22", "a@b@c"] {
            host.address = address
            XCTAssertThrowsError(try Shell.command(on: host, script: "true"), address)
        }
        host.address = "2001:db8::1"
        XCTAssertNoThrow(try host.validate())
        for port in [0, 65536] {
            host.port = port
            XCTAssertThrowsError(try host.validate())
        }
    }

    func testLaunchEscapesShellMetacharactersAcrossSSHBoundary() async throws {
        let folder = try temporaryFolder()
        var agent = Agent(.custom)
        agent.directory = folder.path
        agent.binary = try fixture(in: folder, body: #"printf '%s\n' "$@""#)
        agent.arguments = ["", "two words", "it's literal", "$(printf injected)", "; printf injected; #"]
        agent.modelFlag = "-m"
        let model = ModelEntry(model: "model'$(id)/x")
        let body = try Shell.launch(agent, model: model)
        let ssh = try Shell.command(on: remote, script: body, interactive: true)
        // Evaluate the final remote shell expression locally. Never invoke ssh.
        let remoteScript = try XCTUnwrap(ssh.arguments.last)
        let result = await ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", remoteScript], timeout: 3)
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertEqual(result.output, (agent.arguments + ["-m", model.model, ""]).joined(separator: "\n"))
    }

    func testAgentSpecificLaunchOptions() throws {
        let model = ModelEntry(model: "model-x", provider: "provider-y")
        for kind in [AgentKind.pi, .hermes, .antigravity, .codex] {
            let script = try Shell.launch(Agent(kind), model: model)
            XCTAssertTrue(script.contains("'--model' 'model-x'"), script)
            XCTAssertEqual(script.contains("'--provider' 'provider-y'"), [.hermes, .pi].contains(kind))
            XCTAssertEqual(script.contains("'chat'"), kind == .hermes)
        }
        XCTAssertEqual(try Shell.launch(Agent(.codex), model: nil), "exec 'codex'")
        var agent = Agent(.custom)
        agent.binary = "/usr/bin/true"
        agent.modelFlag = ""
        XCTAssertThrowsError(try Shell.launch(agent, model: model))
        XCTAssertThrowsError(try ModelEntry(model: "--help").validate())
        XCTAssertThrowsError(try ModelEntry(model: "ok", provider: "bad\nvalue").validate())
    }

    func testDSHPatchIsValidScopedAndCleanedAfterError() async throws {
        let folder = try temporaryFolder()
        var agent = Agent(.dsh)
        agent.binary = try fixture(in: folder, body: #"""
        [ "$1" = web ] && [ "$2" = --patch ] || exit 10
        printf '%s\n' "$3"
        cat "$3"
        shift 3
        printf '%s\n' "$*"
        exit 42
        """#)
        let model = ModelEntry(model: "model/it's-\"x\"", provider: "sandbox")
        let script = try Shell.launch(agent, model: model, forward: 40123)
        let result = await (try Shell.command(on: local, script: script)).run(timeout: 3)
        XCTAssertEqual(result.status, 42, result.output)
        let lines = result.output.split(separator: "\n")
        guard lines.count == 3 else { return XCTFail(result.output) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: String(lines[0])))
        let patch = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [[String: Any]]
        XCTAssertEqual(patch?.first?["id"] as? String, "agent-default-model")
        XCTAssertEqual(patch?.first?["config"] as? [String: String], ["provider": model.provider, "model": model.model])
        XCTAssertEqual(lines[2], "--host 127.0.0.1 --port 40123 --no-open")
        XCTAssertFalse(try Shell.launch(agent, model: nil).contains("--patch"))
    }

    private func detected(_ kind: AgentKind, path: String, link: String = "", version: String = "1.2.3") throws -> Detection {
        let output = "login message\nAS1_FOUND\n\(path)\n\(link)\n\(kind.binary) v\(version)\n"
        let state = Detection.parse(RunResult(status: 0, output: output, timedOut: false), for: Agent(kind))
        return try XCTUnwrap(state.found)
    }

    func testBundledCodexNeverOverwritesChatGPT() throws {
        let d = try detected(.codex, path: "/opt/homebrew/bin/codex",
            link: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        XCTAssertEqual(d.source, .app)
        let op = Operation.plan(.update, Agent(.codex), local, d)
        XCTAssertTrue(op.script.isEmpty)
        XCTAssertTrue(op.opensChatGPT)
        XCTAssertFalse(Operation.plan(.update, Agent(.codex), remote, d).opensChatGPT)
        XCTAssertTrue(Operation.plan(.uninstall, Agent(.codex), local, d).script.isEmpty)
    }

    func testNpmPrefixPiAndAntigravityMaintenanceRoutes() throws {
        let base = "/opt/homebrew/Cellar/node/25.9.0_1"
        let dsh = try detected(.dsh, path: base + "/bin/dsh",
            link: "../lib/node_modules/@deepseek-ai/dsh/lib/bin.js", version: "0.8.1-beta.3")
        XCTAssertEqual(dsh.source, .npm)
        XCTAssertEqual(dsh.version, "0.8.1-beta.3")
        let op = Operation.plan(.update, Agent(.dsh), local, dsh)
        XCTAssertEqual(op.script, "npm install -g --prefix '\(base)' @deepseek-ai/dsh@latest")
        XCTAssertFalse(op.note.isEmpty)
        XCTAssertEqual(Operation.plan(.uninstall, Agent(.dsh), local, dsh).script,
                       "npm uninstall -g --prefix '\(base)' @deepseek-ai/dsh")
        let pi = try detected(.pi, path: base + "/bin/pi",
            link: "../lib/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js")
        XCTAssertEqual(pi.source, .npm)
        XCTAssertTrue(Operation.plan(.update, Agent(.pi), local, pi).script.hasSuffix(" update --self"))
        let agy = try detected(.antigravity, path: "/Users/demo/.local/bin/agy")
        XCTAssertEqual(agy.source, .native)
        XCTAssertTrue(Operation.plan(.update, Agent(.antigravity), local, agy).script.hasSuffix(" update"))
        let unknown = try detected(.codex, path: "/srv/bin/codex")
        XCTAssertTrue(Operation.plan(.update, Agent(.codex), remote, unknown).script.isEmpty)
    }

    func testCustomUninstallCommandAndLegacyAgentConfiguration() throws {
        var agent = Agent(.custom)
        agent.binary = "/usr/local/bin/custom-agent"
        agent.uninstallCommand = "custom-agent remove"
        let found = Detection(path: agent.binary, version: "2.3.4", source: .other, link: "")
        XCTAssertEqual(Operation.plan(.uninstall, agent, local, found).script, "custom-agent remove")
        XCTAssertNoThrow(try agent.validate())

        var oldShape = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(agent)) as? [String: Any])
        oldShape.removeValue(forKey: "uninstallCommand")
        let oldData = try JSONSerialization.data(withJSONObject: oldShape)
        let migrated = try JSONDecoder().decode(Agent.self, from: oldData)
        XCTAssertNil(migrated.uninstallCommand)

        agent.uninstallCommand = "custom-agent remove\nid"
        XCTAssertThrowsError(try agent.validate())
    }

    func testFailedProbeCannotMasqueradeAsMissingAgent() {
        let agent = Agent(.codex)
        let missing = RunResult(status: 0, output: "AS1_MISSING\n", timedOut: false)
        XCTAssertEqual(Detection.parse(missing, for: agent), .missing)
        let denied = RunResult(status: 255, output: "AS1_MISSING\nPermission denied", timedOut: false)
        XCTAssertNotNil(Detection.parse(denied, for: agent).errorText)
        let timeout = RunResult(status: 124, output: "", timedOut: true)
        XCTAssertNotNil(Detection.parse(timeout, for: agent).errorText)
    }
}
