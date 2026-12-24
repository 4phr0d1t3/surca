//! What the app remembers (`settings.sur`), in one slot.
//!
//! | bytes  | field     | type                                          |
//! |--------|-----------|-----------------------------------------------|
//! | 0      | flags     | u8: 1 used, 2 the GPS is recording            |
//! | 1      | mode      | u8: 0 planning, 1 traveling, 2 between trips  |
//! | 4..8   | trip      | u32: 1 + the index of its trip, 0 none        |
//! | rest   | reserved  | zero                                          |

use std::io;
use std::path::Path;

use crate::store::invalid;
use crate::table::{Slot, Table, USED, field, pack_index, put, unpack_index};

const RECORDING: u8 = 2;

/// The user's moment, which decides the main screen.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Mode {
    #[default]
    Planning = 0,
    Traveling = 1,
    Between = 2,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Values {
    pub mode: Mode,
    /// The trip being planned or traveled.
    pub trip: Option<u32>,
    pub recording: bool,
}

impl Slot for Values {
    const MAGIC: [u8; 4] = *b"SURC";
    const VERSION: u16 = 1;

    fn to_bytes(&self) -> [u8; 32] {
        let mut b = [0; 32];
        b[0] = USED | if self.recording { RECORDING } else { 0 };
        b[1] = self.mode as u8;
        put(&mut b, 4, pack_index(self.trip).to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; 32]) -> io::Result<Self> {
        Ok(Self {
            mode: match b[1] {
                0 => Mode::Planning,
                1 => Mode::Traveling,
                2 => Mode::Between,
                _ => return Err(invalid("unknown mode")),
            },
            trip: unpack_index(u32::from_le_bytes(field(b, 4))),
            recording: b[0] & RECORDING != 0,
        })
    }
}

pub struct Settings(Table<Values>);

impl Settings {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one or of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        Table::open(path).map(Self)
    }

    #[must_use]
    pub fn get(&self) -> Values {
        self.0.get(0).copied().unwrap_or_default()
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set(&mut self, values: Values) -> io::Result<()> {
        if self.0.get(0).is_none() {
            return self.0.add(values).map(|_| ());
        }
        self.0.set(0, values)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn survive_reopening() {
        let path = crate::texts::tests::file("settings");
        let mut s = Settings::open(&path).unwrap();
        assert_eq!(s.get(), Values::default());
        for mode in [Mode::Traveling, Mode::Between] {
            let values = Values {
                mode,
                trip: Some(0),
                recording: mode == Mode::Traveling,
            };
            s.set(values).unwrap();
            assert_eq!(Settings::open(&path).unwrap().get(), values);
        }
        std::fs::remove_file(&path).unwrap();
    }
}
