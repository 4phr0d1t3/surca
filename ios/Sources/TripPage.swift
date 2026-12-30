import MapKit
import SwiftUI

/// A trip: its map, its days in a calendar, and what each one has.
struct TripPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let index: UInt32

    var body: some View {
        List {
            // None for a moment while it closes, if it was deleted.
            if let trip = store.trip(index) {
                Section {
                    LabeledContent {
                        Text(verbatim: when(trip))
                    } label: {
                        Text(verbatim: trip.dates)
                    }
                    if trip.lived || store.days(index).contains(where: \.hasNote)
                        || !store.wholeTrack(index).lines.isEmpty {
                        NavigationLink(value: Page.relive(index, nil)) {
                            Label("Relive the trip", systemImage: "play.circle")
                        }
                    }
                }
                TripSections(trip: trip)
                DaysSection(trip: trip)
            }
        }
        .navigationTitle(Text(verbatim: store.trip(index)?.name ?? ""))
        .toolbar {
            if !nav.rail {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit trip", systemImage: "pencil") {
                        if let trip = store.trip(index) { nav.sheet = .editTrip(trip) }
                    }
                }
            }
        }
        .task { await store.checkPhotos(index) }
    }

    /// "Day 2 of 5" while it goes on, or how far it is.
    private func when(_ trip: TripInfo) -> String {
        if trip.contains(store.today) {
            return String(localized: "Day \(trip.number(of: store.today)) of \(trip.length)")
        }
        return (trip.lastDay.isBefore(store.today) ? trip.lastDay : trip.firstDay).relative(to: store.today)
    }
}

/// The map of a whole trip and its calendar: also on the main screen while
/// planning.
struct TripSections: View {
    @Environment(Store.self) private var store
    let trip: TripInfo

    var body: some View {
        let stops = store.stops(trip.index)
        let track = store.wholeTrack(trip.index)
        if !stops.isEmpty || !track.lines.isEmpty {
            Section {
                StopsMap(stops: stops, track: track)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
            }
        }
        Section {
            TripCalendar(trip: trip, days: store.days(trip.index))
        } header: {
            Text("Calendar")
        } footer: {
            if trip.stops == 0 {
                Text("Touch a day to add the places you want to visit.")
            }
        }
    }
}

/// The weeks of a trip, with what each day has under its number.
struct TripCalendar: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    let trip: TripInfo
    let days: [DaySummary]

    /// Its names of the days, in the iPhone's language.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        return calendar
    }

    /// The first day of the week, as in the iPhone's calendar, from 0.
    private static var start: Int { Calendar.current.firstWeekday - 1 }

    private var names: [String] {
        let names = Self.calendar.veryShortStandaloneWeekdaySymbols
        return Array(names[Self.start...] + names[..<Self.start])
    }

    /// The empty places before the first day.
    private var before: Int {
        let weekday = Self.calendar.component(.weekday, from: trip.firstDay.date) - 1
        return (weekday - Self.start + 7) % 7
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                Text(verbatim: names[i])
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            // Below every name: numbers of their own, so none repeats.
            ForEach(100..<(100 + before), id: \.self) { _ in
                Color.clear
            }
            ForEach(days, id: \.day) { summary in
                Button { nav.open(.day(trip.index, summary.day)) } label: { cell(summary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    /// What its symbols say, in words: "Places: 3, Photos: 2, Journal".
    private func has(_ summary: DaySummary) -> String {
        var parts: [String] = []
        if summary.stops > 0 { parts.append(String(localized: "Places") + ": \(summary.stops)") }
        if summary.photos > 0 { parts.append(String(localized: "Photos") + ": \(summary.photos)") }
        if summary.hasNote { parts.append(String(localized: "Journal")) }
        return parts.joined(separator: ", ")
    }

    private func cell(_ summary: DaySummary) -> some View {
        let today = summary.day == store.today
        let full = summary.stops > 0 || summary.photos > 0 || summary.hasNote
        return VStack(spacing: 2) {
            Text(verbatim: "\(summary.day.day)")
                .font(.body.weight(today ? .bold : .regular))
                .monospacedDigit()
            HStack(spacing: 2) {
                if summary.stops > 0 { Image(systemName: "mappin") }
                if summary.photos > 0 { Image(systemName: "photo") }
                if summary.hasNote { Image(systemName: "text.alignleft") }
            }
            .font(.caption2.weight(.semibold))
            .frame(minHeight: 14)
            // Three of them have to fit in a seventh of the width.
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .foregroundStyle(today ? store.accent.ink : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(
            today ? store.accent : full ? store.accent.opacity(0.18) : Color(uiColor: .tertiarySystemFill),
            in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: summary.day.long))
        .accessibilityValue(Text(verbatim: has(summary)))
        .accessibilityAddTraits(.isButton)
    }
}

/// Every day with its places, in a list.
struct DaysSection: View {
    @Environment(Store.self) private var store
    let trip: TripInfo

    var body: some View {
        let stops = Dictionary(grouping: store.stops(trip.index), by: \.day)
        Section("Days") {
            ForEach(store.days(trip.index), id: \.day) { summary in
                NavigationLink(value: Page.day(trip.index, summary.day)) {
                    row(summary, stops[summary.day] ?? [])
                }
            }
        }
    }

    private func row(_ summary: DaySummary, _ stops: [StopInfo]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Day \(trip.number(of: summary.day))")
                    .font(.headline)
                Text(verbatim: summary.day.short)
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    if summary.photos > 0 { Image(systemName: "photo") }
                    if summary.hasNote { Image(systemName: "text.alignleft") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            if !stops.isEmpty {
                Text(verbatim: stops.map(\.name).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}
