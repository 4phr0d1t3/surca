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

    /// The day `count` days from this one.
    func adding(_ count: Int) -> Day {
        Day(Self.calendar.date(byAdding: .day, value: count, to: date) ?? date)
    }

    /// "Wednesday, March 10".
    var long: String { date.formatted(.dateTime.weekday(.wide).day().month(.wide)) }

    /// "Wed, Mar 10".
    var short: String { date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }

    func isBefore(_ other: Day) -> Bool { days(since: other) < 0 }

    /// "Tomorrow", "In 5 days", "3 days ago", in the iPhone's language.
    func relative(to today: Day) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: days(since: today)))
    }
}

extension Date {
    /// Minutes ahead of UTC here, that day.
    var utcOffset: Int16 { Int16(TimeZone.current.secondsFromGMT(for: self) / 60) }

    /// The minute of the day on this iPhone's clock.
    var minute: UInt16 {
        let parts = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: self)
        return UInt16((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// Any day at that minute, for the time pickers.
    init(minute: UInt16) {
        // A day without a change of clocks.
        let parts = DateComponents(
            year: 2001, month: 1, day: 15, hour: Int(minute) / 60, minute: Int(minute) % 60)
        self = Calendar(identifier: .gregorian).date(from: parts) ?? .now
    }
}

extension UInt16 {
    /// A minute of the day as a time: "9:30 AM", "9:30".
    var time: String { Date(minute: self).formatted(date: .omitted, time: .shortened) }
}

extension TripInfo {
    func contains(_ day: Day) -> Bool {
        !day.isBefore(firstDay) && !lastDay.isBefore(day)
    }

    /// Which day of the trip it is, from 1.
    func number(of day: Day) -> Int { day.days(since: firstDay) + 1 }

    /// How many days it has.
    var length: Int { number(of: lastDay) }

    /// Something happened in it.
    var lived: Bool { visited > 0 || photos > 0 }

    /// "10 – 14 Mar 2027", or the only day.
    var dates: String {
        guard firstDay != lastDay else {
            return firstDay.date.formatted(date: .abbreviated, time: .omitted)
        }
        return (firstDay.date..<lastDay.date).formatted(date: .abbreviated, time: .omitted)
    }
}
