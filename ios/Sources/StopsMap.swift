import MapKit
import SwiftUI

/// Stops with their number, the plan as a dashed line and what the GPS
/// recorded as a solid one.
struct StopsMap: View {
    @Environment(Store.self) private var store
    let stops: [StopInfo]
    /// The plan: one line for each way.
    let plan: [[CLLocationCoordinate2D]]
    let track: DayTrack
    /// What to do with a place touched on the map.
    var touched: ((Coordinate) -> Void)?
    @State private var camera: MapCameraPosition = .automatic

    /// A stop and its number in its day.
    private struct Pin: Identifiable {
        let stop: StopInfo
        let number: Int
        var id: UInt32 { stop.index }
    }

    private var pins: [Pin] {
        var number = 0
        var day: Day?
        return stops.map { stop in
            number = stop.day == day ? number + 1 : 1
            day = stop.day
            return Pin(stop: stop, number: number)
        }
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                ForEach(plan.indices, id: \.self) { i in
                    MapPolyline(coordinates: plan[i])
                        .stroke(
                            Color.secondary,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [2, 7]))
                }
                ForEach(track.lines.indices, id: \.self) { i in
                    MapPolyline(coordinates: track.lines[i].map(\.place.location))
                        .stroke(
                            store.accent,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(pins) { pin in
                    Marker(
                        pin.stop.name,
                        monogram: Text(verbatim: "\(pin.number)"),
                        coordinate: pin.stop.place.location
                    )
                    .tint(pin.stop.visited ? Color.green : store.accent)
                }
                UserAnnotation()
            }
            .onTapGesture { point in
                guard let touched, let place = proxy.convert(point, from: .local) else { return }
                touched(Coordinate(place))
            }
        }
        // A new place, or another day: everything in view again.
        .onChange(of: stops.map(\.place)) { _, _ in camera = .automatic }
    }
}

extension StopsMap {
    /// A whole trip: straight lines, so as not to ask for every route.
    init(stops: [StopInfo], track: DayTrack) {
        let plan = zip(stops, stops.dropFirst())
            .filter { $0.day == $1.day }
            .map { [$0.place.location, $1.place.location] }
        self.init(stops: stops, plan: plan, track: track)
    }
}
