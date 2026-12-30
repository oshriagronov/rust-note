//! Notebooks and backups written by version 0.46.1, with the state it showed
//! after each undo and redo.

mod common;

use std::{fs, path::Path};

use common::{fingerprint, walk};
use notebook::{edit::UNDO_LIMIT, library::Library, storage::Store};

fn fixture(name: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/v2")
        .join(name)
}

fn expected(name: &str) -> Vec<String> {
    let text = fs::read_to_string(fixture(name)).unwrap();
    text.split("--\n").map(str::to_owned).collect()
}

/// The states version 0.46.1 showed, without edits past the undo limit.
fn kept(name: &str) -> Vec<String> {
    let mut states = expected(name);
    // Undoing everything and redoing as much shows the first state again.
    // Redo goes on from there when the notebook was saved with undone edits.
    let undo = states
        .iter()
        .rposition(|state| *state == states[0])
        .unwrap()
        / 2;
    let edits = states.len() - 1 - undo;
    if let Some(extra) = edits.checked_sub(UNDO_LIMIT) {
        states.drain(undo - extra + 1..=undo + extra);
    }
    states
}

fn copy(source: &Path, target: &Path) {
    fs::create_dir_all(target).unwrap();
    for file in fs::read_dir(source).unwrap() {
        let file = file.unwrap();
        fs::copy(file.path(), target.join(file.file_name())).unwrap();
    }
}

fn files(directory: &Path) -> Vec<String> {
    let mut names: Vec<_> = fs::read_dir(directory)
        .unwrap()
        .map(|file| file.unwrap().file_name().into_string().unwrap())
        .collect();
    names.sort();
    names
}

#[test]
fn converted_notebooks_keep_ink_and_history() {
    let directory = tempfile::tempdir().unwrap();
    copy(&fixture("mixed"), directory.path());
    let expected = kept("mixed.txt");
    let store = Store::open(directory.path()).unwrap();
    assert_eq!(fingerprint(&store), expected[0]);
    assert_eq!(store.notebook().manifest().format_version, 3);
    drop(store);
    assert_eq!(
        files(directory.path()),
        [
            ".writer.lock",
            "manifest.json",
            "page-0000000001.ink",
            "page-0000000002.ink",
            "page-0000000003.ink",
            "pages.index",
        ]
    );
    let mut store = Store::open(directory.path()).unwrap();
    assert_eq!(walk(&mut store, 500), expected);
}

#[test]
fn older_backups_restore_the_same_notebook() {
    let directory = tempfile::tempdir().unwrap();
    let library = Library::open(directory.path()).unwrap();
    let id = library
        .restore_backup(fixture("mixed.rustnote"))
        .unwrap()
        .entry
        .id;
    let mut store = library.open_notebook(&id).unwrap();
    assert_eq!(walk(&mut store, 500), kept("mixed.txt"));
}

#[test]
fn converting_keeps_only_the_newest_edits() {
    let directory = tempfile::tempdir().unwrap();
    let library = Library::open(directory.path()).unwrap();
    let id = library
        .restore_backup(fixture("long.rustnote"))
        .unwrap()
        .entry
        .id;
    let old = expected("long.txt");
    let edits = (old.len() - 1) / 2;
    assert!(edits > UNDO_LIMIT);
    let mut store = library.open_notebook(&id).unwrap();
    let new = walk(&mut store, 500);
    assert_eq!(new.len(), 1 + 2 * UNDO_LIMIT);
    assert_eq!(new[..=UNDO_LIMIT], old[..=UNDO_LIMIT]);
    assert_eq!(new[UNDO_LIMIT..], old[2 * edits - UNDO_LIMIT..]);
    drop(store);
    let mut store = library.open_notebook(&id).unwrap();
    assert_eq!(walk(&mut store, 500), new);
}

#[test]
fn an_interrupted_conversion_leaves_one_whole_notebook() {
    let old = tempfile::tempdir().unwrap();
    copy(&fixture("mixed"), old.path());
    let converted = tempfile::tempdir().unwrap();
    copy(&fixture("mixed"), converted.path());
    drop(Store::open(converted.path()).unwrap());
    let expected = &expected("mixed.txt")[0];
    let pages: Vec<_> = files(converted.path())
        .into_iter()
        .filter(|name| name.ends_with(".ink"))
        .collect();
    // Before the manifest is replaced, any page can be missing, cut short or done.
    for written in 0..=pages.len() {
        for cut in [None, Some(0), Some(20)] {
            let directory = tempfile::tempdir().unwrap();
            copy(old.path(), directory.path());
            for name in &pages[..written] {
                fs::copy(converted.path().join(name), directory.path().join(name)).unwrap();
            }
            if let (Some(cut), Some(name)) = (cut, pages[..written].last()) {
                let bytes = fs::read(converted.path().join(name)).unwrap();
                fs::write(directory.path().join(name), &bytes[..cut]).unwrap();
            }
            let store = Store::open(directory.path()).unwrap();
            assert_eq!(&fingerprint(&store), expected);
        }
    }
    // Afterwards, some old files can remain.
    let directory = tempfile::tempdir().unwrap();
    copy(old.path(), directory.path());
    copy(converted.path(), directory.path());
    let store = Store::open(directory.path()).unwrap();
    assert_eq!(&fingerprint(&store), expected);
    drop(store);
    assert_eq!(files(directory.path()), files(converted.path()));
}

#[test]
fn a_damaged_older_notebook_is_not_converted() {
    let directory = tempfile::tempdir().unwrap();
    copy(&fixture("mixed"), directory.path());
    let name = "page-0000000003-paste-00000001.json";
    let bytes = fs::read(directory.path().join(name)).unwrap();
    fs::write(directory.path().join(name), &bytes[..bytes.len() / 2]).unwrap();
    let before: Vec<_> = files(directory.path());
    assert!(Store::open(directory.path()).is_err());
    let mut after = files(directory.path());
    after.retain(|name| name != ".writer.lock");
    assert_eq!(after, before);
}
