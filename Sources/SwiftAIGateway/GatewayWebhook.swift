import CryptoKit
import Foundation
import SwiftAIProvider

public struct GatewayWebhookVerificationError: Error, Equatable, Sendable {
    public let name = "GatewayWebhookVerificationError"
    public let type = "webhook_verification_error"
    public let isRetryable = false
    public let message: String
    public let statusCode: Int
    public let cause: AIError?

    public init(message: String = "Webhook verification failed", statusCode: Int = 401, cause: AIError? = nil) {
        self.message = message
        self.statusCode = statusCode
        self.cause = cause
    }
}

/// Retains unknown event types, nullable fields and additional job metadata.
public struct GatewayWebhookEvent: Sendable, Equatable {
    public let payload: JSONValue
    public var type: String? { payload["type"]?.stringValue }
    public var createdAt: String? { payload["createdAt"]?.stringValue }
    public var data: JSONValue? { payload["data"] }
    public var jobID: String? { data?["jobId"]?.stringValue }
    public var status: String? { data?["status"]?.stringValue }
    public var modelID: String? { data?["modelId"]?.stringValue }
    public var error: JSONValue? { data?["error"] }
}

/// Authenticate the original bytes, including any whitespace, before parsing JSON.
public func verifyGatewayWebhook(headers: [String: String], body: Data, secret: String,
                                 maxAgeSeconds: Double = 300, maxBodyBytes: Int = 65_536,
                                 now: Date = Date()) throws -> GatewayWebhookEvent {
    let signature = try GatewayWebhookSignature(headers: headers, secret: secret, maxAgeSeconds: maxAgeSeconds, maxBodyBytes: maxBodyBytes)
    return try signature.verify(body, now: now)
}

/// Read the request once and stop as soon as a chunk exceeds the remaining budget.
public func verifyGatewayWebhook<Body: AsyncSequence>(headers: [String: String], body: Body, secret: String,
                                                       maxAgeSeconds: Double = 300, maxBodyBytes: Int = 65_536,
                                                       now: Date = Date()) async throws -> GatewayWebhookEvent where Body.Element == Data {
    let signature = try GatewayWebhookSignature(headers: headers, secret: secret, maxAgeSeconds: maxAgeSeconds, maxBodyBytes: maxBodyBytes)
    var bytes = Data()
    for try await chunk in body {
        guard chunk.count <= maxBodyBytes - bytes.count else { throw signature.tooLarge }
        bytes.append(chunk)
    }
    return try signature.verify(bytes, now: now)
}

private struct GatewayWebhookSignature {
    let timestamp: String
    let digests: [Data]
    let secret: SymmetricKey
    let maxAgeSeconds: Double
    let maxBodyBytes: Int

    var tooLarge: GatewayWebhookVerificationError {
        .init(message: "Webhook request body exceeds maximum size of \(maxBodyBytes) bytes.", statusCode: 413)
    }

    init(headers: [String: String], secret: String, maxAgeSeconds: Double, maxBodyBytes: Int) throws {
        guard maxAgeSeconds >= 0 else {
            throw AIError.invalidArgument(argument: "maxAgeSeconds", message: "maxAgeSeconds must be a non-negative number.")
        }
        guard maxBodyBytes > 0 else {
            throw AIError.invalidArgument(argument: "maxBodyBytes", message: "maxBodyBytes must be a positive finite number.")
        }
        guard !secret.isEmpty else { throw GatewayWebhookVerificationError(message: "Webhook signing secret must be a non-empty string.") }
        let name = "x-ai-gateway-signature"
        let signatures = headers.filter { $0.key.lowercased() == name }.values.joined(separator: ",")
        let whitespace = CharacterSet.whitespacesAndNewlines
        guard !signatures.trimmingCharacters(in: whitespace).isEmpty else {
            throw GatewayWebhookVerificationError(message: "Missing \(name) header.")
        }
        let invalid = GatewayWebhookVerificationError(message: "Invalid \(name) header format.")
        var timestamp: String?
        var digests: [Data] = []
        for field in signatures.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw invalid }
            let key = parts[0].trimmingCharacters(in: whitespace)
            let value = parts[1].trimmingCharacters(in: whitespace)
            guard !key.isEmpty else { throw invalid }
            if key == "t" {
                guard timestamp == nil, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let seconds = UInt64(value), seconds <= 9_007_199_254_740_991 else { throw invalid }
                timestamp = value
            } else if key == "v1", value.utf8.count == 64, value.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                let digits = Array(value.utf8)
                let bytes = stride(from: 0, to: 64, by: 2).compactMap { index in
                    UInt8(String(decoding: digits[index..<(index + 2)], as: UTF8.self), radix: 16)
                }
                if bytes.count == 32 { digests.append(Data(bytes)) }
            }
        }
        guard let timestamp, !digests.isEmpty else { throw invalid }
        self.timestamp = timestamp
        self.digests = digests
        self.secret = SymmetricKey(data: Data(secret.utf8))
        self.maxAgeSeconds = maxAgeSeconds
        self.maxBodyBytes = maxBodyBytes
        for (key, value) in headers where key.lowercased() == "content-length" {
            let length = value.trimmingCharacters(in: whitespace)
            if !length.isEmpty && length.utf8.allSatisfy({ (48...57).contains($0) }) && (Int(length) ?? Int.max) > maxBodyBytes {
                throw tooLarge
            }
        }
    }

    func verify(_ bytes: Data, now: Date) throws -> GatewayWebhookEvent {
        guard bytes.count <= maxBodyBytes else { throw tooLarge }
        let signed = Data("\(timestamp).".utf8) + bytes
        guard digests.contains(where: { HMAC<SHA256>.isValidAuthenticationCode($0, authenticating: signed, using: secret) }) else {
            throw GatewayWebhookVerificationError(message: "Invalid webhook signature.")
        }
        guard let seconds = Double(timestamp), abs(now.timeIntervalSince1970 - seconds) <= maxAgeSeconds else {
            throw GatewayWebhookVerificationError(message: "Webhook signature timestamp is outside the allowed tolerance.")
        }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw GatewayWebhookVerificationError(message: "Webhook request body is not valid UTF-8.", statusCode: 400)
        }
        do { return GatewayWebhookEvent(payload: try secureJSONParse(text)) }
        catch { throw GatewayWebhookVerificationError(message: "Webhook request body is not valid JSON.", statusCode: 400) }
    }
}
