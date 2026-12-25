//! What the GPS recorded.

use surca_core::{Fix, Table, local_day};

use crate::error::Result;
use crate::journal::Journal;
use crate::model::{Day, DayTrack, TrackPoint};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// Saves points the GPS gave, all with one write: the fewer the calls,
    /// the less battery. `starts` says the first one begins a recording, so
    /// no line joins it to the one before.
    ///
    /// # Errors
    /// `InvalidPlace` (and none is saved), `NotFound`, or I/O failures.
    pub fn add_track(&self, trip: u32, points: Vec<TrackPoint>, starts: bool) -> Result<()> {
        let mut fixes = Vec::with_capacity(points.len());
        for p in &points {
            // `as` stops at the ends of the type.
            #[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
            fixes.push(Fix {
                place: p.place.place()?,
                time: p.time,
                offset: p.utc_offset,
                accuracy: p.accuracy.round() as u16,
                altitude: p.altitude.round() as i16,
                start: starts && fixes.is_empty(),
            });
        }
        let mut s = self.lock();
        s.track_mut(trip)?.add_all(fixes)?;
        Ok(())
    }

    /// The track of a day, one line per recording, and its length.
    ///
    /// # Errors
    /// `OutsideTrip`, `InvalidDates`, `NotFound`, or I/O failures.
    pub fn day_track(&self, trip: u32, day: Day) -> Result<DayTrack> {
        let mut s = self.lock();
        let day = s.day_of(trip, day)?;
        let mut track = DayTrack {
            lines: Vec::new(),
            meters: 0.0,
        };
        let Some(table) = s.track(trip)? else {
            return Ok(track);
        };
        track.draw(table, |d| d == day);
        Ok(track)
    }

    /// The track of a whole trip, to see it from afar: about `most` points,
    /// with the ends of every line. Its length is the real one.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn trip_track(&self, trip: u32, most: u32) -> Result<DayTrack> {
        let mut s = self.lock();
        let t = s.trip(trip)?;
        let mut track = DayTrack {
            lines: Vec::new(),
            meters: 0.0,
        };
        if let Some(table) = s.track(trip)? {
            track.draw(table, |d| t.contains(d));
        }
        let points: usize = track.lines.iter().map(Vec::len).sum();
        let step = points.div_ceil(usize::try_from(most).unwrap_or(usize::MAX).max(1));
        if step > 1 {
            for line in &mut track.lines {
                let last = line.len() - 1;
                let mut i = 0..;
                line.retain(|_| i.next().is_some_and(|i| i % step == 0 || i == last));
            }
        }
        Ok(track)
    }
}

impl DayTrack {
    /// Adds what was recorded in the days `wanted`.
    fn draw(&mut self, table: &Table<Fix>, wanted: impl Fn(i32) -> bool) {
        let mut before: Option<&Fix> = None;
        for (_, fix) in table.live() {
            if !wanted(local_day(fix.time, fix.offset)) {
                before = None;
                continue;
            }
            let point = point(fix);
            match (before.filter(|_| !fix.start), self.lines.last_mut()) {
                (Some(b), Some(line)) => {
                    self.meters += b.place.meters_to(fix.place);
                    line.push(point);
                }
                _ => self.lines.push(vec![point]),
            }
            before = Some(fix);
        }
    }
}

fn point(f: &Fix) -> TrackPoint {
    TrackPoint {
        place: f.place.into(),
        time: f.time,
        utc_offset: f.offset,
        accuracy: f.accuracy.into(),
        altitude: f.altitude.into(),
    }
}
