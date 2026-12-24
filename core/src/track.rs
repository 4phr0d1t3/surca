//! The GPS track of a trip, in its own file (`track-<trip>.sur`): only the
//! trip on screen is read, and deleting it gives its space back.
//!
//! | bytes  | field     | type                                          |
//! |--------|-----------|-----------------------------------------------|
//! | 0      | flags     | u8: 1 used, 2 first of a recording            |
//! | 2..4   | offset    | i16: minutes ahead of UTC there               |
//! | 4..8   | latitude  | i32: degrees times 10^7                       |
//! | 8..12  | longitude | i32: the same                                 |
//! | 12..20 | time      | i64: Unix time                                |
//! | 20..22 | accuracy  | u16: meters                                   |
//! | 22..24 | altitude  | i16: meters over the sea                      |
//! | rest   | reserved  | zero                                          |

use std::io;

use crate::place::Place;
use crate::store::invalid;
use crate::table::{Slot, USED, field, put};

const START: u8 = 2;

/// Where the user was at some time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Fix {
    pub place: Place,
    pub time: i64,
    pub offset: i16,
    pub accuracy: u16,
    pub altitude: i16,
    /// First of a recording: no line joins it to the one before.
    pub start: bool,
}

/// The day a Unix time falls on, `offset` minutes ahead of UTC, in days
/// since 1970-01-01.
#[must_use]
pub fn local_day(time: i64, offset: i16) -> i32 {
    let day = time
        .saturating_add(i64::from(offset) * 60)
        .div_euclid(86_400);
    i32::try_from(day).unwrap_or(if day < 0 { i32::MIN } else { i32::MAX })
}

impl Slot for Fix {
    const MAGIC: [u8; 4] = *b"SURG";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED | if self.start { START } else { 0 };
        put(&mut b, 2, self.offset.to_le_bytes());
        put(&mut b, 4, self.place.lat.to_le_bytes());
        put(&mut b, 8, self.place.lon.to_le_bytes());
        put(&mut b, 12, self.time.to_le_bytes());
        put(&mut b, 20, self.accuracy.to_le_bytes());
        put(&mut b, 22, self.altitude.to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        let place = Place {
            lat: i32::from_le_bytes(field(b, 4)),
            lon: i32::from_le_bytes(field(b, 8)),
        };
        if !place.is_valid() {
            return Err(invalid("track out of the map"));
        }
        Ok(Self {
            place,
            time: i64::from_le_bytes(field(b, 12)),
            offset: i16::from_le_bytes(field(b, 2)),
            accuracy: u16::from_le_bytes(field(b, 20)),
            altitude: i16::from_le_bytes(field(b, 22)),
            start: b[0] & START != 0,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        for start in [true, false] {
            let fix = Fix {
                place: Place::from_degrees(35.68, 139.76).unwrap(),
                time: 1_798_000_000,
                offset: 540,
                accuracy: 12,
                altitude: -4,
                start,
            };
            assert_eq!(Fix::from_bytes(&fix.to_bytes()).unwrap(), fix);
        }
    }

    #[test]
    fn the_day_is_the_one_there() {
        let noon = 43_200;
        assert_eq!(local_day(noon, 0), 0);
        assert_eq!(local_day(noon, 13 * 60), 1);
        assert_eq!(local_day(noon, -12 * 60), 0);
        assert_eq!(local_day(noon - 1, -12 * 60), -1);
        assert_eq!(local_day(i64::MAX, 60), i32::MAX);
    }
}
