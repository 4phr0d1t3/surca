import MapKit
import SwiftUI

extension TravelMode {
    static let all: [TravelMode] = [.unset, .walk, .car, .transit, .bike, .train, .boat, .plane]

    var title: LocalizedStringKey {
        switch self {
        case .unset: "Not decided"
        case .walk: "Walking"
        case .car: "By car"
        case .transit: "Public transport"
        case .bike: "By bike"
        case .train: "By train"
        case .boat: "By boat"
        case .plane: "By plane"
        }
    }

    var icon: String {
        switch self {
        case .unset: "arrow.triangle.turn.up.right.diamond"
        case .walk: "figure.walk"
        case .car: "car"
        case .transit: "bus"
        case .bike: "bicycle"
        case .train: "tram"
        case .boat: "ferry"
        case .plane: "airplane"
        }
    }

    /// The closest Apple Maps has, to open it.
    var mapsMode: String {
        switch self {
        case .walk, .bike: MKLaunchOptionsDirectionsModeWalking
        case .car: MKLaunchOptionsDirectionsModeDriving
        case .transit, .train: MKLaunchOptionsDirectionsModeTransit
        case .unset, .boat, .plane: MKLaunchOptionsDirectionsModeDefault
        }
    }
}

/// From one stop to the next.
struct LegKey: Hashable {
    let from: Coordinate
    let to: Coordinate
    let mode: TravelMode

    /// The ones of a day's stops, in order.
    static func all(_ stops: [StopInfo]) -> [LegKey] {
        zip(stops, stops.dropFirst()).map { before, stop in
            LegKey(from: before.place, to: stop.place, mode: stop.transport)
        }
    }
}

/// The way between two stops.
struct Leg {
    let path: [CLLocationCoordinate2D]
    let meters: Double
    /// Unknown for what Apple Maps does not time.
    let seconds: TimeInterval?

    /// "12 min · 3.4 km".
    var text: String {
        guard let seconds else { return meters.asDistance }
        return seconds.asTravelTime + " · " + meters.asDistance
    }
}

/// The routes Apple Maps gives, kept while the app is open: they are asked
/// for once, and only with internet. Without one, a straight line.
@Observable
final class Routes {
    private var legs: [LegKey: Leg] = [:]

    func leg(_ key: LegKey) -> Leg {
        if let leg = legs[key] { return leg }
        return Leg(path: [key.from.location, key.to.location], meters: key.from.meters(to: key.to), seconds: nil)
    }

    /// One after the other: Apple stops answering an app that asks for many
    /// at once.
    @MainActor
    func load(_ keys: [LegKey]) async {
        for key in keys where legs[key] == nil {
            if Task.isCancelled { return }
            if let leg = await Self.ask(key) { legs[key] = leg }
        }
    }

    private static func ask(_ key: LegKey) async -> Leg? {
        let request = MKDirections.Request()
        request.source = key.from.mapItem(named: nil)
        request.destination = key.to.mapItem(named: nil)
        switch key.mode {
        case .walk, .bike: request.transportType = .walking
        case .car: request.transportType = .automobile
        case .transit: request.transportType = .transit
        case .unset, .train, .boat, .plane: return nil
        }
        let directions = MKDirections(request: request)
        // Of public transport, Apple only gives how long it takes.
        if key.mode == .transit {
            guard let answer = try? await directions.calculateETA() else { return nil }
            return Leg(
                path: [key.from.location, key.to.location],
                meters: answer.distance > 0 ? answer.distance : key.from.meters(to: key.to),
                seconds: answer.expectedTravelTime)
        }
        guard let route = try? await directions.calculate().routes.first else { return nil }
        // By bike, the way is close to the one on foot, but not the time.
        return Leg(
            path: route.polyline.locations,
            meters: route.distance,
            seconds: key.mode == .bike ? nil : route.expectedTravelTime)
    }
}

extension Coordinate {
    init(_ location: CLLocationCoordinate2D) {
        self.init(latitude: location.latitude, longitude: location.longitude)
    }

    var location: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func meters(to other: Coordinate) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }

    func mapItem(named name: String?) -> MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: location))
        item.name = name
        return item
    }
}

extension MKPolyline {
    var locations: [CLLocationCoordinate2D] {
        var list = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: pointCount)
        getCoordinates(&list, range: NSRange(location: 0, length: pointCount))
        return list
    }
}

extension Double {
    /// Meters in the iPhone's units: "3.4 km", "2.1 mi".
    var asDistance: String {
        Measurement(value: self, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    /// Seconds as "1 hr, 20 min": never less than a minute.
    var asTravelTime: String {
        Duration.seconds(Swift.max(self, 60))
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }
}

extension StopInfo {
    /// What its form would have.
    var input: StopInput {
        StopInput(name: name, note: note, place: place, transport: transport, planned: planned)
    }

    /// Opens Apple Maps with the way there from where the user is.
    func openDirections() {
        place.mapItem(named: name)
            .openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: transport.mapsMode])
    }
}
