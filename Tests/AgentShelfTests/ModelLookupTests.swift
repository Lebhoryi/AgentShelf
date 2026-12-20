import XCTest
@testable import AgentShelf

@MainActor
final class ModelLookupTests: XCTestCase {
    func testLookup() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = LibraryFile(directory: dir)
        let store = Store(file: file)
        let entries = (0..<5000).map { ModelEntry(model: "model-\($0)") }
        try store.commit { $0.models = entries }
        var agent = try XCTUnwrap(store.current?.agents.first)
        agent.modelID = nil
        XCTAssertNil(store.model(for: agent))
        let agents = entries.map { entry in
            var copy = agent
            copy.modelID = entry.id
            return copy
        }
        var timings = [Double]()
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = agents.map { store.model(for: $0)?.id }
            timings.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            XCTAssertEqual(result, entries.map { Optional($0.id) })
        }
        print("5000 model lookups median ms", timings.sorted()[3])
        agent.modelID = entries[0].id
        try store.commit { $0.models[0].name = "Edited" }
        XCTAssertEqual(store.model(for: agent)?.name, "Edited")
        XCTAssertEqual(Store(file: file).model(for: agent)?.name, "Edited")
        try store.commit { $0.models.removeAll() }
        XCTAssertNil(store.model(for: agent))
    }
}
