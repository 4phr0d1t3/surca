import SwiftUI

/// A trip again, day by day: the way planned and the one made, the places
/// with their photos, and what the user wrote.
struct ReliveView: View {
    @Environment(Store.self) private var store
    let index: UInt32
    /// Nil: the first one with something.
    @State private var day: Day?

    init(index: UInt32, first: Day?) {
        self.index = index
        _day = State(initialValue: first)
    }

    /// The ones where something happened.
    private var days: [Day] {
        store.days(index).filter { summary in
            summary.visited > 0 || summary.photos > 0 || summary.hasNote
                || !store.track(index, summary.day).lines.isEmpty
        }
        .map(\.day)
    }

    var body: some View {
        let days = self.days
        List {
            if let trip = store.trip(index), let shown = day ?? days.first {
                Section {
                    DaySwitcher(
                        trip: trip, days: days,
                        day: Binding(get: { shown }, set: { day = $0 }))
                }
                RelivedDay(trip: trip, day: shown)
            }
        }
        .navigationTitle(Text(verbatim: store.trip(index)?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.checkPhotos(index) }
    }
}

private struct RelivedDay: View {
    @Environment(Store.self) private var store
    let trip: TripInfo
    let day: Day

    var body: some View {
        let page = store.page(trip.index, day)
        let track = store.track(trip.index, day)
        let legs = LegKey.all(page.stops)
        let visited = page.stops.filter(\.visited)
        let missed = page.stops.filter { !$0.visited }
        // Of no place, or of one never marked as visited.
        let names = Set(visited.map(\.index))
        let loose = page.photos.filter { photo in !(photo.stop.map { names.contains($0) } ?? false) }

        if !page.stops.isEmpty || !track.lines.isEmpty {
            Section {
                StopsMap(stops: page.stops, plan: legs.map { store.routes.leg($0).path }, track: track)
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
                    .id(day)
                    .task(id: legs) { await store.routes.load(legs) }
                if !track.lines.isEmpty {
                    LabeledContent {
                        Text(verbatim: track.meters.asDistance)
                    } label: {
                        Label("Recorded route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                }
            } footer: {
                if !track.lines.isEmpty && page.stops.count > 1 {
                    Text("Dashed, what you planned. Solid, the way you went.")
                }
            }
        }
        if !page.note.isEmpty {
            Section("Journal") {
                Text(verbatim: page.note)
                    .textSelection(.enabled)
            }
        }
        ForEach(visited, id: \.index) { stop in
            Section {
                VisitedStop(stop: stop)
                let photos = page.photos.filter { $0.stop == stop.index }
                if !photos.isEmpty {
                    PhotoGrid(trip: trip, day: day, photos: photos)
                }
            }
        }
        if !loose.isEmpty {
            Section("Along the way") {
                PhotoGrid(trip: trip, day: day, photos: loose)
            }
        }
        if !missed.isEmpty {
            Section("For another time") {
                ForEach(missed, id: \.index) { VisitedStop(stop: $0) }
            }
        }
    }
}

/// A place of the past, and how to go back to it.
private struct VisitedStop: View {
    let stop: StopInfo

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: stop.name)
                    .font(.headline)
                if let arrived = stop.arrived {
                    Text(verbatim: arrived.time)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if stop.visited && stop.transport != .unset {
                    Label(stop.transport.title, systemImage: stop.transport.icon)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !stop.note.isEmpty { Text(verbatim: stop.note) }
            }
            Spacer(minLength: 8)
            Button { stop.openDirections() } label: {
                Image(systemName: "arrow.triangle.turn.up.right.diamond")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Directions"))
        }
    }
}
