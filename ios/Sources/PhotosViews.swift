import Photos
import PhotosUI
import SwiftUI

/// Square thumbnails that open big when touched.
struct PhotoGrid: View {
    @Environment(Nav.self) private var nav
    let trip: TripInfo
    let day: Day
    let photos: [PhotoInfo]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 4)], spacing: 4) {
            ForEach(photos, id: \.index) { photo in
                Button {
                    nav.sheet = .photos(trip, day, photo.index)
                } label: {
                    PhotoThumb(id: photo.localId)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A day's photos, and the two ways to add more: the ones taken that day, or
/// any of the library.
struct PhotosSection: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.openURL) private var openURL
    let trip: TripInfo
    let day: Day
    let photos: [PhotoInfo]
    @State private var picking = false
    @State private var picked: [PhotosPickerItem] = []
    /// The library cannot be read, or only a part of it.
    @State private var denied = false

    var body: some View {
        Section {
            if !photos.isEmpty {
                PhotoGrid(trip: trip, day: day, photos: photos)
            }
            Button {
                nav.sheet = .suggestions(trip, day)
            } label: {
                Label("Photos from this day", systemImage: "sparkles.rectangle.stack")
            }
            Button {
                Task {
                    if await store.library.ask() { picking = true } else { denied = true }
                }
            } label: {
                Label("Choose photos", systemImage: "photo.badge.plus")
            }
            .photosPicker(
                isPresented: $picking, selection: $picked, matching: .images, photoLibrary: .shared())
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                add(items.compactMap(\.itemIdentifier))
            }
            .alert("Surca can't see all your photos", isPresented: $denied) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Surca links your photos instead of copying them, so it needs access to all of them to show the ones you choose.")
            }
        } header: {
            Text("Photos")
        }
    }

    /// Those of the day get their place; the others are added all the same,
    /// since the user chose them.
    private func add(_ ids: [String]) {
        let assets = store.library.assets(ids)
        let candidates = ids.compactMap { id in assets[id].flatMap { Candidate($0) } }
        let known = store.suggested(candidates, trip: trip.index, day: day)
        let names = Set(known.map(\.localId))
        let others = candidates.filter { !names.contains($0.localId) }.map { photo in
            PhotoInput(
                localId: photo.localId,
                time: photo.time,
                utcOffset: Date(timeIntervalSince1970: TimeInterval(photo.time)).utcOffset,
                stop: nil)
        }
        store.addPhotos(known + others, trip: trip.index, day: day)
    }
}

/// The photos of the library taken that day, for the user to confirm.
struct SuggestionsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: TripInfo
    let day: Day
    /// Nil until they are looked for.
    @State private var found: [PhotoInput]?
    @State private var chosen: Set<String> = []

    var body: some View {
        Group {
            if !store.library.canRead {
                LibraryAccess()
            } else if let found, !found.isEmpty {
                ScrollView {
                    if store.library.access == .limited { limited }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                        ForEach(found, id: \.localId) { cell($0) }
                    }
                    .padding(.horizontal)
                }
            } else if found != nil {
                ContentUnavailableView {
                    Label("No new photos from this day", systemImage: "photo.on.rectangle.angled")
                } description: {
                    if store.library.access == .limited { limited }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: store.library.access) {
            if store.library.access == .notDetermined { _ = await store.library.ask() }
            guard store.library.canRead else { return }
            let list = store.suggested(store.library.candidates(around: day), trip: trip.index, day: day)
            chosen = Set(list.map(\.localId))
            found = list
        }
        .navigationTitle(Text(verbatim: day.short))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let list = (found ?? []).filter { chosen.contains($0.localId) }
                    if store.addPhotos(list, trip: trip.index, day: day) { dismiss() }
                }
                .tint(Look.green)
                .disabled(chosen.isEmpty)
            }
        }
        .modifier(ErrorAlert())
    }

    private var limited: some View {
        Text("Surca only sees the photos you allowed. You can change it in the iPhone's Settings.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding()
    }

    private func cell(_ photo: PhotoInput) -> some View {
        let on = chosen.contains(photo.localId)
        return Button {
            if on { chosen.remove(photo.localId) } else { chosen.insert(photo.localId) }
        } label: {
            PhotoThumb(id: photo.localId)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .opacity(on ? 1 : 0.5)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(on ? store.accent.ink : Color.white, on ? store.accent : Color.clear)
                        .shadow(radius: 2)
                        .padding(6)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Asks for the library, or sends to the iPhone's settings if the user said
/// no before.
struct LibraryAccess: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label("Surca can't see your photos", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("Allow access to find the ones of each day. They stay in Photos: Surca only links them.")
        } actions: {
            Button("Allow access") {
                if store.library.access == .notDetermined {
                    Task { _ = await store.library.ask() }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(store.accent.ink)
        }
    }
}

/// A day's photos, big, one after the other.
struct PhotosView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: TripInfo
    let day: Day
    @State private var shown: UInt32
    @State private var removing = false

    init(trip: TripInfo, day: Day, first: UInt32) {
        self.trip = trip
        self.day = day
        _shown = State(initialValue: first)
    }

    var body: some View {
        let page = store.page(trip.index, day)
        let photo = page.photos.first { $0.index == shown }
        TabView(selection: $shown) {
            ForEach(page.photos, id: \.index) { photo in
                big(photo).tag(photo.index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .safeAreaInset(edge: .bottom) {
            if let stop = page.stops.first(where: { $0.index == photo?.stop }) {
                Label {
                    Text(verbatim: stop.name)
                } icon: {
                    Image(systemName: "mappin.and.ellipse")
                }
                .font(.subheadline)
                .padding()
            }
        }
        .navigationTitle(Text(verbatim: photo?.minute.time ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                if let photo {
                    Menu {
                        Picker(
                            "Place",
                            selection: Binding(
                                get: { photo.stop },
                                set: { store.setStop($0, of: photo) })
                        ) {
                            Text("No place").tag(UInt32?.none)
                            ForEach(page.stops, id: \.index) { stop in
                                Text(verbatim: stop.name).tag(Optional(stop.index))
                            }
                        }
                        .pickerStyle(.menu)
                        Button("Remove from the trip", systemImage: "minus.circle", role: .destructive) {
                            removing = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel(Text("More"))
                    }
                }
            }
        }
        .confirmationDialog("Remove this photo from the trip?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove from the trip", role: .destructive) {
                if let photo { remove(photo, of: page.photos) }
            }
        } message: {
            Text("It stays in Photos.")
        }
        .modifier(ErrorAlert())
    }

    @ViewBuilder
    private func big(_ photo: PhotoInfo) -> some View {
        if let asset = store.library.asset(photo.localId) {
            GeometryReader { place in
                PhotoImage(asset: asset, size: place.size, fill: false)
            }
        } else if store.library.canRead {
            ContentUnavailableView(
                "Photo not available",
                systemImage: "photo",
                description: Text("It is no longer in Photos."))
        } else {
            LibraryAccess()
        }
    }

    /// The next one takes its place, or the one before.
    private func remove(_ photo: PhotoInfo, of photos: [PhotoInfo]) {
        let i = photos.firstIndex(of: photo) ?? 0
        if photos.count <= 1 {
            dismiss()
        } else {
            shown = photos[i + 1 < photos.count ? i + 1 : i - 1].index
        }
        store.remove(photo)
    }
}
