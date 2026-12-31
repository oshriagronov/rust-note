mod common;

use std::{fs, io::Read};

use common::{Blocked, old_stroke, page_file, write_old_notebook};
use flate2::read::ZlibDecoder;
use notebook::{
    document::Manifest,
    edit::{Eraser, Paper, Transform},
    ink::{Brush, LineStyle, Sample, Shape, Style},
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

fn pdf_page_streams(pdf: &[u8]) -> Vec<String> {
    let marker = b"/Filter /FlateDecode>>\nstream\n";
    pdf.windows(marker.len())
        .enumerate()
        .filter(|(_, window)| *window == marker)
        .map(|(offset, _)| {
            let mut content = String::new();
            ZlibDecoder::new(&pdf[offset + marker.len()..])
                .read_to_string(&mut content)
                .unwrap();
            content
        })
        .collect()
}

#[test]
fn pdf_paints_highlights_before_pen_in_either_order_after_reopen() {
    let highlighter = Style {
        width: 18.,
        brush: Brush::Highlighter,
        rgb: 0xffff00,
        opacity: 0.45,
        ..PEN
    };
    let pen = Style {
        rgb: 0x0000ff,
        line_style: LineStyle::Fixed,
        ..PEN
    };
    for styles in [[pen, highlighter], [highlighter, pen]] {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
        for style in styles {
            store
                .commit(style, vec![sample(20., 40., 0), sample(100., 40., 10)])
                .unwrap();
        }
        let before = notebook::pdf::export(&store, None).unwrap();
        drop(store);
        let reopened = Store::open(dir.path()).unwrap();
        assert_eq!(reopened.notebook().strokes().unwrap()[0].style, styles[0]);
        let after = notebook::pdf::export(&reopened, None).unwrap();
        for pdf in [before, after] {
            let page = &pdf_page_streams(&pdf)[0];
            let marker = page.find("1.000000 1.000000 0.000000 rg").unwrap();
            let blue = page.find("0.000000 0.000000 1.000000 RG").unwrap();
            assert!(marker < blue);
        }
    }
}

#[test]
fn pdf_paints_wide_pen_with_a_curved_marker_clip() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    store
        .commit(
            Style {
                rgb: 0,
                width: 128.,
                line_style: LineStyle::Fixed,
                ..PEN
            },
            vec![sample(100., 103., 0), sample(300., 103., 10)],
        )
        .unwrap();
    store
        .commit(
            Style {
                brush: Brush::Highlighter,
                rgb: 0xffff00,
                width: 16.,
                opacity: 0.45,
                line_style: LineStyle::Fixed,
            },
            vec![sample(5., 42., 0), sample(395., 42., 10)],
        )
        .unwrap();
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let page = &pdf_page_streams(&pdf)[0];
    let clip = page
        .split_once("128.000000 w")
        .unwrap()
        .1
        .split_once("W n")
        .unwrap()
        .0;
    assert!(clip.contains("100.000 39.000"));
    assert!(clip.contains("300.000 39.000"));
    assert!(clip.contains(" c\n"));
    assert!(!clip.contains("12 12 re"));
}

#[test]
fn pdf_paints_a_clipped_highlight_over_dense_pen_after_redo_and_reopen() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    for y in (20..52).step_by(2) {
        store
            .commit(
                Style {
                    rgb: 0,
                    width: 4.,
                    line_style: LineStyle::Fixed,
                    ..PEN
                },
                vec![sample(20., y as f64, 0), sample(60., y as f64, 10)],
            )
            .unwrap();
    }
    store
        .commit(
            Style {
                brush: Brush::Highlighter,
                rgb: 0xffff00,
                width: 18.,
                opacity: 0.45,
                ..PEN
            },
            vec![sample(10., 32., 0), sample(100., 32., 10)],
        )
        .unwrap();
    let page =
        |store: &Store| pdf_page_streams(&notebook::pdf::export(store, None).unwrap()).remove(0);
    let original = page(&store);
    assert!(original.contains("24 24 12 12 re"));
    assert!(!original.contains("72 24 12 12 re"));
    let marker = "1.000000 1.000000 0.000000 rg";
    assert_eq!(original.matches(marker).count(), 2);
    assert!(original.rfind(" RG ").unwrap() < original.rfind(marker).unwrap());
    store.step_history(1, false).unwrap();
    assert!(!page(&store).contains(marker));
    store.step_history(1, true).unwrap();
    assert_eq!(page(&store), original);
    drop(store);
    assert_eq!(page(&Store::open(dir.path()).unwrap()), original);
}

#[test]
fn pdf_preserves_fine_pen_centerlines_color_and_pressure() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let pen = Style {
        width: 1.6,
        opacity: 0.7,
        line_style: LineStyle::Fixed,
        ..PEN
    };
    let points = vec![
        sample(20.25, 42., 0),
        sample(22., 44., 1),
        sample(24., 42., 2),
    ];
    store.commit(pen, points.clone()).unwrap();
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let page = &pdf_page_streams(&pdf)[0];
    assert!(page.contains("0.160784 0.156863 0.258824 RG 1 J 1 j"));
    assert!(page.contains(
        "1.600000 w\n20.250000 42.000000 m\n22.031250 43.500000 l\n24.000000 42.000000 l\nS"
    ));
    assert!(String::from_utf8_lossy(&pdf).contains("/CA 0.700000"));
    let mut varying = points;
    varying[1].pressure = 1.;
    store
        .commit(
            Style {
                line_style: LineStyle::Variable,
                ..pen
            },
            varying,
        )
        .unwrap();
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let page = &pdf_page_streams(&pdf)[0];
    assert_eq!(page.matches(" RG 1 J 1 j").count(), 1);
    assert!(page.contains("22.831 43.500 m"));
}

/// Outlining every sample made a full course too large to export.
#[test]
fn pdf_draws_pressure_as_few_lines_with_the_right_width() {
    let temporary = tempfile::tempdir().unwrap();
    let mut store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    let samples: Vec<_> = (0..200)
        .map(|index| Sample {
            pressure: 0.5 + 0.5 * (f64::from(index) / 40.0).sin(),
            ..sample(50.0 + f64::from(index) * 3.0, 100.0, index)
        })
        .collect();
    store.commit(PEN, samples).unwrap();
    let view = store.page(1).unwrap();
    let path = view.render(view.visible_strokes().next().unwrap()).paths[0].clone();

    let pdf = notebook::pdf::export(&store, None).unwrap();
    let [page] = pdf_page_streams(&pdf).try_into().unwrap();
    let (mut width, mut lines, mut drawn) = (0.0, 0, Vec::new());
    for line in page.lines() {
        let words: Vec<_> = line.split(' ').collect();
        match words[..] {
            [first, "w", x, _, "m"] => {
                width = first.parse::<f64>().unwrap();
                lines += 1;
                drawn.push((x.parse::<f64>().unwrap(), width));
            }
            [x, _, "l"] if lines > 0 => drawn.push((x.parse().unwrap(), width)),
            _ => {}
        }
    }
    assert!(lines > 10, "the width follows the pressure");
    assert!(page.len() < 200 * 40, "{} bytes", page.len());
    for point in &path {
        let widths: Vec<_> = drawn
            .iter()
            .filter(|(x, _)| (x - point.x).abs() < 0.001)
            .collect();
        assert!(!widths.is_empty(), "{point:?} is missing");
        for (_, width) in widths {
            assert!(
                (width / 2.0 - point.radius).abs() < 0.021,
                "{point:?} {width}"
            );
        }
    }
}

#[test]
fn pdf_exports_only_the_selected_page_or_all_pages_in_order() {
    let temporary = tempfile::tempdir().unwrap();
    let mut manifest = Manifest::default();
    let mut second = manifest.pages[0].clone();
    second.id = 2;
    second.width = 540.25;
    second.height = 720.5;
    manifest.pages.push(second);
    let mut store = Store::create(temporary.path(), &manifest).unwrap();
    store.change_paper(1, Paper::Grid).unwrap();
    store.change_paper(2, Paper::Lined).unwrap();
    store.commit(PEN, vec![sample(100.0, 100.0, 0)]).unwrap();

    let all = notebook::pdf::export(&store, None).unwrap();
    let selected = notebook::pdf::export(&store, Some(2)).unwrap();
    let contents = pdf_page_streams(&all);
    let [grid, lined] = contents.as_slice() else {
        panic!("expected two page streams");
    };
    assert_eq!(pdf_page_streams(&selected), [lined.as_str()]);
    assert!(grid.contains("32 0 m 32 1024.000 l"));
    assert!(grid.contains(" f\n") && grid.contains("f Q\n"));
    assert!(lined.contains("0 32 m 540.250 32 l"));
    assert!(!lined.contains("32 0 m") && !lined.contains("f Q\n"));
    assert!(String::from_utf8_lossy(&selected).contains("/MediaBox [0 0 540.250 720.500]"));
    assert!(matches!(
        notebook::pdf::export(&store, Some(3)),
        Err(StoreError::PageNotFound)
    ));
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
    let first_path = page_file(&directory, 1);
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
    assert!(fs::read(first_path).unwrap().starts_with(&first_bytes));
    assert_eq!(
        fs::read(directory.join("manifest.json")).unwrap(),
        manifest_bytes
    );

    let geometry = store.notebook().strokes().unwrap()[0].geometry();
    drop(store);
    let mut reopened = Store::open(&directory).unwrap();
    reopened.reopen().unwrap();
    let strokes = reopened.notebook().strokes().unwrap();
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
        assert!(store.notebook().strokes().unwrap().is_empty());
    }
    assert_eq!(
        store.commit(PEN, vec![sample(30.0, 20.0, 0)]).unwrap().id,
        1
    );
}

#[test]
fn interrupted_writes_are_ignored_but_damage_is_reported() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path().join("notebook");
    let mut store = Store::create(&directory, &Manifest::default()).unwrap();
    store.commit(PEN, vec![sample(1.0, 2.0, 0)]).unwrap();
    let one = fs::read(page_file(&directory, 1)).unwrap();
    store.commit(PEN, vec![sample(5.0, 6.0, 0)]).unwrap();
    drop(store);
    let two = fs::read(page_file(&directory, 1)).unwrap();
    fs::write(directory.join(".pending-interrupted"), b"{ unfinished").unwrap();
    fs::write(page_file(&directory, 1), &two[..two.len() - 1]).unwrap();

    let mut reopened = Store::open(&directory).unwrap();
    assert!(!directory.join(".pending-interrupted").exists());
    assert_eq!(reopened.notebook().strokes().unwrap().len(), 1);
    assert_eq!(
        reopened
            .commit(
                PEN,
                vec![
                    sample(11.0, 12.0, 0),
                    sample(13.0, 14.0, 1),
                    sample(15.0, 9.0, 2)
                ]
            )
            .unwrap()
            .id,
        2
    );
    let mut bytes = fs::read(page_file(&directory, 1)).unwrap();
    assert!(bytes.starts_with(&one));
    bytes[one.len() / 2] ^= 1;
    fs::write(page_file(&directory, 1), bytes).unwrap();
    assert!(matches!(reopened.reopen(), Err(StoreError::Incomplete)));
    assert_eq!(reopened.notebook().strokes().unwrap().len(), 2);
    drop(reopened);
    fs::remove_file(directory.join("pages.index")).unwrap();
    assert!(matches!(
        Store::open(&directory),
        Err(StoreError::Incomplete)
    ));
    fs::remove_file(page_file(&directory, 1)).unwrap();
    assert!(matches!(
        Store::open(&directory),
        Err(StoreError::Incomplete)
    ));
}

#[test]
fn a_failed_save_leaves_the_page_unchanged() {
    let temporary = tempfile::tempdir().unwrap();
    let mut store = Store::create(temporary.path(), &Manifest::default()).unwrap();
    let blocked = Blocked::page(temporary.path(), 1);
    assert!(matches!(
        store.commit(PEN, vec![sample(1.0, 2.0, 0)]),
        Err(StoreError::Io(_))
    ));
    assert!(store.notebook().strokes().unwrap().is_empty());
    drop(blocked);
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
    let oversized = fs::File::create(page_file(directory, 1)).unwrap();
    oversized.set_len(1024 * 1024 * 1024 + 1).unwrap();
    // The size is checked before anything is read.
    fs::write(directory.join("pages.index"), b"damaged").unwrap();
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

    let blocked = Blocked::page(directory, 1);
    assert!(store.erase(1, vec![[30.0, 20.0]]).is_err());
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Blank, true, false));

    drop(blocked);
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
    let ink_file = page_file(directory, 1);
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
    assert!(fs::read(ink_file).unwrap().starts_with(&original));
}

#[test]
fn lasso_resize_preserves_width_in_old_history_erasure_and_paste() {
    let temp = tempfile::tempdir().unwrap();
    // Before RN-254 a transform also doubled the width.
    let mut line = old_stroke(1, 1, &[[10., 30.], [30., 30.]]);
    line["shape"] = "line".into();
    line["style"]["line_style"] = "fixed".into();
    write_old_notebook(
        temp.path(),
        1,
        &[
            ("stroke-00000001.json", line),
            (
                "page-0000000001-edits.json",
                serde_json::json!({"entries": [{
                    "history_sequence": 2,
                    "after_stroke": 1,
                    "command": {"transform": {
                        "ids": [1],
                        "transform": {"a": 2.0, "b": 0.0, "tx": 0.0, "ty": 0.0},
                    }},
                }]}),
            ),
        ],
    );
    let mut store = Store::open(temp.path()).unwrap();
    let radius = 1.6;
    let scale = Transform {
        a: 2.,
        b: 0.,
        tx: 0.,
        ty: 0.,
    };
    let width = |store: &Store, id| store.render_stroke(1, id).unwrap().paths[0][0].radius;
    assert_eq!(width(&store, 1), radius * 2.);
    store.transform_selection(1, vec![1], scale).unwrap();
    assert_eq!(width(&store, 1), radius * 2.);
    let sweep = vec![[80., 125.]];
    for partial in [false, true] {
        let result = store
            .erase_with(1, sweep.clone(), Eraser { width: 2., partial })
            .unwrap();
        assert!(result.removed.is_empty() && result.restored.is_empty());
    }
    let clipboard = store.copy_selection(1, &[1]).unwrap();
    store.paste_selection(1, &clipboard, [200., 200.]).unwrap();
    store.reopen().unwrap();
    assert_eq!(width(&store, 2), radius * 2.);
    assert_eq!(width(&store, 1), radius * 2.);
    store.step_history(1, false).unwrap();
    store.step_history(1, false).unwrap();
    assert_eq!(width(&store, 1), radius * 2.);
    store.step_history(1, true).unwrap();
    assert_eq!(width(&store, 1), radius * 2.);
}

#[test]
fn lasso_transforms_and_deletes_mixed_elements_in_one_command_each() {
    let scratch = tempfile::tempdir().unwrap();
    let directory = scratch.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    let outline = Style {
        line_style: LineStyle::Fixed,
        ..PEN
    };
    store
        .commit(PEN, vec![sample(20.0, 30.0, 0), sample(80.0, 30.0, 1)])
        .unwrap();
    store
        .commit_shape(1, outline, Shape::Rectangle, [[45.0, 40.0], [80.0, 65.0]])
        .unwrap();
    store
        .commit_shape(1, outline, Shape::Ellipse, [[130.0, 90.0], [190.0, 140.0]])
        .unwrap();
    assert!(
        store
            .commit_shape(1, outline, Shape::Line, [[20.0, 50.0]; 2])
            .is_err()
    );
    assert_eq!(
        store
            .commit_shape(1, outline, Shape::Line, [[20.0, 50.0], [20.0, 60.0]])
            .unwrap()
            .id,
        4
    );

    // The polygon crosses the pen and one side of the rectangle.
    let selected = store
        .select_ink(1, &[[40., 28.], [50., 28.], [50., 47.], [40., 47.]])
        .unwrap();
    assert_eq!(selected, [1, 2]);
    // A lasso wholly inside an outline does not touch it.
    assert!(
        store
            .select_ink(1, &[[55., 46.], [70., 46.], [70., 60.], [55., 60.]])
            .unwrap()
            .is_empty()
    );
    let source = fs::read(page_file(directory, 1)).unwrap();
    let original = store.render_stroke(1, 2).unwrap().paths;
    let transform = Transform {
        a: 0.0,
        b: 2.0,
        tx: 200.0,
        ty: 20.0,
    };
    assert!(
        store
            .transform_selection(
                1,
                selected.clone(),
                Transform {
                    tx: 0.0,
                    ..transform
                }
            )
            .is_err()
    );
    assert!(
        store
            .transform_selection(
                1,
                selected.clone(),
                Transform {
                    b: f64::NAN,
                    ..transform
                }
            )
            .is_err()
    );
    assert_eq!(store.render_stroke(1, 2).unwrap().paths, original);
    assert_eq!(
        store
            .transform_selection(1, selected.clone(), transform)
            .unwrap()
            .restored,
        [1, 2]
    );
    let transformed = store.render_stroke(1, 2).unwrap().paths;
    assert_eq!(transformed[0][0].x, 120.0);
    assert_eq!(transformed[0][0].y, 110.0);
    assert_eq!(transformed[0][0].radius, original[0][0].radius);
    assert_eq!(
        store
            .select_ink(1, &[[117., 123.], [122., 123.], [122., 151.], [117., 151.]])
            .unwrap(),
        [2]
    );

    let trimmed = store
        .erase_with(
            1,
            vec![[120.0, 140.0]],
            Eraser {
                width: 8.0,
                partial: true,
            },
        )
        .unwrap();
    assert_eq!(trimmed.restored, [2]);
    assert!(
        store
            .select_ink(1, &[[119., 139.], [121., 139.], [121., 141.], [119., 141.]])
            .unwrap()
            .is_empty()
    );
    assert_eq!(store.step_history(1, false).unwrap().restored, [2]);
    assert_eq!(store.render_stroke(1, 2).unwrap().paths, transformed);
    assert_eq!(store.step_history(1, false).unwrap().restored, [1, 2]);
    assert_eq!(store.render_stroke(1, 2).unwrap().paths, original);
    store.reopen().unwrap();
    assert_eq!(store.step_history(1, true).unwrap().restored, [1, 2]);
    assert_eq!(store.render_stroke(1, 2).unwrap().paths, transformed);

    let pdf = notebook::pdf::export(&store, Some(1)).unwrap();
    assert!(pdf_page_streams(&pdf)[0].contains("3.200000 w\n120.000000 110.000000 m"));
    assert_eq!(store.delete_selection(1, selected).unwrap().removed, [1, 2]);
    store.reopen().unwrap();
    assert_eq!(
        store
            .visible_strokes(1)
            .unwrap()
            .map(|stroke| stroke.id)
            .collect::<Vec<_>>(),
        [3, 4]
    );
    assert_eq!(store.step_history(1, false).unwrap().restored, [1, 2]);
    assert_eq!(store.render_stroke(1, 2).unwrap().paths, transformed);
    let saved = fs::read(page_file(directory, 1)).unwrap();
    assert!(saved.starts_with(&source));
}

#[test]
fn partial_erase_keeps_a_gap_through_history_and_restart() {
    let temporary = tempfile::tempdir().unwrap();
    let directory = temporary.path();
    let mut store = Store::create(directory, &Manifest::default()).unwrap();
    store
        .commit(PEN, vec![sample(10.0, 30.0, 0), sample(110.0, 30.0, 1)])
        .unwrap();
    let path = page_file(directory, 1);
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
    assert!(fs::read(path).unwrap().starts_with(&source));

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

#[test]
fn triangle_is_one_closed_element_after_reopening() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let style = Style {
        line_style: LineStyle::Fixed,
        ..PEN
    };
    let vertices = [[10., 90.], [50., 10.], [120., 90.]];
    for invalid in [
        vertices[..2].to_vec(),
        vec![[0., 0.], [10., 10.], [20., 20.]],
        vec![[1., 1.], [10., 10.], [-1., 20.]],
    ] {
        assert!(
            store
                .commit_shape(1, style, Shape::Triangle, invalid)
                .is_err()
        );
    }
    store
        .commit_shape(1, style, Shape::Triangle, vertices)
        .unwrap();
    drop(store);
    let store = Store::open(dir.path()).unwrap();
    let strokes = store.notebook().strokes().unwrap();
    assert_eq!(strokes.len(), 1);
    let path = strokes[0].geometry();
    assert_eq!(
        path.iter().map(|p| [p.x, p.y]).collect::<Vec<_>>(),
        [vertices[0], vertices[1], vertices[2], vertices[0]]
    );
}

#[test]
fn fountain_edges_and_pencil_grain_survive_reopening() {
    let dir = tempfile::tempdir().unwrap();
    let mut manifest = Manifest::default();
    manifest.pages[0].height = 1000.;
    let mut store = Store::create(dir.path(), &manifest).unwrap();
    for (brush, y, width, opacity, line_style) in [
        (Brush::Fountain, 40., 3.2, 1., LineStyle::Fixed),
        (Brush::Pencil, 100., 6., 0.49, LineStyle::Fixed),
        (Brush::Pencil, 160., 6., 0.49, LineStyle::Dotted),
    ] {
        let samples = (0..=100)
            .map(|i| {
                let x = f64::from(i);
                sample(20. + x, y + 14. * (x / 9.).sin(), i)
            })
            .collect();
        store
            .commit(
                Style {
                    brush,
                    width,
                    opacity,
                    line_style,
                    ..PEN
                },
                samples,
            )
            .unwrap();
    }
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let page = &pdf_page_streams(&pdf)[0];
    // The first nib tip lies 30 degrees above horizontal at radius 1.6.
    assert!(page.contains("21.386 39.200 l"));
    assert_eq!(page.matches(" SCN ").count(), 5);
    assert!(page.contains("1 J 1 j /Pattern CS"));
    assert!(page.contains(" SCN 6.000000 w"));
    assert_eq!(page.matches(" scn").count(), 5);
    let objects = String::from_utf8_lossy(&pdf);
    assert_eq!(objects.matches("/PaintType 1").count(), 5);
    assert_eq!(objects.matches("/Interpolate true /SMask ").count(), 5);
    assert_eq!(objects.matches("/Subtype /Form").count(), 0);
    assert_eq!(
        objects
            .matches("/Matrix [0.2000000000 0 0 0.2000000000 0.000000 1000.000000]")
            .count(),
        5
    );
    drop(store);
    let reopened = Store::open(dir.path()).unwrap();
    assert_eq!(notebook::pdf::export(&reopened, None).unwrap(), pdf);
}

#[test]
fn canvas_pdf_tracks_visible_transformed_content_and_preserves_grid_phase() {
    let root = tempfile::tempdir().unwrap();
    let library = notebook::library::Library::open(root.path()).unwrap();
    let book = library.create_with_layout("Map", None, true).unwrap().entry;
    let mut store = library.open_notebook(&book.id).unwrap();
    assert!(store.add_page().is_err());
    let empty = notebook::pdf::export(&store, None).unwrap();
    assert!(String::from_utf8_lossy(&empty).contains("/MediaBox [0 0 768.000 1024.000]"));
    store.change_paper(1, Paper::Grid).unwrap();
    store
        .commit(PEN, vec![sample(16_400., 16_400., 0)])
        .unwrap();
    store.move_selection(1, vec![1], [320., -320.]).unwrap();
    store.commit(PEN, vec![sample(0., 0., 0)]).unwrap();
    store.step_history(1, false).unwrap();
    let pdf = notebook::pdf::export(&store, None).unwrap();
    assert!(String::from_utf8_lossy(&pdf).contains("/MediaBox [0 0 96.000 96.000]"));
    let commands = &pdf_page_streams(&pdf)[0];
    assert!(commands.contains("1 0 0 1 -16672.000 -16032.000 cm"));
    assert!(commands.contains("32 0 m 32 96.000 l"));
    store
        .commit_text(1, [320., 320.], "Map".into(), 24., 0)
        .unwrap();
    store.move_selection(1, vec![3], [320., 0.]).unwrap();
    let mixed = notebook::pdf::export(&store, Some(1)).unwrap();
    assert!(String::from_utf8_lossy(&mixed).contains("/MediaBox [0 0 14400.000 "));
    store.delete_selection(1, vec![3]).unwrap();
    assert_eq!(notebook::pdf::export(&store, None).unwrap(), pdf);
}

#[test]
fn canvas_requires_one_full_size_page_and_plain_notebooks_keep_their_schema() {
    let root = tempfile::tempdir().unwrap();
    let mut manifest = Manifest::default();
    assert!(
        !serde_json::to_string(&manifest)
            .unwrap()
            .contains("infinite_canvas")
    );
    manifest.infinite_canvas = true;
    assert!(matches!(
        Store::create(root.path(), &manifest),
        Err(StoreError::InvalidManifest)
    ));
    manifest.pages[0].width = 32768.;
    manifest.pages[0].height = 32768.;
    manifest.layout = Some(notebook::document::PageLayout {
        original: 1,
        last_id: 2,
        history_floor: 0,
        undo_floor: 0,
        retained_template: Some((1, Paper::Grid)),
    });
    assert!(matches!(
        Store::create(root.path(), &manifest),
        Err(StoreError::InvalidManifest)
    ));
    manifest.layout = None;
    let mut second = manifest.pages[0].clone();
    second.id = 2;
    manifest.pages.push(second);
    assert!(matches!(
        Store::create(root.path(), &manifest),
        Err(StoreError::InvalidManifest)
    ));
}

#[test]
fn paper_patterns_survive_reopening_and_export_at_page_scale() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    for paper in [
        Paper::Dots,
        Paper::DenseGrid,
        Paper::Lined,
        Paper::Grid,
        Paper::Blank,
    ] {
        store.change_paper(1, paper).unwrap();
        drop(store);
        store = Store::open(dir.path()).unwrap();
        assert_eq!(store.edit_state(1).unwrap().0, paper);
        let streams = pdf_page_streams(&notebook::pdf::export(&store, None).unwrap());
        let page = &streams[0];
        assert_eq!(
            page.contains("1 J [0 32] 0 d\n16 16 m 768.000 16 l S\n16 48 m"),
            paper == Paper::Dots
        );
        assert_eq!(
            page.contains("0 32 m 768.000 32 l"),
            matches!(paper, Paper::Lined | Paper::Grid | Paper::DenseGrid)
        );
        assert_eq!(
            page.contains("32 0 m 32 1024.000 l"),
            matches!(paper, Paper::Grid | Paper::DenseGrid)
        );
        assert_eq!(
            page.contains("16 0 m 16 1024.000 l"),
            paper == Paper::DenseGrid
        );
        assert_eq!(
            page.contains("0 16 m 768.000 16 l"),
            paper == Paper::DenseGrid
        );
    }
}

#[test]
fn notebook_templates_override_legacy_papers_and_follow_page_history() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    store.add_page().unwrap();
    store.change_paper(1, Paper::Grid).unwrap();
    store.change_paper(2, Paper::Lined).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.page_papers(), [Paper::Grid, Paper::Lined]);
    // Saving the active page's existing pattern still updates other pages.
    store.set_template(2, Paper::Lined).unwrap();
    store.add_page().unwrap();
    assert_eq!(store.page_papers(), [Paper::Lined; 3]);
    store.set_template(1, Paper::Dots).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.page_papers(), [Paper::Dots; 3]);
    let pdf = notebook::pdf::export(&store, None).unwrap();
    let streams = pdf_page_streams(&pdf);
    assert_eq!(streams.len(), 3);
    assert!(streams.iter().all(|page| page.contains("[0 32] 0 d")));
    store.step_history(1, false).unwrap();
    assert_eq!(store.page_papers(), [Paper::Lined; 3]);
    store.step_history(2, false).unwrap();
    assert_eq!(
        store.page_papers(),
        [Paper::Grid, Paper::Lined, Paper::Blank]
    );
    store.step_history(1, true).unwrap();
    store.set_template(3, Paper::DenseGrid).unwrap();
    store.step_history(2, true).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.page_papers(), [Paper::DenseGrid; 3]);
}

#[test]
fn older_page_copies_reject_sequence_gaps_and_read_single_item_files() {
    let item = |id: u32, sequence| {
        serde_json::json!({
            "stroke": old_stroke(id, sequence, &[[f64::from(id) * 10., 10.]]),
            "geometry": {"transform": {"a": 1.0, "b": 0.0, "tx": 0.0, "ty": 0.0}},
        })
    };
    let first = "page-0000000002-paste-00000001.json";
    let second = "page-0000000002-paste-00000002.json";
    let dir = tempfile::tempdir().unwrap();
    write_old_notebook(
        dir.path(),
        2,
        &[(
            first,
            serde_json::json!({"paste": [item(1, 3), item(2, 5)]}),
        )],
    );
    assert!(matches!(
        Store::open(dir.path()),
        Err(StoreError::Incomplete)
    ));
    for files in [
        vec![(
            first,
            serde_json::json!({"paste": [item(1, 3), item(2, 4)]}),
        )],
        vec![
            (first, serde_json::json!({"paste": [item(1, 3)]})),
            (second, serde_json::json!({"paste": [item(2, 4)]})),
        ],
    ] {
        let dir = tempfile::tempdir().unwrap();
        write_old_notebook(dir.path(), 2, &files);
        let mut store = Store::open(dir.path()).unwrap();
        assert_eq!(store.step_history(1, false).unwrap().removed, [2]);
        assert_eq!(store.step_history(1, false).unwrap().removed, [1]);
    }
}

#[test]
fn failed_duplicate_does_not_publish_a_partial_page_or_reuse_its_id() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    store.commit(PEN, vec![sample(10., 10., 0)]).unwrap();
    for _ in 0..256 {
        store.commit(PEN, vec![sample(20., 20., 0)]).unwrap();
    }
    let blocked = page_file(dir.path(), 2);
    fs::create_dir(&blocked).unwrap();
    assert!(store.insert_page(1, true).is_err());
    fs::remove_dir(blocked).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.notebook().manifest().pages.len(), 1);
    assert_eq!(store.visible_strokes(1).unwrap().count(), 257);
    assert_eq!(store.insert_page(1, true).unwrap().id, 3);
    store.apply_template(3, Paper::Dots, true).unwrap();
    store.move_page(3, 0).unwrap();
    store.reopen().unwrap();
    let pages = pdf_page_streams(&notebook::pdf::export(&store, None).unwrap());
    assert!(pages[0].contains("[0 32] 0 d"));
    assert!(!pages[1].contains("[0 32] 0 d"));
    store.step_history(3, false).unwrap();
    assert_eq!(store.page_papers(), [Paper::Blank; 2]);
    assert_eq!(store.step_history(1, false).unwrap().removed, [257]);
    store.reopen().unwrap();
    assert_eq!(store.step_history(1, false).unwrap().removed, [256]);
    assert_eq!(store.step_history(1, true).unwrap().restored, [256]);
    assert_eq!(store.step_history(1, true).unwrap().restored, [257]);
}

#[test]
fn notebook_history_survives_reordering_reopen_and_failed_writes() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let second = store.add_page().unwrap().id;
    let third = store.add_page().unwrap().id;
    store.commit(PEN, vec![sample(10., 10., 0)]).unwrap();
    store
        .commit_on_page(second, PEN, vec![sample(20., 20., 0)])
        .unwrap();
    store.commit(PEN, vec![sample(30., 30., 0)]).unwrap();
    store.move_page(second, 0).unwrap();

    let blocked = Blocked::page(dir.path(), 1);
    assert!(store.step_history(third, false).is_err());
    assert_eq!(
        store.edit_state(third).unwrap(),
        (Paper::Blank, true, false)
    );
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);
    drop(blocked);

    let first_undo = store.step_history(third, false).unwrap();
    assert_eq!((first_undo.page_id, first_undo.removed), (Some(1), vec![2]));
    assert_eq!(
        store.step_history(third, false).unwrap().page_id,
        Some(second)
    );
    store.reopen().unwrap();
    assert_eq!(store.visible_strokes(second).unwrap().count(), 0);
    assert_eq!(store.visible_strokes(1).unwrap().count(), 1);

    let blocked = Blocked::page(dir.path(), 3);
    assert!(
        store
            .commit_on_page(third, PEN, vec![sample(40., 40., 0)])
            .is_err()
    );
    drop(blocked);
    assert_eq!(
        store.step_history(third, true).unwrap().page_id,
        Some(second)
    );
    store.reopen().unwrap();
    assert_eq!(store.step_history(third, true).unwrap().page_id, Some(1));
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);

    store.step_history(third, false).unwrap();
    store
        .commit_on_page(third, PEN, vec![sample(40., 40., 0)])
        .unwrap();
    assert!(!store.edit_state(1).unwrap().2);
    store.delete_page(third).unwrap();
    store.reopen().unwrap();
    assert!(!store.edit_state(1).unwrap().2);
}

#[test]
fn retains_legacy_page_local_history_without_inventing_cross_page_timestamps() {
    let dir = tempfile::tempdir().unwrap();
    // These records have the on-disk shape used before notebook-wide history.
    let edits = |command| serde_json::json!({"entries": [{"after_stroke": 1, "command": command}]});
    write_old_notebook(
        dir.path(),
        2,
        &[
            ("stroke-00000001.json", old_stroke(1, 0, &[[10., 10.]])),
            (
                "page-0000000002-stroke-00000001.json",
                old_stroke(1, 0, &[[20., 20.]]),
            ),
            ("page-0000000001-edits.json", edits("undo".into())),
            (
                "page-0000000002-edits.json",
                edits(serde_json::json!({"paper": "grid"})),
            ),
        ],
    );

    let mut store = Store::open(dir.path()).unwrap();
    assert_eq!(store.edit_state(2).unwrap(), (Paper::Grid, true, true));
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);
    assert_eq!(store.visible_strokes(2).unwrap().count(), 1);
    assert_eq!(store.step_history(2, true).unwrap().page_id, Some(1));
    store.reopen().unwrap();
    assert_eq!(store.step_history(2, false).unwrap().page_id, Some(1));
    assert_eq!(store.step_history(1, false).unwrap().page_id, Some(2));
    assert_eq!(store.edit_state(2).unwrap(), (Paper::Blank, true, true));
}

#[test]
fn copies_transfers_and_restores_a_full_page_of_writing() {
    let scratch = tempfile::tempdir().unwrap();
    let library = notebook::library::Library::open(scratch.path()).unwrap();
    let id = library.create("Full page").unwrap().entry.id;
    let mut store = library.open_notebook(&id).unwrap();
    // Enough samples to exceed the 4 MiB limit of a single stroke record.
    let count = 1_520;
    for index in 0..count {
        let x = 20. + f64::from(index % 40) * 17.123_456_789;
        let y = 20. + f64::from(index / 40) * 25.123_456_789;
        let samples = (0..36)
            .map(|step| Sample {
                x: x + f64::from(step) * 0.312_345_678,
                y: y + f64::from(step % 7) * 0.912_345_678,
                pressure: 0.512_345_678,
                time_ms: step * 8,
                tilt: Some(0.512_345_678),
                orientation: Some(0.312_345_678),
            })
            .collect();
        store.commit(PEN, samples).unwrap();
    }
    let ids: Vec<u32> = (1..=count).collect();
    let pasted = store.add_page().unwrap().id;
    let moved = store.add_page().unwrap().id;
    let clipboard = store.copy_selection(1, &ids).unwrap();
    let paste = store
        .paste_selection(pasted, &clipboard, [384., 512.])
        .unwrap();
    assert_eq!(paste.restored, ids);
    store
        .transfer_selection(1, moved, ids.clone(), [384., 512.])
        .unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 0);

    let path = scratch.path().join("Full.note");
    store.write_archive(&path).unwrap();
    let pdf = notebook::pdf::export(&store, None).unwrap();
    store.reopen().unwrap();
    assert_eq!(notebook::pdf::export(&store, None).unwrap(), pdf);
    drop(store);

    let restored = library.restore_backup(&path).unwrap().entry.id;
    let mut store = library.open_notebook(&restored).unwrap();
    assert_eq!(notebook::pdf::export(&store, None).unwrap(), pdf);
    store.step_history(1, false).unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), ids.len());
    assert_eq!(store.visible_strokes(moved).unwrap().count(), 0);
    assert_eq!(store.step_history(1, false).unwrap().removed, ids);
}

#[test]
fn exports_pages_in_order_when_painting_them_in_parallel() {
    let scratch = tempfile::tempdir().unwrap();
    let mut store = Store::create(scratch.path(), &Manifest::default()).unwrap();
    // Earlier pages take longer to paint, so later pages finish first.
    let pages = 12;
    for page in 1..=pages {
        if page > 1 {
            store.add_page().unwrap();
        }
        for _ in 0..(pages - page) * 20 + 1 {
            store
                .commit_on_page(page, PEN, vec![sample(20., 20., 0), sample(90., 70., 9)])
                .unwrap();
        }
    }
    let streams = pdf_page_streams(&notebook::pdf::export(&store, None).unwrap());
    let marks: Vec<_> = streams
        .iter()
        .map(|stream| stream.matches(" gs ").count() as u32)
        .collect();
    let expected: Vec<_> = (1..=pages).map(|page| (pages - page) * 20 + 1).collect();
    assert_eq!(marks, expected);
}

/// Each partial erase saves the whole remaining outline of a stroke, so a few
/// long strokes reach in seconds what an hour of revising a page does.
#[test]
fn a_long_erasing_session_never_blocks_editing_or_undo() {
    let dir = tempfile::tempdir().unwrap();
    let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
    let samples = (0..8000)
        .map(|step| {
            let t = f64::from(step) / 8000.;
            sample(20. + 700. * t, 500. + 300. * (t * 40.).sin(), step as u32)
        })
        .collect();
    store.commit(PEN, samples).unwrap();
    let eraser = Eraser {
        width: 1.,
        partial: true,
    };
    for pass in 0..40 {
        let x = 30. + f64::from(pass) * 17.;
        let change = store
            .erase_with(1, vec![[x, 100.], [x, 900.]], eraser)
            .unwrap_or_else(|error| panic!("erase {pass}: {error}"));
        assert_eq!(change.removed, [1]);
    }
    let erased = store.render_stroke(1, 1).unwrap();
    for _ in 0..40 {
        assert_eq!(store.step_history(1, false).unwrap().restored, [1]);
    }
    for _ in 0..40 {
        assert_eq!(store.step_history(1, true).unwrap().restored, [1]);
    }
    drop(store);
    let store = Store::open(dir.path()).unwrap();
    assert_eq!(store.render_stroke(1, 1).unwrap().paths, erased.paths);
}

#[test]
fn a_full_notebook_explains_its_page_limit() {
    let directory = tempfile::tempdir().unwrap();
    let mut store = Store::create(directory.path(), &Manifest::default()).unwrap();
    for _ in 1..notebook::document::MAX_PAGES {
        store.add_page().unwrap();
    }
    for result in [
        store.add_page(),
        store.insert_page(1, false),
        store.insert_page(1, true),
    ] {
        // The app matches this text to translate it.
        assert_eq!(
            result.err().unwrap().to_string(),
            "A notebook can hold up to 256 pages."
        );
    }
    store.delete_page(2).unwrap();
    store.add_page().unwrap();
}
