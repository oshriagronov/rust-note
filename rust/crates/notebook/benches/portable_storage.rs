use std::{
    env,
    fs::{self, File},
    hint::black_box,
    io::{self, BufRead, BufReader, BufWriter, Write},
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

use flate2::read::GzDecoder;
use notebook::{
    edit::Paper,
    ink::{Brush, LineStyle, Sample, Stroke, Style},
    library::Library,
};
use serde_json::Value;

fn main() {
    let args: Vec<_> = env::args_os()
        .skip(1)
        .filter(|arg| arg != "--bench")
        .collect();
    if let [mode, path] = args.as_slice() {
        assert_eq!(mode, "restore");
        let support = tempfile::tempdir().unwrap();
        let library = Library::open(support.path()).unwrap();
        let start = Instant::now();
        let restored = library.restore_backup(path).unwrap();
        assert!(restored.durable);
        println!("restore {:?}", start.elapsed());
        return;
    }
    if let [mode, codec, path] = args.as_slice() {
        assert_eq!(mode, "decode");
        println!(
            "{} records",
            decode(codec.to_str().unwrap(), Path::new(path))
        );
        return;
    }

    let temporary = tempfile::tempdir().unwrap();
    let root = args
        .first()
        .map(PathBuf::from)
        .unwrap_or_else(|| temporary.path().into());
    fs::create_dir_all(&root).unwrap();
    fixture(&root, "class-notes", 3, 32, 100);
    fixture(&root, "dense-notebook", 18, 166, 220);
}

fn fixture(root: &Path, name: &str, pages: u32, strokes_per_page: u32, samples: u32) {
    let support = tempfile::tempdir_in(root).unwrap();
    let library = Library::open(support.path()).unwrap();
    let id = library.create(name).unwrap().entry.id;
    let mut notebook = library.open_notebook(&id).unwrap();
    let journal = support.path().join("notebooks-v1").join(&id);
    for _ in 1..pages {
        notebook.add_page().unwrap();
    }
    drop(notebook);

    for page in 1..=pages {
        for id in 1..=strokes_per_page {
            let stroke = sample_stroke(page, id, samples);
            let filename = if page == 1 {
                format!("stroke-{id:08}.json")
            } else {
                format!("page-{page:010}-stroke-{id:08}.json")
            };
            fs::write(journal.join(filename), serde_json::to_vec(&stroke).unwrap()).unwrap();
        }
    }
    let mut notebook = library.open_notebook(&id).unwrap();
    for page in 1..=pages {
        let paper = if page % 2 == 0 {
            Paper::Grid
        } else {
            Paper::Lined
        };
        notebook.change_paper(page, paper).unwrap();
        notebook.move_selection(page, vec![1], [5., 10.]).unwrap();
        notebook.step_history(page, false).unwrap();
    }
    drop(notebook);
    let replay = median(|| drop(black_box(library.open_notebook(&id).unwrap())));

    let gzip = root.join(format!("{name}.rustnote"));
    let json = root.join(format!("{name}.jsonl"));
    let binary = root.join(format!("{name}.msgpack"));
    let mut plain = BufWriter::new(File::create(&json).unwrap());
    let mut packed = BufWriter::new(File::create(&binary).unwrap());
    library.export_backup(&id, &gzip).unwrap();
    io::copy(&mut GzDecoder::new(File::open(&gzip).unwrap()), &mut plain).unwrap();
    plain.flush().unwrap();
    for line in BufReader::new(File::open(&json).unwrap()).split(b'\n') {
        let record: Value = serde_json::from_slice(&line.unwrap()).unwrap();
        rmp_serde::encode::write_named(&mut packed, &record).unwrap();
    }
    packed.flush().unwrap();
    let json_records = BufReader::new(File::open(&json).unwrap()).split(b'\n');
    let mut binary_records = BufReader::new(File::open(&binary).unwrap());
    for line in json_records {
        let expected: Value = serde_json::from_slice(&line.unwrap()).unwrap();
        let actual: Value = rmp_serde::from_read(&mut binary_records).unwrap();
        assert_eq!(expected, actual);
    }
    assert!(binary_records.fill_buf().unwrap().is_empty());

    println!(
        "{name}: {pages} pages, {} strokes, local replay {replay:.2?}",
        pages * strokes_per_page
    );
    for (codec, path) in [("json", json), ("gzip", gzip), ("msgpack", binary)] {
        let elapsed = median(|| {
            assert_eq!(decode(codec, &path), 1 + pages * (strokes_per_page + 1));
        });
        println!(
            "  {codec:7} {:>10} bytes {elapsed:.2?} decode",
            fs::metadata(path).unwrap().len()
        );
    }
}

fn median(mut run: impl FnMut()) -> Duration {
    let mut durations = [Duration::ZERO; 7];
    for duration in &mut durations {
        let start = Instant::now();
        run();
        *duration = start.elapsed();
    }
    durations.sort_unstable();
    durations[durations.len() / 2]
}

fn decode(codec: &str, path: &Path) -> u32 {
    let file = File::open(path).unwrap();
    match codec {
        "json" => decode_json(BufReader::new(file)),
        "gzip" => decode_json(BufReader::new(GzDecoder::new(file))),
        "msgpack" => {
            let mut file = BufReader::new(file);
            let mut count = 0;
            while !file.fill_buf().unwrap().is_empty() {
                black_box(rmp_serde::from_read::<_, Value>(&mut file).unwrap());
                count += 1;
            }
            count
        }
        _ => panic!("unknown codec {codec}"),
    }
}

fn decode_json(input: impl BufRead) -> u32 {
    let mut count = 0;
    for line in input.split(b'\n') {
        black_box(serde_json::from_slice::<Value>(&line.unwrap()).unwrap());
        count += 1;
    }
    count
}

fn sample_stroke(page: u32, id: u32, max_samples: u32) -> Stroke {
    let phase = f64::from(page * 317 + id);
    let highlighter = id.is_multiple_of(13);
    let length = max_samples / 2 + (page * 113 + id * 67) % max_samples;
    let row = f64::from(id % 32);
    let column = f64::from(id % 5);
    Stroke {
        history_sequence: 0,
        shape: None,
        media: None,
        id,
        style: Style {
            width: if highlighter { 16. } else { 3.2 },
            rgb: if highlighter { 0xe9c451 } else { 0x292842 },
            opacity: if highlighter { 0.44 } else { 1. },
            brush: if highlighter {
                Brush::Highlighter
            } else {
                Brush::Pen
            },
            line_style: if highlighter {
                LineStyle::Fixed
            } else {
                LineStyle::Variable
            },
        },
        samples: (0..length)
            .map(|index| {
                let t = f64::from(index) / f64::from(length);
                let swing = 2.0 * (phase + t * 43.).sin() + 5.0 * (phase * 1.7 + t * 101.).sin();
                Sample {
                    x: 26. + column * 95. + t * (105. + 75. * phase.sin()) + swing,
                    y: 34. + row * 29. + swing * 1.6,
                    pressure: 0.52 + 0.32 * (t * 23. + phase).sin(),
                    time_ms: index * 7,
                    tilt: Some(0.65 + swing * 0.05),
                    orientation: (!highlighter).then_some(swing * 0.3),
                }
            })
            .collect(),
    }
}
