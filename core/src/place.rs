//! A point on the map.

/// Latitude and longitude in degrees times 10^7: about a centimeter.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Place {
    pub lat: i32,
    pub lon: i32,
}

const SCALE: f64 = 1e7;
/// The Earth's mean radius.
const RADIUS_METERS: f64 = 6_371_008.8;

impl Place {
    /// `None` for anything that is not on the map.
    #[must_use]
    pub fn from_degrees(lat: f64, lon: f64) -> Option<Self> {
        // Also false for NaN.
        if !(lat.abs() <= 90.0 && lon.abs() <= 180.0) {
            return None;
        }
        #[allow(clippy::cast_possible_truncation)] // At most 1.8e9.
        let scale = |d: f64| (d * SCALE).round() as i32;
        Some(Self {
            lat: scale(lat),
            lon: scale(lon),
        })
    }

    #[must_use]
    pub fn degrees(self) -> (f64, f64) {
        (f64::from(self.lat) / SCALE, f64::from(self.lon) / SCALE)
    }

    #[must_use]
    pub(crate) fn is_valid(self) -> bool {
        self.lat.unsigned_abs() <= 900_000_000 && self.lon.unsigned_abs() <= 1_800_000_000
    }

    /// Meters to `other` in a straight line over the ground (haversine).
    #[must_use]
    pub fn meters_to(self, other: Self) -> f64 {
        let ((lat1, lon1), (lat2, lon2)) = (self.degrees(), other.degrees());
        let half = |a: f64, b: f64| ((b - a).to_radians() / 2.0).sin().powi(2);
        let h =
            half(lat1, lat2) + lat1.to_radians().cos() * lat2.to_radians().cos() * half(lon1, lon2);
        2.0 * RADIUS_METERS * h.sqrt().min(1.0).asin()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn degrees_roundtrip() {
        let p = Place::from_degrees(17.043_611_1, -96.767_777_8).unwrap();
        let (lat, lon) = p.degrees();
        assert!((lat - 17.043_611_1).abs() < 1e-7 && (lon + 96.767_777_8).abs() < 1e-7);
        assert!(Place::from_degrees(90.0, -180.0).unwrap().is_valid());
        for bad in [
            (90.1, 0.0),
            (0.0, 180.1),
            (f64::NAN, 0.0),
            (0.0, f64::INFINITY),
        ] {
            assert_eq!(Place::from_degrees(bad.0, bad.1), None);
        }
    }

    #[test]
    fn meters() {
        let at = |lat, lon| Place::from_degrees(lat, lon).unwrap();
        // One degree of latitude.
        assert!((at(0.0, 0.0).meters_to(at(1.0, 0.0)) - 111_195.0).abs() < 1.0);
        // Across the date line, not around the world.
        assert!((at(0.0, 179.5).meters_to(at(0.0, -179.5)) - 111_195.0).abs() < 1.0);
        assert!(at(17.0, -96.0).meters_to(at(17.0, -96.0)) < 1e-6);
    }
}
