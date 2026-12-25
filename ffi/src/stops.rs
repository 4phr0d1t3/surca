//! The stops of a day: adding, editing, moving, visiting.

use surca_core::{Photo, Stop};

use crate::error::{JournalError, Result};
use crate::journal::{Journal, State, of, short, trimmed};
use crate::model::{Day, StopInfo, StopInput, to_day};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// Adds a stop at the end of a day and returns its index.
    ///
    /// # Errors
    /// `EmptyName`, `InvalidPlace`, `OutsideTrip`, `InvalidDates`,
    /// `NotFound`, or I/O failures.
    pub fn add_stop(&self, trip: u32, day: Day, input: StopInput) -> Result<u32> {
        let place = input.place.place()?;
        let name = trimmed(&input.name)?;
        let mut s = self.lock();
        let day = s.day_of(trip, day)?;
        let order = s
            .stops_on(trip, day)
            .last()
            .map_or(0, |(_, v)| v.order.saturating_add(1));
        let texts = s.texts.add_all(&[name, &input.note])?;
        Ok(s.stops.add(Stop {
            trip: short(trip)?,
            day,
            order,
            place,
            name: texts[0],
            note: texts[1],
            transport: input.transport.into(),
            planned: input.planned,
            visited: false,
            arrived: None,
        })?)
    }

    /// Every stop of a trip, by day and in the order of each one.
    ///
    /// # Errors
    /// `NotFound`.
    pub fn trip_stops(&self, trip: u32) -> Result<Vec<StopInfo>> {
        let s = self.lock();
        s.trip(trip)?;
        let mut list: Vec<_> = of(&s.stops, |v| v.trip, trip).collect();
        list.sort_unstable_by_key(|(i, v)| (v.day, v.order, *i));
        Ok(list.iter().map(|(i, v)| s.stop_info(*i, v)).collect())
    }

    /// # Errors
    /// `EmptyName`, `InvalidPlace`, `NotFound`, or I/O failures.
    pub fn edit_stop(&self, stop: u32, input: StopInput) -> Result<()> {
        let place = input.place.place()?;
        let name = trimmed(&input.name)?;
        let mut s = self.lock();
        let old = s.stop(stop)?;
        s.texts.put(old.name, name)?;
        let new = Stop {
            place,
            note: s.texts.put(old.note, &input.note)?,
            transport: input.transport.into(),
            planned: input.planned,
            ..old
        };
        if new != old {
            s.stops.set(stop, new)?;
        }
        Ok(())
    }

    /// Marks a stop as visited, with the minute of the day the user got
    /// there if it is known, or as not visited.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn set_visited(&self, stop: u32, visited: bool, arrived: Option<u16>) -> Result<()> {
        let mut s = self.lock();
        let old = s.stop(stop)?;
        s.stops.set(
            stop,
            Stop {
                visited,
                arrived: arrived.filter(|_| visited),
                ..old
            },
        )?;
        Ok(())
    }

    /// Puts a stop at `position` (from 0) of a day of its trip. Its photos
    /// stay with it, on the day they were taken.
    ///
    /// # Errors
    /// `OutsideTrip`, `InvalidDates`, `NotFound`, or I/O failures.
    pub fn move_stop(&self, stop: u32, day: Day, position: u32) -> Result<()> {
        let mut s = self.lock();
        let moved = s.stop(stop)?;
        let trip = u32::from(moved.trip);
        let day = s.day_of(trip, day)?;
        let mut list = s.stops_on(trip, day);
        list.retain(|(i, _)| *i != stop);
        let at = usize::try_from(position).map_or(list.len(), |p| p.min(list.len()));
        list.insert(at, (stop, moved));
        // Only the ones whose place changes, with a single flush.
        let changed = (0u16..)
            .zip(list)
            .map(|(order, (i, v))| (i, v, Stop { day, order, ..v }))
            .filter(|(_, old, new)| old != new)
            .map(|(i, _, new)| (i, new))
            .collect();
        s.stops.set_each(changed)?;
        Ok(())
    }

    /// Deletes a stop. Its photos stay in their day.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn delete_stop(&self, stop: u32) -> Result<()> {
        let mut s = self.lock();
        let old = s.stop(stop)?;
        let photos = of(&s.photos, |p| p.trip, old.trip.into())
            .filter(|(_, p)| p.stop == Some(stop))
            .map(|(i, p)| (i, Photo { stop: None, ..p }))
            .collect();
        s.photos.set_each(photos)?;
        s.stops.remove_each(&[stop])?;
        s.texts.remove_each(&[old.name, old.note])?;
        Ok(())
    }
}

impl State {
    pub(crate) fn stop(&self, stop: u32) -> Result<Stop> {
        self.stops
            .get(stop)
            .copied()
            .filter(|v| self.trips.get(v.trip.into()).is_some())
            .ok_or(JournalError::NotFound)
    }

    /// The stops of a day, in order.
    pub(crate) fn stops_on(&self, trip: u32, day: i32) -> Vec<(u32, Stop)> {
        let mut list: Vec<_> = of(&self.stops, |v| v.trip, trip)
            .filter(|(_, v)| v.day == day)
            .collect();
        list.sort_unstable_by_key(|(i, v)| (v.order, *i));
        list
    }

    pub(crate) fn stop_info(&self, index: u32, v: &Stop) -> StopInfo {
        StopInfo {
            index,
            day: to_day(v.day),
            name: self.texts.get(v.name).to_owned(),
            note: self.texts.get(v.note).to_owned(),
            place: v.place.into(),
            transport: v.transport.into(),
            planned: v.planned,
            visited: v.visited,
            arrived: v.arrived,
        }
    }
}
