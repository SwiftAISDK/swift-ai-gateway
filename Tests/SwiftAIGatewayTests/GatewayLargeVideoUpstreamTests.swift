import Foundation
import SwiftAIProvider
import SwiftAITransport
import Testing
import SwiftAIGateway

// Translates the large result event in @ai-sdk/gateway 4.0.157's
// gateway-video-model.test.ts: 65 one-MiB chunks inside one base64 SSE event.
@Test func gatewayVideoReadsAResultLargerThanTheDefaultEventLimit() async throws {
    let chunks = GatewayLargeVideoFixture()
    let provider = try GatewayProvider(configuration: .init(
        apiKey: "test-token", baseURL: "https://api.test.com",
        transport: GatewayLargeVideoTransport(chunks: chunks)
    ))
    let model = try provider.videoModel("google/veo-3.0-generate-001")
    let result = try await model.generateVideo(.init(prompt: "Test prompt", count: 1))

    #expect(result.base64Videos.count == 1)
    #expect(result.rawValue["videos"]?[0]?["type"] == "base64")
    #expect(result.base64Videos.first?.utf8.count == 65 * 1024 * 1024)
    #expect(result.mediaType == "video/mp4")
    #expect(await chunks.readCount == 67)
}

@Test func gatewayBufferedVideoKeepsJSONCompatibilityWithSendOnlyTransports() async throws {
    let provider = try GatewayProvider(configuration: .init(
        apiKey: "test-token", baseURL: "https://api.test.com",
        transport: GatewayBufferedVideoTransport()
    ))
    let model = try provider.videoModel("google/veo-3.0-generate-001")
    let result = try await model.generateVideo(.init(prompt: "Test prompt", count: 1))

    #expect(result.urls == ["https://example.com/video.mp4"])
}

private actor GatewayLargeVideoFixture {
    private let payload = Data(repeating: 65, count: 1024 * 1024)
    private(set) var readCount = 0

    func next() -> Data? {
        defer { readCount += 1 }
        return switch readCount {
        case 0:
            Data(#"data: {"type":"result","videos":[{"type":"base64","mediaType":"video/mp4","data":""#.utf8)
        case 1...65:
            payload
        case 66:
            Data("\"}]}\n\n".utf8)
        default:
            nil
        }
    }
}

private struct GatewayLargeVideoTransport: AIStreamingTransport {
    let chunks: GatewayLargeVideoFixture

    func send(_ request: AIHTTPRequest) async throws -> AIHTTPResponse {
        throw AIError.invalidResponse(provider: "gateway", message: "Expected a streaming video request.")
    }

    func stream(_ request: AIHTTPRequest) async throws -> AIHTTPStreamResponse {
        #expect(request.url.absoluteString == "https://api.test.com/video-model")
        #expect(request.headers["accept"] == "text/event-stream")
        #expect(request.headers["ai-model-id"] == "google/veo-3.0-generate-001")
        return AIHTTPStreamResponse(
            statusCode: 200, headers: ["content-type": "text/event-stream"],
            body: AsyncThrowingStream(unfolding: { await chunks.next() })
        )
    }
}

private struct GatewayBufferedVideoTransport: AITransport {
    func send(_ request: AIHTTPRequest) async throws -> AIHTTPResponse {
        jsonResponse(#"{"videos":[{"url":"https://example.com/video.mp4"}]}"#)
    }
}
