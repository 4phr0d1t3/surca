//! The Rust side of the iPhone app. Swift opens a [`Journal`] on the app's
//! folder, asks it what each screen shows and tells it every change. Swift
//! does what Apple does best: the screens, the maps, the routes, the GPS, the
//! photos themselves, the user's language and dates as words.
//!
//! The Swift side is generated from this crate.

mod backup;
mod error;
mod journal;
mod memories;
mod model;
mod photos;
mod preferences;
mod stops;
mod track;

pub use error::JournalError;
pub use journal::Journal;
pub use model::{
    Candidate, Coordinate, Day, DayPage, DaySummary, DayTrack, Memory, Moment, PhotoId, PhotoInfo,
    PhotoInput, Status, StopInfo, StopInput, TrackPoint, TravelMode, TripInfo,
};

uniffi::setup_scaffolding!();
