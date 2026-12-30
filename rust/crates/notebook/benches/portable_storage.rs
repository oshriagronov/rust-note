use std::{
    env, fs,
    hint::black_box,
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

use notebook::{
    edit::Paper,
    ink::{Brush, LineStyle, Sample, Style},
    library::Library,
};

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
    for _ in 1..pages {
        notebook.add_page().unwrap();
    }

    for page in 1..=pages {
        for id in 1..=strokes_per_page {
            let (style, samples) = sample_stroke(page, id, samples);
            notebook.commit_on_page(page, style, samples).unwrap();
        }
    }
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
    let directory = support.path().join("notebooks-v1").join(&id);
    let open = median(|| drop(black_box(library.open_notebook(&id).unwrap())));
    let read = median(|| {
        // Without its index, opening reads every page.
        fs::remove_file(directory.join("pages.index")).unwrap();
        drop(black_box(library.open_notebook(&id).unwrap()));
    });
    let backup = root.join(format!("{name}.rustnote"));
    let export = median(|| {
        fs::remove_file(&backup).ok();
        library.export_backup(&id, &backup).unwrap();
    });
    println!(
        "{name}: {pages} pages, {} strokes, open {open:.2?}, read every page {read:.2?}",
        pages * strokes_per_page
    );
    println!(
        "  backup {} bytes, export {export:.2?}",
        fs::metadata(backup).unwrap().len()
    );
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

fn sample_stroke(page: u32, id: u32, max_samples: u32) -> (Style, Vec<Sample>) {
    let phase = f64::from(page * 317 + id);
    let highlighter = id.is_multiple_of(13);
    let length = max_samples / 2 + (page * 113 + id * 67) % max_samples;
    let row = f64::from(id % 32);
    let column = f64::from(id % 5);
    (
        Style {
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
        (0..length)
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
    )
}
