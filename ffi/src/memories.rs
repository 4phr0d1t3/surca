//! What happened around this date in other years.

use std::collections::HashMap;

use chrono::{Datelike, NaiveDate};

use crate::error::{JournalError, Result};
use crate::journal::Journal;
use crate::model::{Day, Memory, day_number, to_day};

/// How far from the date, in days: a trip is seldom on the very same one.
const AROUND: i32 = 3;

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// The days of past trips around this date in other years, with
    /// something lived in them: a visit, a photo or a note. The closest day
    /// of each trip, the latest trip first.
    ///
    /// # Errors
    /// `InvalidDates`.
    pub fn memories(&self, today: Day) -> Result<Vec<Memory>> {
        let today = day_number(today)?;
        let s = self.lock();
        let visits = s.stops.live().filter(|(_, v)| v.visited);
        let days = visits
            .map(|(_, v)| (v.trip, v.day))
            .chain(s.photos.live().map(|(_, p)| (p.trip, p.day)))
            .chain(s.days.live().map(|(_, d)| (d.trip, d.day)));
        let mut best: HashMap<u16, (i32, Memory)> = HashMap::new();
        for (trip, day) in days {
            if s.trips.get(trip.into()).is_none() {
                continue;
            }
            let Some((far, years)) = anniversary(day, today)? else {
                continue;
            };
            let memory = Memory {
                trip: trip.into(),
                day: to_day(day),
                years,
            };
            let found = best.entry(trip).or_insert((far, memory));
            if (far, day) < (found.0, day_number(found.1.day)?) {
                *found = (far, memory);
            }
        }
        let mut list: Vec<Memory> = best.into_values().map(|(_, m)| m).collect();
        list.sort_unstable_by_key(|m| std::cmp::Reverse((m.day, m.trip)));
        Ok(list)
    }
}

/// How many days `today` is from the anniversary of `day`, and which one it
/// is; `None` if it is far or there has been none.
fn anniversary(day: i32, today: i32) -> Result<Option<(i32, u32)>> {
    let (then, now) = (to_day(day), to_day(today));
    // New Year's Eve is close to the first of January.
    for year in now.year - 1..=now.year + 1 {
        let date = NaiveDate::from_ymd_opt(year, then.month, then.day)
            // February 29.
            .or_else(|| NaiveDate::from_ymd_opt(year, then.month, 28))
            .ok_or(JournalError::InvalidDates)?;
        let far = (today
            - day_number(Day {
                year: date.year(),
                month: date.month(),
                day: date.day(),
            })?)
        .abs();
        if far <= AROUND {
            let years = u32::try_from(year - then.year).unwrap_or(0);
            return Ok((years > 0).then_some((far, years)));
        }
    }
    Ok(None)
}
