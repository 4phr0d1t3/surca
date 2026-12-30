import MapKit
import SwiftUI

/// The day between arrows: one back, one forward.
struct DaySwitcher: View {
    let trip: TripInfo
    /// The ones to go through, in order.
    let days: [Day]
    @Binding var day: Day

    var body: some View {
        let i = days.firstIndex(of: day)
        HStack {
            arrow("chevron.left", "Previous day", to: i.map { $0 - 1 })
            VStack(spacing: 2) {
                Text(verbatim: day.long)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Day \(trip.number(of: day)) of \(trip.length)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            arrow("chevron.right", "Next day", to: i.map { $0 + 1 })
        }
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, to i: Int?) -> some View {
        let target = i.flatMap { days.indices.contains($0) ? days[$0] : nil }
        return Button {
            if let target { day = target }
        } label: {
            Image(systemName: symbol)
                .fontWeight(.semibold)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        // Each its own button inside the row.
        .buttonStyle(.borderless)
        .disabled(target == nil)
        .accessibilityLabel(Text(label))
    }
}

/// A day of a trip: its map, its places in order, what the user wrote and
/// the photos.
struct DayPageView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let index: UInt32
    @State private var day: Day

    init(index: UInt32, first: Day) {
        self.index = index
        _day = State(initialValue: first)
    }

    var body: some View {
        List {
            // None for a moment while it closes, if the trip was deleted.
            if let trip = store.trip(index) {
                content(trip)
            }
        }
        .navigationTitle(Text(verbatim: store.trip(index)?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !nav.rail {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add a place", systemImage: "plus") {
                        if let trip = store.trip(index) { nav.sheet = .newStop(trip, day) }
                    }
                }
            }
        }
        .onAppear { nav.shownDay = day }
        .onChange(of: day) { _, new in nav.shownDay = new }
        .onDisappear { nav.shownDay = nil }
        .task { await store.checkPhotos(index) }
    }

    @ViewBuilder
    private func content(_ trip: TripInfo) -> some View {
        let page = store.page(index, day)
        let track = store.track(index, day)
        let legs = LegKey.all(page.stops)
        Section {
            DaySwitcher(trip: trip, days: store.days(index).map(\.day), day: $day)
        }
        Section {
            StopsMap(
                stops: page.stops, plan: legs.map { store.routes.leg($0).path }, track: track,
                touched: { nav.sheet = .newStopAt(trip, day, $0) }
            )
            .frame(height: 300)
            .listRowInsets(EdgeInsets())
            // A new map for each day, with its places in view.
            .id(day)
            .task(id: legs) { await store.routes.load(legs) }
        } footer: {
            Text("Touch the map to add a place.")
        }
        Section {
            ForEach(Array(page.stops.enumerated()), id: \.element.index) { i, stop in
                StopRow(
                    trip: trip, stop: stop, number: i + 1, last: i + 1 == page.stops.count,
                    leg: i > 0 ? store.routes.leg(legs[i - 1]) : nil)
            }
            .onMove { from, to in
                guard let i = from.first else { return }
                // `to` counts the one that moves, still in its place.
                store.move(page.stops[i], to: to > i ? to - 1 : to)
            }
            Button {
                nav.sheet = .newStop(trip, day)
            } label: {
                Label("Add a place", systemImage: "plus")
            }
        } header: {
            Text("Places")
        } footer: {
            if page.stops.count > 1 {
                Text("Hold a place and drag it to change the order.")
            }
        }
        if !track.lines.isEmpty {
            Section {
                LabeledContent {
                    Text(verbatim: track.meters.asDistance)
                } label: {
                    Label("Recorded route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
            }
        }
        NoteSection(trip: index, day: day, note: page.note)
            .id(day)
        PhotosSection(trip: trip, day: day, photos: page.photos)
    }
}

/// A place of the day, with how to get to it from the one before.
struct StopRow: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let trip: TripInfo
    let stop: StopInfo
    let number: Int
    /// The last one of the day: it can't go down.
    let last: Bool
    /// Nil for the first one of the day.
    let leg: Leg?
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let leg { way(leg) }
            HStack(spacing: 12) {
                Button { nav.sheet = .editStop(trip, stop) } label: { place }
                    .buttonStyle(.plain)
                Button { store.setVisited(stop, !stop.visited) } label: {
                    Image(systemName: stop.visited ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(stop.visited ? Look.green : Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Visited"))
                .accessibilityAddTraits(stop.visited ? .isSelected : [])
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deleting = true }
                .tint(Look.red)
            Button("Directions", systemImage: "arrow.triangle.turn.up.right.diamond") { stop.openDirections() }
                .tint(.blue)
        }
        // The same as dragging it, without dragging.
        .contextMenu {
            Button("Move up", systemImage: "arrow.up") { store.move(stop, to: number - 2) }
                .disabled(number == 1)
            Button("Move down", systemImage: "arrow.down") { store.move(stop, to: number) }
                .disabled(last)
        }
        .confirmationDialog("Delete this place?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete place", role: .destructive) { store.delete(stop) }
        } message: {
            Text("Its photos stay in the day.")
        }
    }

    private var place: some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(stop.visited ? Look.green.ink : store.accent.ink)
                .frame(width: 28, height: 28)
                .background(stop.visited ? Look.green : store.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: stop.name)
                    .font(.body.weight(.medium))
                if let minute = stop.arrived ?? stop.planned {
                    Text(verbatim: minute.time)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !stop.note.isEmpty {
                    Text(verbatim: stop.note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// How long and how far, and a menu to change how.
    private func way(_ leg: Leg) -> some View {
        Menu {
            Picker(
                "How to get there",
                selection: Binding(
                    get: { stop.transport },
                    set: { store.setTransport(stop, $0) })
            ) {
                ForEach(TravelMode.all, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: stop.transport.icon)
                Text(verbatim: leg.text)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .font(.footnote.weight(.medium))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("How to get there"))
        .accessibilityValue(Text(stop.transport.title) + Text(verbatim: ", " + leg.text))
    }
}

/// What the user writes about a day. It is saved by itself: when the writing
/// stops, and when the screen or the app is left.
struct NoteSection: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    let trip: UInt32
    let day: Day
    /// The one saved.
    let note: String
    @State private var text: String
    @State private var saved: String
    @FocusState private var writing: Bool

    init(trip: UInt32, day: Day, note: String) {
        self.trip = trip
        self.day = day
        self.note = note
        _text = State(initialValue: note)
        _saved = State(initialValue: note)
    }

    var body: some View {
        Section("Journal") {
            TextField("Write about this day", text: $text, axis: .vertical)
                .lineLimit(3...)
                .focused($writing)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        if writing {
                            Spacer()
                            Button("Done") { writing = false }
                        }
                    }
                }
                .task(id: text) {
                    guard text != saved else { return }
                    try? await Task.sleep(for: .seconds(1))
                    if !Task.isCancelled { save() }
                }
                // Written in another screen.
                .onChange(of: note) { _, new in
                    if !writing {
                        text = new
                        saved = new
                    }
                }
                .onChange(of: phase) { _, now in
                    if now != .active { save() }
                }
                .onDisappear { save() }
        }
    }

    private func save() {
        guard text != saved else { return }
        saved = text
        store.setNote(text, trip: trip, day: day)
    }
}
