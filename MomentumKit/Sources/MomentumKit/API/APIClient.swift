import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"

    public var isWrite: Bool { self != .get }
}

/// A request description: path under `/api`, query, optional JSON body.
public struct Endpoint<Response: Decodable & Sendable>: Sendable {
    public var method: HTTPMethod
    public var path: String
    public var query: [URLQueryItem]
    public var body: JSONValue?
    /// The login call must not treat 401/422 as "session ended".
    public var authenticated: Bool

    public init(_ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [], body: JSONValue? = nil, authenticated: Bool = true) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.authenticated = authenticated
    }
}

/// For endpoints that answer 204 or whose body the app does not need.
public struct NoContent: Decodable, Sendable, Equatable {
    public init() {}
    public init(from decoder: Decoder) throws {}
}

/// Retry policy for writes and reads that failed without a usable answer.
public struct RetryPolicy: Sendable {
    public var maxAttempts: Int
    public var baseDelay: Duration

    public init(maxAttempts: Int = 3, baseDelay: Duration = .milliseconds(400)) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = baseDelay
    }

    public static let none = RetryPolicy(maxAttempts: 1, baseDelay: .zero)
}

/// The one HTTP client for the app, widgets and App Intents.
///
/// - Bearer token on every authenticated request (device session, `mom_dev_…`).
/// - Every write carries an `Idempotency-Key`; retries of the same logical write
///   reuse it, so a timeout followed by a retry is applied once.
/// - 401 calls `onUnauthorized` (the app signs out) and throws `.unauthorized`.
public final class APIClient: Sendable {
    public let baseURL: URL
    private let token: @Sendable () -> String?
    private let session: URLSession
    private let retry: RetryPolicy
    private let onUnauthorized: @Sendable () async -> Void
    private let sleeper: @Sendable (Duration) async -> Void

    public init(
        baseURL: URL,
        token: @escaping @Sendable () -> String?,
        session: URLSession = .shared,
        retry: RetryPolicy = RetryPolicy(),
        onUnauthorized: @escaping @Sendable () async -> Void = {},
        sleeper: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
        self.retry = retry
        self.onUnauthorized = onUnauthorized
        self.sleeper = sleeper
    }

    /// Sends `endpoint`. Writes use `idempotencyKey` (a fresh UUID unless the
    /// caller is retrying a write it already attempted) on every attempt.
    @discardableResult
    public func send<T>(_ endpoint: Endpoint<T>, idempotencyKey: String? = nil) async throws(APIError) -> T {
        let key = endpoint.method.isWrite ? (idempotencyKey ?? UUID().uuidString) : nil
        let request = try makeRequest(endpoint, idempotencyKey: key)
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await perform(request, endpoint: endpoint)
            } catch {
                if error == .unauthorized, endpoint.authenticated {
                    await onUnauthorized()
                    throw error
                }
                guard error.isRetryable, attempt < retry.maxAttempts, !Task.isCancelled else { throw error }
                let factor = Int(pow(2.0, Double(attempt - 1)))
                await sleeper(retry.baseDelay * factor)
            }
        }
    }

    func makeRequest<T>(_ endpoint: Endpoint<T>, idempotencyKey: String?) throws(APIError) -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { throw .invalidServerURL }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + "/api" + (endpoint.path.hasPrefix("/") ? endpoint.path : "/" + endpoint.path)
        components.queryItems = endpoint.query.isEmpty ? nil : endpoint.query
        guard let url = components.url else { throw .invalidServerURL }
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if endpoint.authenticated, let token = token() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let key = idempotencyKey {
            request.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        }
        if let body = endpoint.body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw .decoding("Could not encode the request.")
            }
        }
        return request
    }

    private func perform<T>(_ request: URLRequest, endpoint: Endpoint<T>) async throws(APIError) -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw .transport(error.code == .cancelled ? "cancelled" : "\(error.code.rawValue)")
        } catch {
            throw .transport("unknown")
        }
        guard let http = response as? HTTPURLResponse else { throw .transport("no_http_response") }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.from(status: http.statusCode, data: data, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        if T.self == NoContent.self, let empty = NoContent() as? T { return empty }
        do {
            return try MomentumJSON.decoder().decode(T.self, from: data.isEmpty ? Data("null".utf8) : data)
        } catch {
            throw .decoding(String(describing: error).prefix(300).description)
        }
    }
}

/// Normalises what the user typed into the server field:
/// adds `https://`, drops a trailing `/` or `/api`, refuses plain http except for localhost.
public enum ServerAddress {
    public static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            // Another scheme (ftp://, file://) is refused, not rewritten.
            if text.contains("://") { return nil }
            text = "https://" + text
        }
        guard var components = URLComponents(string: text), let host = components.host, !host.isEmpty else { return nil }
        let scheme = components.scheme?.lowercased()
        let local = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix("/api") { path.removeLast(4) }
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path
        components.scheme = scheme
        components.host = host.lowercased()
        return components.url
    }
}

public extension APIClient {
    /// `send` as a `Result`, for `async let` fan-out without losing the typed error.
    func result<T>(_ endpoint: Endpoint<T>, idempotencyKey: String? = nil) async -> Result<T, APIError> {
        do {
            return .success(try await send(endpoint, idempotencyKey: idempotencyKey))
        } catch {
            return .failure(error)
        }
    }
}
