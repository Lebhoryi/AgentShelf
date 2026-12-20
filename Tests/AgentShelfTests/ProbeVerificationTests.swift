import XCTest
@testable import AgentShelf

final class ProbeVerificationTests: XCTestCase {
    private func fixture(body: String) throws -> Agent {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentShelf probe ' \(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("fake version ' agent")
        try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        var agent = Agent(.custom)
        agent.binary = binary.path
        return agent
    }

    private func probe(_ agent: Agent, throughRemoteShell: Bool = false) async throws -> RunResult {
        let host = Computer(name: "Fixture", local: !throughRemoteShell, address: "fixture.invalid")
        let invocation = try Shell.command(on: host, script: Shell.probe(agent))
        if throughRemoteShell {
            // Run only the remote shell payload locally. Never launch SSH or a real Agent.
            let payload = try XCTUnwrap(invocation.arguments.last)
            return await ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", payload], timeout: 3)
        }
        return await invocation.run(timeout: 3)
    }

    func testFailedVersionCommandWithNumericErrorCannotBecomeInstalled() async throws {
        let agent = try fixture(body: "printf 'fixture runtime failure requiring node >=20.0.0\\n' >&2\nexit 42")
        let result = try await probe(agent)
        XCTAssertEqual(result.status, 42)
        XCTAssertTrue(result.output.contains("node >=20.0.0"))
        let state = Detection.parse(result, for: agent)
        XCTAssertNil(state.found)
        XCTAssertTrue(try XCTUnwrap(state.errorText).contains("node >=20.0.0"))
    }

    func testRemoteShellPayloadPreservesVersionCommandFailure() async throws {
        let agent = try fixture(body: "printf 'fixture failed at version 8.7.6\\n' >&2\nexit 23")
        let result = try await probe(agent, throughRemoteShell: true)
        XCTAssertEqual(result.status, 23)
        XCTAssertNil(Detection.parse(result, for: agent).found)
        XCTAssertTrue(try XCTUnwrap(Detection.parse(result, for: agent).errorText).contains("8.7.6"))
    }

    func testSuccessfulProbeKeepsOutputAndParsesVersion() async throws {
        let agent = try fixture(body: "printf 'fixture v0.0.0-dev-test.7\\n'")
        let result = try await probe(agent)
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("fixture v0.0.0-dev-test.7"))
        let found = try XCTUnwrap(Detection.parse(result, for: agent).found)
        XCTAssertEqual(found.path, agent.binary)
        XCTAssertEqual(found.version, "0.0.0-dev-test.7")
    }

    func testSuccessfulRemotePayloadParsesVersion() async throws {
        let agent = try fixture(body: "printf 'fixture v0.0.0-dev-test.8\\n'")
        let result = try await probe(agent, throughRemoteShell: true)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(Detection.parse(result, for: agent).found?.version, "0.0.0-dev-test.8")
    }

    func testSuccessfulCommandWithoutVersionRemainsUnknown() async throws {
        let agent = try fixture(body: "printf 'fixture development build\\n'")
        let result = try await probe(agent)
        XCTAssertEqual(result.status, 0)
        let state = Detection.parse(result, for: agent)
        XCTAssertEqual(try XCTUnwrap(state.found).version, "版本未知")
        XCTAssertNil(state.errorText)
    }

    func testLargeVersionOutputIsDrainedAndCaptureRemainsBounded() async throws {
        let agent = try fixture(body: "/usr/bin/yes 'fixture output' | /usr/bin/head -c 1500000\nexit 42")
        let result = try await probe(agent)
        XCTAssertEqual(result.status, 42)
        XCTAssertFalse(result.timedOut)
        XCTAssertLessThan(result.output.utf8.count, 66_000)
        XCTAssertTrue(result.output.contains("输出已截断"))
        XCTAssertNil(Detection.parse(result, for: agent).found)
    }
}
