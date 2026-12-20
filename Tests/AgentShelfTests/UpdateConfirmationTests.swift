import XCTest
@testable import AgentShelf

@MainActor
final class UpdateConfirmationTests: XCTestCase {
    private enum FixtureError: Error { case timedOut }

    @MainActor
    private final class Fixture {
        let folder: URL
        let binary: URL
        let version: URL
        let executions: URL
        let uninstallScript: URL
        let uninstallRelease: URL
        let host: Computer
        let store: Store
        var agent: Agent { host.agents[0] }

        init(alreadyCurrent: Bool = false, duplicate: Bool = false) throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("AgentShelf confirmation ' \(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            binary = folder.appendingPathComponent("fixture agent")
            version = folder.appendingPathComponent("version")
            executions = folder.appendingPathComponent("executions")
            uninstallScript = folder.appendingPathComponent("uninstall fixture")
            uninstallRelease = folder.appendingPathComponent("uninstall-release")
            try Data("0.0.0-dev-test.1\n".utf8).write(to: version)
            try Self.writeProbe(at: binary, version: version)
            var agent = Agent(alreadyCurrent ? .pi : .custom)
            agent.name = "Fixture"
            agent.binary = binary.path
            agent.updateCommand = "printf 'run\\n' >> " + Shell.quote(executions.path)
            let uninstall = "#!/bin/sh\nprintf 'uninstall\\n' >> " + Shell.quote(executions.path)
                + "\nwhile [ ! -f " + Shell.quote(uninstallRelease.path) + " ]; do /bin/sleep 0.02; done"
                + "\n/bin/rm -f " + Shell.quote(binary.path) + "\nprintf 'uninstalled\\n'\n"
            try Data(uninstall.utf8).write(to: uninstallScript)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: uninstallScript.path)
            agent.uninstallCommand = Shell.quote(uninstallScript.path)
            if alreadyCurrent {
                agent.updateCommand += "; printf 'pi is already up to date (v0.0.0-dev-test.1)\\n'"
            } else {
                agent.updateCommand += "; printf '0.0.0-dev-test.2\\n' > " + Shell.quote(version.path)
            }
            var computer = Computer(name: "Fixture host", local: true)
            computer.agents = [agent]
            if duplicate {
                var second = agent
                second.id = UUID()
                second.name = "Duplicate"
                computer.agents.append(second)
            }
            host = computer
            let libraryFile = LibraryFile(directory: folder.appendingPathComponent("library"))
            var library = Library()
            library.computers = [computer]
            try libraryFile.write(library)
            store = Store(file: libraryFile)
            for configured in computer.agents {
                store.results[configured.id] = .installed(Detection(
                    path: binary.path, version: "0.0.0-dev-test.1", source: .other, link: ""
                ))
            }
        }

        static func writeProbe(at binary: URL, version: URL) throws {
            let script = "#!/bin/sh\n/bin/cat " + Shell.quote(version.path) + "\n"
            try Data(script.utf8).write(to: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        }

        var executionCount: Int {
            guard let content = try? String(contentsOf: executions, encoding: .utf8) else { return 0 }
            return content.split(separator: "\n").count
        }

        func finish() async throws {
            let deadline = Date().addingTimeInterval(8)
            while !store.busy.isEmpty || store.results.values.contains(.scanning) {
                guard Date() < deadline else {
                    XCTFail("Fixture tasks did not stop before cleanup")
                    return
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func fixture(alreadyCurrent: Bool = false, duplicate: Bool = false) throws -> Fixture {
        let result = try Fixture(alreadyCurrent: alreadyCurrent, duplicate: duplicate)
        addTeardownBlock { try await result.finish() }
        return result
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(7)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Update confirmation condition timed out")
                throw FixtureError.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func update(_ fixture: Fixture) async throws {
        fixture.store.requestUpdate(fixture.agent, on: fixture.host)
        try await waitUntil {
            fixture.store.busy[fixture.agent.id] == nil && fixture.store.updateReports[fixture.agent.id] != nil
        }
    }

    private func refresh(_ fixture: Fixture, agent: Agent? = nil) async throws {
        let target = agent ?? fixture.agent
        fixture.store.probe(target, on: fixture.store.library.computers[0])
        try await waitUntil { fixture.store.state(target) != .scanning }
    }

    func testOnlyDetectedCLIsAppearAndHiddenConfigurationsReturnAfterInstall() async throws {
        let fixture = try fixture()
        let store = fixture.store, host = fixture.host, agent = fixture.agent
        let originalLibrary = store.library
        store.results[agent.id] = .unknown
        XCTAssertTrue(store.visibleAgents(on: host).isEmpty)
        try FileManager.default.removeItem(at: fixture.binary)
        store.probe(agent, on: host)
        XCTAssertTrue(store.visibleAgents(on: host).isEmpty)
        try await waitUntil { store.state(agent) == .missing }
        XCTAssertTrue(store.visibleAgents(on: host).isEmpty)
        store.scanEnvironment(host)
        XCTAssertTrue(store.visibleAgents(on: host).isEmpty)
        try await waitUntil { store.panel != nil }
        let detail = try XCTUnwrap(store.activity.first?.detail)
        XCTAssertTrue(detail.contains("0 个 CLI"))
        XCTAssertFalse(detail.contains(agent.name))
        try Fixture.writeProbe(at: fixture.binary, version: fixture.version)
        try await refresh(fixture)
        XCTAssertEqual(store.visibleAgents(on: host), [agent])
        store.probe(agent, on: host)
        XCTAssertEqual(store.visibleAgents(on: host), [agent])
        try await waitUntil { store.state(agent).found != nil }
        XCTAssertEqual(store.library, originalLibrary)
    }

    func testConfirmedVersionSurvivesRefreshAndBatchSkipsIt() async throws {
        let fixture = try fixture()
        try await update(fixture)
        let reportID = try XCTUnwrap(fixture.store.updateReports[fixture.agent.id]).id
        XCTAssertTrue(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertTrue(fixture.store.updateCandidates(on: fixture.host).isEmpty)
        try await refresh(fixture)
        XCTAssertEqual(fixture.store.updateReports[fixture.agent.id]?.id, reportID)
        XCTAssertTrue(fixture.store.isUpdateConfirmed(fixture.agent))
        fixture.store.updateAll(fixture.host)
        XCTAssertEqual(fixture.executionCount, 1)
        XCTAssertTrue(fixture.store.busy.isEmpty)
        XCTAssertTrue(fixture.store.activity[0].detail.contains("已跳过"))
        XCTAssertNil(fixture.store.warning)
    }

    func testLatestPiHidesUpdateAndIgnoresExplicitAndBatchRequests() async throws {
        let fixture = try fixture(alreadyCurrent: true)
        try await update(fixture)
        let firstReportID = try XCTUnwrap(fixture.store.updateReports[fixture.agent.id]).id
        XCTAssertEqual(fixture.store.updateBadge(fixture.agent), "已是最新")
        XCTAssertTrue(fixture.store.updateCandidates(on: fixture.host).isEmpty)
        fixture.store.requestUpdate(fixture.agent, on: fixture.host)
        fixture.store.updateAll(fixture.host)
        XCTAssertTrue(fixture.store.busy.isEmpty)
        XCTAssertNil(fixture.store.panel)
        XCTAssertNil(fixture.store.warning)
        XCTAssertEqual(fixture.executionCount, 1)
        XCTAssertEqual(fixture.store.updateReports[fixture.agent.id]?.id, firstReportID)
    }

    func testVerifiedLatestRestoredOnlyAfterMatchingProbeWithoutRestoringLogs() async throws {
        let fixture = try fixture(alreadyCurrent: true)
        try await update(fixture)
        let restored = Store(file: LibraryFile(directory: fixture.folder.appendingPathComponent("library")))
        XCTAssertNil(restored.updateBadge(fixture.agent))
        restored.probe(fixture.agent, on: fixture.host)
        try await waitUntil { restored.state(fixture.agent) != .scanning }
        XCTAssertEqual(restored.updateBadge(fixture.agent), "已是最新")
        XCTAssertNil(restored.updateReports[fixture.agent.id])
        XCTAssertTrue(restored.activity.isEmpty)
        XCTAssertTrue(restored.updateCandidates(on: fixture.host).isEmpty)
        XCTAssertEqual(fixture.executionCount, 1)
    }

    func testNewReleaseRestoresUpdateWithoutLocalVersionChange() async throws {
        let fixture = try fixture()
        let agent = fixture.agent, store = fixture.store
        let installed = store.state(agent)
        let version = try XCTUnwrap(installed.found?.version)
        store.reconcileUpdateConfirmation(for: agent.id, detected: installed, latest: version)
        XCTAssertEqual(store.updateBadge(agent), "已是最新")
        XCTAssertTrue(store.updateCandidates(on: fixture.host).isEmpty)
        store.reconcileUpdateConfirmation(for: agent.id, detected: installed, latest: nil)
        XCTAssertEqual(store.updateBadge(agent), "已是最新")
        store.reconcileUpdateConfirmation(for: agent.id, detected: installed, latest: "0.0.0-dev-test.2")
        XCTAssertNil(store.updateBadge(agent))
        XCTAssertEqual(store.updateCandidates(on: fixture.host), [agent])
        XCTAssertEqual(fixture.executionCount, 0)
        let restored = Store(file: LibraryFile(directory: fixture.folder.appendingPathComponent("library")))
        restored.results[agent.id] = installed
        XCTAssertNil(restored.updateBadge(agent))
    }

    func testVersionChangeInvalidatesConfirmedResult() async throws {
        let fixture = try fixture()
        try await update(fixture)
        try Data("0.0.0-dev-test.3\n".utf8).write(to: fixture.version)
        try await refresh(fixture)
        XCTAssertFalse(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertNil(fixture.store.updateReports[fixture.agent.id])
        XCTAssertEqual(fixture.store.updateCandidates(on: fixture.host).map(\.id), [fixture.agent.id])
    }

    func testPathChangeAtSameVersionInvalidatesConfirmedResult() async throws {
        let fixture = try fixture()
        try await update(fixture)
        let replacement = fixture.folder.appendingPathComponent("replacement agent")
        try Fixture.writeProbe(at: replacement, version: fixture.version)
        var moved = fixture.agent
        moved.binary = replacement.path
        try fixture.store.save(moved, on: fixture.host)
        try await waitUntil { fixture.store.state(moved) != .scanning }
        XCTAssertEqual(fixture.store.state(moved).found?.version, "0.0.0-dev-test.2")
        XCTAssertFalse(fixture.store.isUpdateConfirmed(moved))
        XCTAssertNil(fixture.store.updateReports[moved.id])
        XCTAssertEqual(fixture.store.updateCandidates(on: fixture.store.library.computers[0]).map(\.id), [moved.id])
    }

    func testMissingInstallationInvalidatesConfirmationAndDoesNotRestoreItLater() async throws {
        let fixture = try fixture()
        try await update(fixture)
        try FileManager.default.removeItem(at: fixture.binary)
        try await refresh(fixture)
        XCTAssertEqual(fixture.store.state(fixture.agent), .missing)
        XCTAssertFalse(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertNil(fixture.store.updateReports[fixture.agent.id])
        try Fixture.writeProbe(at: fixture.binary, version: fixture.version)
        try await refresh(fixture)
        XCTAssertEqual(fixture.store.state(fixture.agent).found?.version, "0.0.0-dev-test.2")
        XCTAssertFalse(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertEqual(fixture.store.updateCandidates(on: fixture.host).count, 1)
    }

    func testProbeFailureInvalidatesConfirmedResult() async throws {
        let fixture = try fixture()
        try await update(fixture)
        try Data("#!/bin/sh\nprintf 'fixture version probe failed\\n' >&2\nexit 42\n".utf8).write(to: fixture.binary)
        try await refresh(fixture)
        XCTAssertNotNil(fixture.store.state(fixture.agent).errorText)
        XCTAssertFalse(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertNil(fixture.store.updateReports[fixture.agent.id])
    }

    func testUnknownVersionInvalidatesConfirmedResult() async throws {
        let fixture = try fixture()
        try await update(fixture)
        try Data("unknown\n".utf8).write(to: fixture.version)
        try await refresh(fixture)
        XCTAssertEqual(fixture.store.state(fixture.agent).found?.version, "版本未知")
        XCTAssertFalse(fixture.store.isUpdateConfirmed(fixture.agent))
        XCTAssertNil(fixture.store.updateReports[fixture.agent.id])
        XCTAssertEqual(fixture.store.updateCandidates(on: fixture.host).count, 1)
    }

    func testDuplicateConfigurationsShareConfirmationAndBatchSkipsBoth() async throws {
        let fixture = try fixture(duplicate: true)
        fixture.store.updateAll(fixture.host)
        try await waitUntil { fixture.store.busy.isEmpty && fixture.executionCount == 1 }
        for agent in fixture.host.agents {
            XCTAssertTrue(fixture.store.isUpdateConfirmed(agent))
            XCTAssertFalse(try XCTUnwrap(fixture.store.updateReports[agent.id]).failed)
        }
        fixture.store.scan(fixture.host)
        try await waitUntil { !fixture.store.results.values.contains(.scanning) }
        XCTAssertTrue(fixture.store.updateCandidates(on: fixture.host).isEmpty)
        fixture.store.updateAll(fixture.host)
        XCTAssertEqual(fixture.executionCount, 1)
    }

    func testUninstallAndUpdateShareInstallationMutexAcrossConfigurations() async throws {
        let fixture = try fixture(duplicate: true)
        let first = fixture.host.agents[0], second = fixture.host.agents[1]
        let uninstall = Operation.plan(.uninstall, first, fixture.host, fixture.store.state(first).found)
        try fixture.store.perform(uninstall, inTerminal: false)
        try await waitUntil {
            fixture.store.busy[first.id] == .uninstall && fixture.store.busy[second.id] == .uninstall
        }
        fixture.store.requestUpdate(second, on: fixture.host)
        XCTAssertEqual(fixture.store.busy[first.id], .uninstall)
        XCTAssertEqual(fixture.store.busy[second.id], .uninstall)
        let overlapping = Operation.plan(.uninstall, second, fixture.host, fixture.store.state(second).found)
        XCTAssertThrowsError(try fixture.store.perform(overlapping, inTerminal: false))
        try Data().write(to: fixture.uninstallRelease)
        try await waitUntil { fixture.store.busy.isEmpty }
        XCTAssertEqual(fixture.executionCount, 1)
        XCTAssertEqual(fixture.store.state(first), .missing)
        XCTAssertEqual(fixture.store.state(second), .missing)
    }

    func testVersionChangeAloneIsNotPersistedAsLatest() async throws {
        let fixture = try fixture()
        try await update(fixture)
        XCTAssertEqual(fixture.store.updateBadge(fixture.agent), "已更新")
        let restored = Store(file: LibraryFile(directory: fixture.folder.appendingPathComponent("library")))
        restored.results[fixture.agent.id] = fixture.store.state(fixture.agent)
        XCTAssertFalse(restored.isUpdateConfirmed(fixture.agent))
        XCTAssertNil(restored.updateReports[fixture.agent.id])
        XCTAssertEqual(restored.updateCandidates(on: fixture.host).count, 1)
    }
}
