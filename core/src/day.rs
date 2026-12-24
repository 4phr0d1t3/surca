//! The note of a day (`days.sur`): only days with one have a slot.
//!
//! | bytes  | field    | type                                        |
//! |--------|----------|---------------------------------------------|
//! | 0      | flags    | u8: 1 used                                  |
//! | 2..4   | trip     | u16: its index                              |
//! | 4..8   | day      | i32: days since 1970-01-01                  |
//! | 8..12  | note     | u32: its id in the texts                    |
//! | rest   | reserved | zero                                        |

use std::io;

use crate::table::{Slot, USED, field, put};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DayNote {
    pub trip: u16,
    pub day: i32,
    pub note: u32,
}

impl Slot for DayNote {
    const MAGIC: [u8; 4] = *b"SURD";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED;
        put(&mut b, 2, self.trip.to_le_bytes());
        put(&mut b, 4, self.day.to_le_bytes());
        put(&mut b, 8, self.note.to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        Ok(Self {
            trip: u16::from_le_bytes(field(b, 2)),
            day: i32::from_le_bytes(field(b, 4)),
            note: u32::from_le_bytes(field(b, 8)),
        })
    }
}
