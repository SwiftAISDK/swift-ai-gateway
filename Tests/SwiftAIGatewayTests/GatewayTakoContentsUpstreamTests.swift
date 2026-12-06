import Foundation
import Testing
import SwiftAIProvider
import SwiftAITransport
@testable import SwiftAIGateway

// @ai-sdk/gateway@4.0.163, tool/tako-contents.test.ts.
@Suite struct GatewayTakoContentsUpstreamTests {
    @Test func sendsCamelCaseDeveloperOptionsAsProviderToolArguments() {
        let tool = GatewayTools.takoContents(.init(
            mode: .url, contentFormat: .csv, maxRows: 500, maxChars: 10_000,
            premium: true, maxCostUSD: 2.5, extraBody: ["zdr": true]
        ))
        let arguments: JSONValue = [
            "mode": "url", "contentFormat": "csv", "maxRows": 500, "maxChars": 10_000,
            "premium": true, "maxCostUsd": 2.5, "extraBody": ["zdr": true]
        ]
        #expect(tool == [
            "type": "provider", "id": "gateway.tako_contents", "name": "tako_contents",
            "args": arguments, "isProviderExecuted": true
        ])
        #expect(gatewayV4Tools(from: ["tako_contents": tool]) == [
            ["type": "provider", "id": "gateway.tako_contents", "name": "tako_contents", "args": arguments]
        ])
    }

    @Test func describesOnlyModelFacingInputFields() {
        let schema = GatewayTakoContentsConfig.inputSchema
        let properties = schema["properties"]
        #expect(schema["required"] == ["url"])
        #expect(properties?["url"]?["type"] == "string")
        #expect(properties?["mode"]?["enum"] == ["inline", "url"])
        #expect(properties?["content_format"]?["enum"] == ["card_json", "csv", "json_compact", "json_records"])
        #expect(properties?["max_rows"]?["description"]?.stringValue?.contains("per 1,000 exported rows") == true)
        for field in ["offset", "max_chars", "max_rows"] { #expect(properties?[field]?["type"] == "number") }
        #expect(properties?["highlights"]?["properties"]?["query"]?["type"] == "string")
        #expect(properties?["highlights"]?["properties"]?["max_characters"]?["type"] == "number")
        #expect(properties?["quote_only"]?["type"] == "boolean")
        for field in ["premium", "max_cost_usd", "extra_body", "maxCostUsd", "extraBody"] {
            #expect(properties?[field] == nil)
        }
    }

    @Test func validatesEveryPublishedOutputFixture() throws {
        let url = try #require(Bundle.module.url(forResource: "tako-contents.upstream-cases", withExtension: "json"))
        let cases = try #require(try decodeJSONBody(Data(contentsOf: url)).arrayValue)
        #expect(cases.count == 14)
        for fixture in cases {
            let value = try #require(fixture["value"])
            let name = fixture["name"]?.stringValue ?? "unknown fixture"
            let accepted = (try? GatewayTakoContentsConfig.validateOutput(value)) != nil
            #expect(accepted == fixture["accepted"]?.boolValue, Comment(rawValue: name))
        }
        try GatewayTakoContentsConfig.validateOutput([
            "error": "gateway_rate_limit", "message": "Retry later", "statusCode": 429,
            "retryAfter": "60", "statusText": "Too Many Requests", "future_field": true
        ])
    }
}
