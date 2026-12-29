import Foundation
import Testing
@testable import MomentumKit

@Suite("Local dates")
struct LocalDateTests {
    let jerusalem = TimeZone(identifier: "Asia/Jerusalem")!
    let newYork = TimeZone(identifier: "America/New_York")!

    @Test func parsesAndPrints() {
        #expect(LocalDate("2026-12-01")?.description == "2026-12-01")
        #expect(LocalDate("2026-02-30") == nil)
        #expect(LocalDate("2026-1-01") == nil)
        #expect(LocalDate("26-01-01") == nil)
        #expect(LocalDate("2028-02-29") != nil)
    }

    @Test func dayIsLocalNotUTC() throws {
        // 23:30 UTC on Nov 30 is already Dec 1 in Jerusalem (UTC+2) but still Nov 30 in New York.
        let instant = try #require(MomentumJSON.parseTimestamp("2026-11-30T23:30:00Z"))
        #expect(LocalDate.today(in: jerusalem, now: instant).description == "2026-12-01")
        #expect(LocalDate.today(in: newYork, now: instant).description == "2026-11-30")
    }

    @Test func arithmeticAcrossMonthsAndDST() throws {
        let d = try #require(LocalDate("2026-10-31"))
        #expect(d.adding(days: 1).description == "2026-11-01")
        #expect(d.adding(days: -31).description == "2026-09-30")
        // US DST ends on 2026-11-01; date arithmetic is unaffected.
        #expect(LocalDate("2026-11-01")!.adding(days: 1).description == "2026-11-02")
        #expect(LocalDate("2026-12-31")!.adding(days: 1).description == "2027-01-01")
        #expect(d.days(until: LocalDate("2026-11-30")!) == 30)
    }

    @Test func weekdayAndWeekStart() throws {
        let tuesday = try #require(LocalDate("2026-12-01"))
        #expect(tuesday.weekday == 2)
        #expect(tuesday.startOfWeek(weekStart: 0).description == "2026-11-29")
        #expect(tuesday.startOfWeek(weekStart: 1).description == "2026-11-30")
        #expect(tuesday.startOfWeek(weekStart: 2).description == "2026-12-01")
    }

    @Test func timeOnADSTDayInTheGap() throws {
        // 2026-03-08 02:30 does not exist in New York (clocks jump 02:00 → 03:00).
        let day = try #require(LocalDate("2026-03-08"))
        let fire = day.at(hour: 2, minute: 30, in: newYork)
        #expect(LocalDate(fire, in: newYork) == day)
        #expect(localHour(fire, in: newYork) == 3)
        let normal = day.at(hour: 8, minute: 0, in: newYork)
        #expect(localHour(normal, in: newYork) == 8)
    }

    @Test func codable() throws {
        let data = try JSONEncoder().encode([LocalDate("2026-12-01")!])
        #expect(String(decoding: data, as: UTF8.self) == #"["2026-12-01"]"#)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([LocalDate].self, from: Data(#"["12/01/2026"]"#.utf8)) }
    }

    @Test func unknownZoneFallsBack() {
        #expect(TimeZone.account("Mars/Olympus") == .current)
        #expect(TimeZone.account(nil) == .current)
        #expect(TimeZone.account("Asia/Jerusalem").identifier == "Asia/Jerusalem")
    }

    @Test func overdueUsesLocalToday() throws {
        let today = try #require(LocalDate("2026-12-01"))
        let task = TaskItem(id: UUID(), title: "x", dueDate: today.adding(days: -1))
        #expect(task.isOverdue(today: today))
        #expect(!TaskItem(id: UUID(), title: "y", dueDate: today).isOverdue(today: today))
        #expect(!TaskItem(id: UUID(), title: "z", status: .done, dueDate: today.adding(days: -3)).isOverdue(today: today))
    }
}

@Suite("Server address")
struct ServerAddressTests {
    @Test(arguments: [
        ("momentum.example.com", "https://momentum.example.com"),
        ("https://momentum.example.com/", "https://momentum.example.com"),
        ("https://Momentum.Example.com/api", "https://momentum.example.com"),
        ("  https://example.com/app/api/  ", "https://example.com/app"),
        ("http://localhost:3000", "http://localhost:3000"),
    ])
    func normalizes(input: String, expected: String) {
        #expect(ServerAddress.normalize(input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "http://example.com", "ftp://example.com", "https://", "https://user:pw@example.com", "not a url", "https://example.com/?q=1"])
    func refuses(input: String) {
        #expect(ServerAddress.normalize(input) == nil)
    }
}
