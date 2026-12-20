import XCTest
@testable import AgentShelf

@MainActor
final class BackgroundUpdateTests: XCTestCase {
    private enum TestFailure: Error { case timedOut }

    private struct Fixture {
        var agent: Agent
        let release: URL
        let executions: URL
        let probes: URL
        let version: URL
        let verificationGate: URL
        let verificationStarted: URL
        let verificationRelease: URL
    }

    @MainActor
    private final class Harness {
        let folder: URL
        let fixtures: [Fixture]
        let host: Computer
        let store: Store

        init(count: Int, customize: (inout [Agent]) -> Void) throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("AgentShelf background ' \(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let createdFolder = folder
            var initialized = false
            defer {
                if !initialized { try? FileManager.default.removeItem(at: createdFolder) }
            }
            var generated: [Fixture] = []
            for index in 0..<count {
                let binary = folder.appendingPathComponent("fake agent \(index)")
                let release = folder.appendingPathComponent("release-\(index)")
                let executions = folder.appendingPathComponent("executions-\(index)")
                let probes = folder.appendingPathComponent("probes-\(index)")
                let version = folder.appendingPathComponent("version-\(index)")
                let verificationGate = folder.appendingPathComponent("verification-gate-\(index)")
                let verificationStarted = folder.appendingPathComponent("verification-started-\(index)")
                let verificationRelease = folder.appendingPathComponent("verification-release-\(index)")
                try Data("0.0.0-dev-test.1\n".utf8).write(to: version)
                let probe = """
                #!/bin/sh
                printf 'probe\\n' >> \(Shell.quote(probes.path))
                if [ -f \(Shell.quote(verificationGate.path)) ] && [ "$(/bin/cat \(Shell.quote(version.path)))" = '0.0.0-dev-test.2' ]; then
                  printf 'started\\n' > \(Shell.quote(verificationStarted.path))
                  attempts=0
                  while [ ! -f \(Shell.quote(verificationRelease.path)) ] && [ "$attempts" -lt 250 ]; do
                    /bin/sleep 0.02
                    attempts=$((attempts + 1))
                  done
                  [ -f \(Shell.quote(verificationRelease.path)) ] || exit 97
                fi
                /bin/cat \(Shell.quote(version.path))
                """
                try Data(probe.utf8).write(to: binary)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
                var agent = Agent(.custom)
                agent.name = "Fixture \(index)"
                agent.binary = binary.path
                let update = folder.appendingPathComponent("update agent \(index)")
                let updateScript = """
                #!/bin/sh
                printf 'started\\n' >> \(Shell.quote(executions.path))
                attempts=0
                while [ ! -f \(Shell.quote(release.path)) ] && [ "$attempts" -lt 250 ]; do
                  /bin/sleep 0.02
                  attempts=$((attempts + 1))
                done
                [ -f \(Shell.quote(release.path)) ] || exit 98
                printf '0.0.0-dev-test.2\\n' > \(Shell.quote(version.path))
                printf 'updated fixture \(index)\\n'
                """
                try Data(updateScript.utf8).write(to: update)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: update.path)
                agent.updateCommand = Shell.quote(update.path)
                generated.append(Fixture(agent: agent, release: release, executions: executions,
                                         probes: probes, version: version, verificationGate: verificationGate,
                                         verificationStarted: verificationStarted, verificationRelease: verificationRelease))
            }
            var agents = generated.map(\.agent)
            customize(&agents)
            fixtures = zip(generated, agents).map { fixture, agent in
                var copy = fixture
                copy.agent = agent
                return copy
            }
            var computer = Computer(name: "测试设备", local: true)
            computer.agents = agents
            host = computer
            let file = LibraryFile(directory: folder.appendingPathComponent("library"))
            var library = Library()
            library.computers = [computer]
            try file.write(library)
            store = Store(file: file)
            for agent in agents {
                store.results[agent.id] = .installed(Detection(path: agent.binary, version: "0.0.0-dev-test.1",
                                                              source: .other, link: ""))
            }
            initialized = true
        }

        func release(_ index: Int) throws {
            try Data().write(to: fixtures[index].release)
        }

        func executionCount(_ index: Int) -> Int {
            guard let text = try? String(contentsOf: fixtures[index].executions, encoding: .utf8) else { return 0 }
            return text.split(separator: "\n").count
        }

        func finish() async throws {
            for fixture in fixtures {
                try Data().write(to: fixture.release)
                try Data().write(to: fixture.verificationRelease)
            }
            let deadline = Date().addingTimeInterval(12)
            while !store.busy.isEmpty || store.results.values.contains(.scanning) {
                guard Date() < deadline else {
                    XCTFail("Fixture processes did not finish before cleanup")
                    return
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func makeHarness(count: Int = 1, customize: (inout [Agent]) -> Void = { _ in }) throws -> Harness {
        let harness = try Harness(count: count, customize: customize)
        addTeardownBlock { try await harness.finish() }
        return harness
    }

    private func waitUntil(timeout: TimeInterval = 7, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Background update condition timed out", file: file, line: line)
                throw TestFailure.timedOut
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testCancelOneUpdateRechecksAndLeavesOtherTasksRunning() async throws {
        let h = try makeHarness(count: 2)
        let first = h.host.agents[0], second = h.host.agents[1]
        h.store.updateAll(h.host)
        try await waitUntil { h.executionCount(0) == 1 && h.executionCount(1) == 1 }
        h.store.cancelUpdate(first)
        h.store.cancelUpdate(first)
        XCTAssertTrue(h.store.isCancelling(first))
        try await waitUntil { h.store.busy[first.id] == nil && h.store.state(first).found != nil }
        XCTAssertEqual(h.store.busy[second.id], .update)
        XCTAssertFalse(h.store.isUpdateConfirmed(first))
        XCTAssertEqual(h.store.state(first).found?.version, "0.0.0-dev-test.1")
        XCTAssertEqual(h.store.activity.filter { $0.title.contains("已取消更新") }.count, 1)
        XCTAssertNil(h.store.warning)
        try h.release(1)
        try await waitUntil { h.store.busy.isEmpty }
        XCTAssertTrue(h.store.isUpdateConfirmed(second))
        try h.release(0)
        h.store.requestUpdate(first, on: h.host)
        try await waitUntil { h.store.busy.isEmpty && h.executionCount(0) == 2 }
        XCTAssertTrue(h.store.isUpdateConfirmed(first))
    }

    func testCancelFromDuplicateOrEntireHostCancelsEachJobOnlyOnce() async throws {
        let h = try makeHarness(count: 3) { agents in
            agents[1].binary = agents[0].binary
        }
        h.store.updateAll(h.host)
        try await waitUntil { h.executionCount(0) == 1 && h.executionCount(2) == 1 }
        h.store.cancelUpdate(h.host.agents[1])
        XCTAssertTrue(h.store.isCancelling(h.host.agents[0]))
        XCTAssertFalse(h.store.isCancelling(h.host.agents[2]))
        h.store.cancelUpdates(on: h.host)
        try await waitUntil { h.store.busy.isEmpty && !h.store.results.values.contains(.scanning) }
        XCTAssertEqual(h.store.activity.filter { $0.title.contains("已取消更新") }.count, 2)
        XCTAssertEqual(h.executionCount(1), 0)
        XCTAssertEqual(h.store.updateCandidates(on: h.host).count, 3)
    }

    func testCancelBeforePreflightPreventsCommandLaunch() async throws {
        let h = try makeHarness()
        let agent = h.host.agents[0]
        h.store.requestUpdate(agent, on: h.host)
        h.store.cancelUpdate(agent)
        try await waitUntil { h.store.busy.isEmpty && h.store.state(agent).found != nil }
        XCTAssertEqual(h.executionCount(0), 0)
        XCTAssertNil(h.store.updateReports[agent.id])
    }

    func testSingleUpdateStartsWithoutPanelAndRefreshesAfterCompletion() async throws {
        let harness = try makeHarness()
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        XCTAssertEqual(harness.store.busy[agent.id], .update)
        XCTAssertNil(harness.store.panel)
        XCTAssertTrue(harness.store.activity.contains {
            $0.title.contains(agent.name) && $0.detail.contains(agent.updateCommand) && !$0.failed
        })
        try await waitUntil { harness.executionCount(0) == 1 }
        XCTAssertEqual(harness.store.state(agent).found?.version, "0.0.0-dev-test.1")
        try harness.release(0)
        try await waitUntil {
            harness.store.busy[agent.id] == nil && harness.store.state(agent).found?.version == "0.0.0-dev-test.2"
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: harness.fixtures[0].probes.path))
        XCTAssertNotNil(harness.store.lastCheck[harness.host.id])
        XCTAssertTrue(harness.store.activity.contains {
            $0.title.contains(agent.name) && $0.detail.contains("updated fixture 0")
                && $0.detail.contains("检测到版本变化") && !$0.failed
        })
    }

    func testPiAlreadyUpToDateIsNotReportedAsAnUpgrade() async throws {
        let harness = try makeHarness { agents in
            agents[0].kind = .pi
            agents[0].updateCommand = "printf 'pi is already up to date (v0.0.0-dev-test.1)'"
        }
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        try await waitUntil {
            harness.store.activity.contains { $0.detail.contains("未发生升级") }
        }
        let result = try XCTUnwrap(harness.store.activity.first { $0.detail.contains("未发生升级") })
        XCTAssertFalse(result.failed)
        XCTAssertTrue(result.detail.contains("当前已是最新版本"))
        XCTAssertEqual(harness.store.state(agent).found?.version, "0.0.0-dev-test.1")
        XCTAssertNil(harness.store.warning)
    }

    func testUnchangedVersionWithoutUpToDateMessageIsNotCalledASuccess() async throws {
        let harness = try makeHarness { agents in
            agents[0].updateCommand = "/usr/bin/true"
        }
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        try await waitUntil {
            harness.store.activity.contains { $0.detail.contains("无法确认是否完成升级") }
        }
        let result = try XCTUnwrap(harness.store.activity.first { $0.detail.contains("无法确认是否完成升级") })
        XCTAssertTrue(result.failed)
        XCTAssertTrue(try XCTUnwrap(harness.store.warning).contains(agent.name))
        XCTAssertEqual(harness.store.state(agent).found?.version, "0.0.0-dev-test.1")
    }

    func testRepeatedClicksAndScanKeepOneBackgroundUpdateRunning() async throws {
        let harness = try makeHarness()
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        harness.store.requestUpdate(agent, on: harness.host)
        harness.store.updateAll(harness.host)
        harness.store.scan(harness.host)
        try await waitUntil { harness.executionCount(0) == 1 }
        XCTAssertEqual(harness.store.busy[agent.id], .update)
        XCTAssertEqual(harness.store.state(agent).found?.version, "0.0.0-dev-test.1")
        try harness.release(0)
        try await waitUntil { harness.store.state(agent).found?.version == "0.0.0-dev-test.2" }
        XCTAssertEqual(harness.executionCount(0), 1)
        XCTAssertFalse(harness.store.activity.contains { $0.failed })
    }

    func testVerificationKeepsBusyAndSurvivesRefreshAndRepeatedClicks() async throws {
        let harness = try makeHarness()
        let fixture = harness.fixtures[0], agent = fixture.agent
        try Data().write(to: fixture.verificationGate)
        harness.store.requestUpdate(agent, on: harness.host)
        try await waitUntil { harness.executionCount(0) == 1 }
        try harness.release(0)
        try await waitUntil { FileManager.default.fileExists(atPath: fixture.verificationStarted.path) }
        XCTAssertEqual(harness.store.busy[agent.id], .update)
        XCTAssertNil(harness.store.updateReports[agent.id])
        harness.store.scan(harness.host)
        harness.store.probe(agent, on: harness.host)
        harness.store.requestUpdate(agent, on: harness.host)
        harness.store.updateAll(harness.host)
        XCTAssertEqual(harness.store.busy[agent.id], .update)
        XCTAssertEqual(harness.executionCount(0), 1)
        try Data().write(to: fixture.verificationRelease)
        try await waitUntil { harness.store.busy[agent.id] == nil }
        XCTAssertEqual(harness.executionCount(0), 1)
        XCTAssertEqual(harness.store.state(agent).found?.version, "0.0.0-dev-test.2")
        let report = try XCTUnwrap(harness.store.updateReports[agent.id])
        XCTAssertTrue(report.title.contains("检测到版本变化"))
        XCTAssertFalse(report.failed)
        XCTAssertTrue(harness.store.activity.contains { $0.detail.contains("0.0.0-dev-test.1 → 0.0.0-dev-test.2") })
    }

    func testManualRefreshKeepsConfirmedUpdateStateVisible() async throws {
        let harness = try makeHarness()
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        try await waitUntil { harness.executionCount(0) == 1 }
        try harness.release(0)
        try await waitUntil { harness.store.busy[agent.id] == nil && harness.store.updateReports[agent.id] != nil }
        let title = try XCTUnwrap(harness.store.updateReports[agent.id]?.title)
        harness.store.probe(agent, on: harness.host)
        try await waitUntil { harness.store.state(agent).found?.version == "0.0.0-dev-test.2" }
        XCTAssertEqual(harness.store.updateReports[agent.id]?.title, title)
    }

    func testRemovingConfigurationDuringVerificationClearsBusyAndSuppressesStaleResults() async throws {
        let harness = try makeHarness()
        let fixture = harness.fixtures[0], agent = fixture.agent
        try Data().write(to: fixture.verificationGate)
        harness.store.requestUpdate(agent, on: harness.host)
        try await waitUntil { harness.executionCount(0) == 1 }
        try harness.release(0)
        try await waitUntil { FileManager.default.fileExists(atPath: fixture.verificationStarted.path) }
        try harness.store.remove(.agent(harness.host, agent))
        XCTAssertNil(harness.store.busy[agent.id])
        try Data().write(to: fixture.verificationRelease)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(harness.store.state(agent), .unknown)
        XCTAssertNil(harness.store.updateReports[agent.id])
        XCTAssertNil(harness.store.warning)
        XCTAssertEqual(harness.store.activity.count, 1)
        XCTAssertFalse(harness.store.library.computers[0].agents.contains { $0.id == agent.id })
    }

    func testBaselineIsDetectedAgainInsteadOfUsingCachedVersion() async throws {
        let harness = try makeHarness()
        let agent = harness.fixtures[0].agent
        harness.store.results[agent.id] = .installed(Detection(
            path: agent.binary, version: "0.0.0-dev-test.0", source: .other, link: ""
        ))
        harness.store.requestUpdate(agent, on: harness.host)
        try harness.release(0)
        try await waitUntil { harness.store.busy[agent.id] == nil }
        let report = try XCTUnwrap(harness.store.updateReports[agent.id])
        XCTAssertTrue(report.detail.contains("0.0.0-dev-test.1 → 0.0.0-dev-test.2"))
        XCTAssertFalse(report.detail.contains("0.0.0-dev-test.0"))
    }

    func testFailedPostUpdateProbePreservesReasonAndCannotConfirmUpdate() async throws {
        let harness = try makeHarness()
        let fixture = harness.fixtures[0], agent = fixture.agent
        let script = """
        #!/bin/sh
        if [ "$(/bin/cat \(Shell.quote(fixture.version.path)))" = '0.0.0-dev-test.2' ]; then
          printf 'fixture verification failure requiring runtime >=20.0.0\\n' >&2
          exit 42
        fi
        /bin/cat \(Shell.quote(fixture.version.path))
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: agent.binary))
        harness.store.requestUpdate(agent, on: harness.host)
        try harness.release(0)
        try await waitUntil { harness.store.busy[agent.id] == nil }
        let report = try XCTUnwrap(harness.store.updateReports[agent.id])
        XCTAssertTrue(report.failed)
        XCTAssertTrue(report.detail.contains("fixture verification failure"))
        XCTAssertTrue(report.detail.contains("无法确认更新是否生效"))
        XCTAssertNil(harness.store.state(agent).found)
        XCTAssertNotNil(harness.store.state(agent).errorText)
    }

    func testBatchUpdatesRunConcurrentlyAndFinishIndependently() async throws {
        let harness = try makeHarness(count: 2)
        let first = harness.fixtures[0].agent, second = harness.fixtures[1].agent
        harness.store.updateAll(harness.host)
        XCTAssertNil(harness.store.panel)
        XCTAssertEqual(harness.store.busy[first.id], .update)
        XCTAssertEqual(harness.store.busy[second.id], .update)
        XCTAssertEqual(harness.store.activeOperationCount, 2)
        // Both commands must reach their own barrier before either is released.
        try await waitUntil { harness.executionCount(0) == 1 && harness.executionCount(1) == 1 }
        try harness.release(0)
        try await waitUntil { harness.store.state(first).found?.version == "0.0.0-dev-test.2" }
        XCTAssertNil(harness.store.busy[first.id])
        XCTAssertEqual(harness.store.busy[second.id], .update)
        XCTAssertEqual(harness.store.state(second).found?.version, "0.0.0-dev-test.1")
        try harness.release(1)
        try await waitUntil { harness.store.state(second).found?.version == "0.0.0-dev-test.2" }
        for index in 0..<2 {
            XCTAssertEqual(harness.executionCount(index), 1)
            XCTAssertTrue(harness.store.activity.contains {
                $0.detail.contains("updated fixture \(index)") && !$0.failed
            })
        }
    }

    func testFailureRecordsOutputExitCodeAndWarningThenRefreshes() async throws {
        let harness = try makeHarness { agents in
            agents[0].updateCommand += "; printf 'fixture error\\n' >&2; exit 42"
        }
        let agent = harness.fixtures[0].agent
        harness.store.requestUpdate(agent, on: harness.host)
        try harness.release(0)
        try await waitUntil {
            harness.store.busy[agent.id] == nil && harness.store.state(agent).found?.version == "0.0.0-dev-test.2"
        }
        let failure = try XCTUnwrap(harness.store.activity.first { $0.failed && $0.title.contains(agent.name) })
        XCTAssertTrue(failure.detail.contains("42"))
        XCTAssertTrue(failure.detail.contains("fixture error"))
        XCTAssertTrue(failure.detail.contains("updated fixture 0"))
        XCTAssertTrue(try XCTUnwrap(harness.store.warning).contains(agent.name))
    }

    func testAppManagedAndUnknownCommandsShowPanelsAndAreSkippedByBatch() async throws {
        let harness = try makeHarness(count: 3) { agents in
            agents[0].kind = .codex
            agents[0].updateCommand = ""
            agents[1].updateCommand = ""
        }
        let bundled = harness.fixtures[0].agent, unknown = harness.fixtures[1].agent
        let runnable = harness.fixtures[2].agent
        harness.store.results[bundled.id] = .installed(Detection(
            path: "/Applications/ChatGPT.app/Contents/Resources/codex", version: "0.0.0-dev-test.1", source: .app, link: ""
        ))
        harness.store.requestUpdate(bundled, on: harness.host)
        guard case .operation(let bundledOperation) = harness.store.panel else {
            return XCTFail("App-managed Codex must show its update guidance")
        }
        XCTAssertTrue(bundledOperation.opensChatGPT)
        XCTAssertTrue(bundledOperation.script.isEmpty)
        harness.store.panel = nil
        harness.store.requestUpdate(unknown, on: harness.host)
        guard case .operation(let unknownOperation) = harness.store.panel else {
            return XCTFail("Missing update commands must show the configuration panel")
        }
        XCTAssertFalse(unknownOperation.opensChatGPT)
        XCTAssertTrue(unknownOperation.script.isEmpty)
        harness.store.panel = nil
        harness.store.updateAll(harness.host)
        XCTAssertNil(harness.store.panel)
        XCTAssertNil(harness.store.busy[bundled.id])
        XCTAssertNil(harness.store.busy[unknown.id])
        XCTAssertEqual(harness.store.busy[runnable.id], .update)
        try await waitUntil { harness.executionCount(2) == 1 }
        try harness.release(2)
        try await waitUntil { harness.store.state(runnable).found?.version == "0.0.0-dev-test.2" }
        XCTAssertEqual(harness.executionCount(0), 0)
        XCTAssertEqual(harness.executionCount(1), 0)
    }

    func testTwoConfigurationsForSameInstallationRunOnlyOneUpdate() async throws {
        let harness = try makeHarness(count: 2)
        let first = harness.fixtures[0].agent, second = harness.fixtures[1].agent
        try FileManager.default.removeItem(atPath: second.binary)
        try FileManager.default.createSymbolicLink(atPath: second.binary, withDestinationPath: first.binary)
        harness.store.results[second.id] = .installed(Detection(
            path: first.binary, version: "0.0.0-dev-test.1", source: .other, link: ""
        ))
        harness.store.updateAll(harness.host)
        XCTAssertEqual(harness.store.busy[first.id], .update)
        XCTAssertEqual(harness.store.busy[second.id], .update)
        XCTAssertEqual(harness.store.activeOperationCount, 1)
        harness.store.requestUpdate(second, on: harness.host)
        harness.store.scan(harness.host)
        try await waitUntil { harness.executionCount(0) == 1 }
        try harness.release(0)
        try await waitUntil {
            harness.store.state(first).found?.version == "0.0.0-dev-test.2"
                && harness.store.state(second).found?.version == "0.0.0-dev-test.2"
                && harness.store.busy.isEmpty
        }
        XCTAssertEqual(harness.executionCount(0), 1)
        XCTAssertEqual(harness.executionCount(1), 0)
    }
}
