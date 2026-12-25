import Photos
import SwiftUI
import UIKit

/// The iPhone's photo library. The photos are linked, never copied, so
/// showing them needs access to it.
@Observable
final class Library {
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// The photos already looked for.
    @ObservationIgnored private var found: [String: PHAsset] = [:]

    var canRead: Bool { access == .authorized || access == .limited }

    /// Whether the user lets all of it be read, asking the first time.
    @MainActor
    func ask() async -> Bool {
        if access == .notDetermined {
            access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return access == .authorized
    }

    /// In front again: the permission or the photos may have changed.
    func refresh() {
        found = [:]
        let now = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if now != access { access = now }
    }

    /// Nil if it is not in the library, or it cannot be read.
    func asset(_ id: String) -> PHAsset? { assets([id])[id] }

    func assets(_ ids: [String]) -> [String: PHAsset] {
        // Without permission, only looking would ask for it.
        guard canRead else { return [:] }
        let missing = ids.filter { found[$0] == nil }
        if !missing.isEmpty {
            PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)
                .enumerateObjects { asset, _, _ in self.found[asset.localIdentifier] = asset }
        }
        var list: [String: PHAsset] = [:]
        for id in ids { list[id] = found[id] }
        return list
    }

    /// The photos taken around a day, wherever it was that day there: Rust
    /// tells which ones are of it. Without the screenshots.
    func candidates(around day: Day) -> [Candidate] {
        guard canRead else { return [] }
        let options = PHFetchOptions()
        // Its 24 hours, and the farthest clocks from the ones here.
        let half: TimeInterval = (12 + 26) * 3600
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            day.date.addingTimeInterval(-half) as NSDate,
            day.date.addingTimeInterval(half) as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var list: [Candidate] = []
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            self.found[asset.localIdentifier] = asset
            if let candidate = Candidate(asset) { list.append(candidate) }
        }
        return list
    }

    /// The identifiers in iCloud of the photos that have none saved, and the
    /// ones here of the photos that came from another iPhone.
    @MainActor
    func identifiers(of photos: [PhotoInfo]) async -> (cloud: [PhotoId], local: [PhotoId]) {
        let here = assets(photos.map(\.localId))
        let unsaved = photos.filter { $0.cloudId.isEmpty && here[$0.localId] != nil }
        let lost = photos.filter { !$0.cloudId.isEmpty && here[$0.localId] == nil }
        guard !unsaved.isEmpty || !lost.isEmpty else { return ([], []) }
        // It takes a while with many: not on the main thread.
        return await Task.detached { () -> (cloud: [PhotoId], local: [PhotoId]) in
            var cloud: [PhotoId] = []
            var local: [PhotoId] = []
            let library = PHPhotoLibrary.shared()
            if !unsaved.isEmpty {
                let answers = library.cloudIdentifierMappings(forLocalIdentifiers: unsaved.map(\.localId))
                for photo in unsaved {
                    if case .success(let id)? = answers[photo.localId] {
                        cloud.append(PhotoId(index: photo.index, id: id.stringValue))
                    }
                }
            }
            if !lost.isEmpty {
                let ids = lost.map { PHCloudIdentifier(stringValue: $0.cloudId) }
                let answers = library.localIdentifierMappings(for: ids)
                for (photo, id) in zip(lost, ids) {
                    if case .success(let here)? = answers[id] {
                        local.append(PhotoId(index: photo.index, id: here))
                    }
                }
            }
            return (cloud, local)
        }.value
    }
}

extension Candidate {
    /// Nil for a photo without a date.
    init?(_ asset: PHAsset) {
        guard let date = asset.creationDate else { return nil }
        self.init(
            localId: asset.localIdentifier,
            time: Int64(date.timeIntervalSince1970),
            place: asset.location.map { Coordinate($0.coordinate) })
    }
}

extension PhotoInfo {
    /// When it was taken, on the clocks there.
    var minute: UInt16 {
        let seconds = (time + Int64(utcOffset) * 60) % 86_400
        return UInt16((seconds < 0 ? seconds + 86_400 : seconds) / 60)
    }
}

/// A photo at the size it is shown, never the whole file. A blurred one
/// comes first while the good one loads, from iCloud if it is not here.
struct PhotoImage: View {
    @Environment(\.displayScale) private var scale
    let asset: PHAsset
    /// In points.
    let size: CGSize
    /// Covers its place (thumbnails), or shows whole inside it.
    var fill = true
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .onAppear(perform: load)
        .onChange(of: size) { _, _ in load() }
        .onDisappear {
            cancel()
            image = nil
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: asset.creationDate?.formatted(date: .long, time: .shortened) ?? ""))
        .accessibilityAddTraits(.isImage)
    }

    private func load() {
        cancel()
        guard size.width > 0, size.height > 0 else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        request = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: size.width * scale, height: size.height * scale),
            contentMode: fill ? .aspectFill : .aspectFit,
            options: options
        ) { loaded, _ in
            // On the main thread: the request is not synchronous.
            if let loaded { image = loaded }
        }
    }

    private func cancel() {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
    }
}

/// A photo covering the place it is given; an icon if it is not in the
/// library, or Surca cannot read it.
struct PhotoThumb: View {
    @Environment(Store.self) private var store
    let id: String

    var body: some View {
        let asset = store.library.asset(id)
        Color(uiColor: .secondarySystemFill)
            .overlay {
                GeometryReader { place in
                    if let asset {
                        // Another photo in the same place loads again.
                        PhotoImage(asset: asset, size: place.size)
                            .id(id)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                            .frame(width: place.size.width, height: place.size.height)
                            .accessibilityLabel(Text("Photo not available"))
                    }
                }
            }
            .clipped()
    }
}
