use std::{hint::black_box, time::Instant};

use notebook::{
    document::Manifest,
    ink::{Brush, LineStyle, Sample, Stroke, Style},
    storage::Store,
};

fn main() {
    let stroke = Stroke {
        history_sequence: 0,
        shape: None,
        media: None,
        id: 1,
        style: Style {
            width: 3.2,
            rgb: 0x292842,
            opacity: 1.0,
            brush: Brush::Pen,
            line_style: LineStyle::Legacy,
        },
        samples: (0..256)
            .map(|index| Sample {
                x: 10.0 + f64::from(index) * 2.0,
                y: 400.0 + (f64::from(index) / 12.0).sin() * 50.0,
                pressure: f64::from(index) / 255.0,
                time_ms: index * 8,
                tilt: Some(0.5),
                orientation: None,
            })
            .collect(),
    };

    const GEOMETRY_RUNS: u32 = 10_000;
    let started = Instant::now();
    for _ in 0..GEOMETRY_RUNS {
        black_box(black_box(&stroke).geometry());
    }
    println!(
        "Mean geometry time per 256-point stroke {:?}",
        started.elapsed() / GEOMETRY_RUNS
    );

    let directory = tempfile::tempdir().unwrap();
    let mut store = Store::create(directory.path(), &Manifest::default()).unwrap();
    let mut write_times = Vec::with_capacity(200);
    for _ in 0..write_times.capacity() {
        let samples = stroke.samples.clone();
        let started = Instant::now();
        assert!(store.commit(stroke.style, samples).unwrap().durable);
        write_times.push(started.elapsed());
    }
    write_times.sort_unstable();
    let p95_index = (write_times.len() * 95).div_ceil(100) - 1;
    println!("p95 local commit time {:?}", write_times[p95_index]);

    drop(store);
    let started = Instant::now();
    let mut store = Store::open(directory.path()).unwrap();
    println!(
        "Reopen time for {} strokes {:?}",
        store.notebook().strokes().unwrap().len(),
        started.elapsed()
    );

    let mut times = Vec::new();
    for _ in 0..5 {
        let started = Instant::now();
        let copy = store.insert_page(1, true).unwrap();
        times.push(started.elapsed());
        assert!(copy.durable);
        assert_eq!(store.visible_strokes(copy.id).unwrap().count(), 200);
    }
    times.sort_unstable();
    println!(
        "Median page duplication time (200 × 256 samples) {:?}",
        times[2]
    );
}
