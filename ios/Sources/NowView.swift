import CoreLocation
import MapKit
import SwiftUI

extension Moment {
    static let all: [Moment] = [.planning, .traveling, .betweenTrips]

    var title: LocalizedStringKey {
        switch self {
        case .planning: "Planning"
        case .traveling: "Traveling"
        case .betweenTrips: "Between trips"
        }
    }
}

/// The main screen: what matters in the user's moment, which they choose.
struct NowView: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(
                        "Your moment",
                        selection: Binding(
                            get: { store.status.moment },
                            set: { store.setMoment($0) })
                    ) {
                        ForEach(Moment.all, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if store.status.moment != .traveling, let trip = store.toStart {
                    StartSection(trip: trip)
                }
                switch store.status.moment {
                case .planning: PlanningSections()
                case .traveling: TravelingSections()
                case .betweenTrips: BetweenSections()
                }
            }
            .navigationTitle("Now")
            .modifier(NewTripButton())
        }
    }
}

/// "+" in the navigation bar; on the Duo it is in the column.
struct NewTripButton: ViewModifier {
    @Environment(Nav.self) private var nav

    func body(content: Content) -> some View {
        content.toolbar {
            if !nav.rail {
                ToolbarItem(placement: .primaryAction) {
                    Button("New trip", systemImage: "plus") { nav.sheet = .newTrip }
                }
            }
        }
    }
}

/// A trip goes on today: only suggested, the user decides.
private struct StartSection: View {
    @Environment(Store.self) private var store
    let trip: TripInfo

    var body: some View {
        Section {
            Button {
                store.setMoment(.traveling)
            } label: {
                Label("Start traveling", systemImage: "airplane.departure")
            }
        } header: {
            Text(verbatim: trip.name)
        } footer: {
            Text("This trip goes on today.")
        }
    }
}

private struct PlanningSections: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        if let trip = store.next {
            Section("Next trip") {
                Button { nav.sheet = .editTrip(trip) } label: {
                    TripRow(trip: trip, detail: trip.firstDay.relative(to: store.today))
                }
                .buttonStyle(.plain)
            }
        } else {
            EmptySection(
                title: "No trips ahead",
                symbol: "map",
                text: "Add one with its dates to start planning it.")
        }
    }
}

private struct TravelingSections: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let trip = store.traveled {
            Section {
                TripRow(trip: trip, detail: today(of: trip))
                if trip.lastDay.isBefore(store.today) {
                    Button {
                        store.setMoment(.betweenTrips)
                    } label: {
                        Label("End the trip", systemImage: "house")
                    }
                }
            }
            RecordingSection()
        } else {
            EmptySection(
                title: "No trip today",
                symbol: "suitcase",
                text: "Add one with today's date to record it.")
        }
    }

    /// "Day 2 of 5", or how far it is.
    private func today(of trip: TripInfo) -> String {
        guard trip.contains(store.today) else {
            return trip.lastDay.isBefore(store.today)
                ? String(localized: "The trip is over")
                : trip.firstDay.relative(to: store.today)
        }
        let day = store.today.days(since: trip.firstDay) + 1
        let days = trip.lastDay.days(since: trip.firstDay) + 1
        return String(localized: "Day \(day) of \(days)")
    }
}

/// The GPS and what it recorded today.
private struct RecordingSection: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    /// The battery warning, only the first time.
    @AppStorage("batteryWarned") private var warned = false
    @State private var warning = false

    var body: some View {
        Section {
            Toggle(
                isOn: Binding(
                    get: { store.recorder.on },
                    set: { on in
                        if on && !warned {
                            warning = true
                        } else {
                            store.setRecording(on)
                        }
                    })
            ) {
                Label("Record my route", systemImage: "location")
            }
            .tint(store.accent)
            .alert("The GPS uses more battery", isPresented: $warning) {
                Button("Turn on") {
                    warned = true
                    store.setRecording(true)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Turn it on when you go out and off when you are done. Without it, you can still mark the places you visit.")
            }
            .alert(
                problemTitle,
                isPresented: Binding(
                    get: { store.recorder.problem != nil },
                    set: { if !$0 { store.recorder.problem = nil } })
            ) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Surca needs your precise location, while using the app, to record your route.")
            }
            if !store.todayTrack.lines.isEmpty {
                LabeledContent {
                    Text(distance)
                } label: {
                    Label("Today", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                TrackMap(track: store.todayTrack)
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
            }
        } header: {
            Text("GPS")
        } footer: {
            Text("The GPS uses more battery. It goes on with the screen locked, and stops if you close the app.")
        }
    }

    private var problemTitle: LocalizedStringKey {
        store.recorder.problem == .approximate ? "Your location is not precise" : "Surca can't see your location"
    }

    /// In the iPhone's units.
    private var distance: String {
        Measurement(value: store.todayTrack.meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}

/// What was recorded, one continuous line per recording.
struct TrackMap: View {
    @Environment(Store.self) private var store
    let track: DayTrack

    var body: some View {
        Map {
            ForEach(track.lines.indices, id: \.self) { i in
                MapPolyline(coordinates: track.lines[i].map(\.place.location))
                    .stroke(store.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            UserAnnotation()
        }
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

private struct BetweenSections: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        if store.past.isEmpty {
            EmptySection(
                title: "No memories yet",
                symbol: "photo.on.rectangle.angled",
                text: "The trips you finish wait here to relive them.")
        } else {
            Section("Your last trips") {
                ForEach(store.past.prefix(5), id: \.index) { trip in
                    Button { nav.sheet = .editTrip(trip) } label: {
                        TripRow(trip: trip, detail: trip.lastDay.relative(to: store.today))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct EmptySection: View {
    let title: LocalizedStringKey
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        Section {
            ContentUnavailableView(title, systemImage: symbol, description: Text(text))
        }
        .listRowBackground(Color.clear)
    }
}
