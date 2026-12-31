mod common;

use std::{fs, io::Cursor};

use common::{old_stroke, write_old_notebook};
use image::{DynamicImage, ImageFormat, Rgba, RgbaImage};
use notebook::{
    edit::{Eraser, Transform},
    ink::{Brush, InkError, LineStyle, Sample, Style},
    library::Library,
    media::Media,
    pdf,
    storage::StoreError,
};

const MIXED: &str = "שלום Rust 123 (מחברת)\nNotes 42 שלום";
const PEN: Style = Style {
    width: 7.0,
    rgb: 0x144cb3,
    opacity: 1.0,
    brush: Brush::Pen,
    line_style: LineStyle::Fixed,
};

fn reference_image() -> Vec<u8> {
    let image = RgbaImage::from_fn(120, 80, |x, y| match (x < 60, y < 40) {
        (true, true) => Rgba([230, 50, 45, 255]),
        (false, true) => Rgba([40, 140, 90, 128]),
        (true, false) => Rgba([40, 80, 205, 255]),
        (false, false) => Rgba([250, 210, 45, 255]),
    });
    let mut bytes = Cursor::new(Vec::new());
    DynamicImage::ImageRgba8(image)
        .write_to(&mut bytes, ImageFormat::Png)
        .unwrap();
    bytes.into_inner()
}

#[test]
fn keeps_imported_page_rasters_out_of_selection_after_reopening() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let source = support.path().join("page.png");
    fs::write(&source, reference_image()).unwrap();
    let (mut store, _) = library
        .import_document(
            "Imported",
            vec![source.to_string_lossy().into_owned().into()],
        )
        .unwrap();
    let page = store.notebook().manifest().pages[0].id;
    let original = pdf::export(&store, None).unwrap();
    let photo = store
        .commit_image(page, [200., 200.], reference_image())
        .unwrap()
        .id;
    let polygon = [[130., 150.], [275., 150.], [275., 250.], [130., 250.]];

    store.reopen().unwrap();
    assert!(store.render_stroke(page, 1).unwrap().fixed_media);
    assert!(!store.render_stroke(page, photo).unwrap().fixed_media);
    assert_eq!(store.select_ink(page, &polygon).unwrap(), [photo]);
    assert!(matches!(
        store.transform_selection(
            page,
            vec![1, photo],
            Transform {
                a: 0.5,
                b: 0.,
                tx: 10.,
                ty: 20.,
            }
        ),
        Err(StoreError::InvalidEdit)
    ));
    assert!(matches!(
        store.copy_selection(page, &[1]),
        Err(StoreError::InvalidEdit)
    ));
    assert!(matches!(
        store.delete_selection(page, vec![1]),
        Err(StoreError::InvalidEdit)
    ));
    store.move_selection(page, vec![photo], [10., 20.]).unwrap();
    assert_eq!(store.stroke_offset(page, photo).unwrap(), [10., 20.]);
    let duplicate = store.insert_page(page, true).unwrap().id;
    store.reopen().unwrap();
    assert!(store.render_stroke(duplicate, 1).unwrap().fixed_media);
    assert_eq!(store.step_history(page, false).unwrap().removed, [photo]);
    assert_eq!(store.visible_strokes(duplicate).unwrap().count(), 1);
    assert_eq!(
        store.step_history(duplicate, false).unwrap().page_id,
        Some(page)
    );
    store.delete_page(duplicate).unwrap();
    store.clear_page(page).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original);
}

#[test]
fn keeps_media_order_and_history_through_pdf_reopen_and_backup() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("RN-202 reference").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let second = store.add_page().unwrap().id;
    let sample = |x, time_ms| Sample {
        x,
        y: 140.0,
        pressure: 1.0,
        time_ms,
        tilt: None,
        orientation: None,
    };
    store
        .commit(PEN, vec![sample(80.0, 0), sample(290.0, 1)])
        .unwrap();
    let image = store
        .commit_image(1, [160.0, 140.0], reference_image())
        .unwrap();
    let text = store
        .commit_text(1, [100.0, 200.0], MIXED.into(), 30.0, 0x27304a)
        .unwrap();
    let last = store
        .commit(PEN, vec![sample(180.0, 0), sample(235.0, 1)])
        .unwrap();
    assert_eq!([image.id, text.id, last.id], [2, 3, 4]);
    store
        .commit_text(second, [100.0, 100.0], "Second page 42".into(), 24.0, 0)
        .unwrap();
    let contains_image = [
        [120.0, 120.0],
        [155.0, 120.0],
        [155.0, 175.0],
        [120.0, 175.0],
    ];
    assert_eq!(store.select_ink(1, &contains_image).unwrap(), vec![1, 2]);
    store
        .erase_with(
            1,
            vec![[130.0, 125.0]],
            Eraser {
                width: 8.0,
                partial: true,
            },
        )
        .unwrap();
    assert!(store.render_stroke(1, image.id).unwrap().media.is_some());
    store
        .move_selection(1, vec![image.id, text.id], [20.0, 0.0])
        .unwrap();
    store.step_history(1, false).unwrap();
    assert_eq!(store.stroke_offset(1, image.id).unwrap(), [0.0, 0.0]);
    store.step_history(1, true).unwrap();

    let before = store.notebook().strokes().unwrap().to_vec();
    let all = pdf::export(&store, None).unwrap();
    let current = pdf::export(&store, Some(1)).unwrap();
    let pdf_text = String::from_utf8_lossy(&all);
    assert!(pdf_text.contains("/Subtype /Image"));
    assert!(pdf_text.contains("/SMask"));
    assert!(pdf_text.contains("/ToUnicode"));
    assert!(pdf_text.contains("/CIDToGIDMap"));
    assert!(pdf_text.contains("/Count 2"));
    assert!(String::from_utf8_lossy(&current).contains("/Count 1"));

    store.reopen().unwrap();
    assert_eq!(store.notebook().strokes().unwrap(), before);
    assert_eq!(store.stroke_offset(1, text.id).unwrap(), [20.0, 0.0]);
    assert!(
        matches!(&store.notebook().strokes().unwrap()[2].media, Some(Media::Text { text, .. }) if text == MIXED)
    );
    assert_eq!(pdf::export(&store, None).unwrap(), all);
    drop(store);

    let archive = support.path().join("mixed.rustnote");
    library.export_backup(&entry.id, &archive).unwrap();
    let restored = library.restore_backup(&archive).unwrap().entry;
    let mut copy = library.open_notebook(&restored.id).unwrap();
    assert_eq!(copy.notebook().strokes().unwrap(), before);
    assert_eq!(copy.stroke_offset(1, image.id).unwrap(), [20.0, 0.0]);
    for partial in [false, true] {
        // Sweep through the moved photo and text and cross the first ink stroke.
        let change = copy
            .erase_with(
                1,
                vec![[160.0, 125.0], [160.0, 245.0]],
                Eraser {
                    width: 8.0,
                    partial,
                },
            )
            .unwrap();
        assert_eq!(change.removed, [1]);
        assert_eq!(
            copy.visible_strokes(1)
                .unwrap()
                .filter(|mark| mark.media.is_some())
                .map(|mark| mark.id)
                .collect::<Vec<_>>(),
            [image.id, text.id]
        );
        copy.step_history(1, false).unwrap();
        assert_eq!(pdf::export(&copy, None).unwrap(), all);
    }

    copy.delete_selection(1, vec![image.id, text.id]).unwrap();
    copy.reopen().unwrap();
    assert_eq!(
        copy.visible_strokes(1)
            .unwrap()
            .map(|mark| mark.id)
            .collect::<Vec<_>>(),
        [1, 4]
    );
    copy.step_history(1, false).unwrap();
    assert_eq!(pdf::export(&copy, None).unwrap(), all);

    if let Some(directory) = std::env::var_os("RN202_PDF_DIR") {
        let directory = std::path::PathBuf::from(directory);
        fs::write(directory.join("notebook.pdf"), all).unwrap();
        fs::write(directory.join("page.pdf"), current).unwrap();
    }
}

#[test]
fn pastes_transformed_media_at_page_edges_and_restores_it_from_backup() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("Media clipboard").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let second = store.add_page().unwrap().id;
    let photo = store
        .commit_image(1, [160.0, 140.0], reference_image())
        .unwrap();
    let text = store
        .commit_text(1, [180.0, 220.0], MIXED.into(), 30.0, 0x27304a)
        .unwrap();
    store
        .move_selection(1, vec![photo.id, text.id], [20.0, 10.0])
        .unwrap();

    let clipboard = store.copy_selection(1, &[photo.id, text.id]).unwrap();
    store
        .paste_selection(second, &clipboard, [0.0, 0.0])
        .unwrap();
    let pasted = store
        .visible_strokes(second)
        .unwrap()
        .map(|mark| store.render_stroke(second, mark.id).unwrap())
        .collect::<Vec<_>>();
    assert_eq!(
        pasted.iter().map(|mark| mark.id).collect::<Vec<_>>(),
        [1, 2]
    );
    let (photo, transform) = pasted[0].media.as_ref().unwrap();
    assert!(matches!(photo, Media::Image { .. }));
    let bounds = photo.bounds();
    assert_eq!([transform.a, transform.b], [1.0, 0.0]);
    assert_eq!(
        [bounds.x + transform.tx, bounds.y + transform.ty],
        [0.0, 0.0]
    );
    assert!(matches!(pasted[1].media, Some((Media::Text { ref text, .. }, _)) if text == MIXED));
    store.step_history(second, false).unwrap();
    assert_eq!(store.visible_strokes(second).unwrap().count(), 0);
    store.step_history(second, true).unwrap();
    drop(store);

    let archive = support.path().join("clipboard.rustnote");
    library.export_backup(&entry.id, &archive).unwrap();
    let restored = library.restore_backup(&archive).unwrap().entry;
    let copy = library.open_notebook(&restored.id).unwrap();
    for mark in pasted {
        assert_eq!(
            copy.render_stroke(second, mark.id).unwrap().media,
            mark.media
        );
    }
}

#[test]
fn validates_payloads_before_publishing_and_wraps_long_words() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("Validation").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    assert!(matches!(
        store.commit_image(1, [50.0, 50.0], b"not an image".to_vec()),
        Err(StoreError::Ink(InkError::Image))
    ));
    assert!(matches!(
        store.commit_text(1, [0.0, 0.0], " ".into(), 24.0, 0),
        Err(StoreError::Ink(InkError::Text))
    ));
    assert!(store.notebook().strokes().unwrap().is_empty());
    let text = "שָׁלוֹם".repeat(35);
    store.commit_text(1, [750.0, 980.0], text, 22.0, 0).unwrap();
    let Some(Media::Text { bounds, .. }) = &store.notebook().strokes().unwrap()[0].media else {
        panic!("expected text")
    };
    assert!(bounds.height > 44.0);
    assert!(bounds.x + bounds.width <= 768.0);
    assert!(bounds.y + bounds.height <= 1024.0);
    let before = store.notebook().strokes().unwrap().to_vec();
    store.reopen().unwrap();
    assert_eq!(store.notebook().strokes().unwrap(), before);
}

#[test]
fn page_jpeg_encodes_opaque_pixels_and_rejects_bad_dimensions() {
    use notebook::media::encode_page_jpeg;
    let bytes = encode_page_jpeg(12, 8, [40, 150, 72, 255].repeat(96)).unwrap();
    let image = image::load_from_memory_with_format(&bytes, ImageFormat::Jpeg)
        .unwrap()
        .to_rgb8();
    assert_eq!(image.dimensions(), (12, 8));
    for pixel in image.pixels() {
        assert!(
            pixel[0].abs_diff(40) < 4 && pixel[1].abs_diff(150) < 4 && pixel[2].abs_diff(72) < 4
        );
    }
    assert!(encode_page_jpeg(2, 1, vec![0; 4]).is_err());
    assert!(encode_page_jpeg(0, 1, vec![]).is_err());
    assert!(encode_page_jpeg(u32::MAX, u32::MAX, vec![]).is_err());
}

#[test]
fn import_is_atomic_and_selected_archives_follow_notebook_order() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("Import").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let png = support.path().join("page.png");
    fs::write(&png, reference_image()).unwrap();
    let path = png.to_str().unwrap().to_owned();
    let bad = support.path().join("broken.png");
    fs::write(&bad, b"broken").unwrap();
    let original = pdf::export(&store, None).unwrap();
    assert!(
        store
            .import_pages(vec![
                path.clone().into(),
                bad.to_string_lossy().into_owned().into()
            ])
            .is_err()
    );
    drop(store);
    let mut store = library.open_notebook(&entry.id).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original);
    store
        .import_pages(vec![path.clone().into(), path.clone().into(), path.into()])
        .unwrap();
    let ids: Vec<_> = store
        .notebook()
        .manifest()
        .pages
        .iter()
        .map(|p| p.id)
        .collect();
    assert_eq!(ids.len(), 4);
    store
        .commit_text(ids[3], [80., 90.], "Annotation".into(), 20., 0)
        .unwrap();
    let archive = support.path().join("selection.rustnote");
    let selected = [ids[3], ids[1]];
    assert!(store.write_pages(&archive, &[ids[1], ids[1]]).is_err());
    assert!(pdf::export_pages(&store, &[ids[1], 999]).is_err());
    store.write_pages(&archive, &selected).unwrap();
    let restored = library.restore_backup(&archive).unwrap().entry;
    let copy = library.open_notebook(&restored.id).unwrap();
    assert_eq!(
        copy.notebook()
            .manifest()
            .pages
            .iter()
            .map(|p| p.id)
            .collect::<Vec<_>>(),
        [ids[1], ids[3]]
    );
    assert_eq!(
        pdf::export(&copy, None).unwrap(),
        pdf::export_pages(&store, &selected).unwrap()
    );
}

#[test]
fn external_document_creates_only_complete_notebooks_without_a_leading_blank() {
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let page = root.path().join("image.png");
    fs::write(&page, reference_image()).unwrap();
    let path = page.to_str().unwrap().to_owned();
    assert!(
        library
            .import_document("Broken", vec![path.clone().into(), String::new().into()])
            .is_err()
    );
    assert!(library.list().unwrap().is_empty());
    let (store, _) = library
        .import_document("Slides", vec![path.clone().into(), path.into()])
        .unwrap();
    let first = store.notebook().manifest().pages[0].id;
    let stroke = store.visible_strokes(first).unwrap().next().unwrap();
    assert!(matches!(&stroke.media, Some(Media::Image { png, .. }) if png == &reference_image()));
    let id = store.notebook().manifest().notebook_id.clone();
    assert!(matches!(library.open_notebook(&id), Err(StoreError::Busy)));
    let expected = pdf::export(&store, None).unwrap();
    drop(store);
    let store = library.open_notebook(&id).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), expected);
    let manifest = store.notebook().manifest();
    assert_eq!(manifest.title, "Slides");
    assert_eq!(manifest.pages.len(), 2);
    for page in &manifest.pages {
        assert_eq!(store.visible_strokes(page.id).unwrap().count(), 1);
    }
}

#[test]
fn page_with_valid_dimensions_but_truncated_pixels_is_not_published() {
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let png = reference_image();
    let path = root.path().join("partial.png");
    fs::write(&path, &png[..png.len() / 2]).unwrap();
    assert!(
        library
            .import_document("Broken", vec![path.to_string_lossy().into_owned().into()])
            .is_err()
    );
    assert!(library.list().unwrap().is_empty());
}

#[test]
fn cover_uses_effective_paper_and_distinguishes_a_page_sized_photo_from_its_source() {
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let png = root.path().join("small.png");
    fs::write(&png, reference_image()).unwrap();
    let staged = |width| notebook::media::StagedPage {
        path: png.to_string_lossy().into_owned(),
        points: Some([width, 80.]),
    };
    for width in [0., f64::NAN, 32769.] {
        assert!(
            library
                .import_document("Invalid", vec![staged(120.), staged(width)])
                .is_err()
        );
    }
    assert!(library.list().unwrap().is_empty());
    let (mut store, _) = library
        .import_document("Small", vec![staged(120.), staged(120.)])
        .unwrap();
    let manifest = store.notebook().manifest();
    let id = manifest.notebook_id.clone();
    let first = manifest.pages[0].id;
    let second = manifest.pages[1].id;
    store
        .commit_image(first, [60., 40.], reference_image())
        .unwrap();
    store
        .set_template(second, notebook::edit::Paper::Grid)
        .unwrap();
    drop(store);

    let (page, marks, paper) = library.thumbnail(&id).unwrap();
    assert_eq!((page.width, page.height), (120., 80.));
    assert_eq!(paper, notebook::edit::Paper::Grid);
    assert_eq!(marks.len(), 2);
    assert!(marks[0].fixed_media);
    assert!(!marks[1].fixed_media);

    let mut store = library.open_notebook(&id).unwrap();
    store.step_history(second, false).unwrap();
    assert_eq!(
        library.thumbnail(&id).unwrap().2,
        notebook::edit::Paper::Blank
    );
    store.step_history(second, true).unwrap();
    assert_eq!(
        library.thumbnail(&id).unwrap().2,
        notebook::edit::Paper::Grid
    );
}

#[test]
fn cover_defers_png_pixel_decoding_but_open_rejects_truncated_image() {
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let directory = root.path().join("notebooks-v1/first-notebook");
    let mut image = old_stroke(1, 0, &[]);
    let encoded = base64(&reference_image());
    image["media"] = serde_json::json!({"image": {
        "bounds": {"x": 0.0, "y": 0.0, "width": 40.0, "height": 30.0},
        "png": encoded[..encoded.len() / 8 * 4],
    }});
    write_old_notebook(&directory, 1, &[("stroke-00000001.json", image)]);
    let id = "first-notebook";

    assert_eq!(library.thumbnail(id).unwrap().1.len(), 1);
    assert!(library.open_notebook(id).is_err());
}

#[test]
fn restores_previously_undone_pdf_sources_and_keeps_them_out_of_history() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let source = support.path().join("page.png");
    // A one-pixel graph line at the full document raster limit.
    RgbaImage::from_fn(1920, 1080, |x, y| {
        if x == y {
            Rgba([20, 50, 180, 255])
        } else {
            Rgba([255; 4])
        }
    })
    .save(&source)
    .unwrap();
    let page = || notebook::media::StagedPage {
        path: source.to_string_lossy().into_owned(),
        points: None,
    };
    let (store, _) = library
        .import_document("Imported", vec![page(), page()])
        .unwrap();
    let manifest = store.notebook().manifest();
    let id = manifest.notebook_id.clone();
    let first = manifest.pages[0].id;
    let second = manifest.pages[1].id;
    let original_pdf = pdf::export(&store, None).unwrap();
    drop(store);

    // A page-local Undo could previously hide the imported image.
    let directory = support.path().join("notebooks-v1").join(&id);
    fs::write(
        directory.join(format!("page-{second:010}-edits.json")),
        r#"{"entries":[{"after_stroke":1,"command":"undo"}]}"#,
    )
    .unwrap();
    assert_eq!(library.thumbnail(&id).unwrap().1.len(), 1);
    let mut store = library.open_notebook(&id).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original_pdf);
    assert_eq!(
        store.edit_state(second).unwrap(),
        (notebook::edit::Paper::Blank, false, false)
    );

    store
        .commit_image(second, [150., 200.], reference_image())
        .unwrap();
    let undo = store.step_history(first, false).unwrap();
    assert_eq!((undo.page_id, undo.removed), (Some(second), vec![2]));
    assert_eq!(store.step_history(first, false).unwrap().page_id, None);
    store.reopen().unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original_pdf);

    let path = support.path().join("fixed.rustnote");
    store.write_archive(&path).unwrap();
    let entry = library.restore_backup(&path).unwrap().entry;
    let mut restored = library.open_notebook(&entry.id).unwrap();
    assert_eq!(pdf::export(&restored, None).unwrap(), original_pdf);
    assert_eq!(restored.step_history(first, true).unwrap().restored, [2]);
    assert_eq!(restored.visible_strokes(second).unwrap().count(), 2);
}

#[test]
fn transfers_mixed_annotations_between_different_pdf_pages_as_one_edit() {
    use notebook::{
        ink::Shape,
        media::{StagedPage, TextFormat},
    };

    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let raster = support.path().join("page.png");
    fs::write(&raster, reference_image()).unwrap();
    let (mut store, _) = library
        .import_document(
            "Move annotations",
            [[600., 800.], [420., 500.], [20., 20.]]
                .into_iter()
                .map(|points| StagedPage {
                    path: raster.to_string_lossy().into_owned(),
                    points: Some(points),
                })
                .collect(),
        )
        .unwrap();
    let pages: Vec<_> = store
        .notebook()
        .manifest()
        .pages
        .iter()
        .map(|p| p.id)
        .collect();
    let [source, destination, tiny] = pages.try_into().unwrap();
    let blank_destination = pdf::export(&store, Some(destination)).unwrap();
    let blank_source = pdf::export(&store, Some(source)).unwrap();
    store
        .commit_on_page(
            source,
            PEN,
            vec![
                Sample {
                    x: 350.,
                    y: 650.,
                    pressure: 1.,
                    time_ms: 0,
                    tilt: None,
                    orientation: None,
                },
                Sample {
                    x: 510.,
                    y: 665.,
                    pressure: 1.,
                    time_ms: 10,
                    tilt: None,
                    orientation: None,
                },
            ],
        )
        .unwrap();
    store
        .commit_shape(source, PEN, Shape::Rectangle, [[380., 610.], [430., 640.]])
        .unwrap();
    store
        .commit_formatted_text(
            source,
            [365., 710.],
            MIXED.into(),
            17.,
            0x27304a,
            TextFormat {
                bold: true,
                underline: true,
                ..Default::default()
            },
        )
        .unwrap();
    store
        .commit_image(source, [430., 465.], reference_image())
        .unwrap();
    let original = pdf::export(&store, None).unwrap();
    let ids = vec![2, 3, 4, 5];
    assert!(matches!(
        store.transfer_selection(source, destination, vec![1, 2], [200., 300.]),
        Err(StoreError::InvalidEdit)
    ));
    assert!(matches!(
        store.transfer_selection(source, tiny, ids.clone(), [10., 10.]),
        Err(StoreError::InvalidEdit)
    ));
    assert_eq!(pdf::export(&store, None).unwrap(), original);

    let moved = store
        .transfer_selection(source, destination, vec![5, 3, 4, 2], [200., 300.])
        .unwrap();
    assert_eq!(moved.restored, ids);
    assert_eq!(moved.other_page.unwrap().removed, ids);
    assert_eq!(blank_source, pdf::export(&store, Some(source)).unwrap());
    assert_ne!(
        blank_destination,
        pdf::export(&store, Some(destination)).unwrap()
    );
    assert!(store.render_stroke(destination, 1).unwrap().fixed_media);
    let translated = store.stroke_offset(destination, 2).unwrap();
    assert!(translated[0] < 0. && translated[1] < 0.);
    for id in ids {
        assert_eq!(store.stroke_offset(destination, id).unwrap(), translated);
    }
    let exported = pdf::export(&store, None).unwrap();

    store.reopen().unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), exported);
    store.step_history(tiny, false).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original);
    store.step_history(tiny, true).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), exported);

    let archive = support.path().join("moved.rustnote");
    store.write_archive(&archive).unwrap();
    let restored = library.restore_backup(&archive).unwrap();
    let mut restored = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(pdf::export(&restored, None).unwrap(), exported);
    restored.step_history(destination, false).unwrap();
    assert_eq!(pdf::export(&restored, None).unwrap(), original);
    restored.step_history(source, true).unwrap();
    assert_eq!(pdf::export(&restored, None).unwrap(), exported);
}

#[test]
fn reshape_persists_through_history_transform_pdf_and_backup() {
    use notebook::ink::Shape;
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("RN-254").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    store
        .commit_shape(
            1,
            PEN,
            Shape::Triangle,
            [[50., 100.], [100., 40.], [150., 100.]],
        )
        .unwrap();
    let original = pdf::export(&store, None).unwrap();
    let triangle = vec![[50., 100.], [110., 25.], [150., 100.], [50., 100.]];
    assert!(store.reshape(1, 1, vec![[0., 0.]; 4]).is_err());
    assert!(store.reshape(1, 1, vec![[f64::NAN, 0.]; 4]).is_err());
    assert!(store.reshape(1, 1, vec![[100., 50.]; 2]).is_err());
    store.reshape(1, 1, triangle.clone()).unwrap();
    let edited = pdf::export(&store, None).unwrap();
    assert_ne!(original, edited);
    store.step_history(1, false).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), original);
    store.step_history(1, true).unwrap();
    let transform = Transform {
        a: 0.,
        b: 1.5,
        tx: 300.,
        ty: 10.,
    };
    store.transform_selection(1, vec![1], transform).unwrap();
    let outline = |store: &notebook::storage::Store, id| {
        store
            .editable_outline(1, id)
            .unwrap()
            .unwrap()
            .0
            .into_iter()
            .map(|p| [p.x, p.y])
            .collect::<Vec<_>>()
    };
    let mut rotated = outline(&store, 1);
    // Pull the tip beyond the original local origin after rotation.
    rotated[1] = [330., 170.];
    store.reshape(1, 1, rotated.clone()).unwrap();
    assert_eq!(outline(&store, 1), rotated);
    for style in [LineStyle::Dashed, LineStyle::Dotted] {
        let id = store
            .commit(
                Style {
                    line_style: style,
                    ..PEN
                },
                vec![100., 200.]
                    .into_iter()
                    .map(|x| Sample {
                        x,
                        y: 200.,
                        pressure: 1.,
                        time_ms: 0,
                        tilt: None,
                        orientation: None,
                    })
                    .collect(),
            )
            .unwrap()
            .id;
        let mut line = outline(&store, id);
        line[1] = [400., 250.];
        store.reshape(1, id, line.clone()).unwrap();
        assert!(store.render_stroke(1, id).unwrap().paths.len() > 5);
        assert_eq!(outline(&store, id), line);
    }
    let pdf = pdf::export(&store, None).unwrap();
    store.reopen().unwrap();
    assert_eq!(outline(&store, 1), rotated);
    assert_eq!(pdf::export(&store, None).unwrap(), pdf);
    let path = support.path().join("edited.rustnote");
    store.write_archive(&path).unwrap();
    let restored = library.restore_backup(&path).unwrap().entry;
    let mut copy = library.open_notebook(&restored.id).unwrap();
    assert_eq!(pdf::export(&copy, None).unwrap(), pdf);
    assert_eq!(outline(&copy, 3)[1], [400., 250.]);
    copy.step_history(1, false).unwrap();
    assert_eq!(outline(&copy, 3)[1], [200., 200.]);
    copy.step_history(1, true).unwrap();
    assert_eq!(outline(&copy, 3)[1], [400., 250.]);
}

#[test]
fn auto_ink_survives_history_transfer_and_backup() {
    use notebook::ink::AUTO_INK;
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let entry = library.create("Auto Ink").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let second = store.add_page().unwrap().id;
    let point = |x, time_ms| Sample {
        x,
        y: 120.,
        pressure: 1.,
        time_ms,
        tilt: None,
        orientation: None,
    };
    store
        .commit(
            Style {
                rgb: AUTO_INK,
                ..PEN
            },
            vec![point(100., 0), point(150., 1)],
        )
        .unwrap();
    store
        .commit_text(1, [100., 200.], "Auto".into(), 20., AUTO_INK)
        .unwrap();
    let clip = store.copy_selection(1, &[1, 2]).unwrap();
    store.paste_selection(second, &clip, [160., 200.]).unwrap();
    store
        .transfer_selection(1, second, vec![1, 2], [320., 300.])
        .unwrap();
    store.step_history(second, false).unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);
    store.step_history(second, true).unwrap();
    store.reopen().unwrap();
    let pdf = pdf::export(&store, None).unwrap();
    drop(store);
    let archive = support.path().join("auto.rustnote");
    library.export_backup(&entry.id, &archive).unwrap();
    let restored = library.restore_backup(&archive).unwrap().entry;
    let copy = library.open_notebook(&restored.id).unwrap();
    assert_eq!(
        copy.visible_strokes(second)
            .unwrap()
            .map(|s| s.style.rgb)
            .collect::<Vec<_>>(),
        [AUTO_INK; 4]
    );
    assert_eq!(pdf::export(&copy, None).unwrap(), pdf);
}

#[test]
fn edit_text_restores_content_color_and_format_in_one_step() {
    use notebook::{ink::AUTO_INK, media::TextFormat};
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let entry = library.create("Inline").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let id = store
        .commit_text(1, [80., 100.], "Old".into(), 19., 0x123456)
        .unwrap()
        .id;
    store.move_selection(1, vec![id], [8., 12.]).unwrap();
    let original = pdf::export(&store, None).unwrap();
    let format = TextFormat {
        alignment: 2,
        bold: true,
        italic: true,
        underline: true,
        spacing: 15,
    };
    assert!(
        store
            .edit_text(1, id, String::new(), 24., AUTO_INK, format)
            .is_err()
    );
    assert_eq!(pdf::export(&store, None).unwrap(), original);
    let change = store
        .edit_text(1, id, MIXED.into(), 24., AUTO_INK, format)
        .unwrap();
    assert_eq!(change.removed, [id]);
    let new = change.restored[0];
    assert!(
        store
            .edit_text(1, id, "stale".into(), 24., 0, format)
            .is_err()
    );
    assert_eq!(store.stroke_offset(1, new).unwrap(), [8., 12.]);
    let updated = pdf::export(&store, None).unwrap();
    assert_ne!(updated, original);
    store.reopen().unwrap();
    let undo = store.step_history(1, false).unwrap();
    assert_eq!(undo.removed, [new]);
    assert_eq!(undo.restored, [id]);
    assert_eq!(pdf::export(&store, None).unwrap(), original);
    store.step_history(1, true).unwrap();
    assert_eq!(pdf::export(&store, None).unwrap(), updated);
    drop(store);
    let archive = root.path().join("edit.rustnote");
    library.export_backup(&entry.id, &archive).unwrap();
    let restored = library.restore_backup(&archive).unwrap().entry;
    let mut store = library.open_notebook(&restored.id).unwrap();
    let marks = store.visible_strokes(1).unwrap().collect::<Vec<_>>();
    assert_eq!(marks.len(), 1);
    assert_eq!(marks[0].style.rgb, AUTO_INK);
    assert!(
        matches!(&marks[0].media,Some(Media::Text {text, size, format:f,..}) if text==MIXED && *size==24. && *f==format)
    );
    let clip = store.copy_selection(1, &[new]).unwrap();
    store.paste_selection(1, &clip, [300., 400.]).unwrap();
    store.reopen().unwrap();
    assert_eq!(store.visible_strokes(1).unwrap().count(), 2);
}

#[test]
fn resize_text_box_keeps_type_and_reflows_through_history_and_backup() {
    use notebook::media::{Bounds, TextFormat, TextOptions};
    let root = tempfile::tempdir().unwrap();
    let library = Library::open(root.path()).unwrap();
    let entry = library.create("Resize text").unwrap().entry;
    let mut store = library.open_notebook(&entry.id).unwrap();
    let wide = Bounds {
        x: 100.,
        y: 120.,
        width: 530.,
        height: 150.,
    };
    let format = TextFormat {
        bold: true,
        ..Default::default()
    };
    let options = |bounds| TextOptions {
        frame: Some(bounds),
        format,
    };
    let text = "Lecture notes 123 שלום Rust";
    let id = store
        .commit_formatted_text(1, [100., 120.], text.into(), 24., 0x3364c2, options(wide))
        .unwrap()
        .id;
    let narrow = Bounds {
        x: 120.,
        y: 80.,
        width: 145.,
        height: 10.,
    };
    let edit = store
        .edit_text(1, id, text.into(), 24., 0x3364c2, options(narrow))
        .unwrap();
    let new = edit.restored[0];
    let check = |store: &notebook::storage::Store| {
        let mark = store.visible_strokes(1).unwrap().next().unwrap();
        let Some(Media::Text {
            bounds,
            size,
            manual_box: true,
            format: style,
            ..
        }) = &mark.media
        else {
            panic!("missing text box")
        };
        assert_eq!(*size, 24.);
        assert_eq!(*style, format);
        assert_eq!((bounds.x, bounds.y, bounds.width), (120., 80., 145.));
        assert!(bounds.height > 48.);
    };
    store.reopen().unwrap();
    check(&store);
    let updated = pdf::export(&store, None).unwrap();
    store.step_history(1, false).unwrap();
    assert_eq!(
        store
            .visible_strokes(1)
            .unwrap()
            .next()
            .unwrap()
            .media
            .as_ref()
            .unwrap()
            .bounds(),
        wide
    );
    store.step_history(1, true).unwrap();
    let invalid = Bounds {
        width: f64::NAN,
        ..narrow
    };
    assert!(
        store
            .edit_text(1, new, text.into(), 24., 0x3364c2, options(invalid))
            .is_err()
    );
    check(&store);
    drop(store);
    let backup = root.path().join("resize.rustnote");
    library.export_backup(&entry.id, &backup).unwrap();
    let restored = library.restore_backup(&backup).unwrap().entry;
    let copy = library.open_notebook(&restored.id).unwrap();
    check(&copy);
    assert_eq!(pdf::export(&copy, None).unwrap(), updated);
}

#[test]
fn draft_shows_paper_ink_text_and_images_after_each_edit() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let id = library.create("Draft").unwrap().entry.id;
    let mut store = library.open_notebook(&id).unwrap();
    let page = store.notebook().manifest().pages[0].id;
    let (width, height) = {
        let page = &store.notebook().manifest().pages[0];
        (page.width, page.height)
    };
    let paint = |store: &notebook::storage::Store| {
        notebook::draft::paint(&store.peek_page(page).unwrap(), 256).unwrap()
    };
    let at = |draft: &notebook::draft::Draft, x: f64, y: f64| {
        let scale = 256. / width.max(height);
        let index = ((y * scale) as u32 * draft.width + (x * scale) as u32) as usize * 4;
        <[u8; 4]>::try_from(&draft.rgba[index..index + 4]).unwrap()
    };
    let blank = paint(&store);
    assert_eq!(blank.width.max(blank.height), 256);
    assert_eq!(blank.rgba.len(), (blank.width * blank.height * 4) as usize);

    let line = |y: f64| -> Vec<_> {
        [100., 200., 300.]
            .map(|x| Sample {
                x,
                y,
                pressure: 0.5,
                time_ms: (x - 100.) as _,
                tilt: None,
                orientation: None,
            })
            .into()
    };
    let wide = Style { width: 24., ..PEN };
    store.commit_on_page(page, wide, line(500.)).unwrap();
    // A highlight added later stays behind the pen.
    let marker = Style {
        width: 60.,
        rgb: 0xffe000,
        opacity: 0.4,
        brush: Brush::Highlighter,
        ..PEN
    };
    store.commit_on_page(page, marker, line(500.)).unwrap();
    store
        .commit_text(page, [40., 700.], "MMMM".into(), 60., 0xc0392b)
        .unwrap();
    store
        .commit_image(page, [500., 200.], reference_image())
        .unwrap();
    let draft = paint(&store);
    assert_eq!(at(&draft, 200., 500.), [0x14, 0x4c, 0xb3, 255]);
    let [red, _, blue, _] = at(&draft, 200., 522.);
    assert!(red > 240 && blue < 200);
    let text = (0..60).flat_map(|y| (0..200).map(move |x| (x, y)));
    assert!(text.clone().any(|(x, y)| {
        let [r, g, ..] = at(&draft, 40. + f64::from(x), 700. + f64::from(y));
        r > 170 && g < 120
    }));
    let image = store
        .visible_strokes(page)
        .unwrap()
        .find_map(|s| Some(s.media.as_ref()?.bounds()).filter(|b| b.y < 600.))
        .unwrap();
    let corner = at(
        &draft,
        image.x + image.width / 4.,
        image.y + image.height / 4.,
    );
    assert_eq!(corner, [230, 50, 45, 255]);
    assert!(draft.rgba.iter().skip(3).step_by(4).all(|&a| a == 255));

    // A page read back from storage paints the same picture.
    store.reopen().unwrap();
    assert_eq!(paint(&store).rgba, draft.rgba);
    for _ in 0..4 {
        store.step_history(page, false).unwrap();
    }
    assert_eq!(paint(&store).rgba, blank.rgba);
}

fn base64(bytes: &[u8]) -> String {
    use base64::{Engine, engine::general_purpose::STANDARD};
    STANDARD.encode(bytes)
}
