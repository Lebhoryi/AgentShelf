import XCTest
@testable import AgentShelf

final class InstallerSafetyTests: XCTestCase {
    private struct Fixture {
        let folder: URL
        let temporary: URL
        let downloadedPath: URL
        let invokedBash: URL
        let invocation: Invocation
    }

    private func fixture(kind: AgentKind, downloadStatus: Int32 = 0,
                         installerStatus: Int32 = 0, makeTemporaryDirectory: Bool = true) throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentShelf installer ' \(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let binaries = folder.appendingPathComponent("fake tools", isDirectory: true)
        let temporary = folder.appendingPathComponent("temporary ' files", isDirectory: true)
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        let downloadedPath = folder.appendingPathComponent("downloaded-path")
        let invokedBash = folder.appendingPathComponent("bash-invocation")
        let curl = """
        #!/bin/sh
        destination=''
        while [ "$#" -gt 0 ]; do
          case "$1" in
            --output) destination="$2"; shift 2 ;;
            *) shift ;;
          esac
        done
        [ -n "$destination" ] || exit 91
        printf '%s' "$destination" > \(Shell.quote(downloadedPath.path))
        printf 'fixture installer content\\n' > "$destination"
        exit \(downloadStatus)
        """
        let bash = """
        #!/bin/sh
        [ -f "$1" ] || exit 92
        /bin/cat "$1" > \(Shell.quote(invokedBash.path))
        exit \(installerStatus)
        """
        for (name, body) in [("curl", curl), ("bash", bash)] {
            let path = binaries.appendingPathComponent(name)
            try Data(body.utf8).write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        }
        if !makeTemporaryDirectory {
            let path = binaries.appendingPathComponent("mktemp")
            try Data("#!/bin/sh\nexit 23\n".utf8).write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        }
        let agent = Agent(kind)
        let host = Computer(name: "Installer fixture", local: true)
        let operation = Operation.plan(.install, agent, host, nil)
        let payload = """
        export PATH=\(Shell.quote(binaries.path)):/usr/bin:/bin
        export TMPDIR=\(Shell.quote(temporary.path))
        \(operation.script)
        """
        return Fixture(folder: folder, temporary: temporary, downloadedPath: downloadedPath,
                       invokedBash: invokedBash,
                       invocation: Invocation(executable: "/bin/sh", arguments: ["-c", payload]))
    }

    private func assertCleaned(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) throws {
        let contents = try FileManager.default.contentsOfDirectory(atPath: fixture.temporary.path)
        XCTAssertTrue(contents.isEmpty, "Installer temporary files leaked", file: file, line: line)
        if let downloaded = try? String(contentsOf: fixture.downloadedPath, encoding: .utf8) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded), file: file, line: line)
        }
    }

    func testHermesDownloadFailureNeverRunsInstallerAndPreservesExitStatus() async throws {
        let fixture = try fixture(kind: .hermes, downloadStatus: 22)
        let result = await fixture.invocation.run(timeout: 3)
        XCTAssertEqual(result.status, 22)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.invokedBash.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.downloadedPath.path))
        try assertCleaned(fixture)
    }

    func testAntigravityDownloadFailureNeverRunsInstallerAndPreservesExitStatus() async throws {
        let fixture = try fixture(kind: .antigravity, downloadStatus: 7)
        let result = await fixture.invocation.run(timeout: 3)
        XCTAssertEqual(result.status, 7)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.invokedBash.path))
        try assertCleaned(fixture)
    }

    func testSuccessfulHermesDownloadRunsSavedInstallerAndCleansUp() async throws {
        let fixture = try fixture(kind: .hermes)
        let result = await fixture.invocation.run(timeout: 3)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(try String(contentsOf: fixture.invokedBash, encoding: .utf8), "fixture installer content\n")
        try assertCleaned(fixture)
    }

    func testFailedInstallerKeepsItsExitStatusAndCleansUp() async throws {
        let fixture = try fixture(kind: .antigravity, installerStatus: 37)
        let result = await fixture.invocation.run(timeout: 3)
        XCTAssertEqual(result.status, 37)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.invokedBash.path))
        try assertCleaned(fixture)
    }

    func testTemporaryDirectoryFailureNeverDownloadsOrRunsInstaller() async throws {
        let fixture = try fixture(kind: .hermes, makeTemporaryDirectory: false)
        let result = await fixture.invocation.run(timeout: 3)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.downloadedPath.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.invokedBash.path))
        try assertCleaned(fixture)
    }

    func testUninstallPlansDoNotFallBackToInstallers() {
        let host = Computer(name: "Installer fixture", local: true)
        for kind in [AgentKind.hermes, .antigravity] {
            let agent = Agent(kind)
            let found = Detection(path: "/fixture/bin/\(agent.binary)", version: "0.0.0-dev-test.1",
                                  source: .native, link: "")
            let operation = Operation.plan(.uninstall, agent, host, found)
            XCTAssertTrue(operation.script.isEmpty)
            XCTAssertFalse(operation.script.contains("curl"))
        }
    }
}
