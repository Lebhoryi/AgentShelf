import XCTest
@testable import AgentShelf

final class ModelCatalogTests: XCTestCase {
    func testPiListModelsTableExtractsProviderAndModel() throws {
        let output = """
        provider        model                 context   max-out   thinking   images
        openai          gpt-5                 400K      128K      yes        yes
        anthropic       claude-sonnet-4       200K      64K       no         yes
        """
        let models = try ModelCatalog.parse(output, kind: .pi)
        XCTAssertEqual(models.map(\.model), ["gpt-5", "claude-sonnet-4"])
        XCTAssertEqual(models.map(\.provider), ["openai", "anthropic"])
    }

    func testPiHelpOrEmptyOutputDoesNotBecomeFakeModels() throws {
        let output = "No models available. Please configure an API key before listing models."
        XCTAssertTrue(try ModelCatalog.parse(output, kind: .pi).isEmpty)
    }

    func testPiRequiresRealHeaderAndRejectsWarningsEvenAfterHeader() throws {
        let output = """
        suspicious model-name 128K 32K yes yes
        provider model context max-out thinking images
        source failed 128K 32K warning no
        provider-a model-a 1.5M 16.5K yes no
        provider-a model-a 1.5M 16.5K yes no
        """
        let models = try ModelCatalog.parse(output, kind: .pi)
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.model, "model-a")
    }

    func testCodexFiltersHiddenModelsAndDoesNotInventAProviderID() throws {
        let output = #"{"models":[{"slug":"listed","display_name":"Shown","visibility":"list","provider":"Codex"},{"slug":"hidden","visibility":"hide"},{"slug":"none","visibility":"none"}]}"#
        let models = try ModelCatalog.parse(output, kind: .codex)
        XCTAssertEqual(models.map(\.model), ["listed"])
        XCTAssertEqual(models.first?.provider, "")
    }

    func testJSONCatalogAcceptsArrayAndModelsEnvelopeAndDeduplicates() throws {
        let array = #"[{"id":"model-a","name":"Alpha","provider":"provider-a"},{"model":"model-a","provider":"provider-a"}]"#
        let parsed = try ModelCatalog.parse(array, kind: .hermes, custom: true)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.title, "Alpha")

        let envelope = #"{"models":[{"slug":"model-b","display_name":"Beta","provider":"Codex"}]}"#
        XCTAssertEqual(try ModelCatalog.parse(envelope, kind: .codex).first?.model, "model-b")
    }

    func testInvalidCustomJSONAndInvalidModelIdentifiersAreRejected() throws {
        XCTAssertThrowsError(try ModelCatalog.parse("not json", kind: .custom, custom: true))
        let invalid = #"[{"id":"two words","provider":"bad provider"}]"#
        let parsed = try ModelCatalog.parse(invalid, kind: .custom, custom: true)
        XCTAssertTrue(parsed.isEmpty)
    }

    func testPiAndCodexHaveBuiltInDiscoveryWhileOtherAgentsCanUseCustomCommand() {
        XCTAssertTrue(ModelCatalog.command(for: Agent(.pi))?.script.contains("--list-models") == true)
        XCTAssertTrue(ModelCatalog.command(for: Agent(.codex))?.source.contains("缓存") == true)
        XCTAssertNil(ModelCatalog.command(for: Agent(.hermes)))

        var hermes = Agent(.hermes)
        hermes.modelsCommand = "agent-models --json"
        XCTAssertEqual(ModelCatalog.command(for: hermes)?.script, "agent-models --json")
    }
}
