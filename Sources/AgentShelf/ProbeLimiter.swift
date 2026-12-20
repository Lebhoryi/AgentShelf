import Foundation


/// Limits read-only version commands without serializing package maintenance.
actor ProbeLimiter {
    static let shared = ProbeLimiter()

    private struct Waiter {
        let id: UUID
        let hostID: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let globalLimit: Int
    private let hostLimit: Int
    private var running = 0
    private var runningByHost: [UUID: Int] = [:]
    private var waiting: [Waiter] = []

    init(globalLimit: Int = 8, hostLimit: Int = 3) {
        self.globalLimit = max(1, globalLimit)
        self.hostLimit = max(1, hostLimit)
    }

    func run<Value: Sendable>(on hostID: UUID, operation: @Sendable () async -> Value) async -> Value? {
        guard await acquire(on: hostID) else { return nil }
        defer { release(on: hostID) }
        guard !Task.isCancelled else { return nil }
        return await operation()
    }

    private func acquire(on hostID: UUID) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: false)
                    return
                }
                waiting.append(Waiter(id: id, hostID: hostID, continuation: continuation))
                admitWaiting()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }

    private func release(on hostID: UUID) {
        running -= 1
        let remaining = (runningByHost[hostID] ?? 1) - 1
        runningByHost[hostID] = remaining == 0 ? nil : remaining
        admitWaiting()
    }

    private func admitWaiting() {
        while running < globalLimit,
              let index = waiting.firstIndex(where: { runningByHost[$0.hostID, default: 0] < hostLimit }) {
            let waiter = waiting.remove(at: index)
            running += 1
            runningByHost[waiter.hostID, default: 0] += 1
            waiter.continuation.resume(returning: true)
        }
    }
}
