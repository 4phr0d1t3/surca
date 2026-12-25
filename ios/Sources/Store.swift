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
    /// Goes up with every change. What a screen shows of a trip is read when
    /// it is drawn, after this: so it is drawn again when something changes.
    private var changes = 0

    let recorder = Recorder()
    let routes = Routes()
    let library = Library()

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
        changes += 1
    }

    /// `empty` if it cannot be read: a trip deleted while its page is open.
    /// Nothing is said, since this runs while a screen is drawn.
    private func read<T>(_ empty: T, _ get: (Journal) throws -> T) -> T {
        _ = changes
        return (try? get(journal)) ?? empty
    }

    func trip(_ index: UInt32) -> TripInfo? { trips.first { $0.index == index } }

    func days(_ trip: UInt32) -> [DaySummary] {
        read([]) { try $0.days(trip: trip) }
    }

    func page(_ trip: UInt32, _ day: Day) -> DayPage {
        read(DayPage(note: "", stops: [], photos: [])) { try $0.day(trip: trip, day: day) }
    }

    func track(_ trip: UInt32, _ day: Day) -> DayTrack {
        read(DayTrack(lines: [], meters: 0)) { try $0.dayTrack(trip: trip, day: day) }
    }

    /// Every stop of a trip, by day.
    func stops(_ trip: UInt32) -> [StopInfo] {
        read([]) { try $0.tripStops(trip: trip) }
    }

    /// The track of a whole trip, with fewer points: enough for a map of all
    /// of it.
    func wholeTrack(_ trip: UInt32) -> DayTrack {
        read(DayTrack(lines: [], meters: 0)) { try $0.tripTrack(trip: trip, most: 2000) }
    }

    /// Around today, in other years.
    var memories: [Memory] {
        read([]) { try $0.memories(today: today) }
    }

    /// The app is in front again: it may be another day.
    func wake() {
        today = .today
        recorder.flush()
        library.refresh()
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

    // MARK: The places of a day

    /// Adds a place, or changes one. False if it could not be saved.
    func save(
        _ stop: StopInfo?, trip: UInt32, day: Day, input: StopInput, visited: Bool, arrived: UInt16?
    ) -> Bool {
        run {
            if let stop {
                try $0.editStop(stop: stop.index, input: input)
                if stop.visited != visited || stop.arrived != arrived {
                    try $0.setVisited(stop: stop.index, visited: visited, arrived: arrived)
                }
                if stop.day != day {
                    // At the end of its new day.
                    try $0.moveStop(stop: stop.index, day: day, position: UInt32.max)
                }
            } else {
                let index = try $0.addStop(trip: trip, day: day, input: input)
                if visited {
                    try $0.setVisited(stop: index, visited: true, arrived: arrived)
                }
            }
        }
    }

    /// With the time, if it is today that the user got there.
    func setVisited(_ stop: StopInfo, _ visited: Bool) {
        let arrived: UInt16? = stop.day == today ? Date.now.minute : nil
        run { try $0.setVisited(stop: stop.index, visited: visited, arrived: arrived) }
    }

    func setTransport(_ stop: StopInfo, _ transport: TravelMode) {
        var input = stop.input
        input.transport = transport
        run { try $0.editStop(stop: stop.index, input: input) }
    }

    func move(_ stop: StopInfo, to position: Int) {
        run { try $0.moveStop(stop: stop.index, day: stop.day, position: UInt32(position)) }
    }

    func delete(_ stop: StopInfo) {
        run { try $0.deleteStop(stop: stop.index) }
    }

    func setNote(_ note: String, trip: UInt32, day: Day) {
        run { try $0.setDayNote(trip: trip, day: day, note: note) }
    }

    // MARK: Photos

    /// Links photos of the library to a day, each to its place if it can be
    /// told. False if it could not be saved.
    @discardableResult
    func addPhotos(_ photos: [PhotoInput], trip: UInt32, day: Day) -> Bool {
        run { _ = try $0.addPhotos(trip: trip, day: day, photos: photos) }
    }

    /// Of these photos of the library, the ones of this day.
    func suggested(_ candidates: [Candidate], trip: UInt32, day: Day) -> [PhotoInput] {
        attempt {
            try journal.suggestPhotos(
                trip: trip, day: day, candidates: candidates, utcOffset: day.date.utcOffset)
        } ?? []
    }

    func setStop(_ stop: UInt32?, of photo: PhotoInfo) {
        run { try $0.setPhotoStop(photo: photo.index, stop: stop) }
    }

    func remove(_ photo: PhotoInfo) {
        run { try $0.removePhotos(photos: [photo.index]) }
    }

    /// Keeps up the identifiers of a trip's photos: saves the ones of iCloud,
    /// and with them finds the photos again on a new iPhone.
    @MainActor
    func checkPhotos(_ trip: UInt32) async {
        guard library.canRead else { return }
        let photos = (try? journal.photos(trip: trip)) ?? []
        let found = await library.identifiers(of: photos)
        guard !found.cloud.isEmpty || !found.local.isEmpty else { return }
        // Nothing to say if the trip was deleted meanwhile.
        try? journal.setCloudIds(ids: found.cloud)
        try? journal.setLocalIds(ids: found.local)
        reload()
    }

    // MARK: Backup

    func backup() throws -> Data { try journal.backup() }

    /// Puts a backup in the place of everything. What went wrong, or nil.
    func restore(_ data: Data) -> String? {
        recorder.stop()
        defer {
            library.refresh()
            reload()
            readPreferences()
        }
        do {
            try journal.restore(data: data)
            return nil
        } catch {
            return Self.text(for: error)
        }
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
        if saved && UIApplication.shared.applicationState == .active { changes += 1 }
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

    static func text(for error: Error) -> String {
        switch error as? JournalError {
        case .EmptyName: String(localized: "It needs a name.")
        case .InvalidDates: String(localized: "Those dates are not valid.")
        case .DaysInUse: String(localized: "A day you are leaving out has something in it.")
        case .Io(let message): message
        case .InvalidBackup: String(localized: "This is not a Surca backup, or it is from a newer version.")
        case .NotFound, .OutsideTrip, .InvalidPlace, nil: "\(error)"
        }
    }
}
