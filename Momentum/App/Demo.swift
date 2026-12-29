import Foundation
import MomentumKit

/// Sample data: "Look around with sample data" on the sign-in screen, and `-demo` for UI tests and
/// screenshots (debug builds). Every request is answered in the app and nothing leaves the device.
enum Demo {
    /// Started by a UI test or for screenshots.
    static var isOn: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        false
        #endif
    }

    /// The partner view: the same sample boards, as a member instead of the owner.
    static var isShared: Bool { isOn && ProcessInfo.processInfo.arguments.contains("-shared") }

    static let me = "0191f2a4-5b6c-7d8e-9f00-112233445566"
    static let asker = "0191f2a4-5b6c-7d8e-9f00-112233445577"
    static let board = "0191f2a4-7777-7000-8000-0000000000b1"
    static let space = "0191f2a4-7777-7000-8000-0000000000a1"

    static let server = URL(string: "https://demo.invalid")!

    static var store: MemoryCredentialStore { MemoryCredentialStore(credentials) }

    static var credentials: Credentials {
        let user = User(id: UUID(uuidString: me)!, email: "owner@example.com", displayName: "Owner", timezone: TimeZone.current.identifier, weekStart: 0)
        return Credentials(serverURL: server, token: "demo", user: user)
    }

    static var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DemoProtocol.self]
        return URLSession(configuration: config)
    }

    static func ago(_ hours: Double) -> String { MomentumJSON.formatTimestamp(Date().addingTimeInterval(-hours * 3600)) }
    static func day(_ offset: Int) -> String { LocalDate.today(in: .current).adding(days: offset).description }
    static func uuid(_ kind: Int, _ n: Int) -> String { "0191f2a4-\(kind)000-7000-8000-00000000000\(n)" }

    static func waiting(_ n: Int, _ name: String, on: String, _ who: String, hours: Double, board name2: String) -> String {
        #"{"id":"\#(uuid(7, n))","name":"\#(name)","board_id":"\#(board)","board_name":"\#(name2)","workspace_id":"\#(space)","workspace_name":"Studio","due_date":null,"waiting_on_id":"\#(on)","waiting_on_name":"\#(who)","waiting_since":"\#(ago(hours))"}"#
    }

    static func habit(_ n: Int, _ name: String, _ outcome: String) -> String {
        #"{"id":"\#(uuid(2, n))","name":"\#(name)","kind":"build","target_count":1,"today":{"date":"\#(day(0))","scheduled":true,"count":\#(outcome == "done" ? 1 : 0),"skipped":false,"outcome":"\#(outcome)"},"stats":{"current_streak":4,"best_streak":9,"consistency_7":0.857}}"#
    }

    static func venture(_ n: Int, _ name: String, _ next: String, open: Int, overdue: Int = 0) -> String {
        #"{"project_id":"\#(uuid(3, n))","name":"\#(name)","status":"active","next_step":"\#(next)","open_tasks":\#(open),"done_tasks":4,"overdue_tasks":\#(overdue)}"#
    }

    static func item(_ n: String, _ name: String, _ update: String) -> String {
        #"{"id":"\#(n)","group_id":"\#(uuid(9, 1))","name":"\#(name)","priority":0,"assignee_ids":[],"created_by":"\#(asker)","board_id":"\#(board)","description":null,"updates":[{"id":"\#(uuid(8, 1))","author":{"id":"\#(asker)","display_name":"Dana"},"body":"\#(update)","created_at":"\#(ago(3))"}]}"#
    }

    // MARK: The lists

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    private static func own(_ n: Int, _ title: String, due: Int? = nil, done: Double? = nil, priority: Int = 0, notes: String? = nil) -> [String: Any] {
        ["id": uuid(1, n), "title": title, "status": done == nil ? "open" : "done", "priority": priority, "someday": false, "project_id": NSNull(),
         "due_date": due.map { day($0) as Any } ?? NSNull(), "completed_at": done.map { ago($0) as Any } ?? NSNull(), "notes": notes.map { $0 as Any } ?? NSNull()]
    }

    /// Overdue first, then without a date, then later.
    static var openTasks: [[String: Any]] {
        [own(1, "Send the signed contract back", due: -12), own(2, "Cancel the old phone plan", due: -5), own(3, "Pick two store screenshots", due: -2),
         own(4, "Book the dentist"), own(5, "Read the investor's deck", notes: "The numbers are on page 9."), own(6, "Renew the passport", due: 9)]
    }

    private static let harbor = uuid(6, 1), northwind = uuid(6, 2), lumen = uuid(6, 3)

    private static func work(_ n: Int, _ name: String, in project: String, _ owner: String?, by: String = me, due: Int? = nil, started: Bool = false,
                             waiting: (String, Double)? = nil, done: Double? = nil, priority: Int = 0, moved: Double = 20, takeBack: Bool = false) -> [String: Any] {
        ["id": uuid(7, n), "project_id": project, "name": name, "due_date": due.map { day($0) as Any } ?? NSNull(), "priority": priority,
         "assignee_ids": owner.map { [$0] } ?? [], "status_id": uuid(5, done != nil ? 3 : started ? 2 : 1), "started": started, "created_by": by,
         "created_at": ago(200), "completed_at": done.map { ago($0) as Any } ?? NSNull(), "waiting_on_id": waiting.map { $0.0 as Any } ?? NSNull(),
         "waiting_since": waiting.map { ago($0.1) as Any } ?? NSNull(), "moved_at": ago(moved), "last_message_by": NSNull(), "last_message_at": NSNull(),
         "message_count": 0, "can_take_back": takeBack]
    }

    static var desk: String {
        let both = [me, asker]
        return json([
            "people": [["id": asker, "name": "Dana", "display_name": "Dana", "shared_projects": 3]],
            "projects": [("Harbor", harbor), ("Northwind", northwind), ("Lumen", lumen)].map { name, id -> [String: Any] in
                ["id": id, "name": name, "workspace_id": space, "can_write": true, "member_ids": both]
            },
            "items": [
                work(1, "Publish the new worker page?", in: northwind, asker, by: asker, waiting: (me, 20)),
                work(2, "Reply to the lawyer", in: harbor, me, by: asker, waiting: (me, 100), priority: 3),
                work(3, "Go over the new page on a phone", in: northwind, me, due: 0),
                work(4, "Connect the app to the catalogue", in: harbor, asker, due: -2, started: true),
                work(5, "Choose one partner for the pilot", in: lumen, asker, moved: 24 * 6),
                work(6, "Privacy page in three languages", in: northwind, asker, due: 3),
                work(7, "Hotel photos", in: harbor, nil),
                work(8, "Sign-in on the new servers", in: northwind, asker, done: 30),
            ],
        ])
    }

    static var requests: String {
        json([["id": uuid(4, 1), "item_id": uuid(7, 5), "board_name": "Lumen", "asked_by": ["id": asker, "display_name": "Dana", "token_name": NSNull()],
               "question": "Which partner goes first?", "reason": "Two answered. We only have time for one this month.", "if_yes": "", "if_no": "", "created_at": ago(9)]])
    }

    /// Writes answer like the server would. The lists keep my edits themselves; other screens start over when they reload.
    static func write(_ method: String, _ path: String, _ body: [String: Any]) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if method == "POST", path == "/api/tasks" {
            return taskJSON(id: body["id"] as? String ?? UUID().uuidString, title: body["title"] as? String ?? "", status: "open", due: body["due_date"] as? String, priority: 0) ?? "{}"
        }
        if parts.count >= 3, parts[1] == "tasks", method == "POST" || method == "PATCH" {
            let known = openTasks.first { $0["id"] as? String == parts[2] }
            return taskJSON(id: parts[2], title: body["title"] as? String ?? known?["title"] as? String ?? "Task", status: parts.last == "complete" ? "done" : "open",
                            due: method == "PATCH" ? body["due_date"] as? String : known?["due_date"] as? String, priority: body["priority"] as? Int ?? 0) ?? "{}"
        }
        if parts.count == 5, parts[1] == "habits", parts[3] == "logs" {
            let n = Int(parts[2].suffix(1)) ?? 0
            return habit(n, [1: "Read 20 pages", 2: "Train"][n] ?? "Habit", (body["count"] as? Int ?? 0) > 0 ? "done" : "pending")
        }
        if path.hasSuffix("/updates") { return #"{"id":"\#(uuid(8, 2))","author":{},"body":"ok","created_at":"\#(ago(0))"}"# }
        return "{}"
    }

    private static func taskJSON(id: String, title: String, status: String, due: String?, priority: Int) -> String? {
        let object: [String: Any] = ["id": id, "title": title, "status": status, "priority": priority, "someday": false, "project_id": NSNull(), "due_date": due.map { $0 as Any } ?? NSNull()]
        return (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func response(_ method: String, _ path: String, query: String = "", body: [String: Any] = [:]) -> String? {
        if method != "GET" { return write(method, path, body) }
        switch path {
        case "/api/tasks":
            return json(query.contains("view=completed") ? [own(9, "Pay the accountant", done: 26)] : openTasks)
        case "/api/work/desk": return desk
        case "/api/work/requests": return requests
        case "/api/habits": return "[\(habit(1, "Read 20 pages", "done")),\(habit(2, "Train", "pending"))]"
        case "/api/work/my-work": return #"{"assigned":[]}"#
        case "/api/work/waiting":
            return #"{"waiting_on_me":[\#(waiting(1, "Publish the new worker page?", on: me, "Owner", hours: 20, board: "Launch")),\#(waiting(2, "Which partner goes first?", on: me, "Owner", hours: 9, board: "Pilot")),\#(waiting(3, "Approve the October invoice", on: me, "Owner", hours: 2, board: "Office"))],"i_am_waiting_on":[\#(waiting(4, "Questions for the lawyer", on: asker, "Dana", hours: 20, board: "Fundraise")),\#(waiting(5, "Hotel catalogue", on: asker, "Noam", hours: 130, board: "Launch"))]}"#
        case "/api/work/workspaces": return #"[{"id":"\#(space)","name":"Studio","color":"\#("#7C83FF")","role":"\#(isShared ? "member" : "owner")","member_count":2,"board_count":6}]"#
        case "/api/work/workspaces/\(space)/boards":
            return "[" + ["Launch", "Pilot", "Office", "Fundraise"].enumerated().map { i, name in
                #"{"id":"\#(i == 0 ? board : uuid(6, i))","name":"\#(name)","description":null,"color":"\#(["#7C83FF", "#3DBE8B", "#E5A93D", "#4EA8FF"][i])","item_count":\#(6 - i),"done_count":\#(i == 0 ? 2 : 1),"archived_at":null}"#
            }.joined(separator: ",") + "]"
        case "/api/work/boards/\(board)":
            let rows = [("Publish the new worker page?", 1, me), ("Hotel catalogue", 2, asker), ("Store screenshots", 1, me), ("Privacy page", 3, asker)].enumerated().map { i, r in
                #"{"id":"\#(uuid(7, i + 1))","group_id":"\#(uuid(9, r.1 == 3 ? 2 : 1))","name":"\#(r.0)","status_id":"\#(uuid(5, r.1))","priority":0,"due_date":\#(i == 2 ? "\"\(day(2))\"" : "null"),"assignee_ids":["\#(r.2)"],"update_count":1}"#
            }.joined(separator: ",")
            return #"{"board":{"id":"\#(board)","workspace_id":"\#(space)","workspace_name":"Studio","name":"Launch","description":null,"color":"\#("#7C83FF")"},"role":"member","statuses":[{"id":"\#(uuid(5, 1))","label":"To do","color":"\#("#86868B")","position":0,"is_done":false},{"id":"\#(uuid(5, 2))","label":"Working","color":"\#("#E5A93D")","position":1,"is_done":false},{"id":"\#(uuid(5, 3))","label":"Done","color":"\#("#3DBE8B")","position":2,"is_done":true}],"groups":[{"id":"\#(uuid(9, 1))","name":"This week","color":"\#("#7C83FF")","position":0},{"id":"\#(uuid(9, 2))","name":"Finished","color":"\#("#3DBE8B")","position":1}],"members":[{"user_id":"\#(me)","display_name":"Owner","role":"member"},{"user_id":"\#(asker)","display_name":"Dana","role":"owner"}],"items":[\#(rows)]}"#
        case "/api/portfolio": return "[\(venture(1, "Northwind", "Move the worker page to the new design", open: 4)),\(venture(2, "Harbor", "Connect the app to the catalogue", open: 6, overdue: 2)),\(venture(3, "Lumen", "Choose one partner for the pilot", open: 1))]"
        case "/api/work/items/\(uuid(7, 1))": return item(uuid(7, 1), "Publish the new worker page?", "Ready in three languages. All checks passed.")
        case "/api/work/items/\(uuid(7, 2))": return item(uuid(7, 2), "Which partner goes first?", "Two answered. We only have time for one this month.")
        default: return nil
        }
    }
}

final class DemoProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body = Demo.response(request.httpMethod ?? "GET", url.path, query: url.query ?? "", body: Self.json(of: request))
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? #"{"error":{"code":"not_found"}}"#).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to a protocol as a stream.
    private static func json(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while data.count < 65_536 {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                data.append(contentsOf: buffer[0..<read])
            }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
