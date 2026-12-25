//! The user's trips, open: the trips, their days and the user's moment.

use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use surca_core::settings::Values;
use surca_core::texts::NO_TEXT;
use surca_core::{DayNote, Fix, Photo, Settings, Stop, Table, Texts, Trip, local_day};

use crate::error::{JournalError, Result};
use crate::model::{Day, DayPage, DaySummary, Moment, Status, TripInfo, day_number, to_day};

/// The user's data: every file of the app's folder, open.
#[derive(uniffi::Object)]
pub struct Journal {
    state: Mutex<State>,
}

pub(crate) struct State {
    pub(crate) dir: PathBuf,
    pub(crate) texts: Texts,
    pub(crate) trips: Table<Trip>,
    pub(crate) days: Table<DayNote>,
    pub(crate) stops: Table<Stop>,
    pub(crate) photos: Table<Photo>,
    pub(crate) settings: Settings,
    /// The last track asked for, and its trip.
    track: Option<(u32, Table<Fix>)>,
}

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// Opens the data in `dir`, creating it on first launch.
    ///
    /// # Errors
    /// I/O failures, or files that are not Surca's or of this version.
    #[uniffi::constructor]
    pub fn open(dir: String) -> Result<Arc<Self>> {
        Ok(Arc::new(Self {
            state: Mutex::new(State::open(Path::new(&dir))?),
        }))
    }

    pub fn status(&self) -> Status {
        let v = self.lock().settings.get();
        Status {
            moment: v.mode.into(),
            trip: v.trip,
            recording: v.recording,
        }
    }

    /// Changes the user's moment and the trip it is about. Without a trip,
    /// or in any moment but traveling, the GPS counts as off.
    ///
    /// # Errors
    /// `NotFound` for a trip that does not exist, or I/O failures.
    pub fn set_moment(&self, moment: Moment, trip: Option<u32>) -> Result<()> {
        let mut s = self.lock();
        if let Some(trip) = trip {
            s.trip(trip)?;
        }
        let old = s.settings.get();
        s.settings.set(Values {
            mode: moment.into(),
            trip,
            recording: old.recording && moment == Moment::Traveling && trip == old.trip,
            ..old
        })?;
        Ok(())
    }

    /// Remembers that the GPS is on or off, to go on after the app closes.
    ///
    /// # Errors
    /// `NotFound` to turn it on without a trip being traveled, or I/O
    /// failures.
    pub fn set_recording(&self, on: bool) -> Result<()> {
        let mut s = self.lock();
        let old = s.settings.get();
        if on && (Moment::from(old.mode) != Moment::Traveling || old.trip.is_none()) {
            return Err(JournalError::NotFound);
        }
        s.settings.set(Values {
            recording: on,
            ..old
        })?;
        Ok(())
    }

    /// The trip to suggest starting: one that goes on `today`, if the user
    /// is not in one already. The one that started last, if there are many.
    ///
    /// # Errors
    /// `InvalidDates`.
    pub fn trip_to_start(&self, today: Day) -> Result<Option<u32>> {
        let today = day_number(today)?;
        let s = self.lock();
        let now = s.settings.get();
        if Moment::from(now.mode) == Moment::Traveling && now.trip.is_some() {
            return Ok(None);
        }
        Ok(s.trips
            .live()
            .filter(|(_, t)| t.contains(today))
            .max_by_key(|(i, t)| (t.first_day, *i))
            .map(|(i, _)| i))
    }

    /// Every trip, the latest first.
    pub fn trips(&self) -> Vec<TripInfo> {
        let s = self.lock();
        let mut count: HashMap<u32, (u32, u32, u32)> = HashMap::new();
        for (_, stop) in s.stops.live() {
            let c = count.entry(stop.trip.into()).or_default();
            c.0 += 1;
            c.1 += u32::from(stop.visited);
        }
        let mut covers: HashMap<u32, &Photo> = HashMap::new();
        for (_, photo) in s.photos.live() {
            let trip = photo.trip.into();
            count.entry(trip).or_default().2 += 1;
            let cover = covers.entry(trip).or_insert(photo);
            if photo.time < cover.time {
                *cover = photo;
            }
        }
        let mut trips: Vec<_> = s.trips.live().collect();
        trips.sort_unstable_by_key(|(i, t)| std::cmp::Reverse((t.first_day, *i)));
        trips
            .into_iter()
            .map(|(index, t)| {
                let (stops, visited, photos) = count.get(&index).copied().unwrap_or_default();
                TripInfo {
                    index,
                    name: s.texts.get(t.name).to_owned(),
                    first_day: to_day(t.first_day),
                    last_day: to_day(t.last_day),
                    stops,
                    visited,
                    photos,
                    cover: covers.get(&index).map(|p| s.texts.get(p.local).to_owned()),
                }
            })
            .collect()
    }

    /// Adds a trip and returns its index.
    ///
    /// # Errors
    /// `EmptyName`, `InvalidDates`, or I/O failures.
    pub fn add_trip(&self, name: String, first_day: Day, last_day: Day) -> Result<u32> {
        let name = trimmed(&name)?;
        let (first_day, last_day) = range(first_day, last_day)?;
        let mut s = self.lock();
        // The other files keep a trip in two bytes.
        if s.trips.next_index() > u32::from(u16::MAX) {
            return Err(io::Error::new(io::ErrorKind::StorageFull, "too many trips").into());
        }
        let name = s.texts.put(NO_TEXT, name)?;
        Ok(s.trips.add(Trip {
            name,
            first_day,
            last_day,
        })?)
    }

    /// Renames a trip or changes which days it has. What is in each day
    /// stays in it.
    ///
    /// # Errors
    /// `DaysInUse` if a day left out has something, `EmptyName`,
    /// `InvalidDates`, `NotFound`, or I/O failures.
    pub fn edit_trip(&self, trip: u32, name: String, first_day: Day, last_day: Day) -> Result<()> {
        let name = trimmed(&name)?;
        let (first_day, last_day) = range(first_day, last_day)?;
        let mut s = self.lock();
        let old = s.trip(trip)?;
        let new = Trip {
            first_day,
            last_day,
            ..old
        };
        let recorded = s.recorded_days(trip)?;
        if s.days_in_use(trip)
            .chain(recorded.into_iter().filter(|d| old.contains(*d)))
            .any(|d| !new.contains(d))
        {
            return Err(JournalError::DaysInUse);
        }
        s.texts.put(old.name, name)?;
        if new != old {
            s.trips.set(trip, new)?;
        }
        Ok(())
    }

    /// Moves a whole trip to start on `first_day`, with its stops and notes.
    ///
    /// # Errors
    /// `DaysInUse` if it has photos, visited stops or a track, which already
    /// happened on their day; `InvalidDates`, `NotFound`, or I/O failures.
    pub fn move_trip(&self, trip: u32, first_day: Day) -> Result<()> {
        let first_day = day_number(first_day)?;
        let mut s = self.lock();
        let old = s.trip(trip)?;
        let by = first_day - old.first_day;
        if by == 0 {
            return Ok(());
        }
        let stops: Vec<(u32, Stop)> = of(&s.stops, |v| v.trip, trip).collect();
        if !s.recorded_days(trip)?.is_empty()
            || stops.iter().any(|(_, v)| v.visited)
            || of(&s.photos, |p| p.trip, trip).next().is_some()
        {
            return Err(JournalError::DaysInUse);
        }
        let days: Vec<(u32, DayNote)> = of(&s.days, |d| d.trip, trip).collect();
        // First with both dates, so a crash halfway leaves nothing outside.
        let last_day = old.last_day + by;
        let both = Trip {
            first_day: first_day.min(old.first_day),
            last_day: last_day.max(old.last_day),
            ..old
        };
        s.trips.set(trip, both)?;
        let moved = |day: i32| day + by;
        s.stops.set_each(
            stops
                .into_iter()
                .map(|(i, v)| {
                    let day = moved(v.day);
                    (i, Stop { day, ..v })
                })
                .collect(),
        )?;
        s.days.set_each(
            days.into_iter()
                .map(|(i, d)| {
                    let day = moved(d.day);
                    (i, DayNote { day, ..d })
                })
                .collect(),
        )?;
        s.trips.set(
            trip,
            Trip {
                first_day,
                last_day,
                ..old
            },
        )?;
        Ok(())
    }

    /// Deletes a trip and all there is in it. The photos stay in the
    /// library.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn delete_trip(&self, trip: u32) -> Result<()> {
        let mut s = self.lock();
        let mut texts = vec![s.trip(trip)?.name];
        let settings = s.settings.get();
        if settings.trip == Some(trip) {
            s.settings.set(Values {
                trip: None,
                recording: false,
                ..settings
            })?;
        }
        // The trip goes first: if a crash stops the rest, what is left of it
        // belongs to an index that is never used again.
        s.trips.remove_each(&[trip])?;

        let stops: Vec<_> = of(&s.stops, |v| v.trip, trip).collect();
        texts.extend(stops.iter().flat_map(|(_, v)| [v.name, v.note]));
        s.stops.remove_each(&indices(&stops))?;
        let days: Vec<_> = of(&s.days, |d| d.trip, trip).collect();
        texts.extend(days.iter().map(|(_, d)| d.note));
        s.days.remove_each(&indices(&days))?;
        let photos: Vec<_> = of(&s.photos, |p| p.trip, trip).collect();
        texts.extend(photos.iter().flat_map(|(_, p)| [p.local, p.cloud]));
        s.photos.remove_each(&indices(&photos))?;
        s.texts.remove_each(&texts)?;

        s.track = s.track.take().filter(|(t, _)| *t != trip);
        match fs::remove_file(s.track_path(trip)) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e.into()),
            _ => Ok(()),
        }
    }

    /// The calendar of a trip: every day, with something in it or not.
    ///
    /// # Errors
    /// `NotFound`.
    pub fn days(&self, trip: u32) -> Result<Vec<DaySummary>> {
        let s = self.lock();
        let t = s.trip(trip)?;
        let mut days: Vec<DaySummary> = (t.first_day..=t.last_day)
            .map(|d| DaySummary {
                day: to_day(d),
                stops: 0,
                visited: 0,
                photos: 0,
                has_note: false,
            })
            .collect();
        let at = |day: i32| usize::try_from(day - t.first_day).ok();
        for (_, v) in of(&s.stops, |v| v.trip, trip) {
            if let Some(d) = at(v.day).and_then(|i| days.get_mut(i)) {
                d.stops += 1;
                d.visited += u32::from(v.visited);
            }
        }
        for (_, p) in of(&s.photos, |p| p.trip, trip) {
            if let Some(d) = at(p.day).and_then(|i| days.get_mut(i)) {
                d.photos += 1;
            }
        }
        for (_, n) in of(&s.days, |d| d.trip, trip) {
            if let Some(d) = at(n.day).and_then(|i| days.get_mut(i)) {
                d.has_note = !s.texts.get(n.note).is_empty();
            }
        }
        Ok(days)
    }

    /// All there is in a day, but its track.
    ///
    /// # Errors
    /// `OutsideTrip`, `InvalidDates` or `NotFound`.
    pub fn day(&self, trip: u32, day: Day) -> Result<DayPage> {
        let s = self.lock();
        let number = s.day_of(trip, day)?;
        Ok(DayPage {
            note: s
                .day_note(trip, number)
                .map_or_else(String::new, |(_, d)| s.texts.get(d.note).to_owned()),
            stops: s
                .stops_on(trip, number)
                .into_iter()
                .map(|(i, v)| s.stop_info(i, &v))
                .collect(),
            photos: s.photos_on(trip, number),
        })
    }

    /// Writes the note of a day; an empty one removes it.
    ///
    /// # Errors
    /// `OutsideTrip`, `InvalidDates`, `NotFound`, or I/O failures.
    pub fn set_day_note(&self, trip: u32, day: Day, note: String) -> Result<()> {
        let mut s = self.lock();
        let day = s.day_of(trip, day)?;
        match s.day_note(trip, day) {
            Some((index, old)) if note.is_empty() => {
                s.days.remove_each(&[index])?;
                s.texts.remove_each(&[old.note])?;
            }
            Some((_, old)) => {
                s.texts.put(old.note, &note)?;
            }
            None if note.is_empty() => {}
            None => {
                let note = s.texts.put(NO_TEXT, &note)?;
                s.days.add(DayNote {
                    trip: short(trip)?,
                    day,
                    note,
                })?;
            }
        }
        Ok(())
    }
}

impl Journal {
    pub(crate) fn lock(&self) -> MutexGuard<'_, State> {
        // A panic while holding it leaves the files whole: every write is
        // made before memory changes.
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl State {
    pub(crate) fn open(dir: &Path) -> Result<Self> {
        fs::create_dir_all(dir)?;
        Ok(Self {
            texts: Texts::open(dir.join("texts.sur"))?,
            trips: Table::open(dir.join("trips.sur"))?,
            days: Table::open(dir.join("days.sur"))?,
            stops: Table::open(dir.join("stops.sur"))?,
            photos: Table::open(dir.join("photos.sur"))?,
            settings: Settings::open(dir.join("settings.sur"))?,
            track: None,
            dir: dir.to_owned(),
        })
    }

    pub(crate) fn trip(&self, trip: u32) -> Result<Trip> {
        self.trips.get(trip).copied().ok_or(JournalError::NotFound)
    }

    /// The number of a day of this trip.
    pub(crate) fn day_of(&self, trip: u32, day: Day) -> Result<i32> {
        let t = self.trip(trip)?;
        let day = day_number(day)?;
        if t.contains(day) {
            Ok(day)
        } else {
            Err(JournalError::OutsideTrip)
        }
    }

    fn day_note(&self, trip: u32, day: i32) -> Option<(u32, DayNote)> {
        of(&self.days, |d| d.trip, trip).find(|(_, d)| d.day == day)
    }

    fn days_in_use(&self, trip: u32) -> impl Iterator<Item = i32> {
        let stops = of(&self.stops, |v| v.trip, trip).map(|(_, v)| v.day);
        let photos = of(&self.photos, |p| p.trip, trip).map(|(_, p)| p.day);
        let notes = of(&self.days, |d| d.trip, trip).map(|(_, d)| d.day);
        stops.chain(photos).chain(notes)
    }

    /// The days with a track, in the trip or not: the GPS may have gone on
    /// after its last one.
    fn recorded_days(&mut self, trip: u32) -> Result<Vec<i32>> {
        let mut days: Vec<i32> = self
            .track(trip)?
            .into_iter()
            .flat_map(Table::live)
            .map(|(_, f)| local_day(f.time, f.offset))
            .collect();
        days.dedup();
        Ok(days)
    }

    fn track_path(&self, trip: u32) -> PathBuf {
        self.dir.join(format!("track-{trip}.sur"))
    }

    /// The track of a trip, or `None` if nothing was ever recorded in it.
    pub(crate) fn track(&mut self, trip: u32) -> Result<Option<&Table<Fix>>> {
        self.trip(trip)?;
        if self.track.as_ref().is_none_or(|(t, _)| *t != trip) {
            let path = self.track_path(trip);
            if !path.exists() {
                return Ok(None);
            }
            self.track = Some((trip, Table::open(path)?));
        }
        Ok(self.track.as_ref().map(|(_, t)| t))
    }

    /// The same, to add to it: the file is created if there is none.
    pub(crate) fn track_mut(&mut self, trip: u32) -> Result<&mut Table<Fix>> {
        self.trip(trip)?;
        let open = match self.track.take() {
            Some((t, table)) if t == trip => table,
            _ => Table::open(self.track_path(trip))?,
        };
        Ok(&mut self.track.insert((trip, open)).1)
    }
}

/// The values of `table` that belong to `trip`.
pub(crate) fn of<T: surca_core::Slot + Copy>(
    table: &Table<T>,
    owner: impl Fn(&T) -> u16,
    trip: u32,
) -> impl Iterator<Item = (u32, T)> {
    table
        .live()
        .filter(move |(_, v)| u32::from(owner(v)) == trip)
        .map(|(i, v)| (i, *v))
}

pub(crate) fn indices<T>(values: &[(u32, T)]) -> Vec<u32> {
    values.iter().map(|(i, _)| *i).collect()
}

/// A trip's index as the other files keep it.
pub(crate) fn short(trip: u32) -> Result<u16> {
    u16::try_from(trip).map_err(|_| JournalError::NotFound)
}

pub(crate) fn trimmed(name: &str) -> Result<&str> {
    Some(name.trim())
        .filter(|n| !n.is_empty())
        .ok_or(JournalError::EmptyName)
}

/// Longer trips are taken for a mistake in the year.
const MAX_DAYS: i32 = 3660;

fn range(first: Day, last: Day) -> Result<(i32, i32)> {
    let (first, last) = (day_number(first)?, day_number(last)?);
    if (0..MAX_DAYS).contains(&(last - first)) {
        Ok((first, last))
    } else {
        Err(JournalError::InvalidDates)
    }
}
