import Foundation
import SwiftAIProvider
import SwiftAITransport
import SwiftAIProviderUtilities
import SwiftAI


public final class GatewayEmbeddingModel: EmbeddingModel, AITelemetryRedactingModel, @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    public var maxEmbeddingsPerCall: Int? { 2_048 }
    private let config: GatewayModelConfiguration

    init(modelID: String, config: GatewayModelConfiguration) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
    }

    public func embed(_ request: EmbeddingRequest) async throws -> EmbeddingResult {
        var body: [String: JSONValue] = ["values": .array(request.values)]
        if let dimensions = request.dimensions { body["dimensions"] = .number(Double(dimensions)) }
        if !request.providerOptions.isEmpty { body["providerOptions"] = .object(request.providerOptions) }
        body.merge(request.extraBody) { _, new in new }
        let response = try await config.sendJSONResponse(path: "/embedding-model", modelID: modelID, body: .object(body), headers: request.headers.mergingHeaders([
            "ai-embedding-model-specification-version": "4",
            "ai-model-id": modelID
        ]), abortSignal: request.abortSignal)
        let raw = response.json
        guard let embeddings = raw["embeddings"]?.arrayValue?.map({ item in item.arrayValue?.compactMap(\.doubleValue) ?? [] }) else {
            throw AIError.invalidResponse(provider: providerID, message: "No embeddings found in Gateway response.")
        }
        return EmbeddingResult(
            embeddings: embeddings,
            usage: gatewayEmbeddingUsage(from: raw),
            rawValue: raw,
            warnings: gatewayWarnings(from: raw["warnings"]),
            providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]),
            requestMetadata: AIRequestMetadata(body: .object(body), headers: request.headers),
            responseMetadata: aiResponseMetadata(from: raw, response: response.response, modelID: modelID)
        )
    }
}

func gatewayEmbeddingUsage(from raw: JSONValue) -> TokenUsage? {
    if let tokens = raw["usage"]?["tokens"]?.intValue {
        return TokenUsage(totalTokens: tokens)
    }
    return tokenUsage(from: raw)
}

public final class GatewayImageModel: ImageModel, AITelemetryRedactingModel, @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    /// Upstream `Number.MAX_SAFE_INTEGER`: Gateway receives the full count.
    public var maxImagesPerCall: Int { Int.max }
    private let config: GatewayModelConfiguration

    init(modelID: String, config: GatewayModelConfiguration) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
    }

    public func generateImage(_ request: ImageGenerationRequest) async throws -> ImageGenerationResult {
        // Upstream `generateImage` always calls the model with `n` (default 1)
        // and `providerOptions` (default `{}`), and the Gateway adapter forwards
        // both. Empty strings are omitted like upstream's truthiness checks.
        var body: [String: JSONValue] = [
            "prompt": .string(request.prompt),
            "n": .number(Double(request.count ?? 1))
        ]
        if let size = request.size, !size.isEmpty { body["size"] = .string(size) }
        if let aspectRatio = request.aspectRatio, !aspectRatio.isEmpty { body["aspectRatio"] = .string(aspectRatio) }
        if let seed = request.seed { body["seed"] = .number(Double(seed)) }
        var providerOptions: [String: JSONValue]? = request.providerOptions
        if var gateway = request.providerOptions["gateway"]?.objectValue,
           gateway["experimental_streamingImageDecoding"] != nil {
            // Client-only option: strip it, drop an emptied gateway object and
            // omit providerOptions entirely when nothing else remains.
            gateway.removeValue(forKey: "experimental_streamingImageDecoding")
            providerOptions?["gateway"] = gateway.isEmpty ? nil : .object(gateway)
            if providerOptions?.isEmpty == true { providerOptions = nil }
        }
        if let providerOptions { body["providerOptions"] = .object(providerOptions) }
        body.merge(request.extraBody) { _, new in new }
        if !request.files.isEmpty {
            body["files"] = .array(request.files.map(gatewayImageFile))
        }
        if let mask = request.mask {
            body["mask"] = gatewayImageFile(mask)
        }
        let response = try await config.sendJSONResponse(path: "/image-model", modelID: modelID, body: .object(body), headers: request.headers.mergingHeaders([
            "ai-image-model-specification-version": "4",
            "ai-model-id": modelID
        ]), abortSignal: request.abortSignal)
        let raw = response.json
        let images = raw["images"]?.arrayValue ?? raw["data"]?.arrayValue ?? []
        var result = ImageGenerationResult(
            urls: images.compactMap { $0["url"]?.stringValue },
            base64Images: images.compactMap { $0["data"]?.stringValue ?? $0.stringValue ?? $0["b64_json"]?.stringValue },
            rawValue: raw,
            warnings: gatewayWarnings(from: raw["warnings"]) + (request.providerOptions["gateway"]?["experimental_streamingImageDecoding"] == true ? [AIWarning(type: "unsupported", feature: "gateway.experimental_streamingImageDecoding", message: "Native image results retain buffered base64 strings; incremental binary image decoding is not supported.")] : []),
            usage: gatewayImageUsage(raw["usage"]),
            providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]),
            requestMetadata: imageGenerationRequestMetadata(request, body: .object(body)),
            responseMetadata: aiResponseMetadata(from: raw, response: response.response, modelID: modelID),
            isRetryable: raw["isRetryable"]?.boolValue
        )
        if let mediaTypes = raw["mediaTypes"]?.arrayValue {
            guard mediaTypes.allSatisfy({ $0 == .null || $0.stringValue != nil }) else {
                throw AIError.invalidResponse(provider: providerID, message: "Invalid Gateway image media types.")
            }
            result.mediaTypes = mediaTypes.map(\.stringValue)
        }
        return result
    }
}

/// Upstream returns usage only when the response carries a usage object,
/// mapping each nullish count to undefined.
func gatewayImageUsage(_ value: JSONValue?) -> TokenUsage? {
    guard let usage = value?.objectValue else { return nil }
    return TokenUsage(
        inputTokens: usage["inputTokens"]?.intValue,
        outputTokens: usage["outputTokens"]?.intValue,
        totalTokens: usage["totalTokens"]?.intValue
    )
}

func gatewayImageFile(_ file: ImageInputFile) -> JSONValue {
    if let url = file.url {
        return .object([
            "type": .string("url"),
            "url": .string(url)
        ])
    }
    return .object([
        "type": .string("file"),
        "mediaType": .string(file.mediaType ?? "application/octet-stream"),
        "data": .string((file.data ?? Data()).base64EncodedString())
    ])
}

public final class GatewayVideoModel: AsyncVideoModel, AITelemetryRedactingModel, @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    public let maxVideosPerCall = Int.max
    public let supportsVideoGenerationWebhooks = true
    private let config: GatewayModelConfiguration

    init(modelID: String, config: GatewayModelConfiguration) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
    }

    public func generateVideo(_ request: VideoGenerationRequest) async throws -> VideoGenerationResult {
        let body = JSONValue.object(gatewayVideoBody(request))
        let httpRequest = try config.request(path: "/video-model", modelID: modelID, body: body, headers: request.headers.mergingHeaders([
            "ai-video-model-specification-version": "4",
            "ai-model-id": modelID,
            "accept": "text/event-stream"
        ]), abortSignal: request.abortSignal)
        let (raw, response) = try await videoResponse(for: httpRequest, requestBody: body)
        if raw["type"]?.stringValue == "error" {
            let errorBody = JSONValue.object([
                "error": .object([
                    "message": raw["message"] ?? .string("Gateway request failed"),
                    "type": raw["errorType"] ?? .string("internal_server_error"),
                    "param": raw["param"] ?? .null
                ])
            ])
            throw gatewayAPICallError(
                provider: providerID,
                statusCode: raw["statusCode"]?.intValue ?? response.statusCode,
                body: String(data: try encodeJSONBody(errorBody), encoding: .utf8) ?? raw["message"]?.stringValue ?? String(describing: raw),
                headers: response.headers,
                requestBody: body,
                requestURL: httpRequest.url
            )
        }
        let videos = raw["videos"]?.arrayValue ?? raw["data"]?.arrayValue ?? []
        return VideoGenerationResult(
            urls: videos.compactMap { $0["url"]?.stringValue ?? $0.stringValue },
            base64Videos: videos.compactMap { $0["base64"]?.stringValue ?? $0["data"]?.stringValue },
            operationID: raw["id"]?.stringValue,
            mediaType: videos.first?["mediaType"]?.stringValue,
            rawValue: raw,
            warnings: gatewayWarnings(from: raw["warnings"]),
            providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]),
            requestMetadata: videoGenerationRequestMetadata(request, body: body),
            responseMetadata: aiResponseMetadata(from: raw, response: response, modelID: modelID),
            uploadedVideos: videos.compactMap { $0["type"] == "uploaded" ? $0["mediaType"]?.stringValue.map(UploadedVideo.init) : nil }
        )
    }

    private func videoResponse(
        for request: AIHTTPRequest,
        requestBody: JSONValue
    ) async throws -> (JSONValue, AIHTTPResponse) {
        let transport = config.transport
        let response: AIHTTPResponse
        if let streamingTransport = transport as? any AIStreamingTransport {
            let stream = try await streamingTransport.stream(request)
            if (200..<300).contains(stream.statusCode),
               stream.headerValue("content-type")?.lowercased().hasPrefix("text/event-stream") == true {
                defer { stream.cancelBody() }
                guard stream.bodyAvailable else {
                    throw AIError.invalidResponse(provider: providerID, message: "SSE response body is empty.")
                }
                for try await event in serverSentEvents(from: stream.body, maxEventSize: gatewayVideoMaxEventSize)
                    where event.data != "[DONE]" {
                    return (try decodeJSONBody(Data(event.data.utf8)), httpResponseHead(from: stream, request: request))
                }
                throw AIError.invalidResponse(provider: providerID, message: "SSE stream ended without a data event.")
            }
            response = try await bufferedHTTPResponse(from: stream, request: request)
        } else {
            response = try await transport.send(request)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw gatewayAPICallError(
                provider: providerID, response: response, authMethod: config.authMethod,
                requestBody: requestBody, requestURL: request.url
            )
        }
        // Retain buffered JSON and SSE for transports that only implement send.
        var parser = ServerSentEventParser(maxEventSize: gatewayVideoMaxEventSize)
        let events = try parser.append(response.body)
        if let event = events.first(where: { $0.data != "[DONE]" }) {
            return (try decodeJSONBody(Data(event.data.utf8)), response)
        }
        return (try response.jsonValue(), response)
    }

    public func handleVideoGenerationWebhookOption(
        _ factory: @escaping VideoGenerationWebhookFactory
    ) async throws -> VideoGenerationWebhookRegistration {
        try await factory()
    }

    public func startVideoGeneration(
        _ operationRequest: VideoGenerationOperationStartRequest
    ) async throws -> VideoGenerationOperationStartResult {
        let request = operationRequest.request
        var body = gatewayVideoBody(request)
        if let webhookURL = operationRequest.webhookURL, !webhookURL.isEmpty {
            body["callbackUrl"] = .string(webhookURL)
        }
        let response = try await config.sendJSONResponse(
            path: "/video-model/start",
            modelID: modelID,
            body: .object(body),
            headers: request.headers.mergingHeaders(gatewayVideoModelHeaders(modelID: modelID)),
            abortSignal: request.abortSignal
        )
        guard let operation = response.json["operation"] else {
            throw AIError.invalidResponse(provider: providerID, message: "Gateway video start response is missing operation.")
        }
        return VideoGenerationOperationStartResult(
            operation: operation,
            warnings: gatewayWarnings(from: response.json["warnings"]),
            providerMetadata: gatewayProviderMetadata(response.json["providerMetadata"]),
            responseMetadata: aiResponseMetadata(from: response.json, response: response.response, modelID: modelID)
        )
    }

    public func videoGenerationStatus(
        _ operationRequest: VideoGenerationOperationStatusRequest
    ) async throws -> VideoGenerationOperationStatusResult {
        let response = try await config.sendJSONResponse(
            path: "/video-model/status",
            modelID: modelID,
            body: .object(["operation": operationRequest.operation]),
            headers: operationRequest.headers.mergingHeaders(gatewayVideoModelHeaders(modelID: modelID)),
            abortSignal: operationRequest.abortSignal
        )
        let raw = response.json
        let providerMetadata = gatewayProviderMetadata(raw["providerMetadata"])
        let responseMetadata = aiResponseMetadata(from: raw, response: response.response, modelID: modelID)
        switch raw["status"]?.stringValue {
        case "pending":
            return .pending(
                warnings: gatewayWarnings(from: raw["warnings"]),
                providerMetadata: providerMetadata,
                responseMetadata: responseMetadata
            )
        case "completed":
            let videos = raw["videos"]?.arrayValue ?? []
            return .completed(VideoGenerationResult(
                urls: videos.compactMap { item in
                    item["type"]?.stringValue == "url" ? item["url"]?.stringValue : nil
                },
                base64Videos: videos.compactMap { item in
                    item["type"]?.stringValue == "base64" ? item["data"]?.stringValue : nil
                },
                operationID: operationRequest.operation["gatewayJobId"]?.stringValue,
                mediaType: videos.first?["mediaType"]?.stringValue,
                rawValue: raw,
                warnings: gatewayWarnings(from: raw["warnings"]),
                providerMetadata: providerMetadata,
                responseMetadata: responseMetadata,
                uploadedVideos: videos.compactMap { $0["type"] == "uploaded" ? $0["mediaType"]?.stringValue.map(UploadedVideo.init) : nil }
            ))
        case "error":
            return .failed(
                message: raw["error"]?.stringValue ?? "Gateway video generation failed.",
                providerMetadata: providerMetadata,
                responseMetadata: responseMetadata
            )
        case "cancelled":
            return .failed(
                message: "Video generation was cancelled.",
                providerMetadata: providerMetadata,
                responseMetadata: responseMetadata
            )
        default:
            throw AIError.invalidResponse(provider: providerID, message: "Gateway video status response has an invalid status.")
        }
    }
}

// A single Gateway result can contain several base64-encoded videos.
private let gatewayVideoMaxEventSize = 512 * 1024 * 1024

private func gatewayVideoBody(_ request: VideoGenerationRequest) -> [String: JSONValue] {
    // Upstream `generateVideo` always passes `n` (default 1) and
    // `providerOptions` (default `{}`); the Gateway adapter omits falsy
    // aspectRatio/resolution/duration/fps values and only a nil seed.
    var body: [String: JSONValue] = [
        "prompt": .string(request.prompt),
        "n": .number(Double(request.count ?? 1))
    ]
    if let aspectRatio = request.aspectRatio, !aspectRatio.isEmpty { body["aspectRatio"] = .string(aspectRatio) }
    if let resolution = request.resolution, !resolution.isEmpty { body["resolution"] = .string(resolution) }
    if let durationSeconds = request.durationSeconds, durationSeconds != 0 { body["duration"] = .number(durationSeconds) }
    if let fps = request.fps, fps != 0 { body["fps"] = .number(fps) }
    if let seed = request.seed { body["seed"] = .number(Double(seed)) }
    if let generateAudio = request.generateAudio { body["generateAudio"] = .bool(generateAudio) }
    body["providerOptions"] = .object(request.providerOptions)
    if let image = request.image { body["image"] = gatewayVideoFile(image) }
    if !request.frameImages.isEmpty {
        body["frameImages"] = .array(request.frameImages.map(gatewayVideoFrameImage))
    }
    if !request.inputReferences.isEmpty {
        body["inputReferences"] = .array(request.inputReferences.map(gatewayVideoFile))
    }
    body.merge(request.extraBody) { _, new in new }
    return body
}

private func gatewayVideoModelHeaders(modelID: String) -> [String: String] {
    [
        "ai-video-model-specification-version": "4",
        "ai-model-id": modelID
    ]
}

func gatewayVideoFile(_ file: ImageInputFile) -> JSONValue {
    gatewayImageFile(file)
}

private func gatewayVideoFrameImage(_ frameImage: VideoFrameImage) -> JSONValue {
    .object([
        "frameType": .string(frameImage.frameType.rawValue),
        "image": gatewayVideoFile(frameImage.image)
    ])
}

public final class GatewayRerankingModel: RerankingModel, AITelemetryRedactingModel, @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    private let config: GatewayModelConfiguration

    init(modelID: String, config: GatewayModelConfiguration) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
    }

    public func rerank(_ request: RerankingRequest) async throws -> RerankingResult {
        var body: [String: JSONValue] = [
            "query": .string(request.query),
            "documents": .array(request.documents)
        ]
        if let topK = request.topK { body["topN"] = .number(Double(topK)) }
        if !request.providerOptions.isEmpty { body["providerOptions"] = .object(request.providerOptions) }
        body.merge(request.extraBody) { _, new in new }
        let response = try await config.sendJSONResponse(path: "/reranking-model", modelID: modelID, body: .object(body), headers: request.headers.mergingHeaders([
            "ai-reranking-model-specification-version": "4",
            "ai-model-id": modelID
        ]), abortSignal: request.abortSignal)
        let raw = response.json
        let ranking = raw["ranking"]?.arrayValue ?? raw["results"]?.arrayValue ?? []
        return RerankingResult(results: ranking.compactMap { item in
            guard let index = item["index"]?.intValue,
                  let score = item["relevanceScore"]?.doubleValue ?? item["relevance_score"]?.doubleValue ?? item["score"]?.doubleValue else {
                return nil
            }
            return RerankedDocument(index: index, score: score)
        }, rawValue: raw, warnings: gatewayWarnings(from: raw["warnings"]), providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]), requestMetadata: AIRequestMetadata(body: .object(body), headers: request.headers), responseMetadata: aiResponseMetadata(from: raw, response: response.response, modelID: modelID))
    }
}

public final class GatewaySpeechModel: StreamingSpeechModel, AITelemetryRedactingModel, @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    let config: GatewayModelConfiguration

    let webSocketTransport: any AIDuplexWebSocketTransport

    init(modelID: String, config: GatewayModelConfiguration, webSocketTransport: any AIDuplexWebSocketTransport = URLSessionDuplexWebSocketTransport.shared) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
        self.webSocketTransport = webSocketTransport
    }

    public func speak(_ request: SpeechRequest) async throws -> SpeechResult {
        // Upstream omits falsy (empty) strings and only a nil speed.
        var body: [String: JSONValue] = ["text": .string(request.text)]
        if let voice = request.voice, !voice.isEmpty { body["voice"] = .string(voice) }
        if let format = request.format, !format.isEmpty { body["outputFormat"] = .string(format) }
        if let instructions = request.instructions, !instructions.isEmpty { body["instructions"] = .string(instructions) }
        if let speed = request.speed { body["speed"] = .number(speed) }
        if let language = request.language, !language.isEmpty { body["language"] = .string(language) }
        if !request.providerOptions.isEmpty { body["providerOptions"] = .object(request.providerOptions) }
        body.merge(request.extraBody) { _, new in new }
        let response = try await config.sendJSONResponse(path: "/speech-model", modelID: modelID, body: .object(body), headers: request.headers.mergingHeaders([
            "ai-speech-model-specification-version": "4",
            "ai-model-id": modelID
        ]), abortSignal: request.abortSignal)
        let raw = response.json
        guard let audio = raw["audio"]?.stringValue, let data = Data(base64Encoded: audio) else {
            throw AIError.invalidResponse(provider: providerID, message: "No base64 audio found in Gateway speech response.")
        }
        return SpeechResult(
            audio: data,
            warnings: gatewayWarnings(from: raw["warnings"]),
            providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]),
            requestMetadata: AIRequestMetadata(body: .object(body), headers: request.headers),
            responseMetadata: aiResponseMetadata(from: raw, response: response.response, modelID: modelID),
            usage: raw["usage"]?.objectValue
        )
    }
}

public final class GatewayTranscriptionModel:
    TranscriptionModel,
    StreamingTranscriptionModel,
    AITelemetryRedactingModel,
    @unchecked Sendable {
    public let providerID: String
    public let modelID: String
    public var telemetryRedactor: AITelemetryRedactor? { gatewayRedactRequestTelemetry }
    let config: GatewayModelConfiguration
    let webSocketTransport: any AIDuplexWebSocketTransport

    init(
        modelID: String,
        config: GatewayModelConfiguration,
        webSocketTransport: any AIDuplexWebSocketTransport = URLSessionDuplexWebSocketTransport.shared
    ) {
        self.providerID = config.providerID
        self.modelID = modelID
        self.config = config
        self.webSocketTransport = webSocketTransport
    }

    public func transcribe(_ request: AudioTranscriptionRequest) async throws -> TranscriptionResult {
        var body: [String: JSONValue] = [
            "audio": .string(request.audio.base64EncodedString()),
            "mediaType": .string(request.mimeType)
        ]
        if !request.providerOptions.isEmpty { body["providerOptions"] = .object(request.providerOptions) }
        body.merge(request.extraBody) { _, new in new }
        let response = try await config.sendJSONResponse(path: "/transcription-model", modelID: modelID, body: .object(body), headers: request.headers.mergingHeaders([
            "ai-transcription-model-specification-version": "4",
            "ai-model-id": modelID
        ]), abortSignal: request.abortSignal)
        let raw = response.json
        guard let text = raw["text"]?.stringValue else {
            throw AIError.invalidResponse(provider: providerID, message: "No text found in Gateway transcription response.")
        }
        let segments = gatewayTranscriptionTimings(raw["segments"])
        var warnings = gatewayWarnings(from: raw["warnings"])
        if request.timestampGranularities?.isEmpty == false { warnings.append(.init(type: "unsupported", feature: "timestampGranularities", message: "The AI Gateway adapter does not forward the shared timestampGranularities option.")) }
        if (modelID.hasPrefix("xai/") || modelID.hasPrefix("spacexai/")),
           (request.providerOptions["xai"]?["diarize"]?.boolValue == true || request.providerOptions["spacexai"]?["diarize"]?.boolValue == true),
           !gatewayContainsSpeaker(raw) {
            warnings.append(AIWarning(type: "unsupported", feature: "providerOptions.xai.diarize", message: "AI Gateway does not currently expose xAI speaker diarization metadata."))
        }
        return TranscriptionResult(
            text: text,
            rawValue: raw,
            segments: segments,
            language: raw["language"]?.stringValue,
            // Upstream reports only the response's durationInSeconds; it never
            // derives a duration from segment timings.
            durationInSeconds: raw["durationInSeconds"]?.doubleValue,
            warnings: warnings,
            providerMetadata: gatewayProviderMetadata(raw["providerMetadata"] ?? raw["provider_metadata"]),
            requestMetadata: AIRequestMetadata(body: .object(body), headers: request.headers),
            responseMetadata: aiResponseMetadata(from: raw, response: response.response, modelID: modelID),
            usage: raw["usage"]?.objectValue,
            words: raw["words"]?.arrayValue.map { gatewayTranscriptionTimings(.array($0)) }
        )
    }
}

private func gatewayTranscriptionTimings(_ items: JSONValue?) -> [TranscriptionSegment] {
    (items?.arrayValue ?? []).compactMap { item in
        guard let text = item["text"]?.stringValue else { return nil }
        let start = item["startSecond"]?.doubleValue ?? item["start"]?.doubleValue ?? 0
        let end = item["endSecond"]?.doubleValue ?? item["end"]?.doubleValue ?? start
        return .init(text: text, startSecond: start, endSecond: end)
    }
}

private func gatewayWarnings(from value: JSONValue?) -> [AIWarning] {
    value?.arrayValue?.map { warning in
        AIWarning(
            type: warning["type"]?.stringValue ?? "other",
            feature: warning["feature"]?.stringValue,
            setting: warning["setting"]?.stringValue,
            message: warning["message"]?.stringValue ?? warning["details"]?.stringValue
        )
    } ?? []
}

private func gatewayContainsSpeaker(_ value: JSONValue) -> Bool {
    if let array = value.arrayValue { return array.contains(where: gatewayContainsSpeaker) }
    guard let object = value.objectValue else { return false }
    return object.contains { key, nested in
        (key == "speaker" && nested != .null) || gatewayContainsSpeaker(nested)
    }
}
