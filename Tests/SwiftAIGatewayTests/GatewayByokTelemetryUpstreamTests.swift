import Foundation
import SwiftAI
import SwiftAIProvider
import SwiftAITransport
import Testing
@testable import SwiftAIGateway

// Translates gateway-byok-telemetry.test.ts and redact-gateway-request-credentials.test.ts
// from @ai-sdk/gateway 4.0.157.
@Suite struct GatewayByokTelemetryUpstreamTests {
    @Test func anthropicMCPCredentialsAreRedactedInLanguageAndBatchErrors() async throws {
        let token = "mcp-gateway-telemetry-secret"
        let options: [String: JSONValue] = ["anthropic": ["mcpServers": [[
            "type": "url", "name": "my-mcp", "url": "https://mcp.example.com/sse", "authorizationToken": .string(token)
        ]]]]
        let request = LanguageModelRequest(messages: [.user("Hello")], providerOptions: options)
        let transport = byokErrorTransport()
        let provider = try byokGateway(transport)
        let model = try provider.languageModel("anthropic/claude-sonnet-4-6")
        let failure = try await captureGatewayCause { _ = try await model.generate(request) }
        let body = try #require(failure.requestBody)
        #expect(body == (try await byokWireBody(transport, path: "/language-model")))
        #expect(body["providerOptions"] == .object(options))
        let redact = try #require(model.telemetryRedactor)
        let view = try redact(body)
        #expect(view["providerOptions"]?["anthropic"]?["mcpServers"]?[0]?["authorizationToken"] == "[redacted]")
        #expect(!String(decoding: try encodeJSONBody(view), as: UTF8.self).contains(token))

        let batch = try #require(try byokGateway(byokErrorTransport()).experimentalBatch() as? GatewayBatchProvider)
        let error = try await captureGatewayCause {
            _ = try await batch.startBatch(.init(requests: [.text(.init(
                id: "req-1", modelID: "anthropic/claude-sonnet-4-6", request: request
            ))]))
        }
        let batchBody = try #require(error.requestBody)
        #expect(batchBody["requests"]?[0]?["options"]?["providerOptions"] == .object(options))
        let redactBatch = try #require(batch.telemetryRedactor)
        let batchView = try redactBatch(batchBody)
        #expect(batchView["requests"]?[0]?["options"]?["providerOptions"]?["anthropic"]?["mcpServers"]?[0]?["authorizationToken"] == "[redacted]")
        #expect(!String(decoding: try encodeJSONBody(batchView), as: UTF8.self).contains(token))
    }

    @Test func generateFailureKeepsTheWireBodyAndRedactsTheTelemetryView() async throws {
        let transport = byokErrorTransport()
        let model = try byokGateway(transport).languageModel("openai/gpt-5")
        let cause = try await captureGatewayCause { _ = try await model.generate(byokLanguageRequest) }
        #expect(try await byokWireBody(transport, path: "/language-model") == byokLanguageBody)
        #expect(cause.requestBody == byokLanguageBody)
        try expectByokTelemetryView(try #require(cause.requestBody), redact: #require(model.telemetryRedactor))
    }

    @Test func streamFailureKeepsTheWireBodyAndRedactsTheTelemetryView() async throws {
        let transport = byokErrorTransport()
        let model = try byokGateway(transport).languageModel("openai/gpt-5")
        let cause = try await captureGatewayCause {
            for try await _ in model.stream(byokLanguageRequest) {}
        }
        #expect(try await byokWireBody(transport, path: "/language-model") == byokStreamBody)
        #expect(cause.requestBody == byokStreamBody)
        try expectByokTelemetryView(try #require(cause.requestBody), redact: #require(model.telemetryRedactor))
    }

    @Test func generateRequestMetadataKeepsTheWireBodyForTheCaller() async throws {
        let transport = RecordingTransport(response: jsonResponse(
            #"{"content":{"type":"text","text":"Hello"},"finish_reason":"stop","usage":{"prompt_tokens":1,"completion_tokens":1}}"#
        ))
        let model = try byokGateway(transport).languageModel("openai/gpt-5")
        let result = try await model.generate(byokLanguageRequest)
        #expect(result.requestMetadata.body == byokLanguageBody)
        try expectByokTelemetryView(
            try #require(result.requestMetadata.body), redact: #require(model.telemetryRedactor)
        )
        #expect(try await byokWireBody(transport, path: "/language-model") == byokLanguageBody)
    }

    @Test func streamRequestMetadataKeepsTheWireBodyForTheCaller() async throws {
        let transport = RecordingTransport(response: sseResponse(
            #"data: {"type":"finish","finishReason":"stop","usage":{"prompt_tokens":1,"completion_tokens":1}}"#
        ))
        let model = try byokGateway(transport).languageModel("openai/gpt-5")
        var metadata: [AIRequestMetadata] = []
        for try await part in model.stream(byokLanguageRequest) {
            if case let .requestMetadata(request) = part { metadata.append(request) }
        }
        #expect(metadata.count == 1)
        let body = try #require(metadata.first?.body)
        #expect(body == byokStreamBody)
        try expectByokTelemetryView(body, redact: #require(model.telemetryRedactor))
        #expect(try await byokWireBody(transport, path: "/language-model") == byokStreamBody)
    }

    @Test func extractionFailureKeepsTheWireBodyAndRedactsTheTelemetryView() async throws {
        let transport = byokErrorTransport()
        let model = try byokGateway(transport).extraction("openai/gpt-5")
        let cause = try await captureGatewayCause {
            _ = try await model.doExtract(.init(
                state: [.text("Invoice INV-2041")], fields: ["invoiceNumber": .init(type: .text)],
                providerOptions: byokProviderOptions
            ))
        }
        let wire = try await byokWireBody(transport, path: "/extraction-model")
        #expect(wire["providerOptions"] == .object(byokProviderOptions))
        #expect(cause.requestBody == wire)
        try expectByokTelemetryView(try #require(cause.requestBody), redact: #require(model.telemetryRedactor))
    }

    @Test func embeddingFailureKeepsTheWireBodyAndRedactsTheTelemetryView() async throws {
        let transport = byokErrorTransport()
        let model = try #require(try byokGateway(transport).embeddingModel("openai/text-embedding-3-small") as? GatewayEmbeddingModel)
        let cause = try await captureGatewayCause {
            _ = try await model.embed(.init(values: ["sunny day"], providerOptions: byokProviderOptions))
        }
        let wire = try await byokWireBody(transport, path: "/embedding-model")
        #expect(wire["providerOptions"] == .object(byokProviderOptions))
        #expect(cause.requestBody == wire)
        try expectByokTelemetryView(try #require(cause.requestBody), redact: #require(model.telemetryRedactor))
    }

    @Test func batchFailureRedactsTopLevelAndPerRequestCredentialValues() async throws {
        let transport = byokErrorTransport()
        let batch = try #require(try byokGateway(transport).experimentalBatch() as? GatewayBatchProvider)
        let cause = try await captureGatewayCause {
            _ = try await batch.startBatch(.init(
                requests: [.text(.init(id: "req-1", modelID: "openai/gpt-5", request: byokLanguageRequest))],
                providerOptions: byokProviderOptions
            ))
        }
        let wire = try await byokWireBody(transport, path: "/batch/start")
        #expect(wire["providerOptions"] == .object(byokProviderOptions))
        #expect(wire["requests"]?[0]?["options"] == byokLanguageBody)
        #expect(cause.requestBody == wire)
        let redact = try #require(batch.telemetryRedactor)
        try expectByokTelemetryView(try #require(cause.requestBody), redact: redact)
        let view = try redact(wire)
        #expect(view["providerOptions"]?["gateway"]?["byok"] == ["openai": [["apiKey": "[redacted]"]]])
        #expect(view["requests"]?[0]?["options"]?["providerOptions"]?["gateway"]?["byok"] == ["openai": [["apiKey": "[redacted]"]]])
    }

    @Test func redactsEveryBYOKValueWhilePreservingNearbyOptions() throws {
        let body: JSONValue = [
            "stateParts": [["type": "text", "text": "hello"]],
            "fields": [:],
            "providerOptions": [
                "openai": ["reasoningEffort": "low"],
                "gateway": [
                    "tags": ["team-a"],
                    "byok": [
                        "openai": [["apiKey": "sk-byok-openai"]],
                        "bedrock": [[
                            "accessKeyId": "AKIAEXAMPLE", "secretAccessKey": "bedrock-secret", "region": "us-east-1"
                        ]]
                    ]
                ]
            ]
        ]
        let expected: JSONValue = [
            "stateParts": [["type": "text", "text": "hello"]],
            "fields": [:],
            "providerOptions": [
                "openai": ["reasoningEffort": "low"],
                "gateway": [
                    "tags": ["team-a"],
                    "byok": [
                        "openai": [["apiKey": "[redacted]"]],
                        "bedrock": [[
                            "accessKeyId": "[redacted]", "secretAccessKey": "[redacted]", "region": "[redacted]"
                        ]]
                    ]
                ]
            ]
        ]
        #expect(gatewayRedactRequestTelemetry(body) == expected)
        let wire = String(decoding: try encodeJSONBody(body), as: UTF8.self)
        #expect(wire.contains("sk-byok-openai"))
        #expect(wire.contains("bedrock-secret"))
    }

    @Test func telemetryCopyLeavesTheSerializedRequestIntact() throws {
        let body: JSONValue = [
            "prompt": [["role": "user", "content": [["type": "text", "text": "hi"]]]],
            "providerOptions": ["gateway": ["byok": ["openai": [["apiKey": "secret"]]]]]
        ]
        let wire = try encodeJSONBody(body)
        _ = gatewayRedactRequestTelemetry(body)
        #expect(try encodeJSONBody(body) == wire)
    }

    @Test func redactsOnlyTheNestedBatchCredentials() throws {
        let body: JSONValue = [
            "requests": [[
                "id": "request-1", "type": "text", "modelId": "openai/gpt-5",
                "options": ["prompt": [], "providerOptions": ["gateway": ["byok": ["openai": [["apiKey": "sk-byok-batch"]]]]]]
            ]]
        ]
        let expected: JSONValue = [
            "requests": [[
                "id": "request-1", "type": "text", "modelId": "openai/gpt-5",
                "options": ["prompt": [], "providerOptions": ["gateway": ["byok": ["openai": [["apiKey": "[redacted]"]]]]]]
            ]]
        ]
        #expect(gatewayRedactRequestTelemetry(body) == expected)
        #expect(String(decoding: try encodeJSONBody(body), as: UTF8.self).contains("sk-byok-batch"))
    }

    @Test func preservesBodiesWithoutBYOKCredentials() {
        let withoutByok: JSONValue = ["prompt": [], "providerOptions": ["gateway": ["tags": ["team-a"]]]]
        let withoutProviderOptions: JSONValue = ["prompt": []]
        #expect(gatewayRedactRequestTelemetry(withoutByok) == withoutByok)
        #expect(gatewayRedactRequestTelemetry(withoutProviderOptions) == withoutProviderOptions)
        // Swift has no JS undefined JSON value. Verify its non-record passthrough.
        #expect(gatewayRedactRequestTelemetry(.null) == .null)
    }

    @Test func facadeTelemetryCopiesCredentialsFromRequestOptionsAndErrorCause() async throws {
        let transport = byokErrorTransport()
        let model = try byokGateway(transport).languageModel("openai/gpt-5")
        let observer = GatewayByokTelemetryRecorder()
        var request = byokLanguageRequest
        request.extraBody["providerOptions"] = .object(byokProviderOptions)

        let cause = try await captureGatewayCause {
            _ = try await AI.generateText(
                model: model, request: request, retryPolicy: .none,
                telemetry: .init(integrations: [observer])
            )
        }

        let redactedOptions: JSONValue = ["gateway": ["byok": ["openai": [["apiKey": "[redacted]"]]]]]
        let telemetryBody = try #require(await observer.errorBodies.first)
        #expect(telemetryBody["providerOptions"] == redactedOptions)
        let input = try #require(await observer.startInputs.first)
        #expect(input["providerOptions"] == redactedOptions)
        #expect(input["extraBody"]?["providerOptions"] == redactedOptions)
        #expect(cause.requestBody?["providerOptions"] == .object(byokProviderOptions))
        #expect(try await byokWireBody(transport, path: "/language-model")["providerOptions"] == .object(byokProviderOptions))
    }
}

private actor GatewayByokTelemetryRecorder: Telemetry.Integration {
    private(set) var startInputs: [JSONValue] = []
    private(set) var errorBodies: [JSONValue] = []

    func record(_ event: Telemetry.Event) {
        if event.kind == .start, let input = event.input { startInputs.append(input) }
    }

    func executeLanguageModelCall<Output: Sendable>(
        _ context: Telemetry.LanguageModelCallContext<Output>
    ) async throws -> Output {
        do {
            return try await context.execute()
        } catch let error as AIError {
            if case let .gateway(error) = error, let body = error.cause?.requestBody {
                errorBodies.append(body)
            }
            throw error
        }
    }
}

private let byokSecret = "sk-byok-telemetry-secret"
private let byokProviderOptions: [String: JSONValue] = [
    "gateway": ["byok": ["openai": [["apiKey": .string(byokSecret)]]]]
]
private let byokLanguageRequest = LanguageModelRequest(messages: [.user("Hello")], providerOptions: byokProviderOptions)
private let byokPrompt: JSONValue = [["role": "user", "content": [["type": "text", "text": "Hello"]]]]
private let byokLanguageBody: JSONValue = ["prompt": byokPrompt, "providerOptions": .object(byokProviderOptions)]
private let byokStreamBody: JSONValue = [
    "prompt": byokPrompt, "includeRawChunks": false, "providerOptions": .object(byokProviderOptions)
]

private func byokErrorTransport() -> RecordingTransport {
    RecordingTransport(response: AIHTTPResponse(
        statusCode: 500, headers: ["content-type": "application/json"],
        body: Data(#"{"error":{"message":"bad request"}}"#.utf8)
    ))
}

private func byokGateway(_ transport: RecordingTransport) throws -> GatewayProvider {
    try GatewayProvider(configuration: .init(apiKey: "test-token", baseURL: "https://api.test.com", transport: transport))
}

private func byokWireBody(_ transport: RecordingTransport, path: String) async throws -> JSONValue {
    let requests = await transport.requests()
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.url.absoluteString == "https://api.test.com" + path)
    return try JSONDecoder().decode(JSONValue.self, from: #require(request.body))
}

private func expectByokTelemetryView(_ body: JSONValue, redact: AITelemetryRedactor) throws {
    #expect(String(decoding: try encodeJSONBody(body), as: UTF8.self).contains(byokSecret))
    let telemetryView = String(decoding: try encodeJSONBody(redact(body)), as: UTF8.self)
    #expect(!telemetryView.contains(byokSecret))
    #expect(telemetryView.contains("[redacted]"))
}

private func captureGatewayCause(_ call: () async throws -> Void) async throws -> AIAPICallError {
    var gatewayError: GatewayError?
    do {
        try await call()
    } catch let error as GatewayError {
        gatewayError = error
    } catch let error as AIError {
        guard case let .gateway(cause) = error else { throw error }
        gatewayError = cause
    }
    let cause = try #require(gatewayError?.cause)
    #expect(cause.statusCode == 500)
    return cause
}
