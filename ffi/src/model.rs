//! The values that cross to Swift.

use chrono::{Datelike, NaiveDate};
use surca_core::{Mode, Place, Transport};

use crate::error::{JournalError, Result};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, uniffi::Record)]
pub struct Day {
    pub year: i32,
    pub month: u32,
    pub day: u32,
}

/// Days since 1970-01-01, as the files keep them.
pub(crate) fn day_number(day: Day) -> Result<i32> {
    let date =
        NaiveDate::from_ymd_opt(day.year, day.month, day.day).ok_or(JournalError::InvalidDates)?;
    i32::try_from((date - NaiveDate::default()).num_days()).map_err(|_| JournalError::InvalidDates)
}

pub(crate) fn to_day(number: i32) -> Day {
    let date = chrono::Duration::try_days(i64::from(number))
        .and_then(|d| NaiveDate::default().checked_add_signed(d))
        .unwrap_or_default();
    Day {
        year: date.year(),
        month: date.month(),
        day: date.day(),
    }
}

/// Degrees, as `MapKit` has them.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct Coordinate {
    pub latitude: f64,
    pub longitude: f64,
}

impl From<Place> for Coordinate {
    fn from(p: Place) -> Self {
        let (latitude, longitude) = p.degrees();
        Self {
            latitude,
            longitude,
        }
    }
}

impl Coordinate {
    pub(crate) fn place(self) -> Result<Place> {
        Place::from_degrees(self.latitude, self.longitude).ok_or(JournalError::InvalidPlace)
    }
}

/// The user's moment, which decides the main screen.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Moment {
    Planning,
    Traveling,
    BetweenTrips,
}

impl From<Mode> for Moment {
    fn from(m: Mode) -> Self {
        match m {
            Mode::Planning => Self::Planning,
            Mode::Traveling => Self::Traveling,
            Mode::Between => Self::BetweenTrips,
        }
    }
}

impl From<Moment> for Mode {
    fn from(m: Moment) -> Self {
        match m {
            Moment::Planning => Self::Planning,
            Moment::Traveling => Self::Traveling,
            Moment::BetweenTrips => Self::Between,
        }
    }
}

/// How the user gets to a stop from the one before.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TravelMode {
    Unset,
    Walk,
    Car,
    Transit,
    Bike,
    Train,
    Boat,
    Plane,
}

impl From<Transport> for TravelMode {
    fn from(t: Transport) -> Self {
        match t {
            Transport::Unset => Self::Unset,
            Transport::Walk => Self::Walk,
            Transport::Car => Self::Car,
            Transport::Transit => Self::Transit,
            Transport::Bike => Self::Bike,
            Transport::Train => Self::Train,
            Transport::Boat => Self::Boat,
            Transport::Plane => Self::Plane,
        }
    }
}

impl From<TravelMode> for Transport {
    fn from(t: TravelMode) -> Self {
        match t {
            TravelMode::Unset => Self::Unset,
            TravelMode::Walk => Self::Walk,
            TravelMode::Car => Self::Car,
            TravelMode::Transit => Self::Transit,
            TravelMode::Bike => Self::Bike,
            TravelMode::Train => Self::Train,
            TravelMode::Boat => Self::Boat,
            TravelMode::Plane => Self::Plane,
        }
    }
}

/// What the app opens with.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Status {
    pub moment: Moment,
    /// The trip being planned or traveled.
    pub trip: Option<u32>,
    /// The user turned the GPS on and has not turned it off.
    pub recording: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TripInfo {
    pub index: u32,
    pub name: String,
    pub first_day: Day,
    pub last_day: Day,
    pub stops: u32,
    pub visited: u32,
    pub photos: u32,
    /// `PHAsset.localIdentifier` of its first photo.
    pub cover: Option<String>,
}

/// A day of a trip, around this date some years ago.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Memory {
    pub trip: u32,
    pub day: Day,
    pub years: u32,
}

/// A day of a trip's calendar.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DaySummary {
    pub day: Day,
    pub stops: u32,
    pub visited: u32,
    pub photos: u32,
    pub has_note: bool,
}

/// All there is in a day, but its track.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DayPage {
    pub note: String,
    /// In the order of the day.
    pub stops: Vec<StopInfo>,
    /// By the time they were taken.
    pub photos: Vec<PhotoInfo>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct StopInfo {
    pub index: u32,
    pub day: Day,
    pub name: String,
    pub note: String,
    pub place: Coordinate,
    pub transport: TravelMode,
    /// Minute of the day it is planned for, on the clocks there.
    pub planned: Option<u16>,
    pub visited: bool,
    /// Minute of the day the user got there.
    pub arrived: Option<u16>,
}

/// What the stop's form has.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct StopInput {
    pub name: String,
    pub note: String,
    pub place: Coordinate,
    pub transport: TravelMode,
    pub planned: Option<u16>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PhotoInfo {
    pub index: u32,
    pub stop: Option<u32>,
    /// `PHAsset.localIdentifier`.
    pub local_id: String,
    /// `PHCloudIdentifier.stringValue`; empty until it is known.
    pub cloud_id: String,
    pub time: i64,
    /// Minutes ahead of UTC where it was taken.
    pub utc_offset: i16,
}

/// A photo to link.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PhotoInput {
    pub local_id: String,
    pub time: i64,
    pub utc_offset: i16,
    pub stop: Option<u32>,
}

/// A new identifier for a linked photo.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PhotoId {
    pub index: u32,
    pub id: String,
}

/// A photo of the library that may be of the day.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Candidate {
    pub local_id: String,
    pub time: i64,
    pub place: Option<Coordinate>,
}

/// A point the GPS gave.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct TrackPoint {
    pub place: Coordinate,
    pub time: i64,
    /// Minutes ahead of UTC there.
    pub utc_offset: i16,
    /// Meters; `CLLocation.horizontalAccuracy`.
    pub accuracy: f64,
    /// Meters over the sea.
    pub altitude: f64,
}

/// What was recorded in a day.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DayTrack {
    /// One line per recording.
    pub lines: Vec<Vec<TrackPoint>>,
    pub meters: f64,
}
