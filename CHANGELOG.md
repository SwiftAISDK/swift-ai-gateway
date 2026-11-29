# Changelog

## 1.6.0

- Add Gateway BYOK credential redaction for SDK telemetry, preserve original request diagnostics for applications, expose language stream request metadata and accept large video SSE results. Reviewed npm @ai-sdk/gateway 4.0.152 to 4.0.157. Offline validation passed with 56 owning packages, 3839 reported owning tests, 1761 compatibility tests and 55 tooling tests. The source audit records matching-release changes and retained coverage gaps. Paid provider calls were skipped.
  Compatibility: Additive telemetry-redactor conformances and existing stream metadata case. Existing send-only transport behavior and named model APIs remain available. Requires the Core release that exports AITelemetryRedactingModel and the event-size-aware SSE parser.
