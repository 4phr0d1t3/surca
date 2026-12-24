//! A trip (`trips.sur`): a name and its first and last day.
//!
//! | bytes  | field     | type                                       |
//! |--------|-----------|--------------------------------------------|
//! | 0      | flags     | u8: 1 used                                 |
//! | 4..8   | name      | u32: its id in the texts                   |
//! | 8..12  | first day | i32: days since 1970-01-01                 |
//! | 12..16 | last day  | i32: the same, included                    |
//! | rest   | reserved  | zero                                       |

use std::io;

use crate::store::invalid;
use crate::table::{Slot, USED, field, put};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Trip {
    pub name: u32,
    pub first_day: i32,
    pub last_day: i32,
}

impl Trip {
    #[must_use]
    pub fn contains(&self, day: i32) -> bool {
        (self.first_day..=self.last_day).contains(&day)
    }
}

impl Slot for Trip {
    const MAGIC: [u8; 4] = *b"SURT";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED;
        put(&mut b, 4, self.name.to_le_bytes());
        put(&mut b, 8, self.first_day.to_le_bytes());
        put(&mut b, 12, self.last_day.to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        let trip = Self {
            name: u32::from_le_bytes(field(b, 4)),
            first_day: i32::from_le_bytes(field(b, 8)),
            last_day: i32::from_le_bytes(field(b, 12)),
        };
        if trip.last_day < trip.first_day {
            return Err(invalid("trip that ends before it starts"));
        }
        Ok(trip)
    }
}
