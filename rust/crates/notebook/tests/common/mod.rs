#![allow(dead_code)]

use std::{
    fmt::Write,
    fs,
    path::{Path, PathBuf},
};

use notebook::storage::Store;
use serde_json::json;

/// One line per page describing everything a reader sees. Coordinates are
/// rounded so the value does not depend on the platform's math library.
pub fn fingerprint(store: &Store) -> String {
    let pages = store.notebook().manifest().pages.clone();
    let mut lines = String::new();
    for page in pages {
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        let mut add = |value: i64| {
            for byte in value.to_le_bytes() {
                hash = (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3);
            }
        };
        let round = |value: f64| (value * 1e4).round() as i64;
        let mut ids = Vec::new();
        for stroke in store.visible_strokes(page.id).unwrap() {
            ids.push(stroke.id);
        }
        for &id in &ids {
            let ink = store.render_stroke(page.id, id).unwrap();
            add(i64::from(ink.style.rgb));
            add(round(ink.style.width));
            for path in &ink.paths {
                add(path.len() as i64);
                for point in path {
                    add(round(point.x));
                    add(round(point.y));
                    add(round(point.radius));
                }
            }
            if let Some((media, transform)) = &ink.media {
                for value in [transform.a, transform.b, transform.tx, transform.ty] {
                    add(round(value));
                }
                for byte in serde_json::to_vec(media).unwrap() {
                    add(i64::from(byte));
                }
            }
        }
        let (paper, _, _) = store.edit_state(page.id).unwrap();
        writeln!(
            lines,
            "page {} {paper:?} {} strokes {hash:016x}",
            page.id,
            ids.len()
        )
        .unwrap();
    }
    lines
}

/// The current state, then up to `limit` undos, then the matching redos.
pub fn walk(store: &mut Store, limit: usize) -> Vec<String> {
    let page = store.notebook().manifest().pages[0].id;
    let mut states = vec![fingerprint(store)];
    for redo in [false, true] {
        for _ in 0..limit {
            let (_, undo, can_redo) = store.edit_state(page).unwrap();
            if !(if redo { can_redo } else { undo }) {
                break;
            }
            store.step_history(page, redo).unwrap();
            states.push(fingerprint(store));
        }
    }
    states
}

pub fn page_file(directory: &Path, page: u32) -> PathBuf {
    directory.join(format!("page-{page:010}.ink"))
}

/// Make every write to a page fail until the result is dropped.
pub struct Blocked(PathBuf);

impl Blocked {
    pub fn page(directory: &Path, page: u32) -> Self {
        let path = page_file(directory, page);
        fs::rename(&path, path.with_extension("moved")).unwrap();
        fs::create_dir(&path).unwrap();
        Self(path)
    }
}

impl Drop for Blocked {
    fn drop(&mut self) {
        fs::remove_dir(&self.0).unwrap();
        fs::rename(self.0.with_extension("moved"), &self.0).unwrap();
    }
}

/// A notebook as version 0.46.1 saved it, from file names and JSON records.
pub fn write_old_notebook(directory: &Path, pages: u32, files: &[(&str, serde_json::Value)]) {
    fs::create_dir_all(directory).unwrap();
    let pages: Vec<_> = (1..=pages)
        .map(|id| json!({"id": id, "width": 768.0, "height": 1024.0, "background": "blank"}))
        .collect();
    let manifest = json!({
        "format_version": 2,
        "notebook_id": "first-notebook",
        "title": "Older",
        "created_ms": 1,
        "pages": pages,
    });
    fs::write(directory.join("manifest.json"), manifest.to_string()).unwrap();
    for (name, value) in files {
        fs::write(directory.join(name), value.to_string()).unwrap();
    }
}

pub fn old_stroke(id: u32, sequence: u64, points: &[[f64; 2]]) -> serde_json::Value {
    let samples: Vec<_> = points
        .iter()
        .map(|[x, y]| {
            json!({"x": x, "y": y, "pressure": 0.5, "time_ms": 0, "tilt": null, "orientation": null})
        })
        .collect();
    let mut stroke = json!({
        "id": id,
        "style": {"width": 3.2, "rgb": 0, "opacity": 1.0, "brush": "pen"},
        "samples": samples,
    });
    if sequence > 0 {
        stroke["history_sequence"] = sequence.into();
    }
    stroke
}
