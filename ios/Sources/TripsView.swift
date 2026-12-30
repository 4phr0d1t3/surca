import SwiftUI

/// Every trip: the ones ahead, the soonest first, and the past ones, the
/// latest first.
struct TripsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav

    var body: some View {
        NavigationStack(path: nav.path(.trips)) {
            List {
                section("Ahead", store.upcoming)
                section("Past", store.past)
            }
            .overlay {
                if store.trips.isEmpty {
                    ContentUnavailableView(
                        "No trips yet",
                        systemImage: "suitcase",
                        description: Text("Add your next one, or one you already made."))
                }
            }
            .navigationTitle("Trips")
            .modifier(NewTripButton())
            .pages()
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ trips: [TripInfo]) -> some View {
        if !trips.isEmpty {
            Section(title) {
                ForEach(trips, id: \.index) { trip in
                    NavigationLink(value: Page.trip(trip.index)) { TripRow(trip: trip, detail: nil) }
                }
            }
        }
    }
}

/// A trip's first photo, its name, its dates and what there is to say about
/// when.
struct TripRow: View {
    let trip: TripInfo
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            if let cover = trip.cover {
                PhotoThumb(id: cover)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: trip.name)
                    .font(.headline)
                Text(verbatim: trip.dates)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let detail {
                    Text(verbatim: detail)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Adds a trip or changes one.
struct TripForm: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    let trip: TripInfo?

    @State private var name: String
    @State private var first: Date
    @State private var last: Date
    @State private var deleting = false
    @State private var asking = false
    /// What the form had when it opened.
    @State private var opened: [AnyHashable]?
    @FocusState private var naming: Bool

    init(trip: TripInfo?) {
        self.trip = trip
        _name = State(initialValue: trip?.name ?? "")
        _first = State(initialValue: trip?.firstDay.date ?? Day.today.date)
        _last = State(initialValue: trip?.lastDay.date ?? Day.today.date)
    }

    private var written: [AnyHashable] { [name, first, last] }
    private var changed: Bool { opened != nil && opened != written }
    private var ready: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .focused($naming)
                    .submitLabel(.done)
            }
            Section {
                DatePicker("Starts", selection: $first, displayedComponents: .date)
                DatePicker("Ends", selection: $last, in: first..., displayedComponents: .date)
            }
            if trip != nil {
                Section {
                    Button("Delete trip", role: .destructive) { deleting = true }
                }
            }
        }
        // A later start takes the end along: the trip keeps its length.
        .onChange(of: first) { old, new in
            if new > last { last = new.addingTimeInterval(max(0, last.timeIntervalSince(old))) }
        }
        .onAppear {
            naming = trip == nil
            if opened == nil { opened = written }
        }
        .keepsChanges(changed, asking: $asking) { dismiss() }
        .navigationTitle(trip == nil ? "New trip" : "Edit trip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if changed { asking = true } else { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if store.save(trip, name: name, first: Day(first), last: Day(last)) { dismiss() }
                }
                .tint(Look.green)
                .disabled(!ready)
            }
        }
        // Here too: the app's own waits behind this sheet.
        .modifier(ErrorAlert())
        .confirmationDialog("Delete this trip?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) {
                if let trip {
                    nav.closeTrips()
                    store.delete(trip)
                }
                dismiss()
            }
        } message: {
            Text("Its route and all you saved in it are deleted. This can't be undone. Your photos stay in Photos.")
        }
    }
}
