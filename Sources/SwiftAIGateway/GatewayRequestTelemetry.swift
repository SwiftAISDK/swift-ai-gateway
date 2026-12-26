import SwiftAIProvider

/// Keep BYOK credentials in the wire body and application diagnostics.
/// SDK telemetry receives a copy with only the credential values replaced.
func gatewayRedactRequestTelemetry(_ value: JSONValue) -> JSONValue {
    guard var body = value.objectValue else { return value }
    redactGatewayProviderOptions(in: &body)
    if let requests = body["requests"]?.arrayValue {
        body["requests"] = .array(requests.map { item in
            guard var item = item.objectValue, var options = item["options"]?.objectValue else {
                return item
            }
            redactGatewayProviderOptions(in: &options)
            item["options"] = .object(options)
            return .object(item)
        })
    }
    return .object(body)
}

private func redactGatewayProviderOptions(in body: inout [String: JSONValue]) {
    guard var providerOptions = body["providerOptions"]?.objectValue else { return }
    if var gateway = providerOptions["gateway"]?.objectValue, let byok = gateway["byok"] {
        gateway["byok"] = redactGatewayCredentialValues(byok)
        providerOptions["gateway"] = .object(gateway)
    }
    if var anthropic = providerOptions["anthropic"]?.objectValue, let servers = anthropic["mcpServers"]?.arrayValue {
        anthropic["mcpServers"] = .array(servers.map { value in
            guard var server = value.objectValue, let token = server["authorizationToken"], token != .null else { return value }
            server["authorizationToken"] = "[redacted]"
            return .object(server)
        })
        providerOptions["anthropic"] = .object(anthropic)
    }
    body["providerOptions"] = .object(providerOptions)
}

private func redactGatewayCredentialValues(_ value: JSONValue) -> JSONValue {
    switch value {
    case let .object(object):
        .object(object.mapValues(redactGatewayCredentialValues))
    case let .array(array):
        .array(array.map(redactGatewayCredentialValues))
    default:
        "[redacted]"
    }
}
