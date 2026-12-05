use std::fs;

use notebook::{
    document::Manifest,
    ink::{Brush, LineStyle, Sample, Style},
    storage::{Store, StoreError},
};

const PEN: Style = Style {
    width: 3.2,
    rgb: 0x00292842,
    opacity: 1.0,
    brush: Brush::Pen,
    line_style: LineStyle::Legacy,
};

fn sample(x: f64, y: f64, time_ms: u32) -> Sample {
    Sample {
        x,
        y,
        time_ms,
        pressure: 0.371_412_357_126_347_1,
        tilt: Some(0.2),
        orientation: Some(-1.1),
    }
}

#[test]
fn commits_append_without_rewriting_and_round_trip_exactly() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path().join("notebook");
    let mut store = Store::create(&directory, &Manifest::default()).unwrap();
    let original = vec![
        sample(124.374_318_817_465_12, 65.2, 0),
        sample(32.7, 42.916, 17),
    ];
    let manifest_bytes = fs::read(directory.join("manifest.json")).unwrap();

    let first = store.commit(PEN, original.clone()).unwrap();
    let first_path = directory.join("stroke-00000001.json");
    let first_bytes = fs::read(&first_path).unwrap();
    let second_style = Style {
        opacity: 0.45,
        brush: Brush::Highlighter,
        ..PEN
    };
    let second = store
        .commit(second_style, vec![sample(2.1, 10.6, 0)])
        .unwrap();
    assert_eq!((first.id, second.id), (1, 2));
    assert!(first.durable && second.durable);
    assert_eq!(fs::read(first_path).unwrap(), first_bytes);
    assert_eq!(
        fs::read(directory.join("manifest.json")).unwrap(),
        manifest_bytes
    );

    let geometry = store.notebook().strokes()[0].geometry();
    drop(store);
    let mut reopened = Store::open(&directory).unwrap();
    reopened.reopen().unwrap();
    let strokes = reopened.notebook().strokes();
    assert_eq!(strokes[0].samples, original);
    assert_eq!(strokes[0].geometry(), geometry);
    assert_eq!(strokes[1].style, second_style);
}

#[test]
fn invalid_strokes_do_not_allocate_an_id_or_change_data() {
    let temporary = tempfile::tempdir().unwrap();
    let mut store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    for samples in [
        vec![],
        vec![sample(f64::NAN, 10.0, 0)],
        vec![sample(800.0, 10.0, 0)],
        vec![sample(25.0, 10.0, 1)],
        vec![
            sample(25.0, 10.0, 0),
            sample(24.0, 10.0, 5),
            sample(23.0, 10.0, 4),
        ],
    ] {
        assert!(matches!(
            store.commit(PEN, samples),
            Err(StoreError::Ink(_))
        ));
        assert!(store.notebook().strokes().is_empty());
    }
    assert_eq!(
        store.commit(PEN, vec![sample(30.0, 20.0, 0)]).unwrap().id,
        1
    );
}

#[test]
fn interrupted_writes_are_ignored_but_a_journal_gap_is_reported() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path().join("notebook");
    let mut store = Store::create(&directory, &Manifest::default()).unwrap();
    store.commit(PEN, vec![sample(1.0, 2.0, 0)]).unwrap();
    fs::write(directory.join(".pending-interrupted"), b"{ unfinished").unwrap();
    drop(store);

    let mut reopened = Store::open(&directory).unwrap();
    assert_eq!(reopened.notebook().strokes().len(), 1);
    reopened.commit(PEN, vec![sample(11.0, 12.0, 0)]).unwrap();
    fs::remove_file(directory.join("stroke-00000001.json")).unwrap();
    assert!(matches!(reopened.reopen(), Err(StoreError::Incomplete)));
    assert_eq!(reopened.notebook().strokes().len(), 2);
    drop(reopened);
    assert!(matches!(
        Store::open(&directory),
        Err(StoreError::Incomplete)
    ));
}

#[test]
fn published_files_are_not_overwritten_on_failure() {
    let temporary = tempfile::tempdir().unwrap();
    let mut store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    let blocked = temporary.path().join("stroke-00000001.json");
    fs::write(&blocked, b"existing file").unwrap();

    assert!(matches!(
        store.commit(PEN, vec![sample(1.0, 2.0, 0)]),
        Err(StoreError::Io(_))
    ));
    assert_eq!(fs::read(&blocked).unwrap(), b"existing file");
    assert!(store.notebook().strokes().is_empty());
    fs::remove_file(blocked).unwrap();
    assert_eq!(store.commit(PEN, vec![sample(1.0, 2.0, 0)]).unwrap().id, 1);
}

#[test]
fn unknown_format_and_oversize_records_are_rejected() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    drop(Store::create(directory, &Manifest::default()).unwrap());
    let manifest = directory.join("manifest.json");
    let original = fs::read(&manifest).unwrap();
    fs::write(&manifest, r#"{"format_version":99}"#).unwrap();
    assert!(matches!(
        Store::open(directory),
        Err(StoreError::UnsupportedVersion(99))
    ));

    fs::write(manifest, original).unwrap();
    let oversized = fs::File::create(directory.join("stroke-00000001.json")).unwrap();
    oversized.set_len(4 * 1024 * 1024 + 1).unwrap();
    assert!(matches!(Store::open(directory), Err(StoreError::Size)));
}

#[test]
fn an_open_session_excludes_a_second_writer() {
    let temporary = tempfile::tempdir().unwrap();
    let store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    assert!(matches!(
        Store::open(temporary.path()),
        Err(StoreError::Busy)
    ));
    drop(store);
    assert!(Store::open(temporary.path()).is_ok());
}

#[test]
fn editing_history_survives_restart_and_a_new_draw_abandons_redo() {
    use notebook::edit::Paper;

    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    store
        .commit(PEN, vec![sample(30.0, 20.0, 0), sample(90.0, 20.0, 1)])
        .unwrap();
    store.commit(PEN, vec![sample(150.0, 40.0, 0)]).unwrap();

    // Crossing between sample positions erases the entire first stroke.
    let erased = store.erase(1, vec![[60.0, 0.0], [60.0, 60.0]]).unwrap();
    assert_eq!(erased.removed, [1]);
    store.change_paper(1, Paper::Grid).unwrap();
    store.step_history(1, false).unwrap();
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, true));
    drop(store);

    let mut store = Store::open(directory).unwrap();
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, true));
    assert_eq!(store.visible_strokes(1).unwrap().next().unwrap().id, 2);
    store.step_history(1, true).unwrap();
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Grid, true, false));
    store.step_history(1, false).unwrap();
    assert_eq!(store.step_history(1, false).unwrap().restored, [1]);
    store.step_history(1, false).unwrap();
    assert_eq!(
        store.commit(PEN, vec![sample(20.0, 30.0, 0)]).unwrap().id,
        3
    );
    store.reopen().unwrap();
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, false));
    let visible: Vec<_> = store
        .visible_strokes(1)
        .unwrap()
        .map(|stroke| stroke.id)
        .collect();
    assert_eq!(visible, [1, 3]);
}

#[test]
fn failed_edit_publication_preserves_the_visible_page_and_history() {
    use notebook::edit::Paper;

    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    store.commit(PEN, vec![sample(30.0, 20.0, 0)]).unwrap();

    let blocked = directory.join("page-0000000001-edits.json");
    fs::create_dir(&blocked).unwrap();
    assert!(store.erase(1, vec![[30.0, 20.0]]).is_err());
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, false));

    fs::remove_dir(blocked).unwrap();
    assert_eq!(store.erase(1, vec![[30.0, 20.0]]).unwrap().removed, [1]);
    store.reopen().unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);
}

#[test]
fn lasso_translates_ink_without_rewriting_samples() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    store
        .commit(PEN, vec![sample(30.0, 20.0, 0), sample(90.0, 20.0, 1)])
        .unwrap();
    store.commit(PEN, vec![sample(150.0, 40.0, 0)]).unwrap();
    let ink_file = directory.join("stroke-00000001.json");
    let original = fs::read(&ink_file).unwrap();

    let polygon = [[50., 10.], [70., 10.], [70., 30.], [50., 30.]];
    let selected = store.select_ink(1, &polygon).unwrap();
    assert_eq!(selected, [1]);
    assert!(
        store
            .move_selection(1, selected.clone(), [-40., 0.])
            .is_err()
    );
    let change = store.move_selection(1, selected, [20., 90.]).unwrap();
    assert_eq!(change.removed, [1]);
    assert_eq!(change.restored, [1]);
    assert!(store.select_ink(1, &polygon).unwrap().is_empty());
    assert_eq!(store.stroke_offset(1, 2).unwrap(), [0., 0.]);
    store.reopen().unwrap();
    assert_eq!(store.stroke_offset(1, 1).unwrap(), [20., 90.]);
    store.step_history(1, false).unwrap();
    assert_eq!(store.stroke_offset(1, 1).unwrap(), [0., 0.]);
    store.step_history(1, true).unwrap();
    assert_eq!(store.erase(1, vec![[80., 110.]]).unwrap().removed, [1]);
    assert_eq!(fs::read(ink_file).unwrap(), original);
}

#[test]
fn partial_erase_keeps_a_gap_through_history_and_restart() {
    use notebook::edit::Eraser;

    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    store
        .commit(PEN, vec![sample(10.0, 30.0, 0), sample(110.0, 30.0, 1)])
        .unwrap();
    let path = directory.join("stroke-00000001.json");
    let source = fs::read(&path).unwrap();
    let eraser = Eraser {
        width: 16.0,
        partial: true,
    };
    let edit = store
        .erase_with(1, vec![[60., 10.], [60., 50.]], eraser)
        .unwrap();
    assert_eq!(edit.removed, [1]);
    assert_eq!(edit.restored, [1]);
    let cut = store.render_stroke(1, 1).unwrap().paths;
    assert_eq!(cut.len(), 2);
    assert!(cut[0].last().unwrap().x < 52.);
    assert!(cut[1][0].x > 68.);
    assert!(
        store
            .select_ink(1, &[[57., 25.], [63., 25.], [63., 35.], [57., 35.]])
            .unwrap()
            .is_empty()
    );
    store.step_history(1, false).unwrap();
    assert_eq!(store.render_stroke(1, 1).unwrap().paths.len(), 1);
    store.step_history(1, true).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.render_stroke(1, 1).unwrap().paths, cut);
    assert_eq!(fs::read(path).unwrap(), source);

    store.move_selection(1, vec![1], [0., 20.]).unwrap();
    assert_eq!(store.render_stroke(1, 1).unwrap().paths[0][0].y, 50.);
    let erased = store
        .erase_with(1, vec![[0., 50.], [120., 50.]], eraser)
        .unwrap();
    assert_eq!(erased.removed, [1]);
    assert!(erased.restored.is_empty());
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);
    store.step_history(1, false).unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);
}

#[test]
fn line_styles_change_geometry_and_round_trip() {
    let temporary = tempfile::tempdir().unwrap();
    let mut store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    for line_style in [
        LineStyle::Variable,
        LineStyle::Fixed,
        LineStyle::Dashed,
        LineStyle::Dotted,
    ] {
        store
            .commit(
                Style { line_style, ..PEN },
                vec![sample(10.0, 30.0, 0), sample(80.0, 30.0, 1)],
            )
            .unwrap();
    }
    store.reopen().unwrap();
    let variable = store.render_stroke(1, 1).unwrap().paths;
    let fixed = store.render_stroke(1, 2).unwrap().paths;
    let dashed = store.render_stroke(1, 3).unwrap().paths;
    let dotted = store.render_stroke(1, 4).unwrap().paths;
    assert!(variable[0][0].radius < fixed[0][0].radius);
    assert!(dashed.len() > 1 && dashed[0].len() >= 2);
    assert!(dotted.len() > 1 && dotted.iter().all(|dot| dot.len() == 1));
    assert!(dashed[0].last().unwrap().x < dashed[1][0].x);
}
