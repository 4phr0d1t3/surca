import Foundation

/// Rust keeps days as a year, a month and a day; SwiftUI's pickers and
/// formats use `Date`.
extension Day {
    /// Always the Gregorian one, as Rust's: the iPhone's may be another.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static var today: Day { Day(.now) }

    init(_ date: Date) {
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(
            year: Int32(parts.year ?? 1970),
            month: UInt32(parts.month ?? 1),
            day: UInt32(parts.day ?? 1))
    }

    /// Noon of the day here: no change of clocks moves it to another.
    var date: Date {
        let parts = DateComponents(year: Int(year), month: Int(month), day: Int(day), hour: 12)
        return Self.calendar.date(from: parts) ?? .now
    }

    /// Days from `other` to this one; negative if it was before.
    func days(since other: Day) -> Int {
        Self.calendar.dateComponents([.day], from: other.date, to: date).day ?? 0
    }

    func isBefore(_ other: Day) -> Bool { days(since: other) < 0 }

    /// "Tomorrow", "In 5 days", "3 days ago", in the iPhone's language.
    func relative(to today: Day) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: days(since: today)))
    }
}

extension TripInfo {
    func contains(_ day: Day) -> Bool {
        !day.isBefore(firstDay) && !lastDay.isBefore(day)
    }

    /// "10 – 14 Mar 2027", or the only day.
    var dates: String {
        guard firstDay != lastDay else {
            return firstDay.date.formatted(date: .abbreviated, time: .omitted)
        }
        return (firstDay.date..<lastDay.date).formatted(date: .abbreviated, time: .omitted)
    }
}
