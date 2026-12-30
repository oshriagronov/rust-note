//! Notebooks built into the RN-269 test app. Revert this commit before merging.

use super::*;
use crate::{
    document::Page,
    edit::Paper,
    ink::{Brush, LineStyle, Sample, Stroke, Style},
    storage::{PageData, stage_page, write_manifest},
};

const MARKER: &str = ".rn269-test-notebooks";
const PAGES: u32 = 256;
const LINES: u32 = 28;
const LETTERS: u32 = 28;
const NUMBERS: u32 = 120;

impl Library {
    /// Add the notebooks once, so deleting them is permanent.
    pub fn add_test_notebooks(&self) -> Result<(), StoreError> {
        // Listing rejects unknown files, so keep the marker beside the library.
        let marker = self.directory.with_file_name(MARKER);
        if path_exists(&marker)? {
            return Ok(());
        }
        self.add_numbers()?;
        self.add_course()?;
        File::create(marker)?.sync_all()?;
        Ok(())
    }

    /// 256 pages with 200,704 handwritten strokes.
    fn add_course(&self) -> Result<(), StoreError> {
        let _lock = self.lock()?;
        let (id, path) = self.new_notebook_path()?;
        let staged = Builder::new()
            .prefix(CREATE_PREFIX)
            .tempdir_in(&self.directory)?;
        let mut manifest = Manifest::new(id, "RN-269 full course".into());
        let first = manifest.pages[0].clone();
        manifest.pages = (1..=PAGES)
            .map(|id| Page {
                id,
                ..first.clone()
            })
            .collect();
        for page in &manifest.pages {
            let mut data = PageData::default();
            for index in 0..LINES * LETTERS {
                data.append(letter(page.id, index));
            }
            stage_page(staged.path(), page, &data)?;
        }
        write_manifest(staged.path(), &manifest, false)?;
        let mut store = Store::open(staged.path())?;
        store.apply_template(1, Paper::Lined, false)?;
        for page in 1..=PAGES {
            store.commit_text(
                page,
                [40.0, 24.0],
                format!("Page {page} of {PAGES}"),
                28.0,
                0xc0392b,
            )?;
        }
        store.relocate(&path)?;
        sync_directory(&self.directory);
        Ok(())
    }

    /// 120 numbers added one at a time, for counting how far undo goes.
    fn add_numbers(&self) -> Result<(), StoreError> {
        let id = self.create("RN-269 undo 1-120")?.entry.id;
        let mut store = self.open_notebook(&id)?;
        let second = store.add_page()?.id;
        for number in 1..=NUMBERS {
            // Alternate pages every ten numbers to cross them during undo.
            let row = (number - 1) / 10;
            let page = if row % 2 == 0 { 1 } else { second };
            let position = [
                40.0 + f64::from((number - 1) % 10) * 68.0,
                60.0 + f64::from(row / 2) * 90.0,
            ];
            store.commit_text(page, position, number.to_string(), 28.0, 0x292842)?;
        }
        Ok(())
    }
}

fn letter(page: u32, index: u32) -> Stroke {
    let shape = f64::from((page * 31 + index * 17) % 97);
    let x = 40.0 + f64::from(index % LETTERS) * 24.0;
    let y = 112.0 + f64::from(index / LETTERS) * 32.0;
    Stroke {
        id: index + 1,
        history_sequence: 0,
        style: Style {
            width: 2.4,
            rgb: [0x292842, 0x144cb3, 0x1e7a4c][(index / LETTERS / 7 % 3) as usize],
            opacity: 1.0,
            brush: Brush::Pen,
            line_style: LineStyle::Variable,
        },
        samples: (0..36)
            .map(|step| {
                let t = f64::from(step) / 35.0;
                Sample {
                    x: x + 17.0 * t + 3.0 * (t * 8.0 + shape).sin(),
                    y: y + 7.0 * (t * (6.0 + shape % 5.0) + shape).sin(),
                    pressure: 0.35 + 0.3 * (t * std::f64::consts::PI).sin(),
                    time_ms: step * 8,
                    tilt: Some(0.6),
                    orientation: Some(0.3),
                }
            })
            .collect(),
        shape: None,
        media: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::edit::UNDO_LIMIT;

    #[test]
    fn test_notebooks_are_added_once_and_work() {
        let support = tempfile::tempdir().unwrap();
        let library = Library::open(support.path()).unwrap();
        let started = std::time::Instant::now();
        library.add_test_notebooks().unwrap();
        println!("added in {:?}", started.elapsed());
        let entries = library.list().unwrap();
        assert_eq!(entries.len(), 2);
        for entry in &entries {
            let mut store = library.open_notebook(&entry.id).unwrap();
            if entry.title.contains("undo") {
                let mut undone = 0;
                while store.edit_state(1).unwrap().1 {
                    store.step_history(1, false).unwrap();
                    undone += 1;
                }
                assert_eq!(undone, UNDO_LIMIT);
                let left: usize = [1, 2]
                    .map(|page| store.visible_strokes(page).unwrap().count())
                    .iter()
                    .sum();
                assert_eq!(left, 20);
                while store.edit_state(1).unwrap().2 {
                    store.step_history(1, true).unwrap();
                }
            } else {
                let pdf = crate::pdf::export(&store, None).unwrap();
                println!("PDF {} MB", pdf.len() / 1_048_576);
                if let Ok(path) = std::env::var("RN269_PDF") {
                    fs::write(path, pdf).unwrap();
                }
            }
        }
        library.delete(&entries[0].id).unwrap();
        library.add_test_notebooks().unwrap();
        assert_eq!(library.list().unwrap().len(), 1);
    }
}
