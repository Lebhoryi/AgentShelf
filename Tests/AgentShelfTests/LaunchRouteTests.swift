import XCTest
@testable import AgentShelf

final class LaunchRouteTests: XCTestCase {
    func testOnlyLocalDefaultDSHListenerIsReused() {
        let path = "/opt/bin/dsh"
        XCTAssertEqual(LocalDSH.listenerPID("p12\nf9\nn127.0.0.1:3080\n"), "12")
        XCTAssertNil(LocalDSH.listenerPID("p12\nn*:3080\n"))
        XCTAssertNil(LocalDSH.listenerPID("p123abc\nn127.0.0.1:3080\n"))
        XCTAssertTrue(LocalDSH.matchesDefaultServer("node /opt/bin/dsh web --port 3080 --no-open", installationPath: path))
        XCTAssertTrue(LocalDSH.matchesDefaultServer("/opt/bin/dsh web", installationPath: path))
        for command in ["node /other/bin/dsh web", "node /opt/bin/dsh web --patch x",
                        "node /opt/bin/dsh web --host 0.0.0.0", "node /tmp/other web", "/opt/bin/dsh web --port 8000"] {
            XCTAssertFalse(LocalDSH.matchesDefaultServer(command, installationPath: path))
        }
    }

    func testRemoteLaunchAndUpdateAreTargetedAtSelectedHost() throws {
        let host = Computer(name: "O'Brien", local: false, address: "demo@mini", port: 2222)
        let launch = try Shell.command(on: host, script: Shell.launch(Agent(.pi), model: nil), interactive: true)
        XCTAssertEqual(launch.executable, "/usr/bin/ssh")
        XCTAssertEqual(launch.arguments.dropLast().last, host.address)
        XCTAssertTrue(try XCTUnwrap(launch.arguments.last).contains("hostname"))
        let update = try Shell.command(on: host, script: "true", updating: true)
        XCTAssertTrue(update.arguments.contains("-tt"))
        XCTAssertTrue(update.arguments.contains("BatchMode=yes"))
        XCTAssertTrue(update.arguments.contains("StrictHostKeyChecking=yes"))
        XCTAssertTrue(try XCTUnwrap(update.arguments.last).contains("exec </dev/null"))
        XCTAssertFalse(try Shell.command(on: host, script: "true").arguments.contains("-tt"))
    }

    @MainActor
    func testStaleHostCannotLaunchLocalAgentForRemoteSelection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var library = Library()
        let local = library.computers[0]
        let remote = Computer(name: "Mini", local: false, address: "mini")
        library.computers.append(remote)
        let file = LibraryFile(directory: dir)
        try file.write(library)
        let store = Store(file: file)
        store.destination = .device(remote.id)
        store.startAgent(local.agents[0], on: local, preview: true)
        XCTAssertNotNil(store.warning)
        XCTAssertNil(store.panel)
        store.startAgent(remote.agents[0], on: remote, preview: true)
        guard case .info(let item) = store.panel else { return XCTFail("Expected a command preview") }
        XCTAssertTrue(item.detail.contains("/usr/bin/ssh"))
        XCTAssertTrue(item.detail.contains("mini"))
    }
}
