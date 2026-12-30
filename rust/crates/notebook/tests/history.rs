//! The notebook-wide undo limit, and what it lets storage give back.

mod common;

use std::{fs, path::Path};

use common::{Blocked, fingerprint, page_file, walk};
use notebook::{
    document::Manifest,
    edit::{Eraser, Paper, UNDO_LIMIT},
    ink::{Brush, LineStyle, Sample, Style},
    library::Library,
    storage::Store,
};

const PEN: Style = Style {
    width: 3.2,
    rgb: 0x292842,
    opacity: 1.0,
    brush: Brush::Pen,
    line_style: LineStyle::Legacy,
};
const PARTIAL: Eraser = Eraser {
    width: 5.,
    partial: true,
};

fn line(x: f64, y: f64, count: u32) -> Vec<Sample> {
    (0..count)
        .map(|step| Sample {
            x: x + f64::from(step) * 80.1 / f64::from(count),
            y: y + f64::from(step % 7) * 1.3,
            pressure: 0.4,
            time_ms: step,
            tilt: None,
            orientation: None,
        })
        .collect()
}

fn undo_all(store: &mut Store) -> usize {
    let mut count = 0;
    while store.edit_state(1).unwrap().1 {
        store.step_history(1, false).unwrap();
        count += 1;
    }
    count
}

fn copy(source: &Path) -> tempfile::TempDir {
    let target = tempfile::tempdir().unwrap();
    for file in fs::read_dir(source).unwrap() {
        let file = file.unwrap();
        fs::copy(file.path(), target.path().join(file.file_name())).unwrap();
    }
    target
}

#[test]
fn undo_keeps_the_newest_edits_across_pages_and_after_reopening() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let second = store.add_page().unwrap().id;
    let extra = 30;
    for index in 0..UNDO_LIMIT + extra {
        let page = if index % 3 == 0 { second } else { 1 };
        store
            .commit_on_page(page, PEN, line(30., 20. + index as f64, 5))
            .unwrap();
    }
    let full = fingerprint(&store);
    let states = walk(&mut store, 1000);
    assert_eq!(states.len(), 1 + 2 * UNDO_LIMIT);
    assert_eq!(states.last().unwrap(), &full);
    drop(store);

    let mut store = Store::open(dir.path()).unwrap();
    assert_eq!(walk(&mut store, 1000), states);
    // Undo part of the way, then replace the undone edits with one new one.
    for _ in 0..10 {
        store.step_history(1, false).unwrap();
    }
    store.commit(PEN, line(200., 500., 5)).unwrap();
    assert!(!store.edit_state(second).unwrap().2);
    drop(store);
    let mut store = Store::open(dir.path()).unwrap();
    assert_eq!(undo_all(&mut store), UNDO_LIMIT - 9);
    let left: usize = [1, second]
        .map(|page| store.visible_strokes(page).unwrap().count())
        .iter()
        .sum();
    assert_eq!(left, extra);
}

#[test]
fn a_move_between_pages_is_forgotten_as_one_edit() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let second = store.add_page().unwrap().id;
    store.commit(PEN, line(30., 30., 5)).unwrap();
    store
        .transfer_selection(1, second, vec![1], [300., 300.])
        .unwrap();
    for index in 1..UNDO_LIMIT {
        store.commit(PEN, line(30., 50. + index as f64, 5)).unwrap();
    }
    // The move is the oldest edit that can still be undone.
    let mut copied = {
        drop(store);
        copy(dir.path())
    };
    let mut store = Store::open(copied.path()).unwrap();
    assert_eq!(undo_all(&mut store), UNDO_LIMIT);
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);
    assert_eq!(store.visible_strokes(second).unwrap().count(), 0);
    drop(store);

    copied = copy(dir.path());
    let mut store = Store::open(copied.path()).unwrap();
    store.commit(PEN, line(30., 900., 5)).unwrap();
    for _ in 0..2 {
        assert_eq!(store.notebook().strokes_on(second).unwrap().len(), 1);
        // The erased original is gone, since nothing can bring it back.
        assert!(
            store
                .notebook()
                .strokes()
                .unwrap()
                .iter()
                .all(|s| s.id != 1)
        );
        store = {
            drop(store);
            Store::open(copied.path()).unwrap()
        };
    }
    assert_eq!(undo_all(&mut store), UNDO_LIMIT);
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);
    assert_eq!(store.visible_strokes(second).unwrap().count(), 1);
}

#[test]
fn erased_ink_leaves_storage_once_undo_cannot_restore_it() {
    let dir = tempfile::tempdir().unwrap();
    let path = page_file(dir.path(), 1);
    let size = || fs::metadata(&path).unwrap().len();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    for index in 0..40 {
        store
            .commit(PEN, line(30., 20. + f64::from(index) * 20., 4000))
            .unwrap();
    }
    let ids = (1..=40).collect();
    store.delete_selection(1, ids).unwrap();
    let full = size();
    for index in 0..UNDO_LIMIT - 1 {
        store
            .commit(PEN, line(300., 20. + index as f64 * 5., 5))
            .unwrap();
    }
    assert_eq!(
        store.notebook().strokes().unwrap().len(),
        40 + UNDO_LIMIT - 1
    );
    assert!(size() >= full);
    let last = store.commit(PEN, line(300., 900., 5)).unwrap().id;
    assert_eq!(last as usize, 40 + UNDO_LIMIT);
    assert_eq!(store.notebook().strokes().unwrap().len(), UNDO_LIMIT);
    assert!(size() < full / 20, "{} of {full}", size());
    // IDs are not reused, even when the newest elements are the ones removed.
    let shown = fingerprint(&store);
    drop(store);
    let mut store = Store::open(dir.path()).unwrap();
    assert_eq!(fingerprint(&store), shown);
    assert_eq!(store.commit(PEN, line(9., 9., 5)).unwrap().id, last + 1);
}

#[test]
fn a_page_stays_small_through_hours_of_erasing_and_undo() {
    let dir = tempfile::tempdir().unwrap();
    let path = page_file(dir.path(), 1);
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let mut largest = 0;
    let mut written = 0;
    for round in 0..400 {
        // Rewrite forty lines over and over, correcting each one.
        let y = 20. + f64::from(round % 40) * 20.;
        store
            .erase(1, vec![[30., y - 3.], [120., y + 10.]])
            .unwrap();
        store.commit(PEN, line(30., y, 200)).unwrap();
        for pass in 0..3 {
            let x = 40. + f64::from(pass) * 21.;
            let sweep = vec![[x, y], [x, y + 9.]];
            store.erase_with(1, sweep, PARTIAL).unwrap();
        }
        for redo in [false, true] {
            store.step_history(1, redo).unwrap();
        }
        let size = fs::metadata(&path).unwrap().len();
        largest = largest.max(size);
        if round == 40 {
            written = size;
        }
    }
    // Forty rounds fill the page and the undo history. The rest replace them.
    assert!(largest < written * 3, "{largest} after {written}");
    let shown = fingerprint(&store);
    drop(store);
    assert_eq!(fingerprint(&Store::open(dir.path()).unwrap()), shown);
}

/// Random editing on three pages. Whenever the app stops, reopening must show
/// the same ink and offer the same undo and redo as the running session.
#[test]
fn reopening_always_matches_the_running_session() {
    for seed in 0..3_u32 {
        let mut state = seed.wrapping_mul(7919) + 1;
        let mut random = |limit: u32| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 10) % limit
        };
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
        store.add_page().unwrap();
        store.add_page().unwrap();
        for step in 0..280 {
            let pages: Vec<u32> = store
                .notebook()
                .manifest()
                .pages
                .iter()
                .map(|page| page.id)
                .collect();
            let page = pages[random(pages.len() as u32) as usize];
            let at = [f64::from(random(600)) + 20., f64::from(random(900)) + 40.];
            let ids: Vec<u32> = store
                .visible_strokes(page)
                .unwrap()
                .map(|stroke| stroke.id)
                .collect();
            let before = fingerprint(&store);
            let saved: Vec<_> = pages
                .iter()
                .map(|&page| fs::read(page_file(dir.path(), page)).unwrap())
                .collect();
            let pick: Vec<u32> = ids.iter().copied().filter(|_| random(4) == 0).collect();
            match random(20) {
                0..=7 => {
                    let count = 3 + random(200);
                    store
                        .commit_on_page(page, PEN, line(at[0], at[1], count))
                        .unwrap();
                }
                8..=10 => {
                    let sweep = vec![at, [at[0] + 90., (at[1] + 200.).min(1000.)]];
                    store.erase_with(page, sweep, PARTIAL).unwrap();
                }
                11 if !pick.is_empty() => {
                    store.delete_selection(page, pick).unwrap();
                }
                12 if !pick.is_empty() => {
                    let _ = store.move_selection(page, pick, [3., -2.]);
                }
                13 if !pick.is_empty() => {
                    let other = pages[random(pages.len() as u32) as usize];
                    let _ = store.transfer_selection(page, other, pick, [380., 500.]);
                }
                14 => {
                    let paper = [Paper::Grid, Paper::Lined, Paper::Dots][random(3) as usize];
                    store.apply_template(page, paper, random(2) == 0).unwrap();
                }
                15 if step % 5 == 0 && pages.len() < 6 => {
                    store.insert_page(page, random(3) > 0).unwrap();
                }
                16 if step % 5 == 0 && pages.len() > 2 => {
                    store.delete_page(page).unwrap();
                }
                17 => {
                    store.move_page(page, 0).unwrap();
                }
                _ => {
                    for _ in 0..random(12) {
                        store.step_history(page, random(3) == 0).unwrap();
                    }
                }
            }
            if step % 7 != 0 {
                continue;
            }
            // The app is killed: no index is written for the newest changes.
            let killed = copy(dir.path());
            let reopened = Store::open(killed.path()).unwrap();
            assert_eq!(fingerprint(&reopened), fingerprint(&store), "{seed} {step}");
            assert_eq!(reopened.edit_state(pages_first(&store)).unwrap(), {
                store.edit_state(pages_first(&store)).unwrap()
            });
            if step % 70 == 0 {
                drop(reopened);
                // Closing the session saves an index. Without one, every page is read.
                drop(store);
                let closed = copy(dir.path());
                fs::remove_file(killed.path().join("pages.index")).ok();
                assert!(closed.path().join("pages.index").exists());
                let live = walk(&mut Store::open(closed.path()).unwrap(), 1000);
                let killed = walk(&mut Store::open(killed.path()).unwrap(), 1000);
                store = Store::open(dir.path()).unwrap();
                assert_eq!(killed, live, "{seed} {step}");
            } else {
                drop(reopened);
            }
            // The newest record is cut short: the page returns to the state before it.
            // Only a page that alone changed, by records added to its end, can
            // go back to the state before.
            let changed: Vec<_> = pages
                .iter()
                .zip(&saved)
                .filter_map(|(&page, old)| {
                    let new = fs::read(page_file(dir.path(), page)).ok()?;
                    (new != *old).then(|| (page, old.len(), new.starts_with(old)))
                })
                .collect();
            if let [(page, length, true)] = changed[..]
                && before.lines().count() == fingerprint(&store).lines().count()
                && fingerprint(&store) != before
            {
                let cut = copy(dir.path());
                let path = page_file(cut.path(), page);
                let bytes = fs::read(&path).unwrap();
                fs::write(&path, &bytes[..length + 9]).unwrap();
                let store = Store::open(cut.path()).unwrap();
                assert_eq!(fingerprint(&store), before, "{seed} {step}");
            }
        }
        let shown = fingerprint(&store);
        let backup = dir
            .path()
            .join("../")
            .join(format!("rn269-{seed}-{}.rustnote", std::process::id()));
        store.write_archive(&backup).unwrap();
        let states = walk(&mut store, 1000);
        assert_eq!(states[0], shown);
        let support = tempfile::tempdir().unwrap();
        let library = Library::open(support.path()).unwrap();
        let id = library.restore_backup(&backup).unwrap().entry.id;
        fs::remove_file(&backup).unwrap();
        let mut restored = library.open_notebook(&id).unwrap();
        assert_eq!(walk(&mut restored, 1000), states);
    }
}

fn pages_first(store: &Store) -> u32 {
    store.notebook().manifest().pages[0].id
}

#[test]
fn trimming_waits_for_an_unfinished_move_between_pages() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let second = store.add_page().unwrap().id;
    let small = store.commit(PEN, line(30., 30., 5)).unwrap().id;
    let large = store.commit(PEN, line(30., 60., 8000)).unwrap().id;
    store.delete_selection(1, vec![large]).unwrap();
    for index in 1..UNDO_LIMIT {
        store
            .commit(PEN, line(200., 50. + index as f64, 5))
            .unwrap();
    }
    // This move makes the erase permanent, so page 1 is ready to be rewritten.
    let blocked = Blocked::page(dir.path(), second);
    let _ = store.transfer_selection(1, second, vec![small], [300., 300.]);
    drop(blocked);
    let shown = fingerprint(&store);
    drop(store);
    let mut store = Store::open(dir.path()).unwrap();
    assert_eq!(fingerprint(&store), shown);
    assert_eq!(store.visible_strokes(second).unwrap().count(), 1);
    assert_eq!(undo_all(&mut store), UNDO_LIMIT);
}
