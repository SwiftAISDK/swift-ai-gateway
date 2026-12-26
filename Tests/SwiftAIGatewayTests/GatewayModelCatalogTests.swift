import Foundation
import SwiftAIProvider
import Testing
@testable import SwiftAIGateway

/// The exact projection of gatewayModelCapabilities for every model in the
/// matching @ai-sdk/gateway 4.0.180 release, including conditional descriptions.
@Suite struct GatewayModelCatalogTests {
    @Test func catalogMatchesAllOperationsAndProviderOptions() throws {
        typealias Endpoint = GatewayModelCapabilityDescription.Endpoint
        let url = try #require(Bundle.module.url(forResource: "gateway-model-catalog", withExtension: "json"))
        let expected = try JSONDecoder().decode([String: Endpoint].self, from: Data(contentsOf: url))
        #expect(expected.count == 544)
        let operations = Set(expected.values.map(\.operation))
        #expect(operations == Set(gatewayProviderOptions.keys))
        for operation in operations {
            let ids = expected.keys.filter { expected[$0]?.operation == operation }.sorted()
            #expect(gatewayModelIDs(for: operation) == ids)
            #expect(gatewayProviderOptions[operation]?.isEmpty == false)
        }
        for (id, endpoint) in expected {
            let model = try #require(gatewayModelCapabilities(id))
            #expect(model.provider == "gateway")
            #expect(model.modelID == id)
            #expect(model.endpoints == [endpoint.operation: endpoint])
            for namespace in endpoint.providerOptions.values {
                for value in namespace.values {
                    if case let .conditional(condition) = value { #expect(!condition.isEmpty) }
                }
            }
        }
    }

    @Test func catalogExcludesUnlistedAndPrototypeNames() {
        for id in ["unknown/model", "constructor", "toString", "__proto__"] {
            #expect(gatewayModelCapabilities(id) == nil)
        }
    }

    @Test func catalogPreservesHeliumAndAnthropicRestrictions() throws {
        let helium = try #require(gatewayModelCapabilities("google/gemini-helium")?.endpoints["language"])
        guard case let .conditional(condition) = helium.providerOptions["google"]?["imageConfig"] else {
            Issue.record("Expected the Helium aspect ratio condition")
            return
        }
        #expect(condition.contains("does not support aspectRatio"))
        for id in ["claude-fable-5", "claude-opus-5", "claude-opus-5.6", "claude-sonnet-5.5",
                   "claude-sonnet-5.6", "claude-haiku-5.5"] {
            let endpoint = try #require(gatewayModelCapabilities("anthropic/" + id)?.endpoints["language"])
            #expect(endpoint.providerOptions["anthropic"]?["fallbacks"] == .unsupported)
        }
        let haiku = try #require(gatewayModelCapabilities("anthropic/claude-haiku-4.5")?.endpoints["language"])
        #expect(haiku.providerOptions["anthropic"]?["effort"] == .unsupported)
        #expect(haiku.providerOptions["bedrock"]?["effort"] == .unsupported)
    }

    @Test func lookupsAreIndependentOfCallerMutations() throws {
        let original = try #require(gatewayModelCapabilities("openai/gpt-5.4")?.endpoints["language"])
        var providers = original.capabilities.providers
        var tiers = try #require(original.capabilities.tiers)
        var options = try #require(original.providerOptions["openai"])
        providers.append("mutated-provider")
        tiers["openai"] = "none"
        options["store"] = .conditional("mutated")
        options["extra"] = .supported
        let next = try #require(gatewayModelCapabilities("openai/gpt-5.4")?.endpoints["language"])
        #expect(next == original)
        #expect(next.capabilities.providers != providers)
        #expect(next.capabilities.tiers != tiers)
        #expect(next.providerOptions["openai"] != options)
    }
}
