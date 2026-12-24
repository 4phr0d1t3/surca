//! A file of 32-byte slots, each one value or empty.
//!
//! An index is what other files point to, so it never changes and is never
//! used again: removing a value fills its slot with zeros, and that is also
//! what an empty slot looks like.

use std::io;
use std::path::Path;

use crate::store::{SLOT_SIZE, Store};

/// Set in byte 0 of every slot in use.
pub(crate) const USED: u8 = 1;

/// A value kept in one slot.
pub trait Slot: Sized {
    const MAGIC: [u8; 4];
    const VERSION: u16;

    /// The slot's bytes. Byte 0 must have its first bit set.
    fn to_bytes(&self) -> [u8; 32];

    /// The value in a slot in use.
    ///
    /// # Errors
    /// `InvalidData` for bytes this version never writes.
    fn from_bytes(bytes: &[u8; 32]) -> io::Result<Self>;
}

pub struct Table<T> {
    store: Store,
    list: Vec<Option<T>>,
}

impl<T: Slot> Table<T> {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one or of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, list) = Store::open(path, T::MAGIC, T::VERSION, |b| {
            if b[0] & USED == 0 {
                return Ok(None);
            }
            T::from_bytes(b).map(Some)
        })?;
        Ok(Self { store, list })
    }

    /// The value at `index`, or `None` if it was removed or never existed.
    #[must_use]
    pub fn get(&self, index: u32) -> Option<&T> {
        self.list.get(usize::try_from(index).ok()?)?.as_ref()
    }

    /// The index the next value added gets.
    #[must_use]
    pub fn next_index(&self) -> u32 {
        u32::try_from(self.list.len()).unwrap_or(u32::MAX)
    }

    /// Every value with its index, in the order they were added.
    pub fn live(&self) -> impl Iterator<Item = (u32, &T)> {
        (0u32..)
            .zip(&self.list)
            .filter_map(|(i, v)| Some((i, v.as_ref()?)))
    }

    /// Adds a value and returns its index.
    ///
    /// # Errors
    /// As [`Table::add_all`].
    pub fn add(&mut self, value: T) -> io::Result<u32> {
        self.add_all(vec![value])
    }

    /// Adds many values with a single write and returns the index of the
    /// first; the rest follow it.
    ///
    /// # Errors
    /// `StorageFull` past `u32::MAX` values, or I/O failures; on error
    /// nothing changes in memory.
    pub fn add_all(&mut self, values: Vec<T>) -> io::Result<u32> {
        let first = self.list.len();
        if u32::try_from(first + values.len()).is_err() {
            return Err(io::Error::new(io::ErrorKind::StorageFull, "file full"));
        }
        if !values.is_empty() {
            let bytes: Vec<u8> = values.iter().flat_map(Slot::to_bytes).collect();
            self.store.write_at(first, &bytes)?;
            self.list.extend(values.into_iter().map(Some));
        }
        Ok(u32::try_from(first).unwrap_or(u32::MAX))
    }

    /// Replaces the value at `index`.
    ///
    /// # Errors
    /// As [`Table::set_each`].
    pub fn set(&mut self, index: u32, value: T) -> io::Result<()> {
        self.set_each(vec![(index, value)])
    }

    /// Replaces many values with a single flush to disk.
    ///
    /// # Errors
    /// `NotFound` if any index has no value, or I/O failures; on error
    /// nothing changes in memory.
    pub fn set_each(&mut self, values: Vec<(u32, T)>) -> io::Result<()> {
        let mut slots = Vec::with_capacity(values.len());
        for (index, value) in &values {
            slots.push((self.position(*index)?, value.to_bytes()));
        }
        self.write(&slots)?;
        for ((position, _), (_, value)) in slots.into_iter().zip(values) {
            self.list[position] = Some(value);
        }
        Ok(())
    }

    /// Empties many slots with a single flush to disk.
    ///
    /// # Errors
    /// As [`Table::set_each`].
    pub fn remove_each(&mut self, indices: &[u32]) -> io::Result<()> {
        let mut slots = Vec::with_capacity(indices.len());
        for index in indices {
            slots.push((self.position(*index)?, [0; SLOT_SIZE]));
        }
        self.write(&slots)?;
        for (position, _) in slots {
            self.list[position] = None;
        }
        Ok(())
    }

    fn position(&self, index: u32) -> io::Result<usize> {
        usize::try_from(index)
            .ok()
            .filter(|&i| self.list.get(i).is_some_and(Option::is_some))
            .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "nothing at that index"))
    }

    fn write(&mut self, slots: &[(usize, [u8; SLOT_SIZE])]) -> io::Result<()> {
        if slots.is_empty() {
            return Ok(());
        }
        self.store.write_each(slots)
    }
}

/// The `N` bytes of a slot from `at`.
pub(crate) fn field<const N: usize>(slot: &[u8; SLOT_SIZE], at: usize) -> [u8; N] {
    std::array::from_fn(|i| slot[at + i])
}

pub(crate) fn put<const N: usize>(slot: &mut [u8; SLOT_SIZE], at: usize, bytes: [u8; N]) {
    slot[at..at + N].copy_from_slice(&bytes);
}

/// An optional index as the files keep it: 0 for none, 1 + the index.
pub(crate) fn pack_index(index: Option<u32>) -> u32 {
    index.map_or(0, |i| i.saturating_add(1))
}

pub(crate) fn unpack_index(raw: u32) -> Option<u32> {
    raw.checked_sub(1)
}

/// An optional minute of the day as the files keep it: 0 for none, 1 + the
/// minute.
pub(crate) fn pack_minute(minute: Option<u16>) -> u16 {
    minute.map_or(0, |m| m.min(MINUTES - 1) + 1)
}

pub(crate) fn unpack_minute(raw: u16) -> io::Result<Option<u16>> {
    if raw > MINUTES {
        return Err(crate::store::invalid("minute past the end of the day"));
    }
    Ok(raw.checked_sub(1))
}

/// Minutes in a day.
pub const MINUTES: u16 = 24 * 60;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::trip::Trip;

    fn trip(name: u32) -> Trip {
        Trip {
            name,
            first_day: 1,
            last_day: 2,
        }
    }

    #[test]
    fn indices_never_move_or_come_back() {
        let path = crate::texts::tests::file("table");
        let mut t = Table::open(&path).unwrap();
        assert_eq!(t.add_all(vec![trip(1), trip(2), trip(3)]).unwrap(), 0);
        t.remove_each(&[2, 0]).unwrap();
        assert_eq!(t.add(trip(4)).unwrap(), 3);
        t.set(1, trip(5)).unwrap();
        assert!(t.set(0, trip(6)).is_err());
        assert!(t.remove_each(&[1, 9]).is_err());

        let t = Table::<Trip>::open(&path).unwrap();
        let live: Vec<_> = t.live().map(|(i, t)| (i, t.name)).collect();
        assert_eq!(live, [(1, 5), (3, 4)]);
        assert!(t.get(0).is_none());
        assert_eq!(t.next_index(), 4);
        std::fs::remove_file(&path).unwrap();
    }
}
