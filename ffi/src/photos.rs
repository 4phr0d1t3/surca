//! The photos linked to a trip, and the ones to suggest.

use std::collections::HashSet;

use surca_core::{Fix, Photo, Place, Stop, Table, local_day};

use crate::error::{JournalError, Result};
use crate::journal::{Journal, State, of, short};
use crate::model::{Candidate, Day, PhotoId, PhotoInfo, PhotoInput};

/// A photo is of a stop if it was taken this close to it.
const NEAR_METERS: f64 = 300.0;
/// Without a location, if it was taken at most this long after getting there.
const STAY_MINUTES: i64 = 120;
/// The track says the time zone of a photo taken this close to one of its
/// points.
const TRACK_SECONDS: u64 = 12 * 3600;

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// Links photos to a day. The ones the trip already has are skipped.
    /// Returns how many were linked.
    ///
    /// # Errors
    /// `NotFound` for a stop that is not of the trip, `OutsideTrip`,
    /// `InvalidDates`, or I/O failures.
    pub fn add_photos(&self, trip: u32, day: Day, photos: Vec<PhotoInput>) -> Result<u32> {
        let mut s = self.lock();
        let day = s.day_of(trip, day)?;
        for stop in photos.iter().filter_map(|p| p.stop) {
            s.check_stop(trip, stop)?;
        }
        let new: Vec<&PhotoInput> = {
            let mut seen = s.linked(trip);
            photos
                .iter()
                .filter(|p| !p.local_id.is_empty() && seen.insert(&p.local_id))
                .collect()
        };
        let ids: Vec<&str> = new.iter().map(|p| p.local_id.as_str()).collect();
        let texts = s.texts.add_all(&ids)?;
        let trip = short(trip)?;
        let slots: Vec<Photo> = new
            .iter()
            .zip(texts)
            .map(|(p, local)| Photo {
                trip,
                day,
                stop: p.stop,
                time: p.time,
                offset: p.utc_offset,
                local,
                cloud: 0,
            })
            .collect();
        let count = u32::try_from(slots.len()).unwrap_or(u32::MAX);
        s.photos.add_all(slots)?;
        Ok(count)
    }

    /// Moves a photo to a stop of its trip, or to none.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn set_photo_stop(&self, photo: u32, stop: Option<u32>) -> Result<()> {
        let mut s = self.lock();
        let old = s.photo(photo)?;
        if let Some(stop) = stop {
            s.check_stop(old.trip.into(), stop)?;
        }
        s.photos.set(photo, Photo { stop, ..old })?;
        Ok(())
    }

    /// Unlinks photos. They stay in the library.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn remove_photos(&self, photos: Vec<u32>) -> Result<()> {
        let mut s = self.lock();
        let mut texts = Vec::with_capacity(photos.len() * 2);
        for &photo in &photos {
            let p = s.photo(photo)?;
            texts.extend([p.local, p.cloud]);
        }
        s.photos.remove_each(&photos)?;
        s.texts.remove_each(&texts)?;
        Ok(())
    }

    /// Every photo of a trip, to look for its identifiers.
    ///
    /// # Errors
    /// `NotFound`.
    pub fn photos(&self, trip: u32) -> Result<Vec<PhotoInfo>> {
        let s = self.lock();
        s.trip(trip)?;
        Ok(of(&s.photos, |p| p.trip, trip)
            .map(|(i, p)| s.photo_info(i, &p))
            .collect())
    }

    /// Saves the identifiers iCloud gave to linked photos.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn set_cloud_ids(&self, ids: Vec<PhotoId>) -> Result<()> {
        let mut s = self.lock();
        let mut changed = Vec::new();
        for PhotoId { index, id } in &ids {
            let old = s.photo(*index)?;
            let cloud = s.texts.put(old.cloud, id)?;
            if cloud != old.cloud {
                changed.push((*index, Photo { cloud, ..old }));
            }
        }
        s.photos.set_each(changed)?;
        Ok(())
    }

    /// Saves the identifiers linked photos have on this iPhone, after
    /// changing to a new one.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn set_local_ids(&self, ids: Vec<PhotoId>) -> Result<()> {
        let mut s = self.lock();
        for PhotoId { index, id } in ids.iter().filter(|i| !i.id.is_empty()) {
            let old = s.photo(*index)?;
            s.texts.put(old.local, id)?;
        }
        Ok(())
    }

    /// Of the photos in the library around a day, the ones taken in it that
    /// the trip does not have yet, by time and each with its stop if it can
    /// be told, ready for `add_photos` once the user agrees.
    ///
    /// The library does not say the time zone of a photo: it is the one of
    /// the track around that time, or else `utc_offset`.
    ///
    /// # Errors
    /// `OutsideTrip`, `InvalidDates`, `NotFound`, or I/O failures.
    pub fn suggest_photos(
        &self,
        trip: u32,
        day: Day,
        candidates: Vec<Candidate>,
        utc_offset: i16,
    ) -> Result<Vec<PhotoInput>> {
        let mut s = self.lock();
        let day = s.day_of(trip, day)?;
        let zones = Zones::new(s.track(trip)?, utc_offset);
        let stops = s.stops_on(trip, day);
        let mut seen = s.linked(trip);
        let mut found: Vec<PhotoInput> = candidates
            .iter()
            .filter_map(|c| {
                let offset = zones.at(c.time);
                if local_day(c.time, offset) != day
                    || c.local_id.is_empty()
                    || !seen.insert(&c.local_id)
                {
                    return None;
                }
                // A location out of the map says nothing.
                let place = c.place.and_then(|p| p.place().ok());
                Some(PhotoInput {
                    local_id: c.local_id.clone(),
                    time: c.time,
                    utc_offset: offset,
                    stop: stop_of(&stops, c.time, offset, place),
                })
            })
            .collect();
        found.sort_by_key(|p| p.time);
        Ok(found)
    }
}

impl State {
    fn photo(&self, photo: u32) -> Result<Photo> {
        self.photos
            .get(photo)
            .copied()
            .ok_or(JournalError::NotFound)
    }

    fn check_stop(&self, trip: u32, stop: u32) -> Result<()> {
        if u32::from(self.stop(stop)?.trip) == trip {
            Ok(())
        } else {
            Err(JournalError::NotFound)
        }
    }

    /// The identifiers of the photos a trip already has.
    fn linked(&self, trip: u32) -> HashSet<&str> {
        of(&self.photos, |p| p.trip, trip)
            .map(|(_, p)| self.texts.get(p.local))
            .collect()
    }

    pub(crate) fn photos_on(&self, trip: u32, day: i32) -> Vec<PhotoInfo> {
        let mut list: Vec<_> = of(&self.photos, |p| p.trip, trip)
            .filter(|(_, p)| p.day == day)
            .map(|(i, p)| self.photo_info(i, &p))
            .collect();
        list.sort_unstable_by_key(|p| (p.time, p.index));
        list
    }

    fn photo_info(&self, index: u32, p: &Photo) -> PhotoInfo {
        PhotoInfo {
            index,
            stop: p.stop,
            local_id: self.texts.get(p.local).to_owned(),
            cloud_id: self.texts.get(p.cloud).to_owned(),
            time: p.time,
            utc_offset: p.offset,
        }
    }
}

/// The stop a photo is of: the closest one, or without a location, the last
/// one the user had got to.
fn stop_of(stops: &[(u32, Stop)], time: i64, offset: i16, place: Option<Place>) -> Option<u32> {
    if let Some(place) = place {
        return stops
            .iter()
            .map(|(i, v)| (*i, v.place.meters_to(place)))
            .filter(|(_, m)| *m <= NEAR_METERS)
            .min_by(|a, b| a.1.total_cmp(&b.1))
            .map(|(i, _)| i);
    }
    let minute = (time + i64::from(offset) * 60).rem_euclid(86_400) / 60;
    stops
        .iter()
        .filter_map(|(i, v)| Some((*i, i64::from(v.arrived?))))
        .filter(|(_, arrived)| (0..=STAY_MINUTES).contains(&(minute - arrived)))
        .max_by_key(|(_, arrived)| *arrived)
        .map(|(i, _)| i)
}

/// The time zones a track went through.
struct Zones {
    /// Time and minutes ahead of UTC, by time.
    known: Vec<(i64, i16)>,
    other: i16,
}

impl Zones {
    fn new(track: Option<&Table<Fix>>, other: i16) -> Self {
        let mut known: Vec<(i64, i16)> = track
            .into_iter()
            .flat_map(Table::live)
            .map(|(_, f)| (f.time, f.offset))
            .collect();
        known.sort_unstable();
        Self { known, other }
    }

    fn at(&self, time: i64) -> i16 {
        let next = self.known.partition_point(|(t, _)| *t < time);
        let around = self.known[next.saturating_sub(1)..].iter().take(2);
        around
            .map(|(t, offset)| (t.abs_diff(time), *offset))
            .filter(|(far, _)| *far <= TRACK_SECONDS)
            .min_by_key(|(far, _)| *far)
            .map_or(self.other, |(_, offset)| offset)
    }
}
