import Darwin
import XCTest
@testable import AgentShelf

final class ProcessRunnerTests: XCTestCase {
    func testOutputExitCodeAndClosedInput() async {
        let result = await ProcessRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", "read line && exit 1; printf '你好'; printf '错误' >&2; exit 42"],
            timeout: 2
        )
        XCTAssertEqual(result.status, 42)
        XCTAssertEqual(result.output, "你好错误")
        XCTAssertFalse(result.timedOut)
    }

    func testArgumentsAreLiteralAndNULIsRejected() async {
        let argument = "$(echo unsafe) 'spaces'\n; $HOME"
        let printed = await ProcessRunner.run(executable: "/usr/bin/printf", arguments: ["%s", argument], timeout: 2)
        XCTAssertEqual(printed.output, argument)
        let invalid = await ProcessRunner.run(executable: "/bin/echo", arguments: ["left\0right"], timeout: 2)
        XCTAssertEqual(invalid.status, 127)
        let missing = await ProcessRunner.run(executable: "/no-such-agent", arguments: [], timeout: 2)
        XCTAssertEqual(missing.status, 127)
        XCTAssertFalse(missing.output.isEmpty)
    }

    func testContinuousOutputIsBoundedAndDrained() async {
        let result = await ProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "/usr/bin/yes x | /usr/bin/head -c 1500000"], timeout: 4
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertLessThan(result.output.utf8.count, 66_000)
        XCTAssertTrue(result.output.contains("已截断"))
    }

    func testCustomOutputLimitIsRespectedAndStreamContinuesDraining() async {
        let result = await ProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "/usr/bin/yes x | /usr/bin/head -c 100000"],
            timeout: 3, maxOutputBytes: 1_024
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertLessThan(result.output.utf8.count, 1_100)
        XCTAssertTrue(result.output.contains("已截断"))
    }

    func testStopsAtParentExitEvenIfOtherProcessHoldsPipe() async {
        let start = Date()
        let result = await ProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "/bin/sleep 2 & printf done"], timeout: 1
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "done")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testTimeoutCleansIgnoringProcessGroup() async throws {
        let result = await ProcessRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", "trap '' TERM; /bin/sleep 5 & printf '%s' \"$!\"; wait"],
            timeout: 0.3
        )
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.status, 124)
        let pid = try XCTUnwrap(pid_t(result.output))
        for _ in 0..<20 {
            if kill(pid, 0) == -1 && errno == ESRCH { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Timed out subprocess is still alive")
    }

    func testCancellationDoesNotStopAnotherLaunch() async throws {
        let task = Task { await ProcessRunner.run(executable: "/bin/sleep", arguments: ["4"], timeout: 6) }
        async let other = ProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "/bin/sleep 0.3; printf done"], timeout: 2
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let result = await task.value
        let independent = await other
        XCTAssertEqual(result.status, 130)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(independent.output, "done")
    }
}
