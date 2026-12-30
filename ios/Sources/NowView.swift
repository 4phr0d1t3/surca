import SwiftUI
import UIKit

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
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack(path: nav.path(.now)) {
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
            .pages()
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

    var body: some View {
        if let trip = store.next {
            Section("Next trip") {
                NavigationLink(value: Page.trip(trip.index)) {
                    TripRow(trip: trip, detail: trip.firstDay.relative(to: store.today))
                }
            }
            TripSections(trip: trip)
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
                NavigationLink(value: Page.trip(trip.index)) {
                    TripRow(trip: trip, detail: today(of: trip))
                }
                if trip.lastDay.isBefore(store.today) {
                    Button {
                        store.setMoment(.betweenTrips)
                    } label: {
                        Label("End the trip", systemImage: "house")
                    }
                }
            }
            if trip.contains(store.today) {
                TodaySections(trip: trip)
            } else {
                RecordingSection(track: nil)
            }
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
        return String(localized: "Day \(trip.number(of: store.today)) of \(trip.length)")
    }
}

/// Today in the trip: where to go next, the GPS, what to write and the
/// photos.
private struct TodaySections: View {
    @Environment(Store.self) private var store
    let trip: TripInfo

    var body: some View {
        let page = store.page(trip.index, store.today)
        NextStopSection(trip: trip, stops: page.stops)
        RecordingSection(track: store.track(trip.index, store.today))
        NoteSection(trip: trip.index, day: store.today, note: page.note)
            .id(store.today)
        PhotosSection(trip: trip, day: store.today, photos: page.photos)
    }
}

/// The first place of today not visited yet, and marking the one where the
/// user is.
private struct NextStopSection: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let trip: TripInfo
    let stops: [StopInfo]
    @State private var locator = Locator()
    @State private var locating = false
    @State private var lost = false

    var body: some View {
        Section("Today") {
            if let i = stops.firstIndex(where: { !$0.visited }) {
                let stop = stops[i]
                let legs = i > 0 ? LegKey.all([stops[i - 1], stop]) : []
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next place")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(verbatim: stop.name)
                        .font(.title3.weight(.semibold))
                    if let planned = stop.planned {
                        Label {
                            Text(verbatim: planned.time)
                        } icon: {
                            Image(systemName: "clock")
                        }
                        .font(.subheadline)
                    }
                    if let key = legs.first {
                        Label {
                            Text(verbatim: store.routes.leg(key).text)
                        } icon: {
                            Image(systemName: stop.transport.icon)
                        }
                        .font(.subheadline)
                    }
                    if !stop.note.isEmpty { Text(verbatim: stop.note).font(.subheadline) }
                }
                .task(id: legs) { await store.routes.load(legs) }
                Button { stop.openDirections() } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond")
                }
                Button { store.setVisited(stop, true) } label: {
                    Label("I'm here", systemImage: "checkmark.circle")
                }
                .tint(Look.green)
            }
            NavigationLink(value: Page.day(trip.index, store.today)) {
                Label("All of today", systemImage: "list.bullet")
            }
            Button { mark() } label: {
                Label("Mark where I am", systemImage: "mappin.and.ellipse")
            }
            .disabled(locating)
            .alert("Surca can't see your location", isPresented: $lost) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Allow it in the iPhone's Settings, or add the place by its name.")
            }
        }
    }

    private func mark() {
        locating = true
        Task {
            if let place = await locator.find() {
                nav.sheet = .here(trip, store.today, place)
            } else {
                lost = true
            }
            locating = false
        }
    }
}

/// The GPS and what it recorded today.
private struct RecordingSection: View {
    @Environment(Store.self) private var store
    /// Nil on a day out of the trip.
    let track: DayTrack?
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
            if let track, !track.lines.isEmpty {
                LabeledContent {
                    Text(verbatim: track.meters.asDistance)
                } label: {
                    Label("Today", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                StopsMap(stops: [], plan: [], track: track)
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
}

/// Days of past trips around this date, and the last trips.
private struct BetweenSections: View {
    @Environment(Store.self) private var store

    var body: some View {
        let memories = store.memories
        if !memories.isEmpty {
            Section("Around this day") {
                ForEach(memories, id: \.trip) { memory in
                    if let trip = store.trip(memory.trip) {
                        NavigationLink(value: Page.relive(memory.trip, memory.day)) {
                            MemoryRow(trip: trip, memory: memory)
                        }
                    }
                }
            }
        }
        if store.past.isEmpty {
            EmptySection(
                title: "No memories yet",
                symbol: "photo.on.rectangle.angled",
                text: "The trips you finish wait here to relive them.")
        } else {
            Section("Your last trips") {
                ForEach(store.past.prefix(5), id: \.index) { trip in
                    NavigationLink(value: Page.trip(trip.index)) {
                        TripRow(trip: trip, detail: trip.lastDay.relative(to: store.today))
                    }
                }
            }
        }
    }
}

/// A day of another year: "2 years ago", its photo and its trip.
private struct MemoryRow: View {
    @Environment(Store.self) private var store
    let trip: TripInfo
    let memory: Memory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo = store.page(trip.index, memory.day).photos.first {
                PhotoThumb(id: photo.localId)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Text(verbatim: ago)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.tint)
            Text(verbatim: trip.name)
                .font(.headline)
            Text(verbatim: memory.day.long)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// "1 year ago", in the iPhone's language.
    private var ago: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(year: -Int(memory.years)))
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
