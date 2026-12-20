import XCTest
@testable import AgentShelf

final class ReleaseCheckTests: XCTestCase {
    private let installed = Detection(path: "/fixture/bin/pi", version: "1.10.0", source: .npm, link: "")

    private func parse(_ output: String, status: Int32 = 0, timedOut: Bool = false) -> String? {
        ReleaseCheck.version(from: RunResult(status: status, output: output, timedOut: timedOut))
    }

    func testParsesRegistryStringAndReleaseManifests() {
        XCTAssertEqual(parse("\"0.3.0-rc.4\"\n"), "0.3.0-rc.4")
        XCTAssertEqual(parse(#"{"version":"1.6.1","url":"unused"}"#), "1.6.1")
    }

    func testInvalidResponsesAndFailuresCannotConfirmLatest() {
        for invalid in ["", "1.2.3", "not JSON", #"{"version":null}"#, #"{"error":"1.2.3"}"#,
                        #""latest""#, #""1.2.3 warning""#, #"["1.2.3"]"#] {
            XCTAssertNil(parse(invalid), invalid)
        }
        XCTAssertNil(parse(#""1.2.3""#, status: 1))
        XCTAssertNil(parse(#""1.2.3""#, timedOut: true))
    }

    func testLookupUsesBuiltInChannelOnly() throws {
        var pi = Agent(.pi)
        let script = try XCTUnwrap(ReleaseCheck.script(for: pi, installed: installed))
        XCTAssertTrue(script.contains("npm view"))
        XCTAssertTrue(script.contains("@earendil-works/pi-coding-agent@latest"))
        XCTAssertFalse(script.contains(installed.path))
        pi.updateCommand = "custom-maintenance"
        XCTAssertNil(ReleaseCheck.script(for: pi, installed: installed))
        let bundled = Detection(path: "/fixture/ChatGPT.app/Contents/codex", version: "1.2.3", source: .app, link: "")
        XCTAssertNil(ReleaseCheck.script(for: Agent(.codex), installed: bundled))
        let unknown = Detection(path: "/fixture/bin/pi", version: "版本未知", source: .npm, link: "")
        XCTAssertNil(ReleaseCheck.script(for: Agent(.pi), installed: unknown))
    }

    func testConfirmationRequiresMatchingInstallationAndExpiresAtOneDay() {
        let entry = UpdateConfirmation(installed: installed, latest: true)
        XCTAssertTrue(entry.matches(installed, at: entry.checked))
        XCTAssertTrue(entry.matches(installed, at: entry.checked.addingTimeInterval(86_399)))
        XCTAssertFalse(entry.matches(installed, at: entry.checked.addingTimeInterval(86_400)))
        XCTAssertFalse(entry.matches(installed, at: entry.checked.addingTimeInterval(-1)))
        XCTAssertFalse(entry.matches(nil))
        let moved = Detection(path: "/other/pi", version: installed.version, source: .npm, link: "")
        XCTAssertFalse(entry.matches(moved))
    }

    func testCacheIgnoresExpiredUnverifiedAndMalformedRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = LibraryFile(directory: folder)
        let id = UUID()
        let recent = UpdateConfirmation(installed: installed, latest: true)
        let expired = UpdateConfirmation(installed: installed, latest: true, checked: Date().addingTimeInterval(-90_000))
        file.writeVerifiedVersions([id: recent, UUID(): expired, UUID(): UpdateConfirmation(installed: installed, latest: false)])
        XCTAssertEqual(file.readVerifiedVersions(), [id: recent])
        try Data("{".utf8).write(to: folder.appendingPathComponent("verified-versions.json"))
        XCTAssertTrue(file.readVerifiedVersions().isEmpty)
    }

    @MainActor
    func testRestartBlockedDuringEditingWarningsAndAllMaintenance() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(file: LibraryFile(directory: folder))
        let host = try XCTUnwrap(store.current)
        let agent = try XCTUnwrap(host.agents.first)
        XCTAssertTrue(store.canRestart)
        store.panel = .agent(host, agent)
        XCTAssertFalse(store.canRestart)
        store.panel = nil
        store.warning = "fixture"
        XCTAssertFalse(store.canRestart)
        store.warning = nil
        for action in [Maintenance.install, .update, .uninstall] {
            store.busy[agent.id] = action
            XCTAssertFalse(store.canRestart)
            store.busy[agent.id] = nil
            XCTAssertTrue(store.canRestart)
        }
    }
}
