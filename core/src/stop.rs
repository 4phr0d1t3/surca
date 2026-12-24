//! A stop of a day (`stops.sur`): a place planned, visited or both.
//!
//! | bytes  | field     | type                                           |
//! |--------|-----------|------------------------------------------------|
//! | 0      | flags     | u8: 1 used, 2 visited                          |
//! | 1      | transport | u8: how to get here from the stop before       |
//! | 2..4   | trip      | u16: its index                                 |
//! | 4..8   | day       | i32: days since 1970-01-01                     |
//! | 8..12  | latitude  | i32: degrees times 10^7                        |
//! | 12..16 | longitude | i32: the same                                  |
//! | 16..20 | name      | u32: its id in the texts                       |
//! | 20..24 | note      | u32: its id in the texts, 0 none               |
//! | 24..26 | order     | u16: its place in the day                      |
//! | 26..28 | planned   | u16: 1 + the minute of the day, 0 none         |
//! | 28..30 | arrived   | u16: 1 + the minute of the day, 0 not known    |
//! | 30..32 | reserved  | zero                                           |
//!
//! Days and minutes are those of the place, as on its clocks.

use std::io;

use crate::place::Place;
use crate::store::invalid;
use crate::table::{Slot, USED, field, pack_minute, put, unpack_minute};

const VISITED: u8 = 2;

/// Kept as a number in the files: only add at the end.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Transport {
    #[default]
    Unset = 0,
    Walk = 1,
    Car = 2,
    Transit = 3,
    Bike = 4,
    Train = 5,
    Boat = 6,
    Plane = 7,
}

impl Transport {
    const ALL: [Self; 8] = [
        Self::Unset,
        Self::Walk,
        Self::Car,
        Self::Transit,
        Self::Bike,
        Self::Train,
        Self::Boat,
        Self::Plane,
    ];
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Stop {
    pub trip: u16,
    pub day: i32,
    pub order: u16,
    pub place: Place,
    pub name: u32,
    pub note: u32,
    pub transport: Transport,
    /// Minute of the day it is planned for.
    pub planned: Option<u16>,
    pub visited: bool,
    /// Minute of the day the user got there.
    pub arrived: Option<u16>,
}

impl Slot for Stop {
    const MAGIC: [u8; 4] = *b"SURS";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED | if self.visited { VISITED } else { 0 };
        b[1] = self.transport as u8;
        put(&mut b, 2, self.trip.to_le_bytes());
        put(&mut b, 4, self.day.to_le_bytes());
        put(&mut b, 8, self.place.lat.to_le_bytes());
        put(&mut b, 12, self.place.lon.to_le_bytes());
        put(&mut b, 16, self.name.to_le_bytes());
        put(&mut b, 20, self.note.to_le_bytes());
        put(&mut b, 24, self.order.to_le_bytes());
        put(&mut b, 26, pack_minute(self.planned).to_le_bytes());
        put(&mut b, 28, pack_minute(self.arrived).to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        let place = Place {
            lat: i32::from_le_bytes(field(b, 8)),
            lon: i32::from_le_bytes(field(b, 12)),
        };
        if !place.is_valid() {
            return Err(invalid("stop out of the map"));
        }
        Ok(Self {
            trip: u16::from_le_bytes(field(b, 2)),
            day: i32::from_le_bytes(field(b, 4)),
            order: u16::from_le_bytes(field(b, 24)),
            place,
            name: u32::from_le_bytes(field(b, 16)),
            note: u32::from_le_bytes(field(b, 20)),
            transport: *Transport::ALL
                .get(usize::from(b[1]))
                .ok_or_else(|| invalid("unknown transport"))?,
            planned: unpack_minute(u16::from_le_bytes(field(b, 26)))?,
            visited: b[0] & VISITED != 0,
            arrived: unpack_minute(u16::from_le_bytes(field(b, 28)))?,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        for (i, transport) in Transport::ALL.into_iter().enumerate() {
            assert_eq!(transport as usize, i);
            let stop = Stop {
                trip: 7,
                day: -3,
                order: 500,
                place: Place::from_degrees(-33.9, 151.2).unwrap(),
                name: 70_000,
                note: 9,
                transport,
                planned: Some(0),
                visited: i % 2 == 0,
                arrived: (i % 2 == 0).then_some(1439),
            };
            assert_eq!(Stop::from_bytes(&stop.to_bytes()).unwrap(), stop);
        }
    }

    #[test]
    fn rejects_what_is_never_written() {
        let mut b = [0; 32];
        b[0] = USED;
        assert!(Stop::from_bytes(&b).is_ok());
        for (at, bytes) in [(1, [99, 0]), (10, [0, 0x7f]), (26, [0xff, 0xff])] {
            let mut bad = b;
            put(&mut bad, at, bytes);
            assert!(Stop::from_bytes(&bad).is_err());
        }
    }
}
