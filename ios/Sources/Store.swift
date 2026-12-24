import SwiftUI
import UIKit

/// The user's data as the screens see it: `Journal` (Rust) keeps it, and
/// this reads it again after every change.
@Observable
final class Store {
    /// Said once for the whole app (`ErrorAlert`).
    var error: String?

    private(set) var today = Day.today
    private(set) var trips: [TripInfo] = []
    private(set) var status = Status(moment: .planning, trip: nil, recording: false)
    /// A trip that goes on today, to suggest starting it.
    private(set) var toStart: TripInfo?
    /// What the GPS recorded today in the trip being traveled.
    private(set) var todayTrack = DayTrack(lines: [], meters: 0)

    let recorder = Recorder()

    /// The app's color: 0 the system's, `n` the list's `n - 1`, 255 the
    /// user's own.
    private(set) var accentIndex: UInt8 = 0
    /// The user's own color, red, green and blue (Rust's Vec<u8> arrives as
    /// Data).
    private var accentRGB = Data([0, 0, 0])
    /// Asks for Face ID, Touch ID or the passcode when the app opens.
    private(set) var locked = false

    @ObservationIgnored private let journal: Journal

    init() throws {
        let dir = URL.applicationSupportDirectory.appending(path: "Surca", directoryHint: .isDirectory)
        journal = try Journal.open(dir: dir.path(percentEncoded: false))
        recorder.save = { [weak self] trip, points, starts in
            self?.saveTrack(trip, points, starts) ?? false
        }
        recorder.changed = { [weak self] on in
            self?.run { try $0.setRecording(on: on) }
        }
        reload()
        readPreferences()
    }

    // MARK: Reading

    func reload() {
        trips = journal.trips()
        status = journal.status()
        let index = attempt { try journal.tripToStart(today: today) } ?? nil
        toStart = trips.first { $0.index == index }
        readTrack()
    }

    private func readTrack() {
        guard let trip = traveled, trip.contains(today) else {
            todayTrack = DayTrack(lines: [], meters: 0)
            return
        }
        todayTrack = attempt { try journal.dayTrack(trip: trip.index, day: today) } ?? todayTrack
    }

    /// The app is in front again: it may be another day.
    func wake() {
        today = .today
        recorder.flush()
        reload()
    }

    /// The trip being traveled.
    var traveled: TripInfo? {
        guard status.moment == .traveling else { return nil }
        return trips.first { $0.index == status.trip }
    }

    /// The next trip, or the one going on: the first to start of those that
    /// have not ended.
    var next: TripInfo? { trips.last { !$0.lastDay.isBefore(today) } }

    /// The latest first.
    var past: [TripInfo] { trips.filter { $0.lastDay.isBefore(today) } }

    /// The soonest first.
    var upcoming: [TripInfo] { trips.filter { !$0.lastDay.isBefore(today) }.reversed() }

    // MARK: Changes

    /// Starting to travel takes the trip that goes on today, if there is
    /// one. Any other moment turns the GPS off.
    func setMoment(_ moment: Moment) {
        guard moment != status.moment || (moment == .traveling && status.trip == nil) else { return }
        recorder.stop()
        run {
            let trip = try moment == .traveling ? $0.tripToStart(today: today) : nil
            try $0.setMoment(moment: moment, trip: trip)
        }
    }

    /// Adds a trip, or changes one. False if it could not be saved.
    func save(_ trip: TripInfo?, name: String, first: Day, last: Day) -> Bool {
        let saved = run {
            if let trip {
                try $0.editTrip(trip: trip.index, name: name, firstDay: first, lastDay: last)
            } else {
                _ = try $0.addTrip(name: name, firstDay: first, lastDay: last)
            }
        }
        // Traveling and waiting for a trip: this one may be it.
        if status.moment == .traveling && status.trip == nil && toStart != nil {
            setMoment(.traveling)
        }
        return saved
    }

    func delete(_ trip: TripInfo) {
        if status.trip == trip.index { recorder.stop() }
        run { try $0.deleteTrip(trip: trip.index) }
    }

    // MARK: The GPS

    func setRecording(_ on: Bool) {
        if on {
            guard let trip = traveled else { return }
            recorder.start(trip: trip.index)
        } else {
            recorder.stop()
            run { try $0.setRecording(on: false) }
        }
    }

    /// The app was closed with the GPS on: it goes on from here.
    func resumeRecording() {
        guard status.recording, let trip = traveled else { return }
        recorder.start(trip: trip.index)
    }

    private func saveTrack(_ trip: UInt32, _ points: [TrackPoint], _ starts: Bool) -> Bool {
        let saved = attempt {
            try journal.addTrack(trip: trip, points: points, starts: starts)
            return true
        } ?? false
        // With the screen off there is nobody to draw it for.
        if saved && UIApplication.shared.applicationState == .active { readTrack() }
        return saved
    }

    // MARK: Preferences

    var accent: Color {
        switch accentIndex {
        case Self.ownAccent where accentRGB.count == 3:
            Color(red: Double(accentRGB[0]) / 255, green: Double(accentRGB[1]) / 255, blue: Double(accentRGB[2]) / 255)
        case let n where n > 0 && Int(n) <= Look.colors.count:
            Color(hex: Look.colors[Int(n) - 1])
        // The system's blue itself: `.accentColor` follows the tint, which
        // is this very color.
        default: Color(uiColor: .systemBlue)
        }
    }
    static let ownAccent: UInt8 = 255

    private func readPreferences() {
        accentIndex = journal.accent()
        accentRGB = journal.accentRgb()
        locked = journal.locked()
    }

    func setAccent(_ index: UInt8) {
        run { try $0.setAccent(accent: index) }
        readPreferences()
    }

    /// Makes `color` the app's own accent.
    func setAccent(_ color: Color) {
        var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: nil) else { return }
        // The picker's colors can be outside sRGB.
        func byte(_ x: CGFloat) -> UInt8 { UInt8((min(max(x, 0), 1) * 255).rounded()) }
        run { try $0.setAccentRgb(red: byte(r), green: byte(g), blue: byte(b)) }
        readPreferences()
    }

    func setLocked(_ on: Bool) {
        run { try $0.setLocked(locked: on) }
        readPreferences()
    }

    // MARK: Errors

    /// Makes a change and reads everything again. False if it failed, which
    /// the user is told.
    @discardableResult
    private func run(_ change: (Journal) throws -> Void) -> Bool {
        let done = attempt {
            try change(journal)
            return true
        } ?? false
        reload()
        return done
    }

    private func attempt<T>(_ action: () throws -> T) -> T? {
        do {
            return try action()
        } catch {
            self.error = Self.text(for: error)
            return nil
        }
    }

    private static func text(for error: Error) -> String {
        switch error as? JournalError {
        case .EmptyName: String(localized: "The trip needs a name.")
        case .InvalidDates: String(localized: "Those dates are not valid.")
        case .DaysInUse: String(localized: "A day you are leaving out has something in it.")
        case .Io(let message): message
        case .NotFound, .OutsideTrip, .InvalidPlace, nil: "\(error)"
        }
    }
}
