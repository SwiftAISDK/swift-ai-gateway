import CryptoKit
import Foundation
import SwiftAIProvider
import Testing
@testable import SwiftAIGateway

private let secret = "whsec_test_signing_secret_1234567890"
private let timestamp = 1_791_324_000
private let now = Date(timeIntervalSince1970: Double(timestamp))
private let header = "x-ai-gateway-signature"
private let sample = Data(#"{"type":"batch.completed","data":{"jobId":"job_1","status":"completed"}}"#.utf8)

private func signed(_ body: Data, at seconds: Int = timestamp, using key: String = secret) -> [String: String] {
    let bytes = Data("\(seconds).".utf8) + body
    let digest = HMAC<SHA256>.authenticationCode(for: bytes, using: SymmetricKey(data: Data(key.utf8)))
    return [header: "t=\(seconds),v1=" + digest.map { String(format: "%02x", $0) }.joined()]
}

@Test func gatewayWebhookVerificationErrorsRetainDefaultsAndCause() {
    let error = GatewayWebhookVerificationError()
    #expect(error.name == "GatewayWebhookVerificationError")
    #expect(error.type == "webhook_verification_error")
    #expect(error.message == "Webhook verification failed")
    #expect(error.statusCode == 401)
    #expect(!error.isRetryable)
    #expect(error.cause == nil)
    let cause = AIError.invalidResponse(provider: "gateway", message: "JSON parse failed")
    let custom = GatewayWebhookVerificationError(message: "Malformed payload", statusCode: 400, cause: cause)
    #expect(custom.message == "Malformed payload")
    #expect(custom.statusCode == 400)
    #expect(custom.cause == cause)
    #expect(!custom.isRetryable)
    #expect(!GatewayWebhookVerificationError(statusCode: 500).isRetryable)
}

@Test func gatewayWebhookPreservesAllJobFields() throws {
    let payloads = [
        #"{"type":"batch.completed","createdAt":"2026-10-06T18:00:00.000Z","data":{"jobId":"job_01JABC","status":"completed","modelId":"anthropic/claude-haiku-4.5","createdAt":1791320400000,"completedAt":1791324000000}}"#,
        #"{"type":"batch.failed","createdAt":"2026-10-06T18:00:00.000Z","data":{"jobId":"job_01JFAIL","status":"failed","modelId":"openai/gpt-5-mini","error":{"message":"Upstream batch expired","code":"batch_expired"}}}"#,
        #"{"type":"batch.cancelled","data":{"jobId":"job_01JCANCEL","status":"cancelled"}}"#,
        #"{"type":"video.generation.completed","data":{"jobId":"job_01M0BR9PFAW07NGK9813RGPJJ2","modelId":"alibaba/wan-v2.6-t2v","status":"completed","createdAt":1787100977641,"completedAt":1787101050089}}"#,
        #"{"type":"image.generation.completed","createdAt":"2026-10-06T18:00:00.000Z","data":{"jobId":"job_future_1","status":"completed"}}"#,
        #"{"type":"batch.failed","data":{"jobId":"job_utf8","status":"failed","error":{"message":"Échec du lot 🚀 — 日本語"}}}"#,
        #"{"type":"batch.failed","createdAt":null,"data":{"jobId":"job_nulls","status":"failed","modelId":null,"createdAt":null,"completedAt":null,"error":null}}"#
    ]
    for payload in payloads {
        let body = Data(payload.utf8)
        let event = try verifyGatewayWebhook(headers: signed(body), body: body, secret: secret, now: now)
        #expect(event.payload == (try secureJSONParse(payload)))
        #expect(event.type == event.payload["type"]?.stringValue)
        #expect(event.jobID == event.payload["data"]?["jobId"]?.stringValue)
    }
}

@Test func gatewayWebhookSignatureRotation() throws {
    let body = Data(#"{"type":"batch.completed","data":{"jobId":"job_rot","status":"completed"}}"#.utf8)
    let valid = try #require(signed(body)[header]?.components(separatedBy: "v1=").last)
    let headers = ["X-AI-Gateway-Signature": " t = \(timestamp) , v2=ignored, v1=\(String(repeating: "0", count: 64)), v1 = \(valid.uppercased()) "]
    let event = try verifyGatewayWebhook(headers: headers, body: body, secret: secret, now: now)
    #expect(event.jobID == "job_rot")
}

@Test func gatewayWebhookRejectsMissingOrMalformedHeaders() throws {
    let headers = signed(sample)
    #expect(throws: GatewayWebhookVerificationError(message: "Webhook signing secret must be a non-empty string.")) {
        try verifyGatewayWebhook(headers: headers, body: sample, secret: "", now: now)
    }
    #expect(throws: GatewayWebhookVerificationError(message: "Missing x-ai-gateway-signature header.")) {
        try verifyGatewayWebhook(headers: [:], body: sample, secret: secret, now: now)
    }
    let digest = String(repeating: "a", count: 64)
    for value in ["malformed", "t=notanumber,v1=\(digest)", "t=\(timestamp),v1=short",
                  "t=\(timestamp),t=\(timestamp),v1=\(digest)", "v1=\(digest)", "t=\(timestamp)",
                  "t=\(timestamp),v1=\(digest),", "t=9007199254740992,v1=\(digest)"] {
        #expect(throws: GatewayWebhookVerificationError(message: "Invalid x-ai-gateway-signature header format.")) {
            try verifyGatewayWebhook(headers: [header: value], body: sample, secret: secret, now: now)
        }
    }
}

@Test func gatewayWebhookRejectsInvalidSignaturesAndStaleTimestamps() throws {
    let invalid = GatewayWebhookVerificationError(message: "Invalid webhook signature.")
    #expect(throws: invalid) {
        try verifyGatewayWebhook(headers: signed(sample, using: "whsec_different_secret"), body: sample, secret: secret, now: now)
    }
    #expect(throws: invalid) {
        try verifyGatewayWebhook(headers: signed(sample), body: Data(#"{"type":"batch.completed","data":{"jobId":"job_2","status":"completed"}}"#.utf8), secret: secret, now: now)
    }
    let stale = GatewayWebhookVerificationError(message: "Webhook signature timestamp is outside the allowed tolerance.")
    for offset in [-301, 301] {
        #expect(throws: stale) {
            try verifyGatewayWebhook(headers: signed(sample, at: timestamp + offset), body: sample, secret: secret, now: now)
        }
    }
    #expect(throws: stale) {
        try verifyGatewayWebhook(headers: signed(sample, at: timestamp - 10), body: sample, secret: secret, maxAgeSeconds: 5, now: now)
    }
    for tolerance in [900.0, .infinity] {
        let event = try verifyGatewayWebhook(headers: signed(sample, at: timestamp - 600), body: sample, secret: secret, maxAgeSeconds: tolerance, now: now)
        #expect(event.jobID == "job_1")
    }
    #expect(!stale.isRetryable)
    #expect(stale.type == "webhook_verification_error")
}

@Test func gatewayWebhookBoundsDeclaredAndStreamingSizes() async throws {
    var headers = signed(sample)
    headers["Content-Length"] = "2048"
    let tooLarge = GatewayWebhookVerificationError(message: "Webhook request body exceeds maximum size of 1024 bytes.", statusCode: 413)
    #expect(throws: tooLarge) {
        try verifyGatewayWebhook(headers: headers, body: sample, secret: secret, maxBodyBytes: 1024, now: now)
    }
    let stream = AsyncStream<Data>.makeStream()
    stream.continuation.yield(Data(repeating: 42, count: 1024))
    stream.continuation.yield(Data([42]))
    defer { stream.continuation.finish() }
    await #expect(throws: tooLarge) {
        try await verifyGatewayWebhook(headers: signed(sample), body: stream.stream, secret: secret, maxBodyBytes: 1024, now: now)
    }
    let chunks = AsyncStream<Data> { continuation in
        continuation.yield(sample.prefix(16))
        continuation.yield(sample.dropFirst(16))
        continuation.finish()
    }
    let event = try await verifyGatewayWebhook(headers: signed(sample), body: chunks, secret: secret, maxBodyBytes: sample.count, now: now)
    #expect(event.jobID == "job_1")
}

@Test func gatewayWebhookRejectsInvalidPayloadsAndOptions() throws {
    let bytes = Data([0xff, 0xfe, 0xfd])
    #expect(throws: GatewayWebhookVerificationError(message: "Webhook request body is not valid UTF-8.", statusCode: 400)) {
        try verifyGatewayWebhook(headers: signed(bytes), body: bytes, secret: secret, now: now)
    }
    for text in ["not json", #"{"__proto__":{"polluted":true}}"#] {
        let body = Data(text.utf8)
        #expect(throws: GatewayWebhookVerificationError(message: "Webhook request body is not valid JSON.", statusCode: 400)) {
            try verifyGatewayWebhook(headers: signed(body), body: body, secret: secret, now: now)
        }
    }
    for tolerance in [-1.0, .nan] {
        #expect(throws: AIError.self) {
            try verifyGatewayWebhook(headers: signed(sample), body: sample, secret: secret, maxAgeSeconds: tolerance, now: now)
        }
    }
    #expect(throws: AIError.self) {
        try verifyGatewayWebhook(headers: signed(sample), body: sample, secret: secret, maxBodyBytes: 0, now: now)
    }
}
