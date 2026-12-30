//! Long sessions a student could produce. Prints per-operation latency and the
//! first failure in each session. Pass case names to run only those.
//! `cargo bench -p notebook --bench stress -- page semester`

use std::{
    collections::BTreeMap,
    time::{Duration, Instant},
};

use notebook::{
    document::Manifest,
    edit::{Eraser, Transform},
    ink::{Brush, LineStyle, Sample, Style},
    library::Library,
    storage::{Store, StoreError},
};

const PEN: Style = Style {
    width: 2.4,
    rgb: 0x292842,
    opacity: 1.0,
    brush: Brush::Pen,
    line_style: LineStyle::Legacy,
};
const LINE_STROKES: usize = 40;
const LINES: usize = 38;

/// One letter-sized stroke of 36 samples, about 0.3 seconds at 120 Hz.
fn letter(index: usize) -> Vec<Sample> {
    let [x, y] = position(index);
    (0..36)
        .map(|step| {
            let t = f64::from(step) / 35.0;
            Sample {
                x: x + 13.0 * t + 0.123_456_789,
                y: y + (t * 9.0 + index as f64).sin() * 7.0,
                pressure: 0.3 + 0.5 * t,
                time_ms: step * 8,
                tilt: Some(0.512_345_678),
                orientation: Some(0.312_345_67),
            }
        })
        .collect()
}

fn position(index: usize) -> [f64; 2] {
    [
        30.0 + (index % LINE_STROKES) as f64 * 17.0,
        40.0 + (index / LINE_STROKES % LINES) as f64 * 25.0,
    ]
}

#[derive(Default)]
struct Report {
    times: BTreeMap<&'static str, Vec<Duration>>,
    failures: BTreeMap<&'static str, (usize, String)>,
}

impl Report {
    fn run<T>(
        &mut self,
        name: &'static str,
        action: impl FnOnce() -> Result<T, StoreError>,
    ) -> Option<T> {
        let started = Instant::now();
        let result = action();
        let times = self.times.entry(name).or_default();
        times.push(started.elapsed());
        let count = times.len();
        result
            .map_err(|error| {
                self.failures
                    .entry(name)
                    .or_insert((count, error.to_string()));
            })
            .ok()
    }

    fn print(self, title: &str) {
        println!("\n{title}");
        for (name, mut times) in self.times {
            let last = *times.last().unwrap();
            times.sort_unstable();
            let at = |percent: usize| times[(times.len() * percent).div_ceil(100) - 1];
            println!(
                "  {name:<22} n={:<6} p50={:<10.2?} p95={:<10.2?} max={:<10.2?} last={last:.2?}",
                times.len(),
                at(50),
                at(95),
                at(100),
            );
        }
        for (name, (attempt, error)) in self.failures {
            println!("  FAILED {name} at attempt {attempt}: {error}");
        }
    }
}

fn flick(center: [f64; 2]) -> Vec<[f64; 2]> {
    (0..30)
        .map(|step| {
            [
                center[0] + f64::from(step) * 0.7,
                center[1] + f64::from(step % 6),
            ]
        })
        .collect()
}

const PARTIAL: Eraser = Eraser {
    width: 12.0,
    partial: true,
};

fn rectangle(x: f64, y: f64, w: f64, h: f64) -> [[f64; 2]; 4] {
    [[x, y], [x + w, y], [x + w, y + h], [x, y + h]]
}

/// Fill one page with writing while correcting it, then keep revising it.
fn page() {
    let directory = tempfile::tempdir().unwrap();
    let mut store = Store::create(directory.path(), &Manifest::default()).unwrap();
    let mut report = Report::default();
    for index in 0..LINE_STROKES * LINES {
        report.run("write", || store.commit(PEN, letter(index)));
        if index % 12 == 11 {
            let [x, y] = position(index - 2);
            report.run("erase", || store.erase_with(1, flick([x, y]), PARTIAL));
        }
        if index % 25 == 24 {
            report.run("undo", || store.step_history(1, false));
            report.run("redo", || store.step_history(1, true));
        }
        if index % 40 == 39 {
            let [_, y] = position(index);
            let ids = report.run("lasso", || {
                store.select_ink(1, &rectangle(20.0, y - 12.0, 340.0, 24.0))
            });
            if let Some(ids) = ids.filter(|ids| !ids.is_empty()) {
                report.run("move", || store.move_selection(1, ids, [2.0, 0.0]));
            }
        }
    }
    let size = |label| {
        let bytes = std::fs::metadata(directory.path().join("page-0000000001-edits.json"))
            .map_or(0, |file| file.len());
        println!("page: edit history {label}: {} KB", bytes / 1024);
    };
    size("after writing");
    for pass in 0..600 {
        let [x, y] = position(pass * 7);
        report.run("revise: erase", || {
            store.erase_with(1, flick([x, y]), PARTIAL)
        });
        report.run("revise: write", || store.commit(PEN, letter(pass * 7)));
    }
    size("after revising");
    for _ in 0..100 {
        report.run("hold undo", || store.step_history(1, false));
    }
    size("after 100 undos");
    drop(store);
    report.run("reopen", || Store::open(directory.path()));
    report.print("One page: 1,520 strokes with corrections, 600 revisions, 100 undos");
}

/// Select everything on a full page and reposition it.
fn lasso() {
    let directory = tempfile::tempdir().unwrap();
    let mut store = Store::create(directory.path(), &Manifest::default()).unwrap();
    let mut report = Report::default();
    for index in 0..LINE_STROKES * LINES {
        store.commit(PEN, letter(index)).unwrap();
    }
    let second = store.add_page().unwrap().id;
    for step in 0..30 {
        let ids = report
            .run("select page", || {
                store.select_ink(1, &rectangle(0.0, 0.0, 768.0, 1024.0))
            })
            .unwrap();
        let delta = if step % 2 == 0 { 3.0 } else { -3.0 };
        report.run("move page", || store.move_selection(1, ids, [delta, 0.0]));
    }
    let ids = store
        .select_ink(1, &rectangle(0.0, 0.0, 768.0, 1024.0))
        .unwrap();
    let shrink = Transform {
        a: 0.9,
        b: 0.0,
        tx: 10.0,
        ty: 10.0,
    };
    report.run("resize page", || {
        store.transform_selection(1, ids.clone(), shrink)
    });
    for count in [100, 300, 600, 1000, ids.len()] {
        println!("lasso: copying {count} strokes");
        let name = if count == ids.len() {
            "copy page"
        } else {
            "copy part"
        };
        if let Some(clipboard) = report.run(name, || store.copy_selection(1, &ids[..count])) {
            report.run("paste", || {
                store.paste_selection(second, &clipboard, [380.0, 500.0])
            });
        }
    }
    report.run("delete all", || store.delete_selection(1, ids));
    report.run("undo delete", || store.step_history(1, false));
    report.print("Lasso on a page of 1,520 strokes");
}

/// Take notes through a term in one notebook, then keep using it.
fn semester() {
    let directory = tempfile::tempdir().unwrap();
    let library = Library::open(directory.path()).unwrap();
    let id = library.create("Algorithms").unwrap().entry.id;
    let mut store = library.open_notebook(&id).unwrap();
    let mut report = Report::default();
    let mut page = 1;
    'term: for number in 0..200 {
        if number > 0 {
            page = report.run("add page", || store.add_page()).unwrap().id;
        }
        for index in 0..150 {
            if report
                .run("write", || store.commit_on_page(page, PEN, letter(index)))
                .is_none()
            {
                println!("semester: writing stops on page {}", number + 1);
                break 'term;
            }
        }
        for index in 0..3 {
            let at = position(index * 40);
            report.run("erase", || store.erase_with(page, flick(at), PARTIAL));
        }
    }
    let pages: Vec<u32> = store
        .notebook()
        .manifest()
        .pages
        .iter()
        .map(|page| page.id)
        .collect();
    for _ in 0..50 {
        report.run("undo", || store.step_history(page, false));
    }
    for &page in &pages[..10] {
        report.run("move page", || store.move_page(page, pages.len() - 1));
    }
    report.run("export PDF", || notebook::pdf::export(&store, None));
    report.run("delete page", || store.delete_page(pages[20]));
    report.run("write after delete", || {
        store.commit_on_page(page, PEN, letter(0))
    });
    drop(store);
    for _ in 0..3 {
        report.run("open", || library.open_notebook(&id));
        report.run("library screen", || library.workspace());
        report.run("cover", || library.thumbnail(&id));
    }
    let backup = directory.path().join("backup.zip");
    report.run("library backup", || library.export_library(&backup, false));
    println!(
        "semester: backup {} MB",
        std::fs::metadata(&backup).map_or(0, |file| file.len()) / 1_048_576
    );
    report.print("One notebook filled over a term, 150 strokes a page");
}

/// Browse a library after a few years of courses.
fn library() {
    let directory = tempfile::tempdir().unwrap();
    let library = Library::open(directory.path()).unwrap();
    let mut report = Report::default();
    let mut ids = Vec::new();
    for number in 0..150 {
        let id = library
            .create(&format!("Course {number}"))
            .unwrap()
            .entry
            .id;
        let mut store = library.open_notebook(&id).unwrap();
        for index in 0..100 {
            store.commit(PEN, letter(index)).unwrap();
        }
        ids.push(id);
    }
    for _ in 0..10 {
        report.run("library screen", || library.workspace());
    }
    for id in &ids {
        report.run("cover", || library.thumbnail(id));
        report.run("favorite", || library.set_favorite(id, true));
    }
    for _ in 0..10 {
        report.run("create", || library.create("New"));
    }
    report.print("Library of 150 notebooks");
}

/// Peak resident memory of this process, where the platform reports it.
fn peak_memory(label: &str) {
    let peak = std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|status| {
            status
                .lines()
                .find_map(|line| line.strip_prefix("VmHWM:"))
                .and_then(|value| value.split_whitespace().next()?.parse::<u64>().ok())
        });
    if let Some(kilobytes) = peak {
        println!("peak memory {label}: {} MB", kilobytes / 1024);
    }
}

const COURSE_PAGES: usize = 256;
const COURSE_STROKES: usize = 200_000;

/// Fill a whole course, then reopen, edit, export and back it up. Run this
/// case alone so its memory figures are not raised by the others.
fn course() {
    let directory = tempfile::tempdir().unwrap();
    let library = Library::open(directory.path()).unwrap();
    let id = library.create("Course").unwrap().entry.id;
    let mut store = library.open_notebook(&id).unwrap();
    let mut report = Report::default();
    let mut page = 1;
    let mut written = 0;
    'course: for number in 0..COURSE_PAGES {
        if number > 0 {
            page = store.add_page().unwrap().id;
        }
        let end = COURSE_STROKES * (number + 1) / COURSE_PAGES;
        for index in 0..end - written {
            if report
                .run("write", || store.commit_on_page(page, PEN, letter(index)))
                .is_none()
            {
                break 'course;
            }
            written += 1;
        }
    }
    println!("course: {written} of {COURSE_STROKES} strokes, last page {page}");
    peak_memory("after writing");
    drop(store);
    // Measure using the notebook apart from filling it.
    let run = std::process::Command::new(std::env::current_exe().unwrap())
        .args(["use-course", directory.path().to_str().unwrap(), &id])
        .status();
    assert!(run.unwrap().success());
    report.print("Filling one notebook with a full course");
}

fn use_course(directory: &std::path::Path, id: &str) {
    let library = Library::open(directory).unwrap();
    let mut report = Report::default();
    let mut store = report
        .run("open", || library.open_notebook(id))
        .expect("the course reopens");
    peak_memory("after opening");
    let pages: Vec<u32> = store
        .notebook()
        .manifest()
        .pages
        .iter()
        .map(|page| page.id)
        .collect();
    for &page in &pages {
        report.run("show page", || {
            let view = store.page(page)?;
            for stroke in view.visible_strokes() {
                std::hint::black_box(view.render(stroke));
            }
            Ok(())
        });
    }
    peak_memory("after showing every page");
    for index in 0..100 {
        let at = position(index * 7);
        report.run("erase", || store.erase_with(1, flick(at), PARTIAL));
    }
    for _ in 0..100 {
        report.run("undo", || store.step_history(1, false));
    }
    for _ in 0..100 {
        report.run("redo", || store.step_history(1, true));
    }
    let pdf = report.run("export PDF", || notebook::pdf::export(&store, None));
    println!(
        "course: PDF {} MB",
        pdf.map_or(0, |pdf| pdf.len()) / 1_048_576
    );
    peak_memory("after PDF export");
    drop(store);
    report.run("cover", || library.thumbnail(id));
    let backup = directory.join("course.rustnote");
    report.run("backup", || library.export_backup(id, &backup));
    peak_memory("after backup");
    println!(
        "course: backup {} MB",
        std::fs::metadata(&backup).map_or(0, |file| file.len()) / 1_048_576
    );
    report.run("restore", || library.restore_backup(&backup));
    peak_memory("after restore");
    report.print("Using a notebook that holds a full course");
}

fn main() {
    let chosen: Vec<String> = std::env::args()
        .skip(1)
        .filter(|argument| !argument.starts_with('-'))
        .collect();
    if let [case, directory, id] = &chosen[..]
        && case == "use-course"
    {
        return use_course(directory.as_ref(), id);
    }
    let cases: [(&str, fn()); 5] = [
        ("page", page),
        ("lasso", lasso),
        ("semester", semester),
        ("library", library),
        ("course", course),
    ];
    for (name, case) in cases {
        if chosen.is_empty() || chosen.iter().any(|choice| choice == name) {
            case();
        }
    }
}
