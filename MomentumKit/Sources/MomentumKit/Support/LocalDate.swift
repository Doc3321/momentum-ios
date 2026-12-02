import Foundation

/// A calendar day in the user's time zone, exchanged with the API as `YYYY-MM-DD`.
///
/// A "day" is never derived from a UTC timestamp: it is computed from the
/// user's zone (the account's `timezone`, falling back to the device's) so a
/// task due "today" at 00:30 in Tel Aviv is not yesterday in UTC.
public struct LocalDate: Hashable, Comparable, Sendable, CustomStringConvertible, Codable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init?(year: Int, month: Int, day: Int) {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard (1...12).contains(month), (1...31).contains(day),
              let date = LocalDate.utcCalendar.date(from: components) else { return nil }
        let back = LocalDate.utcCalendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses `YYYY-MM-DD`; anything else (including impossible dates) is nil.
    public init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// The local date at `instant` in `timeZone`.
    public init(_ instant: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: instant)
        self.year = c.year ?? 1970
        self.month = c.month ?? 1
        self.day = c.day ?? 1
    }

    public static func today(in timeZone: TimeZone, now: Date = Date()) -> LocalDate {
        LocalDate(now, in: timeZone)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Calendar arithmetic on the date itself (no time of day, so DST cannot shift it).
    public func adding(days: Int) -> LocalDate {
        let date = LocalDate.utcCalendar.date(byAdding: .day, value: days, to: utcMidnight) ?? utcMidnight
        return LocalDate(date, in: LocalDate.utc)
    }

    /// Whole days from `self` to `other` (positive when `other` is later).
    public func days(until other: LocalDate) -> Int {
        LocalDate.utcCalendar.dateComponents([.day], from: utcMidnight, to: other.utcMidnight).day ?? 0
    }

    /// 0 = Sunday … 6 = Saturday (the API's numbering).
    public var weekday: Int {
        (LocalDate.utcCalendar.component(.weekday, from: utcMidnight) + 6) % 7
    }

    /// The first day of the week containing `self`, for a week starting on `weekStart` (0 = Sunday).
    public func startOfWeek(weekStart: Int) -> LocalDate {
        let offset = (weekday - weekStart + 7) % 7
        return adding(days: -offset)
    }

    /// The instant this date starts in `timeZone` (handles DST days that start at 01:00).
    public func start(in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return calendar.date(from: components) ?? utcMidnight
    }

    /// `hour:minute` on this date in `timeZone`; a time that does not exist (DST gap) moves forward.
    public func at(hour: Int, minute: Int, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        if let exact = calendar.date(from: components),
           calendar.component(.hour, from: exact) == hour {
            return exact
        }
        return calendar.nextDate(
            after: start(in: timeZone),
            matching: DateComponents(hour: hour, minute: minute),
            matchingPolicy: .nextTime
        ) ?? start(in: timeZone)
    }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = LocalDate(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected YYYY-MM-DD, got \(raw)")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    private var utcMidnight: Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return LocalDate.utcCalendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    private static let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }()
}

public extension TimeZone {
    /// The account's IANA zone, or the device zone when it is missing or unknown.
    static func account(_ identifier: String?) -> TimeZone {
        identifier.flatMap(TimeZone.init(identifier:)) ?? .current
    }
}

/// Hour of day (0–23) at `instant` in `timeZone`.
public func localHour(_ instant: Date, in timeZone: TimeZone) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar.component(.hour, from: instant)
}
