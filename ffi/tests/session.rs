//! A whole use of the app, through what Swift sees.

use std::path::PathBuf;
use std::sync::Arc;

use surca_ffi::{
    Candidate, Coordinate, Day, Journal, JournalError, Moment, PhotoId, PhotoInput, StopInput,
    TrackPoint, TravelMode,
};

const MEXICO: i16 = -360;
const TOKYO: i16 = 540;
/// 2027-03-10 00:00 in Mexico City.
const MARCH_10: i64 = 1_804_658_400;

struct Folder(PathBuf);

impl Folder {
    fn new(name: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("surca-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        Self(dir)
    }

    fn open(&self) -> Arc<Journal> {
        Journal::open(self.0.to_str().unwrap().to_owned()).unwrap()
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn march(day: u32) -> Day {
    Day {
        year: 2027,
        month: 3,
        day,
    }
}

fn at(latitude: f64, longitude: f64) -> Coordinate {
    Coordinate {
        latitude,
        longitude,
    }
}

fn stop(name: &str, place: Coordinate) -> StopInput {
    StopInput {
        name: name.to_owned(),
        note: String::new(),
        place,
        transport: TravelMode::Walk,
        planned: None,
    }
}

fn point(place: Coordinate, time: i64, utc_offset: i16) -> TrackPoint {
    TrackPoint {
        place,
        time,
        utc_offset,
        accuracy: 8.4,
        altitude: 1555.0,
    }
}

fn photo(id: &str, time: i64, stop: Option<u32>) -> PhotoInput {
    PhotoInput {
        local_id: id.to_owned(),
        time,
        utc_offset: MEXICO,
        stop,
    }
}

fn names(j: &Journal, trip: u32, day: Day) -> Vec<String> {
    let page = j.day(trip, day).unwrap();
    page.stops.into_iter().map(|s| s.name).collect()
}

#[test]
#[allow(clippy::too_many_lines)] // One trip, from start to end.
fn plan_travel_and_look_back() {
    let folder = Folder::new("session");
    let j = folder.open();
    assert_eq!(j.status().moment, Moment::Planning);

    // Planning.
    let trip = j
        .add_trip(" Oaxaca ".to_owned(), march(10), march(12))
        .unwrap();
    j.set_moment(Moment::Planning, Some(trip)).unwrap();
    let alban = at(17.0436, -96.7678);
    let market = at(17.0587, -96.7278);
    let first = j
        .add_stop(trip, march(10), stop("Mercado", market))
        .unwrap();
    let ruins = j
        .add_stop(trip, march(10), stop("Monte Albán", alban))
        .unwrap();
    let dinner = j.add_stop(trip, march(10), stop("Cena", market)).unwrap();
    j.move_stop(ruins, march(10), 0).unwrap();
    assert_eq!(
        names(&j, trip, march(10)),
        ["Monte Albán", "Mercado", "Cena"]
    );
    j.move_stop(dinner, march(11), 9).unwrap();
    let mut edited = stop("Monte Albán", alban);
    edited.note = "Llevar agua".to_owned();
    edited.transport = TravelMode::Transit;
    edited.planned = Some(9 * 60);
    j.edit_stop(ruins, edited).unwrap();

    // Traveling.
    assert_eq!(j.trip_to_start(march(9)).unwrap(), None);
    assert_eq!(j.trip_to_start(march(10)).unwrap(), Some(trip));
    assert!(j.set_recording(true).is_err());
    j.set_moment(Moment::Traveling, Some(trip)).unwrap();
    assert_eq!(j.trip_to_start(march(10)).unwrap(), None);
    j.set_recording(true).unwrap();
    let nine = MARCH_10 + 9 * 3600;
    j.add_track(
        trip,
        vec![
            point(market, nine, MEXICO),
            point(alban, nine + 1800, MEXICO),
        ],
        true,
    )
    .unwrap();
    j.add_track(trip, vec![point(market, nine + 7200, MEXICO)], true)
        .unwrap();
    j.set_visited(ruins, true, Some(9 * 60 + 30)).unwrap();
    j.set_day_note(trip, march(10), "Qué día.\nMañana, más.".to_owned())
        .unwrap();

    // Its photos: near the ruins, without a place, of the day before, and
    // one that is already linked.
    j.add_photos(trip, march(10), vec![photo("had", nine, None)])
        .unwrap();
    let candidate = |id: &str, time, place| Candidate {
        local_id: id.to_owned(),
        time,
        place,
    };
    let found = j
        .suggest_photos(
            trip,
            march(10),
            vec![
                candidate("no place", nine + 3600, None),
                candidate("ruins", nine + 1900, Some(at(17.0440, -96.7670))),
                candidate("far", nine + 2000, Some(at(17.2, -96.7))),
                candidate("day before", MARCH_10 - 1, None),
                candidate("had", nine, None),
            ],
            // Wrong on purpose: the track knows better.
            TOKYO,
        )
        .unwrap();
    let found_ids: Vec<_> = found
        .iter()
        .map(|p| (p.local_id.as_str(), p.stop, p.utc_offset))
        .collect();
    assert_eq!(
        found_ids,
        [
            ("ruins", Some(ruins), MEXICO),
            ("far", None, MEXICO),
            ("no place", Some(ruins), MEXICO)
        ]
    );
    assert_eq!(j.add_photos(trip, march(10), found.clone()).unwrap(), 3);
    assert_eq!(j.add_photos(trip, march(10), found).unwrap(), 0);

    // Looking back, after closing the app.
    drop(j);
    let j = folder.open();
    assert!(j.status().recording);
    j.set_moment(Moment::BetweenTrips, None).unwrap();
    assert!(!j.status().recording);
    let info = &j.trips()[0];
    assert_eq!(info.name, "Oaxaca");
    assert_eq!((info.stops, info.visited, info.photos), (3, 1, 4));
    let days = j.days(trip).unwrap();
    assert_eq!(days.len(), 3);
    assert_eq!(
        (days[0].stops, days[0].photos, days[0].has_note),
        (2, 4, true)
    );
    assert_eq!((days[1].stops, days[1].has_note), (1, false));
    let page = j.day(trip, march(10)).unwrap();
    assert_eq!(page.note, "Qué día.\nMañana, más.");
    assert_eq!(page.stops[0].note, "Llevar agua");
    assert_eq!(page.stops[0].planned, Some(540));
    assert_eq!(page.stops[0].arrived, Some(570));
    assert_eq!(page.stops[1].index, first);
    assert_eq!(page.photos.len(), 4);
    let track = j.day_track(trip, march(10)).unwrap();
    let sizes: Vec<_> = track.lines.iter().map(Vec::len).collect();
    assert_eq!(sizes, [2, 1]);
    assert!((4000.0..5000.0).contains(&track.meters));
    assert!(j.day_track(trip, march(11)).unwrap().lines.is_empty());

    // Changes to the past.
    j.delete_stop(ruins).unwrap();
    let page = j.day(trip, march(10)).unwrap();
    assert!(page.photos.iter().all(|p| p.stop.is_none()));
    let index = page.photos[0].index;
    let id = |id: &str| {
        vec![PhotoId {
            index,
            id: id.to_owned(),
        }]
    };
    j.set_cloud_ids(id("cloud")).unwrap();
    j.set_local_ids(id("new phone")).unwrap();
    let j = folder.open();
    let had = &j.day(trip, march(10)).unwrap().photos[0];
    assert_eq!(
        (had.local_id.as_str(), had.cloud_id.as_str()),
        ("new phone", "cloud")
    );
    j.remove_photos(vec![index]).unwrap();
    assert_eq!(j.photos(trip).unwrap().len(), 3);
}

#[test]
fn preferences_stay_when_the_moment_changes() {
    let folder = Folder::new("preferences");
    let j = folder.open();
    j.set_locked(true).unwrap();
    j.set_accent_rgb(10, 20, 30).unwrap();
    // Traveling without a trip: one made for today is suggested.
    j.set_moment(Moment::Traveling, None).unwrap();
    let trip = j.add_trip("Hoy".to_owned(), march(1), march(1)).unwrap();
    assert_eq!(j.trip_to_start(march(1)).unwrap(), Some(trip));
    let j = folder.open();
    assert!(j.locked());
    assert_eq!((j.accent(), j.accent_rgb()), (255, vec![10, 20, 30]));
    j.set_accent(3).unwrap();
    assert_eq!(j.accent(), 3);
    assert_eq!(j.status().moment, Moment::Traveling);
}

#[test]
fn dates_of_a_trip() {
    let folder = Folder::new("dates");
    let j = folder.open();
    let name = || "Kioto".to_owned();
    assert_eq!(
        j.add_trip(name(), march(12), march(10)),
        Err(JournalError::InvalidDates)
    );
    assert_eq!(
        j.add_trip("  ".to_owned(), march(1), march(2)),
        Err(JournalError::EmptyName)
    );
    let trip = j.add_trip(name(), march(10), march(12)).unwrap();
    let temple = j
        .add_stop(trip, march(12), stop("Templo", at(35.0, 135.7)))
        .unwrap();
    j.set_day_note(trip, march(12), "Temprano".to_owned())
        .unwrap();
    assert_eq!(
        j.add_stop(trip, march(13), stop("Tarde", at(35.0, 135.7))),
        Err(JournalError::OutsideTrip)
    );
    assert_eq!(
        j.add_stop(trip, march(12), stop("Nada", at(95.0, 0.0))),
        Err(JournalError::InvalidPlace)
    );
    assert_eq!(
        j.edit_trip(trip, name(), march(10), march(11)),
        Err(JournalError::DaysInUse)
    );
    // One day more at the start: the rest stays where it was.
    j.edit_trip(trip, name(), march(9), march(12)).unwrap();
    assert_eq!(names(&j, trip, march(12)), ["Templo"]);
    // Put off five days: everything goes along.
    j.move_trip(trip, march(14)).unwrap();
    let page = j.day(trip, march(17)).unwrap();
    assert_eq!((page.stops.len(), page.note.as_str()), (1, "Temprano"));
    assert_eq!(j.days(trip).unwrap().len(), 4);
    // What happened does not move.
    j.set_visited(temple, true, None).unwrap();
    assert_eq!(j.move_trip(trip, march(1)), Err(JournalError::DaysInUse));
}

#[test]
fn a_day_is_the_one_on_the_clocks_there() {
    let folder = Folder::new("zones");
    let j = folder.open();
    let trip = j
        .add_trip("Japón".to_owned(), march(10), march(12))
        .unwrap();
    // 20:00 of the 10th in Mexico is 11:00 of the 11th in Tokyo.
    let evening = MARCH_10 + 20 * 3600;
    j.add_track(trip, vec![point(at(19.4, -99.1), evening, MEXICO)], true)
        .unwrap();
    j.add_track(
        trip,
        vec![point(at(35.6, 139.7), evening + 14 * 3600, TOKYO)],
        false,
    )
    .unwrap();
    let home = j.day_track(trip, march(10)).unwrap();
    assert_eq!((home.lines.len(), home.meters), (1, 0.0));
    // A day with a track does not get lost.
    let name = || "Japón".to_owned();
    assert_eq!(
        j.edit_trip(trip, name(), march(11), march(12)),
        Err(JournalError::DaysInUse)
    );
    assert_eq!(j.move_trip(trip, march(11)), Err(JournalError::DaysInUse));
    j.edit_trip(trip, name(), march(9), march(12)).unwrap();
    let there = j.day_track(trip, march(12)).unwrap();
    assert_eq!(there.lines[0][0].utc_offset, TOKYO);
}

#[test]
fn deleting_a_trip_leaves_the_others() {
    let folder = Folder::new("delete");
    let j = folder.open();
    let mut trips = Vec::new();
    for name in ["Uno", "Dos"] {
        let trip = j.add_trip(name.to_owned(), march(1), march(2)).unwrap();
        let s = j
            .add_stop(trip, march(1), stop(name, at(1.0, 1.0)))
            .unwrap();
        j.add_photos(trip, march(1), vec![photo("same", 0, Some(s))])
            .unwrap();
        j.set_day_note(trip, march(1), name.to_owned()).unwrap();
        j.add_track(trip, vec![point(at(1.0, 1.0), MARCH_10, 0)], true)
            .unwrap();
        trips.push(trip);
    }
    j.set_moment(Moment::Traveling, Some(trips[0])).unwrap();
    // A stop of another trip.
    let theirs = j.day(trips[1], march(1)).unwrap().stops[0].index;
    assert_eq!(
        j.add_photos(trips[0], march(1), vec![photo("x", 0, Some(theirs))]),
        Err(JournalError::NotFound)
    );
    j.delete_trip(trips[0]).unwrap();
    assert_eq!(j.status().trip, None);
    assert!(!folder.0.join("track-0.sur").exists());

    let j = folder.open();
    assert_eq!(j.day(trips[0], march(1)), Err(JournalError::NotFound));
    assert_eq!(j.delete_trip(trips[0]), Err(JournalError::NotFound));
    let page = j.day(trips[1], march(1)).unwrap();
    assert_eq!(
        (page.note.as_str(), page.stops.len(), page.photos.len()),
        ("Dos", 1, 1)
    );
    // Its index is not used again.
    let new = j.add_trip("Tres".to_owned(), march(1), march(1)).unwrap();
    assert_eq!(new, 2);
    assert!(j.day(new, march(1)).unwrap().stops.is_empty());
}

#[test]
fn a_whole_trip_from_afar() {
    let folder = Folder::new("afar");
    let j = folder.open();
    let trip = j
        .add_trip("Lejos".to_owned(), march(10), march(12))
        .unwrap();
    assert_eq!(j.trips()[0].cover, None);
    for (day, name) in [(11, "Tres"), (10, "Uno"), (10, "Dos")] {
        j.add_stop(trip, march(day), stop(name, at(17.0, -96.0)))
            .unwrap();
    }
    let all = j.trip_stops(trip).unwrap();
    let all: Vec<_> = all.iter().map(|s| s.name.as_str()).collect();
    assert_eq!(all, ["Uno", "Dos", "Tres"]);
    let line = |from: i64| {
        (0..100)
            .map(|i| {
                #[allow(clippy::cast_precision_loss)]
                let step = i as f64;
                point(at(17.0 + step / 1000.0, -96.0), from + i * 60, MEXICO)
            })
            .collect::<Vec<_>>()
    };
    j.add_track(trip, line(MARCH_10 + 3600), true).unwrap();
    j.add_track(trip, line(MARCH_10 + 90_000), true).unwrap();
    let whole = j.trip_track(trip, 1000).unwrap();
    let few = j.trip_track(trip, 20).unwrap();
    assert_eq!(few.lines.len(), 2);
    assert!(few.lines.iter().map(Vec::len).sum::<usize>() <= 24);
    assert_eq!(few.lines[1].last(), whole.lines[1].last());
    assert_eq!(few.meters.to_bits(), whole.meters.to_bits());
    j.add_photos(
        trip,
        march(10),
        vec![photo("second", 20, None), photo("first", 10, None)],
    )
    .unwrap();
    assert_eq!(j.trips()[0].cover.as_deref(), Some("first"));
}

#[test]
fn memories_of_other_years() {
    let folder = Folder::new("memories");
    let j = folder.open();
    let day = |year, month, day| Day { year, month, day };
    let new_year = j
        .add_trip("Fin de año".to_owned(), day(2025, 12, 30), day(2026, 1, 2))
        .unwrap();
    // Only planned: nothing to remember.
    j.add_stop(new_year, day(2025, 12, 30), stop("Plaza", at(1.0, 1.0)))
        .unwrap();
    let around = |d| {
        let found = j.memories(d).unwrap();
        found
            .iter()
            .map(|m| (m.trip, m.day, m.years))
            .collect::<Vec<_>>()
    };
    assert!(around(day(2026, 12, 30)).is_empty());
    for (y, m, d) in [(2025, 12, 31), (2026, 1, 1)] {
        j.set_day_note(new_year, day(y, m, d), "Sí".to_owned())
            .unwrap();
    }
    // The closest day, across the new year.
    assert_eq!(around(day(2027, 1, 1)), [(0, day(2026, 1, 1), 1)]);
    assert_eq!(around(day(2026, 12, 29)), [(0, day(2025, 12, 31), 1)]);
    assert!(around(day(2026, 12, 20)).is_empty());
    // While it happens it is not a memory yet.
    assert!(around(day(2026, 1, 2)).is_empty());
    let leap = j
        .add_trip("Bisiesto".to_owned(), day(2024, 2, 29), day(2024, 2, 29))
        .unwrap();
    j.set_day_note(leap, day(2024, 2, 29), "Sí".to_owned())
        .unwrap();
    assert_eq!(around(day(2027, 2, 28)), [(leap, day(2024, 2, 29), 3)]);
}

#[test]
fn backup_and_restore() {
    let (from, to) = (Folder::new("backup"), Folder::new("restore"));
    let j = from.open();
    let trip = j
        .add_trip("Oaxaca".to_owned(), march(10), march(12))
        .unwrap();
    j.add_stop(trip, march(10), stop("Mercado", at(17.0, -96.7)))
        .unwrap();
    j.add_track(trip, vec![point(at(17.0, -96.7), MARCH_10, MEXICO)], true)
        .unwrap();
    j.set_moment(Moment::Traveling, Some(trip)).unwrap();
    j.set_recording(true).unwrap();
    let data = j.backup().unwrap();

    // Another iPhone, with a trip of its own and its track.
    let k = to.open();
    for name in ["Suyo", "Otro"] {
        let t = k.add_trip(name.to_owned(), march(1), march(2)).unwrap();
        k.add_track(t, vec![point(at(1.0, 1.0), MARCH_10, 0)], true)
            .unwrap();
    }
    for bad in [
        b"nothing".to_vec(),
        data[..data.len() - 1].to_vec(),
        surca_core::backup::pack(&[("trips.sur", b"broken".to_vec())]),
        surca_core::backup::pack(&[("../trips.sur", Vec::new())]),
    ] {
        assert_eq!(k.restore(bad), Err(JournalError::InvalidBackup));
        assert_eq!(k.trips().len(), 2);
    }
    k.restore(data).unwrap();
    assert!(!to.0.join("track-1.sur").exists());
    for k in [k, to.open()] {
        assert_eq!(k.trips()[0].name, "Oaxaca");
        assert_eq!(names(&k, trip, march(10)), ["Mercado"]);
        assert_eq!(k.day_track(trip, march(10)).unwrap().lines.len(), 1);
        assert_eq!(k.status().trip, Some(trip));
        assert!(!k.status().recording);
    }
}
