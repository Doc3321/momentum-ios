import Foundation

/// Every failure the API client reports, typed so screens can decide:
/// 401 → sign in again, 404 → the feature is not on this server (hide it),
/// 409 → refetch and show the current state, 422 → show field messages.
public enum APIError: Error, Equatable, Sendable {
    case unauthorized
    case notFound
    case conflict(code: String, message: String)
    case validation(message: String, fields: [String: String])
    case forbidden(code: String, message: String)
    case rateLimited(retryAfter: Int?)
    case server(status: Int, code: String, message: String)
    /// No response: offline, timed out, TLS failure.
    case transport(String)
    case decoding(String)
    case invalidServerURL

    /// The `{"error": {"code", "message", "fields"}}` envelope.
    struct Envelope: Decodable {
        struct Body: Decodable {
            var code: String
            var message: String?
            var fields: [String: String]?
        }
        var error: Body
    }

    /// Maps an HTTP failure response to a typed error.
    static func from(status: Int, data: Data, retryAfter: String?) -> APIError {
        let body = try? JSONDecoder().decode(Envelope.self, from: data).error
        let code = body?.code ?? "http_\(status)"
        let message = body?.message ?? HTTPURLResponse.localizedString(forStatusCode: status)
        switch status {
        case 401: return .unauthorized
        case 404: return .notFound
        case 409: return .conflict(code: code, message: message)
        case 422: return .validation(message: message, fields: body?.fields ?? [:])
        case 403: return .forbidden(code: code, message: message)
        case 429: return .rateLimited(retryAfter: retryAfter.flatMap { Int($0) })
        default: return .server(status: status, code: code, message: message)
        }
    }

    /// Worth retrying with the same Idempotency-Key: nothing was (provably) applied,
    /// or the first attempt is still running.
    public var isRetryable: Bool {
        switch self {
        case .transport: true
        case .server(let status, _, _): status >= 500
        case .conflict(let code, _): code == "idempotency_in_progress"
        case .rateLimited: true
        default: false
        }
    }

    public var isOffline: Bool {
        if case .transport = self { return true }
        return false
    }

    /// A short sentence for the screen. Never includes tokens or request bodies.
    public var userMessage: String {
        switch self {
        case .unauthorized: "Your session ended. Sign in again."
        case .notFound: "This isn't available on your server yet."
        case .conflict(_, let message): message.isEmpty ? "This changed somewhere else. Showing the latest." : message
        case .validation(let message, let fields):
            fields.isEmpty ? message : fields.map { "\($0.key.replacingOccurrences(of: "_", with: " ")): \(APIError.describe($0.value))" }
                .sorted().joined(separator: "\n")
        case .forbidden(_, let message): message
        case .rateLimited: "Too many requests. Try again in a moment."
        case .server(_, _, let message): message
        case .transport: "You're offline or the server can't be reached."
        case .decoding: "The server sent something this version doesn't understand."
        case .invalidServerURL: "Enter your Momentum server address, for example https://momentum.example.com."
        }
    }

    static func describe(_ code: String) -> String {
        switch code {
        case "required": "required"
        case "too_long": "too long"
        case "too_short": "too short"
        case "invalid_credentials": "email or password is wrong"
        case "out_of_range": "out of range"
        case "in_future": "can't be in the future"
        default: code.replacingOccurrences(of: "_", with: " ")
        }
    }
}
