//! What the GPS recorded.

use surca_core::{Fix, local_day};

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
        let mut before: Option<&Fix> = None;
        for (_, fix) in table.live() {
            if local_day(fix.time, fix.offset) != day {
                before = None;
                continue;
            }
            let point = point(fix);
            match (before.filter(|_| !fix.start), track.lines.last_mut()) {
                (Some(b), Some(line)) => {
                    track.meters += b.place.meters_to(fix.place);
                    line.push(point);
                }
                _ => track.lines.push(vec![point]),
            }
            before = Some(fix);
        }
        Ok(track)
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
