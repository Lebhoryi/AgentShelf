import XCTest
@testable import AgentShelf

@MainActor
final class ModelCatalogStoreTests: XCTestCase {
    private enum FixtureError: Error { case timedOut }

    private struct CatalogFixture {
        let agent: Agent
        let output: URL
        let executions: URL
        let gate: URL
        let release: URL
    }

    @MainActor
    private final class Harness {
        let folder: URL
        let file: LibraryFile
        let host: Computer
        let fixtures: [CatalogFixture]
        let store: Store

        init(count: Int = 1, kind: AgentKind = .custom) throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("AgentShelf model catalog ' \(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let createdFolder = folder
            var initialized = false
            defer {
                if !initialized { try? FileManager.default.removeItem(at: createdFolder) }
            }
            file = LibraryFile(directory: folder.appendingPathComponent("library"))
            var generated: [CatalogFixture] = []
            for index in 0..<count {
                let command = folder.appendingPathComponent("catalog command \(index)")
                let output = folder.appendingPathComponent("catalog-\(index).json")
                let executions = folder.appendingPathComponent("executions-\(index)")
                let gate = folder.appendingPathComponent("hold-\(index)")
                let release = folder.appendingPathComponent("release-\(index)")
                try Data(#"[{"id":"fixture-model-a","name":"Fixture Alpha","provider":"fixture-provider"}]"#.utf8)
                    .write(to: output)
                let script = """
                #!/bin/sh
                printf 'started\\n' >> \(Shell.quote(executions.path))
                attempts=0
                while [ -f \(Shell.quote(gate.path)) ] && [ ! -f \(Shell.quote(release.path)) ] && [ "$attempts" -lt 300 ]; do
                  /bin/sleep 0.02
                  attempts=$((attempts + 1))
                done
                if [ -f \(Shell.quote(gate.path)) ] && [ ! -f \(Shell.quote(release.path)) ]; then exit 98; fi
                /bin/cat \(Shell.quote(output.path))
                """
                try Data(script.utf8).write(to: command)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
                var agent = Agent(kind)
                agent.name = "Catalog fixture \(index)"
                agent.binary = command.path
                agent.modelsCommand = Shell.quote(command.path)
                generated.append(CatalogFixture(agent: agent, output: output, executions: executions,
                                                gate: gate, release: release))
            }
            fixtures = generated
            var computer = Computer(name: "Catalog fixture host", local: true)
            computer.agents = generated.map(\.agent)
            host = computer
            var library = Library()
            library.computers = [computer]
            try file.write(library)
            store = Store(file: file)
            initialized = true
        }

        func executionCount(_ index: Int = 0) -> Int {
            guard let text = try? String(contentsOf: fixtures[index].executions, encoding: .utf8) else { return 0 }
            return text.split(separator: "\n").count
        }

        func writeOutput(_ output: String, index: Int = 0) throws {
            try Data(output.utf8).write(to: fixtures[index].output)
        }

        func hold(_ index: Int = 0) throws { try Data().write(to: fixtures[index].gate) }
        func release(_ index: Int = 0) throws { try Data().write(to: fixtures[index].release) }

        func finish() async throws {
            for fixture in fixtures { try Data().write(to: fixture.release) }
            let running = Array(store.modelTasks.values)
            for fixture in fixtures { store.invalidateModels(for: fixture.agent.id) }
            for task in running { await task.value }
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func harness(count: Int = 1, kind: AgentKind = .custom) throws -> Harness {
        let value = try Harness(count: count, kind: kind)
        addTeardownBlock { try await value.finish() }
        return value
    }

    private func waitUntil(file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(7)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Model catalog fixture condition timed out", file: file, line: line)
                throw FixtureError.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func loaded(_ store: Store, _ agent: Agent) -> [DiscoveredModel]? {
        if case .loaded(let models, _) = store.modelCatalogs[agent.id] { return models }
        return nil
    }

    func testRepeatedLoadsRunOnceAndUseCachedCatalog() async throws {
        let fixture = try harness()
        let agent = fixture.fixtures[0].agent
        try fixture.hold()
        fixture.store.loadModels(for: agent, on: fixture.host)
        fixture.store.loadModels(for: agent, on: fixture.host)
        fixture.store.loadModels(for: agent, on: fixture.host)
        XCTAssertEqual(fixture.store.modelCatalogs[agent.id], .loading)
        try await waitUntil { fixture.executionCount() == 1 }
        try fixture.release()
        try await waitUntil { self.loaded(fixture.store, agent) != nil }
        let initial = try XCTUnwrap(loaded(fixture.store, agent))
        try fixture.writeOutput(#"[{"id":"fixture-model-b","provider":"fixture-provider"}]"#)
        fixture.store.loadModels(for: agent, on: fixture.host)
        XCTAssertEqual(loaded(fixture.store, agent), initial)
        XCTAssertEqual(fixture.executionCount(), 1)
        XCTAssertNil(fixture.store.modelTasks[agent.id])
    }

    func testForceRefreshRereadsCachedCatalog() async throws {
        let fixture = try harness()
        let agent = fixture.fixtures[0].agent
        fixture.store.loadModels(for: agent, on: fixture.host)
        try await waitUntil { self.loaded(fixture.store, agent) != nil }
        try fixture.writeOutput(#"[{"id":"fixture-model-b","name":"Fixture Beta","provider":"other-provider"}]"#)
        fixture.store.loadModels(for: agent, on: fixture.host, force: true)
        XCTAssertEqual(fixture.store.modelCatalogs[agent.id], .loading)
        try await waitUntil { self.loaded(fixture.store, agent)?.first?.model == "fixture-model-b" }
        XCTAssertEqual(fixture.executionCount(), 2)
        XCTAssertEqual(loaded(fixture.store, agent)?.first?.provider, "other-provider")
    }

    func testInvalidationCancelsLoadAndPreventsStaleCatalogWriteback() async throws {
        let fixture = try harness()
        let agent = fixture.fixtures[0].agent
        try fixture.hold()
        fixture.store.loadModels(for: agent, on: fixture.host)
        try await waitUntil { fixture.executionCount() == 1 }
        let oldTask = try XCTUnwrap(fixture.store.modelTasks[agent.id])
        fixture.store.invalidateModels(for: agent.id)
        try fixture.release()
        await oldTask.value
        XCTAssertNil(fixture.store.modelCatalogs[agent.id])
        XCTAssertNil(fixture.store.modelTasks[agent.id])
        XCTAssertNil(fixture.store.modelGenerations[agent.id])
        try fixture.writeOutput(#"[{"id":"fresh-model","provider":"fixture-provider"}]"#)
        fixture.store.loadModels(for: agent, on: fixture.host)
        try await waitUntil { self.loaded(fixture.store, agent)?.first?.model == "fresh-model" }
        XCTAssertEqual(fixture.executionCount(), 2)
    }

    func testForcedReplacementCannotBeClearedByCancelledTasksCleanup() async throws {
        let fixture = try harness()
        let agent = fixture.fixtures[0].agent
        try fixture.hold()
        fixture.store.loadModels(for: agent, on: fixture.host)
        try await waitUntil { fixture.executionCount() == 1 }
        let oldTask = try XCTUnwrap(fixture.store.modelTasks[agent.id])
        let oldGeneration = try XCTUnwrap(fixture.store.modelGenerations[agent.id])
        fixture.store.loadModels(for: agent, on: fixture.host, force: true)
        let newGeneration = try XCTUnwrap(fixture.store.modelGenerations[agent.id])
        XCTAssertNotEqual(oldGeneration, newGeneration)
        await oldTask.value
        try await waitUntil { fixture.executionCount() == 2 }
        XCTAssertEqual(fixture.store.modelCatalogs[agent.id], .loading)
        XCTAssertNotNil(fixture.store.modelTasks[agent.id])
        XCTAssertEqual(fixture.store.modelGenerations[agent.id], newGeneration)
        try fixture.release()
        try await waitUntil { self.loaded(fixture.store, agent) != nil }
        XCTAssertNil(fixture.store.modelTasks[agent.id])
    }

    func testChoosingSameModelRepeatedlyDeduplicatesAndAssignsAcrossAgents() async throws {
        let fixture = try harness(count: 2)
        let first = fixture.fixtures[0].agent, second = fixture.fixtures[1].agent
        let model = DiscoveredModel(id: "fixture-provider/shared-model", model: "shared-model",
                                    name: "Shared fixture", provider: "fixture-provider")
        fixture.store.chooseModel(model, for: first, on: fixture.host)
        fixture.store.chooseModel(model, for: first, on: fixture.host)
        fixture.store.chooseModel(model, for: second, on: fixture.host)
        XCTAssertEqual(fixture.store.library.models.count, 1)
        let id = try XCTUnwrap(fixture.store.library.models.first?.id)
        XCTAssertEqual(fixture.store.library.computers[0].agents.map(\.modelID), [id, id])
        XCTAssertEqual(try fixture.file.read(), fixture.store.library)
        XCTAssertNil(fixture.store.warning)
    }

    func testChoosingModelAcrossHostsSharesOneLibraryEntryWithoutConnecting() async throws {
        let fixture = try harness()
        var remote = Computer(name: "Offline fixture server", local: false)
        remote.address = "fixture.invalid"
        var remoteAgent = Agent(.custom)
        remoteAgent.binary = fixture.fixtures[0].agent.binary
        remote.agents = [remoteAgent]
        var library = try fixture.file.read()
        library.computers.append(remote)
        try fixture.file.write(library)
        let store = Store(file: fixture.file)
        let model = DiscoveredModel(id: "fixture-provider/shared-model", model: "shared-model",
                                    name: "Shared fixture", provider: "fixture-provider")
        store.chooseModel(model, for: fixture.fixtures[0].agent, on: fixture.host)
        store.chooseModel(model, for: remoteAgent, on: remote)
        XCTAssertEqual(store.library.models.count, 1)
        XCTAssertEqual(store.library.computers[0].agents[0].modelID,
                       store.library.computers[1].agents[0].modelID)
        XCTAssertEqual(fixture.executionCount(), 0)
        XCTAssertTrue(store.modelTasks.isEmpty)
        XCTAssertEqual(try fixture.file.read(), store.library)
    }

    func testSameModelIdentifierFromDifferentProvidersRemainsDistinct() async throws {
        let fixture = try harness(count: 2)
        let first = fixture.fixtures[0].agent, second = fixture.fixtures[1].agent
        let providerA = DiscoveredModel(id: "provider-a/shared-model", model: "shared-model",
                                       name: "A", provider: "provider-a")
        let providerB = DiscoveredModel(id: "provider-b/shared-model", model: "shared-model",
                                       name: "B", provider: "provider-b")
        fixture.store.chooseModel(providerA, for: first, on: fixture.host)
        fixture.store.chooseModel(providerB, for: second, on: fixture.host)
        XCTAssertEqual(fixture.store.library.models.count, 2)
        XCTAssertNotEqual(fixture.store.library.computers[0].agents[0].modelID,
                          fixture.store.library.computers[0].agents[1].modelID)
    }

    func testCustomCommandTakesPrecedenceOverCodexHomeAndReadsLegacyJSONFields() async throws {
        let fixture = try harness(kind: .codex)
        let agent = fixture.fixtures[0].agent
        try fixture.writeOutput(#"{"models":[{"slug":"legacy-fixture-model","display_name":"Legacy fixture","provider":"fixture-provider"}]}"#)
        fixture.store.loadModels(for: agent, on: fixture.host)
        try await waitUntil { self.loaded(fixture.store, agent) != nil }
        let model = try XCTUnwrap(loaded(fixture.store, agent)?.first)
        XCTAssertEqual(model.model, "legacy-fixture-model")
        XCTAssertEqual(model.name, "Legacy fixture")
        XCTAssertEqual(model.provider, "fixture-provider")
        guard case .loaded(_, let source) = fixture.store.modelCatalogs[agent.id] else {
            return XCTFail("Expected a loaded custom model catalog")
        }
        XCTAssertEqual(source, "自定义模型列表命令")
        XCTAssertEqual(fixture.executionCount(), 1)
    }

    func testLegacyLibraryWithoutModelsCommandLoadsAndCustomCommandRoundTrips() async throws {
        let fixture = try harness()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.file.url)) as? [String: Any])
        var hosts = try XCTUnwrap(json["computers"] as? [[String: Any]])
        var agents = try XCTUnwrap(hosts[0]["agents"] as? [[String: Any]])
        agents[0].removeValue(forKey: "modelsCommand")
        agents[0].removeValue(forKey: "uninstallCommand")
        hosts[0]["agents"] = agents
        json["computers"] = hosts
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: fixture.file.url)
        let legacyStore = Store(file: fixture.file)
        XCTAssertNil(legacyStore.warning)
        XCTAssertNil(legacyStore.library.computers[0].agents[0].modelsCommand)
        XCTAssertNil(legacyStore.library.computers[0].agents[0].uninstallCommand)
        var library = try fixture.file.read()
        library.computers[0].agents[0].modelsCommand = fixture.fixtures[0].agent.modelsCommand
        try fixture.file.write(library)
        XCTAssertEqual(try fixture.file.read().computers[0].agents[0].modelsCommand,
                       fixture.fixtures[0].agent.modelsCommand)
    }
}
