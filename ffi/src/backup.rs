//! Backing the data up into one file, and bringing it back. The photos are
//! not in it: they stay in the library.

use std::collections::HashSet;
use std::fs;
use std::path::Path;

use surca_core::settings::Values;
use surca_core::{Fix, Table, backup};

use crate::error::{JournalError, Result};
use crate::journal::{Journal, State};

/// Every file but the tracks.
const FILES: [&str; 6] = [
    "texts.sur",
    "trips.sur",
    "days.sur",
    "stops.sur",
    "photos.sur",
    "settings.sur",
];

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Journal {
    /// Every file of the app's folder in one, to save elsewhere.
    ///
    /// # Errors
    /// I/O failures.
    pub fn backup(&self) -> Result<Vec<u8>> {
        // Held while reading, so no change lands halfway.
        let s = self.lock();
        let tracks = tracks(&s.dir)?;
        let names = FILES
            .into_iter()
            .chain(tracks.iter().map(String::as_str))
            .filter(|n| s.dir.join(n).exists());
        let mut files = Vec::new();
        for name in names {
            files.push((name, fs::read(s.dir.join(name))?));
        }
        Ok(backup::pack(&files))
    }

    /// Replaces all the data with a backup's, with the GPS off. The backup
    /// is checked whole first: if anything in it is wrong, nothing changes.
    ///
    /// # Errors
    /// `InvalidBackup` for a file that is not a Surca backup (or one from a
    /// newer version), or I/O failures.
    pub fn restore(&self, data: Vec<u8>) -> Result<()> {
        let files = backup::unpack(&data).map_err(|_| JournalError::InvalidBackup)?;
        let mut names = HashSet::new();
        let fine = files
            .iter()
            .all(|(n, _)| (FILES.contains(&n.as_str()) || is_track(n)) && names.insert(n.as_str()));
        if !fine || !names.contains("trips.sur") {
            return Err(JournalError::InvalidBackup);
        }

        let mut s = self.lock();
        let dir = s.dir.clone();
        let tmp = dir.join("restoring");
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp)?;
        for (name, bytes) in &files {
            fs::write(tmp.join(name), bytes)?;
        }
        // Opening reads every file as the app will; what the backup lacks
        // starts empty, as on a first launch.
        if check(&tmp).is_err() {
            let _ = fs::remove_dir_all(&tmp);
            return Err(JournalError::InvalidBackup);
        }
        // The trips' indices are the backup's from here on: no track of
        // another trip may stay under one of them.
        for old in tracks(&dir)? {
            fs::remove_file(dir.join(old))?;
        }
        for name in FILES
            .into_iter()
            .chain(names.into_iter().filter(|n| is_track(n)))
        {
            fs::rename(tmp.join(name), dir.join(name))?;
        }
        let _ = fs::remove_dir_all(&tmp);
        *s = State::open(&dir)?;
        Ok(())
    }
}

fn check(dir: &Path) -> Result<()> {
    let mut s = State::open(dir)?;
    for track in tracks(dir)? {
        Table::<Fix>::open(dir.join(track))?;
    }
    let old = s.settings.get();
    s.settings.set(Values {
        recording: false,
        ..old
    })?;
    Ok(())
}

/// `track-<trip>.sur`, and nothing that could be a path.
fn is_track(name: &str) -> bool {
    name.strip_prefix("track-")
        .and_then(|n| n.strip_suffix(".sur"))
        .is_some_and(|n| n.parse::<u16>().is_ok_and(|i| i.to_string() == n))
}

fn tracks(dir: &Path) -> Result<Vec<String>> {
    let mut found = Vec::new();
    for entry in fs::read_dir(dir)? {
        if let Ok(name) = entry?.file_name().into_string()
            && is_track(&name)
        {
            found.push(name);
        }
    }
    found.sort_unstable();
    Ok(found)
}
