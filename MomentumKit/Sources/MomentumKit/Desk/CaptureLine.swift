import Foundation

/// One line, read as it is typed: who, which project and which day, in English and Hebrew.
/// What was understood is taken out of the title.
public struct CaptureLine: Equatable, Sendable {
    public var title = ""
    /// nil: the sentence doesn't say.
    public var person: UUID?
    public var project: UUID?
    public var due: LocalDate?

    public init() {}

    public static func read(_ raw: String, book: Book, days: Days) -> CaptureLine {
        var line = CaptureLine()
        var rest = Text(raw)

        find: for person in book.people {
            for alias in person.aliases.map(NSRegularExpression.escapedPattern(for:)) {
                if rest.take(" @\(alias) ") != nil || rest.take("^ ל?\(alias)[:,]? (?=\\S)") != nil {
                    line.person = person.id
                    break find
                }
            }
        }

        // Before the project, so "in Harbor tomorrow" ends with the project.
        line.due = rest.day(days)

        // "#harbor", also the first letters of a name with its spaces left out.
        let places = book.projects.filter(\.canWrite)
        if let tag = rest.first(" #(\\S+) ")?[1]?.lowercased(),
           let project = places.first(where: { $0.name.lowercased().replacing(" ", with: "").hasPrefix(tag) }) {
            line.project = project.id
            // The rest of a longer name may follow the tag.
            let tail = project.name.split(separator: " ").dropFirst().map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: " ")
            if tail.isEmpty || rest.take(" #\\S+ \(tail) ") == nil { _ = rest.take(" #\\S+ ") }
        } else {
            // The longest name wins, so "Harbor Office" is not read as "Harbor".
            for project in places.sorted(by: { $0.name.count > $1.name.count }) where !project.name.isEmpty {
                let name = " (?:in |for |ב-?)?\(NSRegularExpression.escapedPattern(for: project.name))(?=[ ,.])"
                guard rest.first(name) != nil else { continue }
                line.project = project.id
                // At the end it only says where; inside a sentence the name belongs to it.
                _ = rest.take(name + "[,.]? $", unlessAll: true)
                break
            }
        }

        line.title = rest.title
        if line.person != nil, let first = line.title.first { line.title = first.uppercased() + line.title.dropFirst() }
        return line
    }

    /// The text with one space on both sides, so every word can be matched whole.
    private struct Text {
        var value: String

        init(_ raw: String) { value = " " + raw.split(whereSeparator: \.isWhitespace).joined(separator: " ") + " " }

        var title: String {
            value.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        }

        private func match(_ pattern: String) -> NSTextCheckingResult? {
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return regex?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        }

        private func groups(_ match: NSTextCheckingResult) -> [String?] {
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } }
        }

        func first(_ pattern: String) -> [String?]? { match(pattern).map(groups) }

        /// Finds the pattern and removes it. `unlessAll` keeps it when nothing else would be left.
        mutating func take(_ pattern: String, unlessAll: Bool = false) -> [String?]? {
            guard let match = match(pattern), let range = Range(match.range, in: value) else { return nil }
            let found = groups(match)
            let left = value.replacingCharacters(in: range, with: " ")
            if unlessAll, left.allSatisfy(\.isWhitespace) { return nil }
            value = left
            return found
        }

        private static let weekdays = ["sunday": 0, "monday": 1, "tuesday": 2, "wednesday": 3, "thursday": 4, "friday": 5, "saturday": 6,
                                       "ראשון": 0, "שני": 1, "שלישי": 2, "רביעי": 3, "חמישי": 4, "שישי": 5, "שבת": 6]
        private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

        mutating func day(_ days: Days) -> LocalDate? {
            let today = days.today
            if take(" (?:today|היום) ") != nil { return today }
            if take(" (?:tomorrow|מחר) ") != nil { return days.tomorrow }
            if take(" מחרתיים ") != nil { return today.adding(days: 2) }
            if take(" (?:next week|ב?שבוע הבא) ") != nil { return days.nextWeek }
            for pattern in [" (?:on |by )?(sunday|monday|tuesday|wednesday|thursday|friday|saturday) ",
                            " (?:ב|עד |עד ל)?(?:יום )(ראשון|שני|שלישי|רביעי|חמישי|שישי|שבת) ", " ב?(שבת) "] {
                if let name = first(pattern)?[1]?.lowercased(), let weekday = Self.weekdays[name] {
                    _ = take(pattern)
                    let ahead = (weekday - today.weekday + 7) % 7
                    return today.adding(days: ahead == 0 ? 7 : ahead)
                }
            }
            let date = " (?:on |by )?(\\d{1,2}) (jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]* "
            if let found = first(date), let day = found[1].flatMap(Int.init), let name = found[2]?.lowercased(),
               let month = Self.months.firstIndex(of: name) {
                // The next time that day comes; 29 Feb may be years away and is then left in the title.
                for year in today.year...(today.year + 1) {
                    if let result = LocalDate(year: year, month: month + 1, day: day), result >= today {
                        _ = take(date)
                        return result
                    }
                }
            }
            return nil
        }
    }
}
