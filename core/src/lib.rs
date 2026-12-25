//! Surca core: trips, their stops, notes, linked photos and GPS tracks, and
//! how they are stored. No UI and no runtime dependencies, so it can be
//! reused with any interface or platform.

pub mod backup;
pub mod day;
pub mod photo;
pub mod place;
pub mod settings;
pub mod stop;
mod store;
pub mod table;
pub mod texts;
pub mod track;
pub mod trip;

pub use day::DayNote;
pub use photo::Photo;
pub use place::Place;
pub use settings::{Mode, Settings};
pub use stop::{Stop, Transport};
pub use table::{Slot, Table};
pub use texts::Texts;
pub use track::{Fix, local_day};
pub use trip::Trip;
