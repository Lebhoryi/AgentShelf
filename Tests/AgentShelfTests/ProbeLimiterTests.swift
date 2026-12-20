import XCTest
@testable import AgentShelf

final class ProbeLimiterTests: XCTestCase {
    private actor Workloads {
        var active = 0
        var peak = 0
        var perHost: [UUID: Int] = [:]
        var peakByHost: [UUID: Int] = [:]
        var started = 0
        var released = false

        func run(on host: UUID) async -> Int {
            started += 1
            active += 1
            perHost[host, default: 0] += 1
            peak = max(peak, active)
            peakByHost[host] = max(peakByHost[host, default: 0], perHost[host, default: 0])
            while !released && !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000) }
            active -= 1
            perHost[host, default: 0] -= 1
            return 1
        }

        func release() { released = true }
        func snapshot() -> (Int, Int, [UUID: Int]) { (started, peak, peakByHost) }
    }

    private func waitFor(_ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !(await condition()) {
            guard Date() < deadline else { return XCTFail("Limiter condition timed out") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func testDefaultLimitsGlobalAndPerHostConcurrency() async throws {
        let limiter = ProbeLimiter()
        let workload = Workloads()
        let hosts = [UUID(), UUID(), UUID(), UUID()]
        let tasks = (0..<24).map { index in
            Task { await limiter.run(on: hosts[index % hosts.count]) { await workload.run(on: hosts[index % hosts.count]) } }
        }
        try await waitFor { await workload.snapshot().0 == 8 }
        let running = await workload.snapshot()
        XCTAssertEqual(running.1, 8)
        XCTAssertTrue(running.2.values.allSatisfy { $0 <= 3 })
        await workload.release()
        for task in tasks {
            let value = await task.value
            XCTAssertEqual(value, Optional(1))
        }
        let complete = await workload.snapshot()
        XCTAssertEqual(complete.0, 24)
        XCTAssertEqual(complete.1, 8)
        XCTAssertTrue(complete.2.values.allSatisfy { $0 <= 3 })
    }

    func testHostQueueDoesNotBlockOtherHosts() async throws {
        let limiter = ProbeLimiter(globalLimit: 3, hostLimit: 1)
        let workload = Workloads()
        let first = UUID(), second = UUID(), third = UUID()
        let hosts = [first, first, first, second, third]
        let tasks = hosts.map { host in Task { await limiter.run(on: host) { await workload.run(on: host) } } }
        try await waitFor { await workload.snapshot().0 == 3 }
        let running = await workload.snapshot()
        XCTAssertEqual(running.1, 3)
        XCTAssertEqual(Set(running.2.keys), Set([first, second, third]))
        await workload.release()
        for task in tasks {
            let value = await task.value
            XCTAssertEqual(value, Optional(1))
        }
    }

    func testQueuedCancellationDoesNotStartOrLeakPermit() async throws {
        let limiter = ProbeLimiter(globalLimit: 1, hostLimit: 1)
        let workload = Workloads()
        let host = UUID()
        let first = Task { await limiter.run(on: host) { await workload.run(on: host) } }
        try await waitFor { await workload.snapshot().0 == 1 }
        let cancelled = Task { await limiter.run(on: host) { await workload.run(on: host) } }
        cancelled.cancel()
        let cancelledValue = await cancelled.value
        XCTAssertNil(cancelledValue)
        let running = await workload.snapshot()
        XCTAssertEqual(running.0, 1)
        await workload.release()
        let firstValue = await first.value
        XCTAssertEqual(firstValue, Optional(1))
        let next = await limiter.run(on: host) { 7 }
        XCTAssertEqual(next, Optional(7))
    }
}
