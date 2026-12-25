//! What can go wrong, as Swift sees it: a Swift `Error`.

use std::io;

#[derive(Debug, PartialEq, Eq, uniffi::Error)]
pub enum JournalError {
    /// Reading or writing the files failed.
    Io {
        message: String,
    },
    EmptyName,
    /// No trip, stop or photo with that index.
    NotFound,
    /// A day that does not exist, or a trip that ends before it starts.
    InvalidDates,
    /// The day is not one of the trip's.
    OutsideTrip,
    /// The new dates leave out days with stops, notes or photos.
    DaysInUse,
    /// Coordinates that are not on the map.
    InvalidPlace,
    /// Not a Surca backup, or one from a newer version.
    InvalidBackup,
}

impl std::fmt::Display for JournalError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io { message } => write!(f, "could not save: {message}"),
            Self::EmptyName => f.write_str("the name is empty"),
            Self::NotFound => f.write_str("not found"),
            Self::InvalidDates => f.write_str("the dates are not valid"),
            Self::OutsideTrip => f.write_str("the day is not in the trip"),
            Self::DaysInUse => f.write_str("the dates leave out days with something in them"),
            Self::InvalidPlace => f.write_str("the place is not on the map"),
            Self::InvalidBackup => f.write_str("not a Surca backup"),
        }
    }
}

impl std::error::Error for JournalError {}

impl From<io::Error> for JournalError {
    fn from(e: io::Error) -> Self {
        if e.kind() == io::ErrorKind::NotFound {
            Self::NotFound
        } else {
            Self::Io {
                message: e.to_string(),
            }
        }
    }
}

pub(crate) type Result<T> = std::result::Result<T, JournalError>;
