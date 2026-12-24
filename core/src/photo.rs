//! A photo or video linked to a day (`photos.sur`). The photo itself stays
//! in the system's library: only its identifiers are kept.
//!
//! | bytes  | field    | type                                            |
//! |--------|----------|-------------------------------------------------|
//! | 0      | flags    | u8: 1 used                                      |
//! | 2..4   | trip     | u16: its index                                  |
//! | 4..8   | day      | i32: days since 1970-01-01                      |
//! | 8..12  | stop     | u32: 1 + its index, 0 none                      |
//! | 12..20 | time     | i64: Unix time it was taken                     |
//! | 20..22 | offset   | i16: minutes ahead of UTC where it was taken    |
//! | 24..28 | local    | u32: this iPhone's identifier, in the texts     |
//! | 28..32 | cloud    | u32: iCloud's identifier, in the texts, 0 none  |

use std::io;

use crate::table::{Slot, USED, field, pack_index, put, unpack_index};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Photo {
    pub trip: u16,
    pub day: i32,
    pub stop: Option<u32>,
    pub time: i64,
    pub offset: i16,
    pub local: u32,
    pub cloud: u32,
}

impl Slot for Photo {
    const MAGIC: [u8; 4] = *b"SURP";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED;
        put(&mut b, 2, self.trip.to_le_bytes());
        put(&mut b, 4, self.day.to_le_bytes());
        put(&mut b, 8, pack_index(self.stop).to_le_bytes());
        put(&mut b, 12, self.time.to_le_bytes());
        put(&mut b, 20, self.offset.to_le_bytes());
        put(&mut b, 24, self.local.to_le_bytes());
        put(&mut b, 28, self.cloud.to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        Ok(Self {
            trip: u16::from_le_bytes(field(b, 2)),
            day: i32::from_le_bytes(field(b, 4)),
            stop: unpack_index(u32::from_le_bytes(field(b, 8))),
            time: i64::from_le_bytes(field(b, 12)),
            offset: i16::from_le_bytes(field(b, 20)),
            local: u32::from_le_bytes(field(b, 24)),
            cloud: u32::from_le_bytes(field(b, 28)),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        for stop in [None, Some(0), Some(80_000)] {
            let photo = Photo {
                trip: 65_535,
                day: 20_000,
                stop,
                time: 1_798_000_000,
                offset: -360,
                local: 5,
                cloud: 6,
            };
            assert_eq!(Photo::from_bytes(&photo.to_bytes()).unwrap(), photo);
        }
    }
}
