import CoreLocation
import Observation

/// The GPS, on only while the user wants it. It starts with the app open, so
/// "while using the app" is enough for iOS to let it go on with the screen
/// locked, showing its own indicator.
@Observable
final class Recorder: NSObject, CLLocationManagerDelegate {
    enum Problem {
        /// The user, or the iPhone, does not allow the location.
        case denied
        /// Only the approximate one: kilometers off, useless for a route.
        case approximate
    }

    private(set) var on = false
    var problem: Problem?

    /// Saves points; false if it could not, and they are kept to try again.
    @ObservationIgnored var save: (UInt32, [TrackPoint], Bool) -> Bool = { _, _, _ in false }
    /// It stopped or started on its own: the permission changed.
    @ObservationIgnored var changed: (Bool) -> Void = { _ in }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var trip: UInt32 = 0
    /// Not on the disk yet. Saved together: each write wakes the disk, and
    /// that is battery.
    @ObservationIgnored private var pending: [TrackPoint] = []
    /// The next point begins a line.
    @ObservationIgnored private var starts = true
    @ObservationIgnored private var since = Date.distantPast
    /// Waiting for the user to answer the permission.
    @ObservationIgnored private var asking = false

    /// How far to move for a new point, in meters.
    private static let step: CLLocationDistance = 10
    /// Points less exact than this, in meters, are not of the route.
    private static let worst: CLLocationAccuracy = 100
    /// The oldest point waits this long, in seconds, to be saved.
    private static let wait: TimeInterval = 60

    override init() {
        super.init()
        manager.delegate = self
    }

    /// Turns the GPS on for a trip, asking for permission the first time.
    func start(trip: UInt32) {
        guard !on else { return }
        // What could not be saved is of the trip before, not of this one.
        flush()
        pending = []
        self.trip = trip
        switch manager.authorizationStatus {
        case .notDetermined:
            asking = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            begin()
        default:
            problem = .denied
            changed(false)
        }
    }

    func stop() {
        asking = false
        guard on else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        on = false
        flush()
    }

    /// Saves the points that wait.
    func flush() {
        guard !pending.isEmpty, save(trip, pending, starts) else { return }
        pending = []
        starts = false
    }

    private func begin() {
        guard manager.accuracyAuthorization == .fullAccuracy else {
            problem = .approximate
            changed(false)
            return
        }
        starts = true
        since = .now
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = Self.step
        manager.activityType = .other
        // Paused by iOS, it would not come back until the app is opened.
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        on = true
        changed(true)
    }

    // MARK: CLLocationManagerDelegate (on the main thread, where it was made)

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard on else { return }
        for location in locations
        where location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= Self.worst
            // The first ones may be old, kept by iOS from before.
            && location.timestamp >= since {
            pending.append(
                TrackPoint(
                    place: Coordinate(
                        latitude: location.coordinate.latitude,
                        longitude: location.coordinate.longitude),
                    time: Int64(location.timestamp.timeIntervalSince1970),
                    utcOffset: Int16(TimeZone.current.secondsFromGMT(for: location.timestamp) / 60),
                    accuracy: location.horizontalAccuracy,
                    altitude: location.altitude))
        }
        if let first = pending.first,
           Date.now.timeIntervalSince1970 - Double(first.time) >= Self.wait {
            flush()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Without a signal iOS keeps trying; a permission taken away comes
        // in the method below.
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined:
            break
        case .authorizedAlways, .authorizedWhenInUse:
            if asking {
                asking = false
                begin()
            }
        default:
            let wanted = asking || on
            stop()
            if wanted {
                problem = .denied
                changed(false)
            }
        }
    }
}
