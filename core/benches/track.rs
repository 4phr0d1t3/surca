//! `cargo bench -p surca-core`

use std::hint::black_box;

use criterion::{Criterion, criterion_group, criterion_main};
use surca_core::texts::NO_TEXT;
use surca_core::{Fix, Place, Table, Texts};

fn track(c: &mut Criterion) {
    let path = std::env::temp_dir().join(format!("surca-bench-{}.sur", std::process::id()));
    let _ = std::fs::remove_file(&path);
    // Two weeks, 8 hours a day, one every 10 seconds.
    let fixes: Vec<Fix> = (0..14 * 2880)
        .map(|i| Fix {
            place: Place { lat: i, lon: -i },
            time: i64::from(i) * 10,
            offset: -360,
            accuracy: 10,
            altitude: 0,
            start: i == 0,
        })
        .collect();
    let mut t = Table::open(&path).unwrap();
    t.add_all(fixes.clone()).unwrap();
    drop(t);

    c.bench_function("open a two-week track", |b| {
        b.iter(|| black_box(Table::<Fix>::open(&path).unwrap()));
    });
    let mut t = Table::open(&path).unwrap();
    c.bench_function("save a minute of track (with disk flush)", |b| {
        b.iter(|| t.add_all(black_box(fixes[..6].to_vec())).unwrap());
    });
    drop(t);
    std::fs::remove_file(&path).unwrap();
}

fn texts(c: &mut Criterion) {
    let path = std::env::temp_dir().join(format!("surca-bench-t-{}.sur", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let mut t = Texts::open(&path).unwrap();
    let note = "x".repeat(1000);
    t.add_all(&vec![note.as_str(); 1000]).unwrap();
    c.bench_function("open 1000 notes of 1 kB", |b| {
        b.iter(|| black_box(Texts::open(&path).unwrap()));
    });
    c.bench_function("save a note of 1 kB (with disk flush)", |b| {
        b.iter(|| t.put(NO_TEXT, black_box(&note)).unwrap());
    });
    drop(t);
    std::fs::remove_file(&path).unwrap();
}

criterion_group!(benches, track, texts);
criterion_main!(benches);
