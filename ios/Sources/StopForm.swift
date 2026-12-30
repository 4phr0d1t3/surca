import CoreLocation
import MapKit
import SwiftUI

/// A place before it is a stop: found by its name, or touched on the map.
struct PlaceDraft {
    /// Empty: looked for by its coordinates.
    var name: String
    var place: Coordinate
}

/// Adds a place to a day, or changes one.
struct StopForm: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: TripInfo
    let stop: StopInfo?
    let draft: PlaceDraft

    @State private var name: String
    @State private var note: String
    @State private var day: Day
    @State private var transport: TravelMode
    @State private var timed: Bool
    @State private var time: Date
    @State private var visited: Bool
    @State private var arrivalKnown: Bool
    @State private var arrival: Date
    @State private var deleting = false
    @State private var asking = false
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?

    /// `arriving`: the user is there now.
    init(trip: TripInfo, day: Day, stop: StopInfo?, draft: PlaceDraft, arriving: Bool = false) {
        self.trip = trip
        self.stop = stop
        self.draft = draft
        _name = State(initialValue: draft.name)
        _note = State(initialValue: stop?.note ?? "")
        _day = State(initialValue: day)
        _transport = State(initialValue: stop?.transport ?? .unset)
        _timed = State(initialValue: stop?.planned != nil)
        _time = State(initialValue: Date(minute: stop?.planned ?? 9 * 60))
        _visited = State(initialValue: stop?.visited ?? arriving)
        _arrivalKnown = State(initialValue: stop?.arrived != nil || arriving)
        _arrival = State(initialValue: Date(minute: stop?.arrived ?? stop?.planned ?? Date.now.minute))
    }

    private var written: [AnyHashable] {
        let what: [AnyHashable] = [name, note, day, transport]
        let when: [AnyHashable] = [timed, time, visited, arrivalKnown, arrival]
        return what + when
    }
    private var changed: Bool { opened != nil && opened != written }
    private var ready: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .submitLabel(.done)
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: draft.place.location, latitudinalMeters: 800, longitudinalMeters: 800))) {
                    Marker(coordinate: draft.place.location) { Text(verbatim: name) }
                        .tint(store.accent)
                }
                .frame(height: 180)
                .listRowInsets(EdgeInsets())
                Button("Directions", systemImage: "arrow.triangle.turn.up.right.diamond") {
                    draft.place.mapItem(named: name)
                        .openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: transport.mapsMode])
                }
            }
            Section {
                Picker("Day", selection: $day) {
                    ForEach(0..<trip.length, id: \.self) { i in
                        let option = trip.firstDay.adding(i)
                        Text(verbatim: option.short).tag(option)
                    }
                }
                Picker("How to get there", selection: $transport) {
                    ForEach(TravelMode.all, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }
                Toggle("Planned time", isOn: $timed.animation(Motion.calm(.default)))
                    .tint(store.accent)
                if timed {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                }
            }
            Section {
                Toggle("Visited", isOn: $visited.animation(Motion.calm(.default)))
                    .tint(Look.green)
                if visited {
                    Toggle("Arrival time", isOn: $arrivalKnown.animation(Motion.calm(.default)))
                        .tint(store.accent)
                    if arrivalKnown {
                        DatePicker("Arrived at", selection: $arrival, displayedComponents: .hourAndMinute)
                    }
                }
            }
            Section("Note") {
                TextField("What you want to remember", text: $note, axis: .vertical)
                    .lineLimit(3...)
            }
            if stop != nil {
                Section {
                    Button("Delete place", role: .destructive) { deleting = true }
                }
            }
        }
        .task {
            guard name.isEmpty, let found = await draft.place.name(), name.isEmpty else { return }
            // Found by the app, not written by the user.
            let untouched = !changed
            name = found
            if untouched { opened = written }
        }
        .onAppear { if opened == nil { opened = written } }
        .keepsChanges(changed, asking: $asking) { dismiss() }
        .navigationTitle(stop == nil ? "New place" : "Edit place")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if changed { asking = true } else { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .tint(Look.green)
                    .disabled(!ready)
            }
        }
        .modifier(ErrorAlert())
        .confirmationDialog("Delete this place?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete place", role: .destructive) {
                if let stop { store.delete(stop) }
                dismiss()
            }
        } message: {
            Text("Its photos stay in the day.")
        }
    }

    private func save() {
        let input = StopInput(
            name: name, note: note, place: draft.place, transport: transport,
            planned: timed ? time.minute : nil)
        let saved = store.save(
            stop, trip: trip.index, day: day, input: input,
            visited: visited, arrived: visited && arrivalKnown ? arrival.minute : nil)
        if saved { dismiss() }
    }
}

extension Coordinate {
    /// What Apple Maps calls it. Nil without internet, or in the middle of
    /// nowhere.
    func name() async -> String? {
        let here = CLLocation(latitude: latitude, longitude: longitude)
        guard let found = try? await CLGeocoder().reverseGeocodeLocation(here).first else { return nil }
        return found.areasOfInterest?.first ?? found.name ?? found.locality
    }
}

/// Looks for a place by its name with Apple Maps.
struct PlaceSearchView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: TripInfo
    let day: Day
    @State private var text = ""
    @State private var search = PlaceSearch()
    /// The one picked: the form takes this one's place in the sheet.
    @State private var draft: PlaceDraft?
    @FocusState private var typing: Bool

    var body: some View {
        if let draft {
            StopForm(trip: trip, day: day, stop: nil, draft: draft)
        } else {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Place or address", text: $text)
                            .focused($typing)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                    }
                } footer: {
                    if search.failed { Text("Couldn't search. Check your connection.") }
                }
                Section {
                    ForEach(search.results, id: \.self) { result in
                        Button {
                            Task { draft = await search.place(of: result) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: result.title)
                                if !result.subtitle.isEmpty {
                                    Text(verbatim: result.subtitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .onAppear {
                search.look(near: near)
                typing = true
            }
            .onChange(of: text) { _, new in search.look(for: new) }
            .navigationTitle("Add a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    /// The last place of the day, or of the trip up to then: the next one is
    /// likely close to it.
    private var near: Coordinate? {
        let stops = store.stops(trip.index)
        return (stops.last { !day.isBefore($0.day) } ?? stops.first)?.place
    }
}

/// Apple Maps' suggestions while the user types.
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var failed = false
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = [.pointOfInterest, .address]
        completer.delegate = self
    }

    func look(near place: Coordinate?) {
        guard let place else { return }
        completer.region = MKCoordinateRegion(
            center: place.location, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
    }

    func look(for text: String) {
        failed = false
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            completer.cancel()
            results = []
        } else {
            completer.queryFragment = text
        }
    }

    /// Nil if it could not be found.
    @MainActor
    func place(of result: MKLocalSearchCompletion) async -> PlaceDraft? {
        let search = MKLocalSearch(request: MKLocalSearch.Request(completion: result))
        guard let item = try? await search.start().mapItems.first else {
            failed = true
            return nil
        }
        return PlaceDraft(name: item.name ?? result.title, place: Coordinate(item.placemark.coordinate))
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
        failed = false
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        // Nothing found for this text is an error too: only the connection
        // is worth saying.
        failed = (error as NSError).domain == NSURLErrorDomain
            || (error as? MKError)?.code == .serverFailure
    }
}

/// Where the user is, once: to mark a place without the GPS on.
final class Locator: NSObject, CLLocationManagerDelegate {
    /// Made when it is needed, not every time a screen is drawn.
    private lazy var manager = CLLocationManager()
    private var waiting: CheckedContinuation<Coordinate?, Never>?

    /// Nil if it cannot be known, or the user does not allow it.
    @MainActor
    func find() async -> Coordinate? {
        guard waiting == nil else { return nil }
        return await withCheckedContinuation { answer in
            waiting = answer
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.delegate = self
            ask()
        }
    }

    private func ask() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: finish(nil)
        }
    }

    private func finish(_ place: Coordinate?) {
        waiting?.resume(returning: place)
        waiting = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // It also comes with the delegate, before the user has answered.
        if waiting != nil && manager.authorizationStatus != .notDetermined { ask() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last.map { Coordinate($0.coordinate) })
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }
}
