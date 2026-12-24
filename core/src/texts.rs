//! Every text of the app (names, notes, photo identifiers), of any length.
//!
//! Saving a text adds it at the end of the file, and the last one written
//! with an id is the one that counts: a crash halfway loses only the new
//! version, never the one before. Old versions are dropped when the file is
//! opened, once they take more room than the texts in use.
//!
//! Layout, little-endian: 8-byte header (magic `SURX`, version `u16`, zero
//! `u16`), then the entries back to back:
//!
//! | bytes | field | type                                              |
//! |-------|-------|---------------------------------------------------|
//! | 0..4  | id    | u32, from 1                                       |
//! | 4..8  | size  | u32: bytes of text; `u32::MAX` if it was removed  |
//! | 8..12 | check | u32: FNV-1a of the id, the size and the text      |
//! | 12..  | text  | UTF-8                                             |

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::Path;

use crate::store::invalid;

const HEADER: [u8; 8] = *b"SURX\x01\x00\x00\x00";
const ENTRY: usize = 12;
const REMOVED: u32 = u32::MAX;
/// Old versions below this are not worth rewriting the file.
const GARBAGE_MIN: usize = 64 * 1024;

/// The id of no text.
pub const NO_TEXT: u32 = 0;

pub struct Texts {
    file: File,
    /// Bytes in the file.
    end: u64,
    /// The text with id `i + 1`.
    list: Vec<Option<String>>,
}

impl Texts {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one, of another version or
    /// damaged.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let path = path.as_ref();
        let mut file = open_file(path)?;
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        if bytes.is_empty() {
            file.write_all(&HEADER)?;
            file.sync_all()?;
            bytes.extend_from_slice(&HEADER);
        }
        if !bytes.starts_with(&HEADER) {
            return Err(invalid("not this Surca file, or an unsupported version"));
        }

        let (list, end) = parse(&bytes)?;
        if end < bytes.len() {
            file.set_len(end as u64)?;
            file.sync_all()?;
        }
        let used: usize = list.iter().flatten().map(|t| ENTRY + t.len()).sum();
        let garbage = end - HEADER.len() - used;
        let mut texts = Self {
            file,
            end: end as u64,
            list,
        };
        if garbage > GARBAGE_MIN.max(used) {
            texts.compact(path)?;
        }
        Ok(texts)
    }

    /// The text with this id, or an empty one if there is none.
    #[must_use]
    pub fn get(&self, id: u32) -> &str {
        position(id)
            .and_then(|i| self.list.get(i)?.as_deref())
            .unwrap_or_default()
    }

    /// Saves `text` in place of the one with this id and returns the id. A
    /// new one is given if `id` is [`NO_TEXT`], unless the text is empty.
    ///
    /// # Errors
    /// `NotFound` for an id without a text, `StorageFull` for a text too
    /// long, or I/O failures; on error nothing changes in memory.
    pub fn put(&mut self, id: u32, text: &str) -> io::Result<u32> {
        if id == NO_TEXT {
            return Ok(self.add_all(&[text])?[0]);
        }
        let i = position(id)
            .filter(|&i| self.list.get(i).is_some_and(Option::is_some))
            .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "no text with that id"))?;
        if self.list[i].as_deref() != Some(text) {
            let mut bytes = Vec::with_capacity(ENTRY + text.len());
            entry(&mut bytes, id, text)?;
            self.append(&bytes)?;
            self.list[i] = Some(text.to_owned());
        }
        Ok(id)
    }

    /// Adds many texts with a single write and returns their ids, with
    /// [`NO_TEXT`] for the empty ones.
    ///
    /// # Errors
    /// As [`Texts::put`].
    pub fn add_all(&mut self, texts: &[&str]) -> io::Result<Vec<u32>> {
        let mut next = u32::try_from(self.list.len()).map_err(|_| full())?;
        let mut bytes = Vec::new();
        let mut ids = Vec::with_capacity(texts.len());
        for text in texts {
            if text.is_empty() {
                ids.push(NO_TEXT);
                continue;
            }
            next = next.checked_add(1).ok_or_else(full)?;
            entry(&mut bytes, next, text)?;
            ids.push(next);
        }
        self.append(&bytes)?;
        let kept = texts.iter().filter(|t| !t.is_empty());
        self.list.extend(kept.map(|t| Some((*t).to_owned())));
        Ok(ids)
    }

    /// Removes the texts with these ids, with a single write. Whatever
    /// pointed to them must be gone already. Ids without a text are ignored.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn remove_each(&mut self, ids: &[u32]) -> io::Result<()> {
        let mut bytes = Vec::new();
        let mut gone = Vec::with_capacity(ids.len());
        for &id in ids {
            let Some(i) = position(id).filter(|&i| self.list.get(i).is_some_and(Option::is_some))
            else {
                continue;
            };
            bytes.extend_from_slice(&id.to_le_bytes());
            bytes.extend_from_slice(&REMOVED.to_le_bytes());
            bytes.extend_from_slice(&check(id, REMOVED, b"").to_le_bytes());
            gone.push(i);
        }
        self.append(&bytes)?;
        for i in gone {
            self.list[i] = None;
        }
        Ok(())
    }

    fn append(&mut self, bytes: &[u8]) -> io::Result<()> {
        if bytes.is_empty() {
            return Ok(());
        }
        // From `end`, not from the file's end: a write that failed halfway
        // is written over.
        self.file.seek(SeekFrom::Start(self.end))?;
        self.file.write_all(bytes)?;
        self.file.sync_data()?;
        self.end += bytes.len() as u64;
        Ok(())
    }

    /// Writes only the texts in use to a new file, and puts it in place of
    /// the old one in one step.
    fn compact(&mut self, path: &Path) -> io::Result<()> {
        let mut bytes = HEADER.to_vec();
        for (id, text) in (1u32..).zip(&self.list) {
            if let Some(text) = text {
                entry(&mut bytes, id, text)?;
            }
        }
        let new = path.with_extension("new");
        let mut file = File::create(&new)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&new, path)?;
        self.file = open_file(path)?;
        self.end = bytes.len() as u64;
        Ok(())
    }
}

fn open_file(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
}

fn position(id: u32) -> Option<usize> {
    usize::try_from(id.checked_sub(1)?).ok()
}

fn full() -> io::Error {
    io::Error::new(io::ErrorKind::StorageFull, "too much text")
}

fn entry(out: &mut Vec<u8>, id: u32, text: &str) -> io::Result<()> {
    let size = u32::try_from(text.len())
        .ok()
        .filter(|&s| s != REMOVED)
        .ok_or_else(full)?;
    out.extend_from_slice(&id.to_le_bytes());
    out.extend_from_slice(&size.to_le_bytes());
    out.extend_from_slice(&check(id, size, text.as_bytes()).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
    Ok(())
}

fn check(id: u32, size: u32, text: &[u8]) -> u32 {
    let head = id.to_le_bytes().into_iter().chain(size.to_le_bytes());
    head.chain(text.iter().copied())
        .fold(0x811c_9dc5, |hash, b| {
            (hash ^ u32::from(b)).wrapping_mul(0x0100_0193)
        })
}

/// The texts in a file, and where its last whole entry ends.
fn parse(bytes: &[u8]) -> io::Result<(Vec<Option<String>>, usize)> {
    let mut list = Vec::new();
    let mut at = HEADER.len();
    while at < bytes.len() {
        let rest = &bytes[at..];
        let Some((id, text, size)) = read_entry(rest) else {
            // Only the last write can be cut by a crash: it runs past the end
            // of the file, or the disk had not got to it and left zeros.
            // Anything else is damage, and cutting there would lose texts.
            if cut_short(rest) {
                break;
            }
            return Err(invalid("damaged text"));
        };
        let i = position(id).ok_or_else(|| invalid("text without an id"))?;
        if i >= list.len() {
            list.resize(i + 1, None);
        }
        list[i] = match text {
            Some(t) => Some(
                std::str::from_utf8(t)
                    .map_err(|_| invalid("text is not UTF-8"))?
                    .to_owned(),
            ),
            None => None,
        };
        at += size;
    }
    Ok((list, at))
}

/// The entry at the start of `bytes`, if it is whole: its id, its text and
/// the bytes it takes.
fn read_entry(bytes: &[u8]) -> Option<(u32, Option<&[u8]>, usize)> {
    let (id, size, sum) = head(bytes)?;
    let len = if size == REMOVED {
        0
    } else {
        usize::try_from(size).ok()?
    };
    let text = bytes.get(ENTRY..ENTRY.checked_add(len)?)?;
    (check(id, size, text) == sum).then_some((id, (size != REMOVED).then_some(text), ENTRY + len))
}

fn head(bytes: &[u8]) -> Option<(u32, u32, u32)> {
    let word = |i: usize| Some(u32::from_le_bytes(*bytes.get(i..)?.first_chunk()?));
    Some((word(0)?, word(4)?, word(8)?))
}

fn cut_short(rest: &[u8]) -> bool {
    let written = rest.iter().rposition(|&b| b != 0).map_or(0, |i| i + 1);
    let Some((_, size, _)) = head(rest).filter(|_| written > ENTRY) else {
        // Not even the header got to the disk.
        return true;
    };
    let len = if size == REMOVED { 0 } else { size as usize };
    rest.len() - ENTRY <= len
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    pub(crate) fn file(name: &str) -> std::path::PathBuf {
        let path = std::env::temp_dir().join(format!("surca-{name}-{}.sur", std::process::id()));
        let _ = fs::remove_file(&path);
        path
    }

    #[test]
    fn the_last_version_counts() {
        let path = file("texts");
        let mut t = Texts::open(&path).unwrap();
        let oaxaca = t.put(NO_TEXT, "Oaxaca").unwrap();
        assert_eq!(t.put(NO_TEXT, "").unwrap(), NO_TEXT);
        let ids = t.add_all(&["Monte Albán", "", "Hierve el Agua"]).unwrap();
        assert_eq!(ids, [2, NO_TEXT, 3]);
        t.put(oaxaca, "Oaxaca y la costa").unwrap();
        t.put(2, "").unwrap();
        t.remove_each(&[3, 3, NO_TEXT, 99]).unwrap();
        assert!(t.put(3, "back").is_err());

        let mut t = Texts::open(&path).unwrap();
        assert_eq!(t.get(oaxaca), "Oaxaca y la costa");
        assert_eq!((t.get(2), t.get(3), t.get(NO_TEXT)), ("", "", ""));
        // Emptied, not removed: its owner still points to it.
        assert_eq!(t.put(2, "Mitla").unwrap(), 2);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn a_crash_loses_only_the_last_version() {
        let path = file("cut");
        let mut t = Texts::open(&path).unwrap();
        let id = t.put(NO_TEXT, "first").unwrap();
        let before = fs::read(&path).unwrap();
        t.put(id, "second").unwrap();
        let after = fs::read(&path).unwrap();
        for len in before.len() + 1..after.len() {
            // Cut there, or as long as it should be but with zeros.
            for zeros in [0, after.len() - len] {
                let mut bytes = after[..len].to_vec();
                bytes.resize(len + zeros, 0);
                fs::write(&path, &bytes).unwrap();
                let mut t = Texts::open(&path).unwrap();
                assert_eq!(t.get(id), "first", "cut at {len}, {zeros} zeros");
                t.put(id, "third").unwrap();
                assert_eq!(Texts::open(&path).unwrap().get(id), "third");
            }
        }
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn damage_in_the_middle_is_an_error() {
        let path = file("damage");
        let mut t = Texts::open(&path).unwrap();
        t.add_all(&["one", "two"]).unwrap();
        let mut bytes = fs::read(&path).unwrap();
        bytes[HEADER.len() + ENTRY] ^= 1;
        fs::write(&path, &bytes).unwrap();
        assert!(Texts::open(&path).is_err());
        assert_eq!(fs::read(&path).unwrap(), bytes);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn old_versions_are_dropped() {
        let path = file("compact");
        let mut t = Texts::open(&path).unwrap();
        let gone = t.put(NO_TEXT, "gone").unwrap();
        let id = t.put(NO_TEXT, "note").unwrap();
        t.remove_each(&[gone]).unwrap();
        let mut note = String::new();
        for _ in 0..500 {
            note.push('x');
            t.put(id, &note).unwrap();
        }
        assert!(fs::metadata(&path).unwrap().len() > 100_000);
        let mut t = Texts::open(&path).unwrap();
        assert_eq!(fs::metadata(&path).unwrap().len(), 8 + 12 + 500);
        assert_eq!((t.get(gone), t.get(id)), ("", note.as_str()));
        t.put(id, "after").unwrap();
        assert_eq!(Texts::open(&path).unwrap().get(id), "after");
        fs::remove_file(&path).unwrap();
    }
}
