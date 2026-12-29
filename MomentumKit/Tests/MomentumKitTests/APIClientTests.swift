import Foundation
import Testing
@testable import MomentumKit

/// Serves canned responses and records every request the client sends.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    struct Recorded: Sendable {
        var method: String
        var url: URL
        var headers: [String: String]
        var body: Data?
    }

    typealias Responder = @Sendable (Int, URLRequest) -> Result<(Int, Data), URLError>

    private static let lock = NSLock()
    nonisolated(unsafe) private static var responder: Responder = { _, _ in .success((200, Data("{}".utf8))) }
    nonisolated(unsafe) private static var log: [Recorded] = []

    static func reset(_ responder: @escaping Responder) {
        lock.withLock {
            self.responder = responder
            self.log = []
        }
    }

    static var requests: [Recorded] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let (attempt, responder): (Int, Responder) = Self.lock.withLock {
            Self.log.append(Recorded(
                method: request.httpMethod ?? "GET", url: request.url!,
                headers: request.allHTTPHeaderFields ?? [:], body: body
            ))
            return (Self.log.count, Self.responder)
        }
        switch responder(attempt, request) {
        case .success(let (status, data)):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

actor Flag {
    private(set) var count = 0
    func hit() { count += 1 }
}

func makeClient(token: String? = "tok", retry: RetryPolicy = RetryPolicy(maxAttempts: 3, baseDelay: .zero), flag: Flag? = nil) -> APIClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return APIClient(
        baseURL: URL(string: "https://momentum.example.com")!,
        token: { token },
        session: URLSession(configuration: config),
        retry: retry,
        onUnauthorized: { await flag?.hit() },
        sleeper: { _ in }
    )
}

let taskJSON = #"{"id":"0191f2a4-0000-7000-8000-000000000001","title":"x","status":"done","priority":0,"someday":false,"subtask_count":0,"subtasks_done":0,"blocked":false}"#

@Suite("API client", .serialized)
struct APIClientTests {
    @Test func writeRetriesReuseTheSameIdempotencyKey() async throws {
        MockURLProtocol.reset { attempt, _ in
            switch attempt {
            case 1: .failure(URLError(.timedOut))
            case 2: .success((503, Data(#"{"error":{"code":"upstream_unavailable","message":"down"}}"#.utf8)))
            default: .success((200, Data(taskJSON.utf8)))
            }
        }
        let task = try await makeClient().send(API.completeTask(UUID()))
        #expect(task.status == .done)
        let requests = MockURLProtocol.requests
        #expect(requests.count == 3)
        let keys = Set(requests.compactMap { $0.headers["Idempotency-Key"] })
        #expect(keys.count == 1, "every retry of one write carries the same key")
        #expect(keys.first?.isEmpty == false)
        #expect(requests.allSatisfy { $0.method == "POST" })
    }

    @Test func callerSuppliedKeyIsUsed() async throws {
        MockURLProtocol.reset { _, _ in .success((200, Data(taskJSON.utf8))) }
        let client = makeClient()
        let id = UUID()
        _ = try await client.send(API.completeTask(id), idempotencyKey: "fixed-key-1")
        _ = try await client.send(API.completeTask(id), idempotencyKey: "fixed-key-1")
        #expect(MockURLProtocol.requests.map { $0.headers["Idempotency-Key"] } == ["fixed-key-1", "fixed-key-1"])
    }

    @Test func separateWritesGetSeparateKeys() async throws {
        MockURLProtocol.reset { _, _ in .success((200, Data(taskJSON.utf8))) }
        let client = makeClient()
        _ = try await client.send(API.completeTask(UUID()))
        _ = try await client.send(API.completeTask(UUID()))
        let keys = MockURLProtocol.requests.compactMap { $0.headers["Idempotency-Key"] }
        #expect(keys.count == 2)
        #expect(keys[0] != keys[1])
    }

    @Test func readsCarryNoIdempotencyKeyButCarryBearer() async throws {
        MockURLProtocol.reset { _, _ in .success((200, Data("[]".utf8))) }
        let tasks = try await makeClient().send(API.tasks(.today))
        #expect(tasks.isEmpty)
        let request = try #require(MockURLProtocol.requests.first)
        #expect(request.headers["Idempotency-Key"] == nil)
        #expect(request.headers["Authorization"] == "Bearer tok")
        #expect(request.url.path == "/api/tasks")
        #expect(request.url.query?.contains("view=today") == true)
    }

    @Test func unauthorizedSignsOutAndDoesNotRetry() async throws {
        MockURLProtocol.reset { _, _ in .success((401, Data(#"{"error":{"code":"unauthorized","message":"Please sign in."}}"#.utf8))) }
        let flag = Flag()
        await #expect(throws: APIError.unauthorized) {
            try await makeClient(flag: flag).send(API.habits())
        }
        #expect(await flag.count == 1)
        #expect(MockURLProtocol.requests.count == 1)
    }

    @Test func loginFailureIsNotASignOut() async throws {
        MockURLProtocol.reset { _, _ in .success((422, try! fixture("error_validation"))) }
        let flag = Flag()
        do {
            _ = try await makeClient(token: nil, flag: flag).send(API.deviceLogin(email: "a@b.c", password: "x", deviceName: "iPhone"))
            Issue.record("expected a validation error")
        } catch {
            #expect(error == .validation(message: "Some fields are invalid.", fields: ["password": "invalid_credentials"]))
        }
        #expect(await flag.count == 0)
        let request = try #require(MockURLProtocol.requests.first)
        #expect(request.headers["Authorization"] == nil, "login sends no bearer")
        let body = try #require(request.body)
        let json = try JSONDecoder().decode(JSONValue.self, from: body)
        #expect(json["device_name"] == .string("iPhone"))
        #expect(request.url.path == "/api/auth/device/login")
    }

    @Test func notFoundIsTypedAndNotRetried() async {
        MockURLProtocol.reset { _, _ in .success((404, Data(#"{"error":{"code":"not_found","message":"Not found."}}"#.utf8))) }
        await #expect(throws: APIError.notFound) { try await makeClient().send(API.concerns()) }
        #expect(MockURLProtocol.requests.count == 1)
    }

    @Test func conflictIsReportedForRefetch() async {
        MockURLProtocol.reset { _, _ in .success((409, Data(#"{"error":{"code":"conflict","message":"This focus session has already ended."}}"#.utf8))) }
        await #expect(throws: APIError.conflict(code: "conflict", message: "This focus session has already ended.")) {
            try await makeClient().send(API.pauseFocus(UUID()))
        }
        #expect(MockURLProtocol.requests.count == 1, "a state conflict is not retried")
    }

    @Test func inProgressDuplicateIsRetriedWithSameKey() async throws {
        MockURLProtocol.reset { attempt, _ in
            attempt == 1
                ? .success((409, Data(#"{"error":{"code":"idempotency_in_progress","message":"busy"}}"#.utf8)))
                : .success((200, Data(taskJSON.utf8)))
        }
        _ = try await makeClient().send(API.completeTask(UUID()))
        let keys = MockURLProtocol.requests.compactMap { $0.headers["Idempotency-Key"] }
        #expect(keys.count == 2)
        #expect(Set(keys).count == 1)
    }

    @Test func givesUpAfterMaxAttemptsOffline() async {
        MockURLProtocol.reset { _, _ in .failure(URLError(.notConnectedToInternet)) }
        do {
            _ = try await makeClient(retry: RetryPolicy(maxAttempts: 2, baseDelay: .zero)).send(API.completeTask(UUID()))
            Issue.record("expected failure")
        } catch {
            #expect(error.isOffline)
        }
        #expect(MockURLProtocol.requests.count == 2)
    }

    @Test func noContentAndBodyEncoding() async throws {
        MockURLProtocol.reset { _, _ in .success((204, Data())) }
        try await makeClient().send(API.deviceLogout())
        MockURLProtocol.reset { _, _ in .success((200, Data(taskJSON.utf8))) }
        _ = try await makeClient().send(API.scheduleTask(UUID(), dueDate: nil))
        let body = try #require(MockURLProtocol.requests.first?.body)
        let json = try JSONDecoder().decode(JSONValue.self, from: body)
        #expect(json == .object(["due_date": .null, "someday": .bool(false)]), "inbox = explicit null, not an absent key")
    }

    @Test func habitLogIsAbsoluteAndDatedLocally() async throws {
        let habitJSON = String(decoding: try fixture("habits"), as: UTF8.self)
        let first = try JSONDecoder().decode([JSONValue].self, from: Data(habitJSON.utf8))[0]
        let one = try JSONEncoder().encode(first)
        MockURLProtocol.reset { _, _ in .success((200, one)) }
        let habitId = UUID()
        _ = try await makeClient().send(API.logHabit(habitId, date: LocalDate("2026-12-01")!, count: 1))
        let request = try #require(MockURLProtocol.requests.first)
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/habits/\(habitId.uuidString.lowercased())/logs/2026-12-01")
        let json = try JSONDecoder().decode(JSONValue.self, from: try #require(request.body))
        #expect(json["count"] == .int(1))
    }

    @Test func baseURLWithPathPrefix() throws {
        let client = APIClient(baseURL: URL(string: "https://example.com/app")!, token: { nil })
        let request = try client.makeRequest(API.today(), idempotencyKey: nil)
        #expect(request.url?.absoluteString == "https://example.com/app/api/today")
    }
}
