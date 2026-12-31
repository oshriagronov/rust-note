mod common;

use std::{
    fs::{self, File},
    io::{ErrorKind, Read, Write},
    path::Path,
};

use common::{Blocked, page_file};
use flate2::{Compression, read::GzDecoder, write::GzEncoder};
use notebook::{
    edit::{Eraser, Paper, Transform},
    ink::{Brush, LineStyle, Sample, Shape, Style},
    library::Library,
    storage::StoreError,
};

const PEN: Style = Style {
    width: 3.2,
    rgb: 0x292842,
    opacity: 1.0,
    brush: Brush::Pen,
    line_style: LineStyle::Variable,
};

fn sample(x: f64, y: f64, time_ms: u32) -> Sample {
    Sample {
        x,
        y,
        time_ms,
        pressure: 0.371_412_357_126_347_1,
        tilt: Some(0.25),
        orientation: Some(-0.5),
    }
}

#[test]
fn scribble_erases_only_handwriting_in_one_reversible_backup_edit() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Scribble").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    let sweep = vec![[20., 20.], [90., 24.], [20., 28.], [90., 32.], [20., 36.]];
    let empty = notebook::pdf::export(&store, None).unwrap();
    for (x, brush) in [
        (30., Brush::Pen),
        (50., Brush::Fountain),
        (70., Brush::Pencil),
    ] {
        store
            .commit(
                Style { brush, ..PEN },
                vec![sample(x, 10., 0), sample(x, 50., 10)],
            )
            .unwrap();
    }
    assert!(
        store
            .erase_scribble(1, vec![[100., 100.]])
            .unwrap()
            .removed
            .is_empty()
    );
    assert_eq!(
        store.erase_scribble(1, sweep.clone()).unwrap().removed,
        [1, 2, 3]
    );
    assert_eq!(notebook::pdf::export(&store, None).unwrap(), empty);
    drop(store);

    let path = support.path().join("scribble.rustnote");
    library.export_backup(&original.id, &path).unwrap();
    let copy = library.restore_backup(&path).unwrap().entry;
    let mut store = library.open_notebook(&copy.id).unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);
    assert_eq!(store.step_history(1, false).unwrap().restored, [1, 2, 3]);
    assert_eq!(store.step_history(1, true).unwrap().removed, [1, 2, 3]);

    store
        .commit(
            Style {
                brush: Brush::Highlighter,
                width: 18.,
                opacity: 0.45,
                ..PEN
            },
            vec![sample(30., 10., 0), sample(30., 50., 1)],
        )
        .unwrap();
    store
        .commit_shape(
            1,
            Style {
                line_style: LineStyle::Fixed,
                ..PEN
            },
            Shape::Line,
            [[50., 10.], [50., 50.]],
        )
        .unwrap();
    assert!(store.erase_scribble(1, sweep).unwrap().removed.is_empty());
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);
}

#[test]
fn restores_multipage_ink_paper_and_undo_redo_without_overwriting_the_source() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("מחברת פיזיקה").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    let path = support.path().join("Physics.rustnote");
    assert!(matches!(
        library.export_backup(&original.id, &path),
        Err(StoreError::Busy)
    ));

    store
        .commit(PEN, vec![sample(10., 30., 0), sample(110., 30., 8)])
        .unwrap();
    store
        .erase_with(
            1,
            vec![[60., 10.], [60., 55.]],
            Eraser {
                width: 16.,
                partial: true,
            },
        )
        .unwrap();
    store.move_selection(1, vec![1], [2.0, 20.0]).unwrap();
    store.commit(PEN, vec![sample(51.1, 160.3, 0)]).unwrap();
    store.erase(1, vec![[51., 160.]]).unwrap();
    store.change_paper(1, Paper::Grid).unwrap();
    store.step_history(1, false).unwrap();
    let second = store.add_page().unwrap().id;
    let style = Style {
        brush: Brush::Highlighter,
        line_style: LineStyle::Dotted,
        opacity: 0.45,
        ..PEN
    };
    store
        .commit_on_page(second, style, vec![sample(12.374_318_817_465_12, 87.2, 0)])
        .unwrap();
    let shape = store
        .commit_shape(
            second,
            Style {
                line_style: LineStyle::Fixed,
                ..PEN
            },
            Shape::Ellipse,
            [[35.0, 50.0], [70.0, 110.0]],
        )
        .unwrap()
        .id;
    store
        .transform_selection(
            second,
            vec![shape],
            Transform {
                a: 0.0,
                b: 1.5,
                tx: 280.0,
                ty: 20.0,
            },
        )
        .unwrap();
    store.change_paper(second, Paper::Lined).unwrap();
    let expected_strokes = store.notebook().strokes().unwrap().to_vec();
    let expected_second = store.notebook().strokes_on(second).unwrap().to_vec();
    let expected_geometry = store.render_stroke(1, 1).unwrap().paths;
    let expected_shape = store.render_stroke(second, shape).unwrap().paths;
    let mut expected_manifest = store.notebook().manifest().clone();
    drop(store);

    library.export_backup(&original.id, &path).unwrap();
    let backup = fs::read(&path).unwrap();
    assert!(library.export_backup(&original.id, &path).is_err());
    let restored = library.restore_backup(&path).unwrap();
    assert!(restored.durable);
    assert_ne!(restored.entry.id, original.id);
    assert_eq!(fs::read(path).unwrap(), backup);
    assert_eq!(library.list().unwrap().len(), 2);

    let library = Library::open(support.path()).unwrap();
    let mut store = library.open_notebook(&restored.entry.id).unwrap();
    expected_manifest.notebook_id = restored.entry.id;
    assert_eq!(store.notebook().manifest(), &expected_manifest);
    assert_eq!(store.notebook().strokes().unwrap(), expected_strokes);
    assert_eq!(
        store.notebook().strokes_on(second).unwrap(),
        expected_second
    );
    assert_eq!(store.render_stroke(1, 1).unwrap().paths, expected_geometry);
    assert_eq!(
        store.render_stroke(second, shape).unwrap().paths,
        expected_shape
    );
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);
    assert_eq!(
        store.edit_state(second).unwrap(),
        (Paper::Lined, true, false)
    );
    // The first page's undone paper change was discarded by editing page two.
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, false));
    assert_eq!(store.step_history(1, true).unwrap().page_id, None);
    assert_eq!(store.step_history(1, false).unwrap().page_id, Some(second));
    assert_eq!(
        store.edit_state(second).unwrap(),
        (Paper::Blank, true, true)
    );
    assert_eq!(store.step_history(1, true).unwrap().page_id, Some(second));
    assert_eq!(
        store.edit_state(second).unwrap(),
        (Paper::Lined, true, false)
    );

    let selected = support.path().join("selected.rustnote");
    store.write_pages(&selected, &[1]).unwrap();
    let selected = library.restore_backup(&selected).unwrap().entry;
    let selection = library.open_notebook(&selected.id).unwrap();
    assert_eq!(
        selection.edit_state(1).unwrap(),
        (Paper::Blank, true, false)
    );
    drop(selection);

    for _ in 0..4 {
        assert_eq!(store.step_history(1, false).unwrap().page_id, Some(second));
    }
    let erase = store.step_history(second, false).unwrap();
    assert_eq!(erase.page_id, Some(1));
    assert_eq!(erase.restored, [2]);
    assert_eq!(store.commit(PEN, vec![sample(14., 25., 0)]).unwrap().id, 3);
}

#[test]
fn a_pasted_selection_keeps_its_geometry_and_grouped_history_in_backups() {
    let scratch = tempfile::tempdir().unwrap();
    let library = Library::open(scratch.path()).unwrap();
    let source = library.create("Source").unwrap().entry;
    let destination = library.create("Destination").unwrap().entry;
    let mut source_store = library.open_notebook(&source.id).unwrap();
    source_store
        .commit(PEN, vec![sample(50., 50., 0), sample(130., 50., 1)])
        .unwrap();
    source_store
        .commit_shape(
            1,
            Style {
                line_style: LineStyle::Fixed,
                ..PEN
            },
            Shape::Rectangle,
            [[54., 80.], [100., 110.]],
        )
        .unwrap();
    source_store
        .transform_selection(
            1,
            vec![1, 2],
            Transform {
                a: 0.,
                b: 1.5,
                tx: 240.,
                ty: 30.,
            },
        )
        .unwrap();
    source_store
        .erase_with(
            1,
            vec![[165., 150.]],
            Eraser {
                width: 8.,
                partial: true,
            },
        )
        .unwrap();
    let original_ink = source_store.render_stroke(1, 1).unwrap().paths;
    assert_eq!(original_ink.len(), 2);
    let original_shape = source_store.notebook().strokes().unwrap()[1].clone();
    let clipboard = source_store.copy_selection(1, &[1, 2]).unwrap();
    source_store.delete_selection(1, vec![1, 2]).unwrap();
    drop(source_store);

    let mut target = library.open_notebook(&destination.id).unwrap();
    target.commit(PEN, vec![sample(20., 20., 0)]).unwrap();
    assert!(
        target
            .paste_selection(1, &clipboard, [f64::NAN, 0.])
            .is_err()
    );
    assert_eq!(
        target
            .paste_selection(1, &clipboard, [300., 400.])
            .unwrap()
            .restored,
        [2, 3]
    );
    let pasted_ink = target.render_stroke(1, 2).unwrap().paths;
    assert_eq!(pasted_ink.len(), 2);
    assert_ne!(pasted_ink[0][0].x, original_ink[0][0].x);
    assert_eq!(pasted_ink[0][0].radius, original_ink[0][0].radius);
    let pasted_shape = target.notebook().strokes().unwrap()[2].clone();
    assert_eq!(pasted_shape.shape, original_shape.shape);
    assert_eq!(pasted_shape.samples, original_shape.samples);
    assert_eq!(target.commit(PEN, vec![sample(30., 30., 0)]).unwrap().id, 4);
    assert_eq!(target.step_history(1, false).unwrap().removed, [4]);
    assert_eq!(target.step_history(1, false).unwrap().removed, [2, 3]);
    target.reopen().unwrap();
    assert_eq!(target.visible_strokes(1).unwrap().count(), 1);
    assert_eq!(target.step_history(1, true).unwrap().restored, [2, 3]);
    drop(target);

    let (_, preview, _) = library.thumbnail(&destination.id).unwrap();
    assert_eq!(
        preview.iter().map(|stroke| stroke.id).collect::<Vec<_>>(),
        [1, 2, 3]
    );
    let path = scratch.path().join("Paste.rustnote");
    library.export_backup(&destination.id, &path).unwrap();
    let restored = library.restore_backup(&path).unwrap();
    let mut target = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(target.render_stroke(1, 2).unwrap().paths, pasted_ink);
    assert_eq!(&target.notebook().strokes().unwrap()[2], &pasted_shape);
    assert_eq!(target.step_history(1, false).unwrap().removed, [2, 3]);
}

#[test]
fn restores_a_preserved_copy_of_migrated_v1_ink_when_the_original_manifest_is_damaged() {
    let support = tempfile::tempdir().unwrap();
    let source = support.path().join("notebook-v1");
    fs::create_dir(&source).unwrap();
    let legacy_manifest = include_bytes!("fixtures/v1-notebook/manifest.json");
    let legacy_stroke = include_bytes!("fixtures/v1-notebook/stroke-00000001.json");
    fs::write(source.join("manifest.json"), legacy_manifest).unwrap();
    fs::write(source.join("stroke-00000001.json"), legacy_stroke).unwrap();

    let library = Library::open(support.path()).unwrap();
    let migrated = support.path().join("notebooks-v1/first-notebook");
    let expected = library.open_notebook("first-notebook").unwrap();
    let created = expected.notebook().manifest().created_ms;
    let strokes = expected.notebook().strokes().unwrap().to_vec();
    drop(expected);
    let backup = support.path().join("legacy.rustnote");
    library.export_backup("first-notebook", &backup).unwrap();
    let page = fs::read(page_file(&migrated, 1)).unwrap();

    fs::write(migrated.join("manifest.json"), b"{damaged").unwrap();
    let library = Library::open(support.path()).unwrap();
    assert_eq!(library.workspace().unwrap().unreadable_notebooks, 1);
    let restored = library.restore_backup(backup).unwrap();
    let store = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(store.notebook().manifest().format_version, 3);
    assert_eq!(store.notebook().manifest().created_ms, created);
    assert_eq!(store.notebook().strokes().unwrap(), strokes);
    assert_eq!(library.workspace().unwrap().notebooks.len(), 1);
    assert_eq!(
        fs::read(migrated.join("manifest.json")).unwrap(),
        b"{damaged"
    );
    assert_eq!(fs::read(page_file(&migrated, 1)).unwrap(), page);
}

#[test]
fn rejects_incomplete_malformed_and_oversized_backups_before_publication() {
    let support = tempfile::tempdir().unwrap();
    let directory = support.path().join("notebooks-v1");
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Original").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    store.commit(PEN, vec![sample(10., 20., 0)]).unwrap();
    store.change_paper(1, Paper::Lined).unwrap();
    drop(store);
    let interrupted = directory.join(".creating-interrupted");
    fs::create_dir(&interrupted).unwrap();
    fs::write(interrupted.join("manifest.json"), b"{unfinished").unwrap();

    let path = support.path().join("original.rustnote");
    library.export_backup(&original.id, &path).unwrap();
    let backup = fs::read(path).unwrap();
    let expanded = gunzip(&backup);
    let header = expanded.iter().position(|&byte| byte == b'\n').unwrap() + 1;
    // The same checks cover backups from version 0.46.1.
    let older = include_bytes!("fixtures/v2/mixed.rustnote").as_slice();
    let old_records = gunzip(older);
    let text = String::from_utf8(old_records.clone()).unwrap();
    let (missing_last_record, _) = text.trim_end().rsplit_once('\n').unwrap();
    let swap = |from: &str, to: &str| gzip(&replace(&expanded, from, to));
    let swap_old = |from: &str, to: &str| gzip(&replace(&old_records, from, to));
    let invalid_path = support.path().join("invalid.rustnote");
    for (case, bytes) in [
        ("truncated gzip", backup[..backup.len() - 4].to_vec()),
        ("checksum", {
            let mut bad_crc = backup.clone();
            bad_crc[backup.len() - 8] ^= 1;
            bad_crc
        }),
        ("trailing gzip member", [&backup[..], &backup].concat()),
        ("trailing data", gzip(&[&expanded[..], b"{}\n"].concat())),
        ("truncated page", gzip(&expanded[..expanded.len() - 1])),
        ("damaged record", {
            let mut damaged = expanded.clone();
            damaged[header + 40] ^= 1;
            gzip(&damaged)
        }),
        (
            "archive version",
            swap("\"archive_version\":2", "\"archive_version\":9"),
        ),
        (
            "document version",
            swap("\"format_version\":3", "\"format_version\":2"),
        ),
        ("path-like source ID", swap(&original.id, "../outside")),
        (
            "page count",
            swap("\"page_bytes\":[", "\"page_bytes\":[16,"),
        ),
        ("page size", swap("\"page_bytes\":[", "\"page_bytes\":[1")),
        (
            "older truncated records",
            gzip(format!("{missing_last_record}\n").as_bytes()),
        ),
        (
            "older document version",
            swap_old("\"format_version\":2", "\"format_version\":1"),
        ),
        (
            "older record count",
            swap_old("\"strokes\":", "\"strokes\":2"),
        ),
        ("older stroke ID", swap_old("\n{\"id\":1,", "\n{\"id\":2,")),
        (
            "older edit order",
            swap_old("\"after_stroke\":1", "\"after_stroke\":90"),
        ),
    ] {
        fs::write(&invalid_path, bytes).unwrap();
        assert!(
            library.restore_backup(&invalid_path).is_err(),
            "accepted {case}"
        );
        assert_eq!(library.list().unwrap(), std::slice::from_ref(&original));
        assert_eq!(directory.read_dir().unwrap().count(), 3);
    }
    let header = text.lines().next().unwrap();
    for oversized in [
        swap("\"page_bytes\":[", "\"page_bytes\":[9999999"),
        gzip(format!("{header}\n{}\n", " ".repeat(4 * 1024 * 1024 + 1)).as_bytes()),
    ] {
        fs::write(&invalid_path, oversized).unwrap();
        assert!(matches!(
            library.restore_backup(&invalid_path),
            Err(StoreError::Size)
        ));
    }
    assert_eq!(library.list().unwrap(), [original]);
}

fn gunzip(bytes: &[u8]) -> Vec<u8> {
    let mut expanded = Vec::new();
    GzDecoder::new(bytes).read_to_end(&mut expanded).unwrap();
    expanded
}

/// Replace the first match, which has to exist.
fn replace(bytes: &[u8], from: &str, to: &str) -> Vec<u8> {
    let at = bytes
        .windows(from.len())
        .position(|window| window == from.as_bytes())
        .unwrap_or_else(|| panic!("{from} is missing"));
    [&bytes[..at], to.as_bytes(), &bytes[at + from.len()..]].concat()
}

fn gzip(value: &[u8]) -> Vec<u8> {
    let mut zip = GzEncoder::new(Vec::new(), Compression::fast());
    zip.write_all(value).unwrap();
    zip.finish().unwrap()
}

#[test]
#[ignore = "requires RN107_SMALL_VOLUME to point to a disposable small filesystem"]
fn full_volume_preserves_ink_history_and_backup_until_retry() {
    let mount = std::env::var("RN107_SMALL_VOLUME").unwrap();
    let support = tempfile::tempdir_in(Path::new(&mount)).unwrap();
    let host = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let book = library.create("Disk recovery").unwrap().entry;
    let mut store = library.open_notebook(&book.id).unwrap();
    // Differing values keep the record from packing into one disk block.
    let samples: Vec<_> = (0..16_384)
        .map(|index| {
            sample(
                10. + f64::from(index).sin(),
                20. + f64::from(index).cos(),
                0,
            )
        })
        .collect();
    store.commit(PEN, samples.clone()).unwrap();
    store.change_paper(1, Paper::Grid).unwrap();
    drop(store);

    let backup = host.path().join("saved.rustnote");
    let all = host.path().join("all.rustnote");
    library.export_library(&all, false).unwrap();
    library.export_backup(&book.id, &backup).unwrap();
    let saved_bytes = fs::read(&backup).unwrap();
    let mut store = library.open_notebook(&book.id).unwrap();
    let filler_path = support.path().join("filler");
    let mut filler = File::create_new(&filler_path).unwrap();
    let block = [0x5a; 64 * 1024];
    for size in [block.len(), 512] {
        let error = loop {
            if let Err(error) = filler.write_all(&block[..size]) {
                break error;
            }
            assert!(
                filler.metadata().unwrap().len() < 128 * 1024 * 1024,
                "use a small test volume"
            );
        };
        assert_eq!(error.kind(), ErrorKind::StorageFull);
    }
    drop(filler);

    // A small edit could still fit in the last block of the page file.
    expect_disk_full(store.commit(PEN, samples.clone()));
    assert_eq!(store.notebook().strokes().unwrap().len(), 1);
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Grid, true, false));
    expect_disk_full(library.restore_backup(&backup));
    expect_disk_full(library.restore_library(&all));
    assert_eq!(library.list().unwrap(), std::slice::from_ref(&book));
    assert_eq!(fs::read(&backup).unwrap(), saved_bytes);
    drop(store);
    let failed_export = support.path().join("failed.rustnote");
    expect_disk_full(library.export_backup(&book.id, &failed_export));
    assert!(!failed_export.exists());

    fs::remove_file(filler_path).unwrap();
    let mut store = library.open_notebook(&book.id).unwrap();
    assert_eq!(store.notebook().strokes().unwrap().len(), 1);
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Grid, true, false));
    assert_eq!(store.commit(PEN, samples).unwrap().id, 2);
    assert!(store.change_paper(1, Paper::Lined).unwrap().durable);
    drop(store);
    library.export_backup(&book.id, &failed_export).unwrap();
    let restored = library.restore_backup(&backup).unwrap();
    assert!(restored.durable);
    let copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(copy.notebook().strokes().unwrap().len(), 1);
    assert_eq!(copy.edit_state(1).unwrap(), (Paper::Grid, true, false));
}

fn expect_disk_full<T>(result: Result<T, StoreError>) {
    match result {
        Err(StoreError::Io(error)) => assert_eq!(error.kind(), ErrorKind::StorageFull),
        Err(error) => panic!("unexpected storage error: {error}"),
        Ok(_) => panic!("write succeeded on full test volume"),
    }
}

#[test]
fn restored_canvas_retains_layout_grid_history_and_edge_ink_without_folder_membership() {
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    library
        .create_folder("Maps".into(), None, None, None)
        .unwrap();
    let folder = library.workspace().unwrap().folders.pop().unwrap();
    let book = library
        .create_with_layout("Sketch", Some(&folder.id), true)
        .unwrap()
        .entry;
    let mut original = library.open_notebook(&book.id).unwrap();
    original.change_paper(1, Paper::Grid).unwrap();
    original
        .commit(PEN, vec![sample(0., 0., 0), sample(32768., 32768., 1)])
        .unwrap();
    assert!(original.commit(PEN, vec![sample(32769., 0., 0)]).is_err());
    original.step_history(1, false).unwrap();
    drop(original);

    let path = root.path().join("map.rustnote");
    library.export_backup(&book.id, &path).unwrap();
    let copy = library.restore_backup(&path).unwrap().entry;
    let state = library.workspace().unwrap();
    assert_eq!(state.notebooks.len(), 2);
    for item in state.notebooks {
        assert!(item.infinite_canvas);
        assert_eq!(
            item.organization.folder_id.as_ref(),
            (item.entry.id == book.id).then_some(&folder.id)
        );
    }
    let mut restored = library.open_notebook(&copy.id).unwrap();
    assert_eq!(restored.edit_state(1).unwrap(), (Paper::Grid, true, true));
    assert_eq!(restored.visible_strokes(1).unwrap().count(), 0);
    restored.step_history(1, true).unwrap();
    assert_eq!(
        restored.visible_strokes(1).unwrap().next().unwrap().samples[1],
        sample(32768., 32768., 1)
    );
    assert_eq!(
        library
            .open_notebook(&book.id)
            .unwrap()
            .visible_strokes(1)
            .unwrap()
            .count(),
        0
    );
}

#[test]
fn invalid_last_page_rolls_back_prior_pages_and_allows_retry() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Recovery").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    store.commit(PEN, vec![sample(8., 12., 0)]).unwrap();
    let last = store.add_page().unwrap().id;
    store
        .commit_on_page(last, PEN, vec![sample(25., 36., 0)])
        .unwrap();
    store.change_paper(last, Paper::Grid).unwrap();
    drop(store);

    let path = support.path().join("copy.rustnote");
    library.export_backup(&original.id, &path).unwrap();
    let mut records = gunzip(&fs::read(&path).unwrap());
    let broken = support.path().join("broken.rustnote");
    // Valid gzip and complete first page, but the last page is damaged.
    let at = records.len() - 300;
    records[at] ^= 1;
    fs::write(&broken, gzip(&records)).unwrap();
    assert!(matches!(
        library.restore_backup(broken),
        Err(StoreError::Incomplete)
    ));
    assert_eq!(library.list().unwrap(), [original]);
    assert_eq!(
        fs::read_dir(support.path().join("notebooks-v1"))
            .unwrap()
            .count(),
        2
    );

    let copy = library.restore_backup(path).unwrap().entry;
    let mut restored = library.open_notebook(&copy.id).unwrap();
    assert_eq!(restored.notebook().strokes().unwrap().len(), 1);
    restored.step_history(last, false).unwrap();
    assert_eq!(
        restored.edit_state(last).unwrap(),
        (Paper::Blank, true, true)
    );
}

#[test]
fn notebook_template_survives_a_failed_save_and_backup_restore() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Template history").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    store.add_page().unwrap();
    store.set_template(1, Paper::Dots).unwrap();
    let directory = support.path().join("notebooks-v1").join(&original.id);
    let blocked = Blocked::page(&directory, 2);
    assert!(store.set_template(2, Paper::DenseGrid).is_err());
    assert_eq!(store.page_papers(), [Paper::Dots; 2]);
    drop(blocked);
    store.reopen().unwrap();
    assert_eq!(store.page_papers(), [Paper::Dots; 2]);
    store.set_template(2, Paper::DenseGrid).unwrap();
    drop(store);

    let path = support.path().join("templates.rustnote");
    library.export_backup(&original.id, &path).unwrap();
    let restored = library.restore_backup(&path).unwrap();
    let mut copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(copy.page_papers(), [Paper::DenseGrid; 2]);
    copy.step_history(2, false).unwrap();
    copy.add_page().unwrap();
    assert_eq!(copy.page_papers(), [Paper::Dots; 3]);
}

#[test]
fn duplicate_keeps_one_shared_undo_step_per_element_after_restore() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("Duplicate").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    for x in [10., 20., 30.] {
        store.commit(PEN, vec![sample(x, 20., 0)]).unwrap();
    }
    store.delete_selection(1, vec![2]).unwrap();
    store.move_selection(1, vec![3], [20., 10.]).unwrap();
    let id = store.insert_page(1, true).unwrap().id;
    assert_eq!(store.visible_strokes(id).unwrap().count(), 2);
    assert_eq!(store.stroke_offset(id, 2).unwrap(), [20., 10.]);
    let undo = store.step_history(1, false).unwrap();
    assert_eq!((undo.page_id, undo.removed), (Some(id), vec![2]));
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);
    let file = support.path().join("duplicate.note");
    store.write_archive(&file).unwrap();
    let restored = library.restore_backup(&file).unwrap();
    let mut copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(copy.step_history(1, true).unwrap().restored, [2]);
    assert_eq!(copy.step_history(1, false).unwrap().removed, [2]);
    copy.reopen().unwrap();
    assert_eq!(copy.step_history(1, false).unwrap().removed, [1]);
    assert_eq!(copy.visible_strokes(id).unwrap().count(), 0);
    assert_eq!(copy.step_history(id, false).unwrap().page_id, Some(1));
    assert_eq!(copy.stroke_offset(1, 3).unwrap(), [0., 0.]);
    copy.step_history(id, true).unwrap();
    assert_eq!(copy.step_history(1, true).unwrap().restored, [1]);
    assert_eq!(copy.step_history(1, true).unwrap().restored, [2]);
    assert_eq!(copy.stroke_offset(id, 2).unwrap(), [20., 10.]);
}

#[test]
fn reordered_pages_keep_ink_templates_and_journals_through_backup() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Pages").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    store.commit(PEN, vec![sample(10., 20., 0)]).unwrap();
    store.add_page().unwrap();
    store
        .commit_on_page(2, PEN, vec![sample(80., 90., 0)])
        .unwrap();
    store.set_template(1, Paper::Grid).unwrap();
    store.apply_template(2, Paper::Dots, true).unwrap();
    store.move_page(2, 0).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.page_papers(), [Paper::Dots, Paper::Grid]);
    assert_eq!(library.thumbnail(&original.id).unwrap().0.id, 2);
    store.move_selection(2, vec![1], [21., 20.]).unwrap();
    store.insert_page(2, true).unwrap();
    store.clear_page(2).unwrap();
    assert_eq!(store.visible_strokes(2).unwrap().count(), 0);
    assert_eq!(store.visible_strokes(3).unwrap().count(), 1);
    store.step_history(2, false).unwrap();
    assert_eq!(
        store.render_stroke(3, 1).unwrap().paths,
        store.render_stroke(2, 1).unwrap().paths
    );
    store.move_page(3, 0).unwrap();
    store
        .commit_on_page(1, PEN, vec![sample(130., 120., 0)])
        .unwrap();
    store.reopen().unwrap();
    assert_eq!(library.thumbnail(&original.id).unwrap().1.len(), 1);
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let file = support.path().join("pages.rustnote");
    store.write_archive(&file).unwrap();
    let restored = library.restore_backup(&file).unwrap();
    let mut copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(notebook::pdf::export(&copy, None).unwrap(), pdf);
    assert_eq!(copy.visible_strokes(1).unwrap().count(), 2);
    copy.delete_page(1).unwrap();
    assert_eq!(copy.add_page().unwrap().id, 4);
    copy.reopen().unwrap();
    assert_eq!(copy.page_papers(), [Paper::Dots, Paper::Dots, Paper::Grid]);
    copy.set_template(4, Paper::Grid).unwrap();
    assert_eq!(copy.page_papers(), [Paper::Grid; 3]);
    copy.step_history(4, false).unwrap();
    assert_eq!(copy.page_papers(), [Paper::Dots, Paper::Dots, Paper::Grid]);
    copy.delete_page(4).unwrap();
    copy.delete_page(2).unwrap();
    assert!(copy.delete_page(3).is_err());
    copy.reopen().unwrap();
    assert_eq!(copy.visible_strokes(3).unwrap().count(), 1);
}

#[test]
fn batch_page_edits_preserve_document_order_content_and_latest_template() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Page grid").unwrap().entry;
    let mut store = library.open_notebook(&original.id).unwrap();
    for id in 1..=6 {
        if id > 1 {
            assert_eq!(store.add_page().unwrap().id, id);
        }
        store
            .commit_on_page(id, PEN, vec![sample(f64::from(id) * 10., 30., 0)])
            .unwrap();
    }
    store.set_template(1, Paper::Grid).unwrap();
    store.set_template(4, Paper::Dots).unwrap();
    store.move_selection(5, vec![1], [15., 0.]).unwrap();

    fn ids(store: &notebook::storage::Store) -> Vec<u32> {
        store
            .notebook()
            .manifest()
            .pages
            .iter()
            .map(|p| p.id)
            .collect()
    }

    assert!(store.move_pages(&[2, 8], 0).is_err());
    assert!(store.move_pages(&[2, 5], 5).is_err());
    assert!(store.delete_pages(&[2, 2]).is_err());
    assert!(store.delete_pages(&[2, 8]).is_err());
    assert!(store.delete_pages(&[1, 2, 3, 4, 5, 6]).is_err());
    assert_eq!(ids(&store), [1, 2, 3, 4, 5, 6]);

    assert!(store.move_pages(&[5, 2], 1).unwrap());
    assert_eq!(ids(&store), [1, 2, 5, 3, 4, 6]);
    assert!(store.delete_pages(&[4, 1]).unwrap());
    assert_eq!(ids(&store), [2, 5, 3, 6]);
    assert_eq!(store.page_papers(), [Paper::Dots; 4]);
    assert!(store.visible_strokes(1).is_err());
    assert!(store.visible_strokes(4).is_err());
    assert_eq!(store.stroke_offset(5, 1).unwrap(), [15., 0.]);

    let pdf = notebook::pdf::export(&store, None).unwrap();
    store.reopen().unwrap();
    assert_eq!(ids(&store), [2, 5, 3, 6]);
    assert_eq!(notebook::pdf::export(&store, None).unwrap(), pdf);

    let path = support.path().join("batch.rustnote");
    store.write_archive(&path).unwrap();
    let restored = library.restore_backup(&path).unwrap();
    let mut copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(ids(&copy), [2, 5, 3, 6]);
    assert_eq!(notebook::pdf::export(&copy, None).unwrap(), pdf);
    for id in ids(&copy) {
        let stroke = copy.visible_strokes(id).unwrap().next().unwrap();
        assert_eq!(stroke.samples[0].x, f64::from(id) * 10.);
    }
    copy.step_history(5, false).unwrap();
    assert_eq!(copy.stroke_offset(5, 1).unwrap(), [0., 0.]);
    assert_eq!(copy.add_page().unwrap().id, 7);
}

#[test]
fn library_backup_preserves_empty_folders_duplicates_and_existing_data() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let file = support.path().join("all.rustnote");
    library.export_library(&file, false).unwrap();
    library.restore_library(&file).unwrap();
    assert!(library.list().unwrap().is_empty());
    fs::remove_file(&file).unwrap();
    library
        .create_folder("Empty".into(), None, None, None)
        .unwrap();
    let first = library.create("Same").unwrap().entry;
    library.set_favorite(&first.id, true).unwrap();
    library.create_with_layout("Same", None, true).unwrap();
    let deleted = library.create("Deleted").unwrap().entry;
    library.delete(&deleted.id).unwrap();
    library.export_library(&file, false).unwrap();
    let pdf = support.path().join("all.zip");
    library.export_library(&pdf, true).unwrap();
    let mut zip = zip::ZipArchive::new(File::open(&pdf).unwrap()).unwrap();
    assert_eq!(zip.len(), 2);
    for i in 0..2 {
        let mut item = zip.by_index(i).unwrap();
        assert!(item.name().unwrap().ends_with("Same.pdf"));
        let mut header = [0; 5];
        item.read_exact(&mut header).unwrap();
        assert_eq!(&header, b"%PDF-");
    }
    assert!(library.restore_library(pdf).is_err());
    let target = tempfile::tempdir().unwrap();
    let other = Library::open(target.path()).unwrap();
    let keep = other.create("Keep").unwrap().entry;
    let mut bytes = fs::read(&file).unwrap();
    let mut archive = zip::ZipArchive::new(File::open(&file).unwrap()).unwrap();
    let offset = archive.by_index(2).unwrap().data_start().unwrap() as usize;
    bytes[offset] ^= 1;
    let bad = support.path().join("broken");
    fs::write(&bad, bytes).unwrap();
    assert!(other.restore_library(bad).is_err());
    assert_eq!(other.list().unwrap(), std::slice::from_ref(&keep));
    assert!(other.workspace().unwrap().folders.is_empty());
    other.restore_library(file).unwrap();
    let state = other.workspace().unwrap();
    assert_eq!(state.folders[0].name, "Empty");
    assert_eq!(state.notebooks.len(), 3);
    assert_eq!(
        state
            .notebooks
            .iter()
            .filter(|b| b.organization.favorite)
            .count(),
        1
    );
    assert_eq!(
        state.notebooks.iter().filter(|b| b.infinite_canvas).count(),
        1
    );
    assert!(other.list().unwrap().contains(&keep));
}

#[test]
fn library_backup_reopens_after_interrupted_publication() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let keep = library.create("Keep").unwrap().entry;
    let copy = library.create("Copy").unwrap().entry;
    let staging = support.path().join("notebooks-v1/.creating-restore");
    fs::create_dir(&staging).unwrap();
    fs::write(
        staging.join("publish.json"),
        serde_json::to_vec(&[copy.id]).unwrap(),
    )
    .unwrap();
    let reopened = Library::open(support.path()).unwrap();
    assert_eq!(reopened.list().unwrap(), [keep]);
    assert!(!staging.exists());
}

#[test]
fn cover_backup_round_trip_and_validation() {
    use notebook::document::Cover;
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let file = support.path().join("cover.rustnote");
    let mut png = std::io::Cursor::new(Vec::new());
    image::DynamicImage::new_rgb8(500, 400)
        .write_to(&mut png, image::ImageFormat::Png)
        .unwrap();
    let photo = Cover::from_input(0x103080, 0, Some(png.into_inner())).unwrap();
    assert_eq!(
        image::load_from_memory(&photo.photo().unwrap())
            .unwrap()
            .width(),
        256
    );
    let pattern = Cover::from_input(0xffcc00, 8, None).unwrap();
    for (canvas, cover) in [(true, photo.clone()), (false, pattern.clone())] {
        let book = library
            .create_with_cover("מחברת", None, canvas, Some(cover.clone()))
            .unwrap()
            .entry;
        let file = support.path().join(format!("{canvas}.rustnote"));
        library.export_backup(&book.id, &file).unwrap();
        let restored = library.restore_backup(&file).unwrap().entry;
        let store = library.open_notebook(&restored.id).unwrap();
        let manifest = store.notebook().manifest();
        assert_eq!(manifest.cover.as_ref(), Some(&cover));
        assert_eq!(manifest.infinite_canvas, canvas);
    }
    library.export_library(&file, false).unwrap();
    let other = tempfile::tempdir().unwrap();
    let restored = Library::open(other.path()).unwrap();
    restored.restore_library(&file).unwrap();
    let books = restored.workspace().unwrap().notebooks;
    for cover in [photo, pattern] {
        assert_eq!(
            books
                .iter()
                .filter(|b| b.cover.as_ref() == Some(&cover))
                .count(),
            2
        );
    }
    for (rgb, pattern, jpeg) in [
        (0x1000000, 0, None),
        (0, 9, None),
        (0, 0, Some("invalid".into())),
    ] {
        assert!(
            restored
                .create_with_cover("Bad", None, false, Some(Cover { rgb, pattern, jpeg }))
                .is_err()
        );
    }
    assert_eq!(restored.list().unwrap().len(), 4);
}
