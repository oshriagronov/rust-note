use crate::media::ImageValidation;
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use tempfile::Builder;
use thiserror::Error;

use crate::{
    document::{
        FORMAT_VERSION, LEGACY_FORMAT_VERSION, MAX_NOTEBOOK_SAMPLES, MAX_PAGE_DIMENSION, MAX_PAGES,
        MAX_STROKES, Manifest, Notebook, Page, PageLayout, unix_ms,
    },
    edit::{
        self, EditChange, EditWrite, EraseTool, Eraser, History, Paper, PasteGeometry, Transform,
    },
    ink::{InkError, Sample, Shape, Stroke, StrokeGeometry, Style},
};

pub(crate) const MANIFEST: &str = "manifest.json";
const LOCK_FILE: &str = ".writer.lock";
pub(crate) const PENDING_PREFIX: &str = ".pending-";
pub(crate) const MAX_MANIFEST_BYTES: u64 = 64 * 1024;
pub(crate) const MAX_STROKE_BYTES: u64 = 4 * 1024 * 1024;
// One batch holds a whole selection, which can be a full page of ink.
pub(crate) const MAX_PASTE_BYTES: u64 = 32 * 1024 * 1024;
pub(crate) const MAX_JOURNAL_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Debug, Error)]
pub enum StoreError {
    #[error("Could not access local notebook storage: {0}")]
    Io(#[from] io::Error),
    #[error("Could not read notebook JSON: {0}")]
    Json(#[from] serde_json::Error),
    #[error(transparent)]
    Ink(#[from] InkError),
    #[error("The notebook is already open for editing.")]
    Busy,
    #[error("The notebook library is busy. Please try again.")]
    LibraryBusy,
    #[error("Notebook format version {0} is unsupported.")]
    UnsupportedVersion(u32),
    #[error("The notebook journal is incomplete or contains unexpected data.")]
    Incomplete,
    #[error("The notebook backup is incomplete or contains unexpected data.")]
    InvalidArchive,
    #[error("Notebook backup version {0} is unsupported.")]
    UnsupportedArchiveVersion(u32),
    #[error("The notebook exceeds the supported size.")]
    Size,
    #[error("The notebook metadata is invalid.")]
    InvalidManifest,
    #[error("The page does not exist.")]
    PageNotFound,
    #[error("The editing gesture is invalid.")]
    InvalidEdit,
    #[error("The library workspace is invalid.")]
    InvalidWorkspace,
    #[error("The folder does not exist.")]
    FolderNotFound,
    #[error("The notebook ID is invalid.")]
    InvalidNotebookId,
    #[error("The notebook does not exist.")]
    NotebookNotFound,
    #[error("Both a legacy notebook and an entry with its ID exist. Both were preserved.")]
    MigrationConflict,
}

pub struct Store {
    directory: PathBuf,
    _writer_lock: File,
    notebook: Notebook,
    journal_bytes: u64,
    histories: Vec<History>,
}

pub struct Commit {
    pub id: u32,
    /// The command is visible. False means the filesystem did not confirm the directory sync.
    pub durable: bool,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct PasteRecord {
    pub paste: Vec<PastedStroke>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct PastedStroke {
    pub stroke: Stroke,
    pub geometry: PasteGeometry,
}

pub struct SelectionClipboard {
    record: PasteRecord,
    min: [f64; 2],
    max: [f64; 2],
}

fn effective(h: &History, global: Option<(u64, Paper)>) -> Paper {
    h.local
        .into_iter()
        .chain(global)
        .max_by_key(|t| t.0)
        .map_or(h.paper(), |t| t.1)
}

fn next_page_id(manifest: &mut Manifest) -> Result<u32, StoreError> {
    let last = manifest.pages.last().unwrap().id;
    if let Some(layout) = &mut manifest.layout {
        layout.last_id = layout.last_id.checked_add(1).ok_or(StoreError::Size)?;
        Ok(layout.last_id)
    } else {
        last.checked_add(1).ok_or(StoreError::Size)
    }
}

impl Store {
    pub fn open(directory: impl AsRef<Path>) -> Result<Self, StoreError> {
        let directory = directory.as_ref();
        let writer_lock = lock_notebook(directory)?;
        Self::load(directory, writer_lock)
    }

    pub fn create(directory: impl AsRef<Path>, manifest: &Manifest) -> Result<Self, StoreError> {
        let directory = directory.as_ref();
        validate_manifest(manifest)?;
        match fs::create_dir(directory) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error.into()),
        }
        let writer_lock = lock_notebook(directory)?;
        if !journal_entries(directory, manifest)?.is_empty() {
            return Err(StoreError::Incomplete);
        }
        let parent = directory
            .parent()
            .filter(|path| !path.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        File::open(parent)?.sync_all()?;
        if !write_manifest(directory, manifest, false)? {
            File::open(directory)?.sync_all()?;
        }
        Self::load(directory, writer_lock)
    }

    fn load(directory: &Path, writer_lock: File) -> Result<Self, StoreError> {
        let (notebook, journal_bytes) = read_notebook(directory)?;
        let histories = load_histories(directory, &notebook)?;
        Ok(Self {
            histories,
            directory: directory.into(),
            _writer_lock: writer_lock,
            notebook,
            journal_bytes,
        })
    }

    pub(crate) fn relocate(&mut self, directory: &Path) -> Result<(), StoreError> {
        fs::rename(&self.directory, directory)?;
        self.directory = directory.into();
        Ok(())
    }

    pub fn notebook(&self) -> &Notebook {
        &self.notebook
    }

    pub fn write_archive(&self, destination: &Path) -> Result<(), StoreError> {
        self.write_pages(destination, &[])
    }

    pub fn write_pages(&self, destination: &Path, ids: &[u32]) -> Result<(), StoreError> {
        let mut manifest = self.notebook.manifest.clone();
        if !ids.is_empty() {
            if !manifest.infinite_canvas {
                manifest = self.editable_layout()?;
                let layout = manifest.layout.as_mut().unwrap();
                layout.retained_template = self.template();
                layout.history_floor = self.redo_floor();
            }
            manifest.pages.retain(|p| ids.contains(&p.id));
            if manifest.pages.len() != ids.len() {
                return Err(StoreError::PageNotFound);
            }
        }
        let directory = destination.parent().filter(|p| !p.as_os_str().is_empty());
        let directory = directory.unwrap_or(Path::new("."));
        let name = destination.file_name().ok_or(StoreError::InvalidArchive)?;
        let durable = publish_with(directory, name, false, |file| {
            crate::archive::write(file, &self.notebook, &self.histories, manifest)
        })?;
        if !durable {
            File::open(directory)?.sync_all()?;
        }
        Ok(())
    }

    pub fn reopen(&mut self) -> Result<(), StoreError> {
        let (notebook, journal_bytes) = read_notebook(&self.directory)?;
        if notebook.manifest.notebook_id != self.notebook.manifest.notebook_id {
            return Err(StoreError::InvalidManifest);
        }
        self.histories = load_histories(&self.directory, &notebook)?;
        self.notebook = notebook;
        self.journal_bytes = journal_bytes;
        Ok(())
    }

    pub fn commit(&mut self, style: Style, samples: Vec<Sample>) -> Result<Commit, StoreError> {
        let page_id = self.notebook.manifest.pages[0].id;
        self.commit_on_page(page_id, style, samples)
    }

    pub fn add_page(&mut self) -> Result<Commit, StoreError> {
        if self.notebook.manifest.infinite_canvas || self.notebook.manifest.pages.len() == MAX_PAGES
        {
            return Err(StoreError::Size);
        }
        let mut manifest = self.notebook.manifest.clone();
        let mut page = manifest.pages.last().unwrap().clone();
        page.id = next_page_id(&mut manifest)?;
        let id = page.id;
        manifest.pages.push(page);
        manifest.format_version = FORMAT_VERSION;
        let durable = write_manifest(&self.directory, &manifest, true)?;
        self.notebook.manifest = manifest;
        self.notebook.page_strokes.push(Vec::new());
        self.notebook.page_pastes.push(BTreeMap::new());
        self.histories.push(History::default());
        Ok(Commit { id, durable })
    }

    pub fn commit_on_page(
        &mut self,
        page_id: u32,
        style: Style,
        samples: Vec<Sample>,
    ) -> Result<Commit, StoreError> {
        self.commit_element(page_id, style, samples, None, None)
    }

    pub fn commit_shape(
        &mut self,
        page_id: u32,
        style: Style,
        shape: Shape,
        vertices: impl IntoIterator<Item = [f64; 2]>,
    ) -> Result<Commit, StoreError> {
        let samples = vertices
            .into_iter()
            .map(|[x, y]| Sample {
                x,
                y,
                pressure: 1.0,
                time_ms: 0,
                tilt: None,
                orientation: None,
            })
            .collect();
        self.commit_element(page_id, style, samples, Some(shape), None)
    }

    pub fn commit_text(
        &mut self,
        page_id: u32,
        position: [f64; 2],
        text: String,
        size: f64,
        rgb: u32,
    ) -> Result<Commit, StoreError> {
        self.commit_formatted_text(
            page_id,
            position,
            text,
            size,
            rgb,
            crate::media::TextFormat::default(),
        )
    }

    pub fn commit_formatted_text(
        &mut self,
        page_id: u32,
        position: [f64; 2],
        text: String,
        size: f64,
        rgb: u32,
        options: impl Into<crate::media::TextOptions>,
    ) -> Result<Commit, StoreError> {
        let page = &self.notebook.manifest.pages[self.index(page_id)?];
        let media = crate::media::Media::text(page, position, text, size, options.into())?;
        self.commit_media(page_id, media, rgb)
    }

    /// Publish both the new text and its predecessor in one atomic journal file.
    pub fn edit_text(
        &mut self,
        page_id: u32,
        id: u32,
        text: String,
        size: f64,
        rgb: u32,
        options: impl Into<crate::media::TextOptions>,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let history = &self.histories[index];
        let page = &self.notebook.manifest.pages[index];
        let strokes = &self.notebook.page_strokes[index];
        if !history.editable_ids(page, strokes, &[id]) {
            return Err(StoreError::InvalidEdit);
        }
        let mut stroke = strokes[id as usize - 1].clone();
        let Some(crate::media::Media::Text { bounds, .. }) = &stroke.media else {
            return Err(StoreError::InvalidEdit);
        };
        let sequence = self.next_history_sequence()?;
        let first = self.notebook.next_stroke_id(index);
        stroke.media = Some(crate::media::Media::text(
            page,
            [bounds.x, bounds.y],
            text,
            size,
            options.into(),
        )?);
        stroke.style.rgb = rgb;
        stroke.id = first;
        stroke.history_sequence = sequence;
        let mut geometry = history.copy_geometry(id);
        geometry.replaces_text = Some(id);
        let record = PasteRecord {
            paste: vec![PastedStroke { stroke, geometry }],
        };
        let (record, bytes) = self.encode_paste(index, record)?;
        let name = paste_name(self.notebook.manifest.file_page(page_id), first);
        let durable = publish(&self.directory, &name, &bytes, false)?;
        let mut change = self.apply_paste(index, record, sequence, bytes.len());
        change.removed.push(id);
        change.durable = durable;
        Ok(change)
    }

    pub fn commit_image(
        &mut self,
        page_id: u32,
        center: [f64; 2],
        bytes: Vec<u8>,
    ) -> Result<Commit, StoreError> {
        let page = &self.notebook.manifest.pages[self.index(page_id)?];
        let media = crate::media::Media::image(page, center, bytes)?;
        self.commit_media(page_id, media, 0)
    }

    fn commit_media(
        &mut self,
        page_id: u32,
        media: crate::media::Media,
        rgb: u32,
    ) -> Result<Commit, StoreError> {
        let style = Style {
            width: 1.0,
            rgb,
            opacity: 1.0,
            brush: crate::ink::Brush::Pen,
            line_style: crate::ink::LineStyle::Fixed,
        };
        self.commit_element(page_id, style, Vec::new(), None, Some(media))
    }

    fn commit_element(
        &mut self,
        page_id: u32,
        style: Style,
        samples: Vec<Sample>,
        shape: Option<Shape>,
        media: Option<crate::media::Media>,
    ) -> Result<Commit, StoreError> {
        let page_index = self
            .notebook
            .page_index(page_id)
            .ok_or(StoreError::PageNotFound)?;
        let id = self.notebook.next_stroke_id(page_index);
        let sequence = self.next_history_sequence()?;
        let stroke = Stroke {
            history_sequence: sequence,
            id,
            style,
            samples,
            shape,
            media,
        };
        validate_next_stroke(&self.notebook, page_index, &stroke, ImageValidation::Full)?;

        let bytes = serde_json::to_vec(&stroke)?;
        let journal_bytes = self.journal_bytes + bytes.len() as u64;
        if bytes.len() as u64 > MAX_STROKE_BYTES || journal_bytes > MAX_JOURNAL_BYTES {
            return Err(StoreError::Size);
        }

        let name = stroke_name(self.notebook.manifest.file_page(page_id), id);
        let durable = publish(&self.directory, &name, &bytes, false)?;
        self.notebook.append(page_index, stroke);
        self.histories[page_index].draw(id, sequence);
        self.journal_bytes = journal_bytes;
        Ok(Commit { id, durable })
    }

    fn index(&self, page_id: u32) -> Result<usize, StoreError> {
        self.notebook
            .page_index(page_id)
            .ok_or(StoreError::PageNotFound)
    }

    pub fn edit_state(&self, page_id: u32) -> Result<(Paper, bool, bool), StoreError> {
        let history = &self.histories[self.index(page_id)?];
        Ok((
            effective(history, self.template()),
            self.history_target(false).is_some(),
            self.history_target(true).is_some(),
        ))
    }

    // A new edit anywhere discards every older redo. Keep that boundary even
    // if its page is deleted or excluded from a page backup.
    fn redo_floor(&self) -> u64 {
        self.histories
            .iter()
            .map(|history| history.last_edit)
            .chain(
                self.notebook
                    .manifest
                    .layout
                    .as_ref()
                    .map(|layout| layout.history_floor),
            )
            .max()
            .unwrap_or(0)
    }

    fn next_history_sequence(&self) -> Result<u64, StoreError> {
        self.histories
            .iter()
            .map(|history| history.last_sequence)
            .chain(
                self.notebook
                    .manifest
                    .layout
                    .as_ref()
                    .map(|layout| layout.history_floor),
            )
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(StoreError::Size)
    }

    fn history_target(&self, redo: bool) -> Option<usize> {
        let floor = if redo { self.redo_floor() } else { 0 };
        self.histories
            .iter()
            .enumerate()
            .filter_map(|(index, history)| {
                let sequence = history.history_position(redo).filter(|&seq| seq >= floor)?;
                // Older notebooks recorded no order between pages. Keep each
                // journal's order and break ties by stable page ID.
                Some((sequence, self.notebook.manifest.pages[index].id, index))
            })
            .max()
            .map(|(_, _, index)| index)
    }

    fn template(&self) -> Option<(u64, Paper)> {
        self.histories
            .iter()
            .filter_map(|h| h.template)
            .chain(
                self.notebook
                    .manifest
                    .layout
                    .as_ref()
                    .and_then(|l| l.retained_template),
            )
            .max_by_key(|(revision, _)| *revision)
    }

    pub fn page_papers(&self) -> Vec<Paper> {
        let template = self.template();
        self.histories
            .iter()
            .map(|h| effective(h, template))
            .collect()
    }

    pub fn set_template(&mut self, page_id: u32, paper: Paper) -> Result<EditChange, StoreError> {
        self.apply_template(page_id, paper, false)
    }

    fn next_revision(&self) -> Result<u64, StoreError> {
        self.histories
            .iter()
            .map(|h| h.last_revision)
            .chain(self.template().map(|t| t.0))
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(StoreError::Size)
    }

    pub fn apply_template(
        &mut self,
        page_id: u32,
        paper: Paper,
        local: bool,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        if (local && self.edit_state(page_id)?.0 == paper)
            || (!local
                && self.template().is_some_and(|(_, p)| p == paper)
                && self.page_papers().iter().all(|p| *p == paper))
        {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        let revision = self.next_revision()?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].set_template(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            self.notebook.page_strokes[index].len() as u32,
            revision,
            paper,
            local,
        )
    }

    pub fn visible_strokes(
        &self,
        page_id: u32,
    ) -> Result<impl Iterator<Item = &Stroke>, StoreError> {
        let index = self.index(page_id)?;
        Ok(self.notebook.page_strokes[index]
            .iter()
            .filter(move |stroke| self.histories[index].visible(stroke.id)))
    }

    pub fn stroke_offset(&self, page_id: u32, stroke_id: u32) -> Result<[f64; 2], StoreError> {
        Ok(self.histories[self.index(page_id)?].offset(stroke_id))
    }

    pub(crate) fn stroke_transform(
        &self,
        page_id: u32,
        stroke_id: u32,
    ) -> Result<Transform, StoreError> {
        Ok(self.histories[self.index(page_id)?].transform(stroke_id))
    }

    pub fn render_stroke(
        &self,
        page_id: u32,
        stroke_id: u32,
    ) -> Result<StrokeGeometry, StoreError> {
        let index = self.index(page_id)?;
        let stroke = self.notebook.page_strokes[index]
            .get(stroke_id.wrapping_sub(1) as usize)
            .ok_or(StoreError::InvalidEdit)?;
        Ok(self.histories[index].render(&self.notebook.manifest.pages[index], stroke))
    }

    pub fn select_ink(&self, page_id: u32, polygon: &[[f64; 2]]) -> Result<Vec<u32>, StoreError> {
        let index = self.index(page_id)?;
        self.histories[index].select(
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            polygon,
        )
    }

    pub fn move_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
        delta: [f64; 2],
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].move_selection(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            ids,
            delta,
        )
    }

    pub fn editable_outline(
        &self,
        page_id: u32,
        id: u32,
    ) -> Result<Option<(Vec<crate::ink::InkPoint>, crate::ink::LineStyle)>, StoreError> {
        let index = self.index(page_id)?;
        let stroke = self.notebook.page_strokes[index]
            .get(id.wrapping_sub(1) as usize)
            .ok_or(StoreError::InvalidEdit)?;
        Ok(self.histories[index].editable_outline(stroke))
    }

    pub fn reshape(
        &mut self,
        page_id: u32,
        id: u32,
        points: Vec<[f64; 2]>,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].reshape(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            id,
            points,
        )
    }

    pub fn transform_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
        transform: Transform,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].transform_selection(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            ids,
            transform,
        )
    }

    pub fn delete_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].delete_selection(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            ids,
        )
    }

    pub fn copy_selection(
        &self,
        page_id: u32,
        ids: &[u32],
    ) -> Result<SelectionClipboard, StoreError> {
        let index = self.index(page_id)?;
        let strokes = &self.notebook.page_strokes[index];
        let history = &self.histories[index];
        if !history.editable_ids(&self.notebook.manifest.pages[index], strokes, ids) {
            return Err(StoreError::InvalidEdit);
        }
        let mut min = [f64::INFINITY; 2];
        let mut max = [f64::NEG_INFINITY; 2];
        let paste = ids
            .iter()
            .map(|&id| {
                let stroke = &strokes[id as usize - 1];
                let geometry = history.copy_geometry(id);
                let mut stroke = stroke.clone();
                stroke.history_sequence = 0;
                for [x, y] in geometry.points(&stroke) {
                    min = [min[0].min(x), min[1].min(y)];
                    max = [max[0].max(x), max[1].max(y)];
                }
                PastedStroke { stroke, geometry }
            })
            .collect();
        let record = PasteRecord { paste };
        // Check the record size before a cut can remove the selection. Leave room for IDs and offsets.
        if serde_json::to_vec(&record)?.len() as u64 + ids.len() as u64 * 64 > MAX_PASTE_BYTES {
            return Err(StoreError::Size);
        }
        Ok(SelectionClipboard { record, min, max })
    }

    pub fn paste_selection(
        &mut self,
        page_id: u32,
        clipboard: &SelectionClipboard,
        position: [f64; 2],
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        let (record, bytes) = self.prepare_paste(index, clipboard, position, sequence)?;
        let first = self.notebook.next_stroke_id(index);
        let name = paste_name(self.notebook.manifest.file_page(page_id), first);
        let durable = publish(&self.directory, &name, &bytes, false)?;
        let mut change = self.apply_paste(index, record, sequence, bytes.len());
        change.durable = durable;
        Ok(change)
    }

    /// Move an editable selection as one notebook-wide history action.
    pub fn transfer_selection(
        &mut self,
        source_id: u32,
        destination_id: u32,
        mut ids: Vec<u32>,
        position: [f64; 2],
    ) -> Result<EditChange, StoreError> {
        if source_id == destination_id {
            return Err(StoreError::InvalidEdit);
        }
        let source = self.index(source_id)?;
        let destination = self.index(destination_id)?;
        ids.sort_unstable();
        let clipboard = self.copy_selection(source_id, &ids)?;
        let sequence = self.next_history_sequence()?;
        let (record, paste) = self.prepare_paste(destination, &clipboard, position, sequence)?;
        let (erase, journal) = self.histories[source].prepare_erase(
            sequence,
            self.notebook.page_strokes[source].len() as u32,
            ids,
        )?;
        let first = self.notebook.next_stroke_id(destination);
        let durable = transaction::commit(
            &self.directory,
            [
                (transaction::Target::Edits(source_id), &journal),
                (
                    transaction::Target::Paste(
                        self.notebook.manifest.file_page(destination_id),
                        first,
                    ),
                    &paste,
                ),
            ],
        )?;
        let mut source_change =
            self.histories[source].apply(&self.notebook.manifest.pages[source], erase);
        source_change.page_id = Some(source_id);
        let mut change = self.apply_paste(destination, record, sequence, paste.len());
        change.page_id = Some(destination_id);
        change.durable = durable;
        change.other_page = Some(Box::new(source_change));
        Ok(change)
    }

    fn prepare_paste(
        &self,
        index: usize,
        clipboard: &SelectionClipboard,
        position: [f64; 2],
        sequence: u64,
    ) -> Result<(PasteRecord, Vec<u8>), StoreError> {
        let page = &self.notebook.manifest.pages[index];
        if !edit::in_page(position, page) {
            return Err(StoreError::InvalidEdit);
        }
        let mut delta = [0.0; 2];
        for (axis, dimension) in [page.width, page.height].into_iter().enumerate() {
            let (min, max) = (clipboard.min[axis], clipboard.max[axis]);
            if max - min > dimension + 1e-8 {
                return Err(StoreError::InvalidEdit);
            }
            delta[axis] =
                (position[axis] - (min + max) / 2.0).clamp(-min, (dimension - max).max(-min));
        }
        let first = self.notebook.next_stroke_id(index);
        let paste = clipboard
            .record
            .paste
            .iter()
            .enumerate()
            .map(|(offset, item)| {
                let mut stroke = item.stroke.clone();
                stroke.id = first + offset as u32;
                stroke.history_sequence = if offset == 0 { sequence } else { 0 };
                PastedStroke {
                    stroke,
                    geometry: item.geometry.translated(delta),
                }
            })
            .collect();
        self.encode_paste(index, PasteRecord { paste })
    }

    fn encode_paste(
        &self,
        index: usize,
        record: PasteRecord,
    ) -> Result<(PasteRecord, Vec<u8>), StoreError> {
        validate_paste(&self.notebook, index, &record, ImageValidation::Full)?;
        let bytes = serde_json::to_vec(&record)?;
        let journal_bytes = self.journal_bytes + bytes.len() as u64;
        if bytes.len() as u64 > MAX_PASTE_BYTES || journal_bytes > MAX_JOURNAL_BYTES {
            return Err(StoreError::Size);
        }
        Ok((record, bytes))
    }

    fn apply_paste(
        &mut self,
        index: usize,
        record: PasteRecord,
        sequence: u64,
        byte_count: usize,
    ) -> EditChange {
        let first = self.notebook.next_stroke_id(index);
        let count = record.paste.len() as u32;
        append_paste(&mut self.notebook, index, record);
        self.histories[index].paste(first, &self.notebook.page_pastes[index][&first], sequence);
        self.journal_bytes += byte_count as u64;
        EditChange {
            restored: (first..first + count).collect(),
            ..Default::default()
        }
    }

    pub fn erase(&mut self, page_id: u32, points: Vec<[f64; 2]>) -> Result<EditChange, StoreError> {
        self.erase_with(
            page_id,
            points,
            Eraser {
                width: 16.0,
                partial: false,
            },
        )
    }

    pub fn erase_with(
        &mut self,
        page_id: u32,
        points: Vec<[f64; 2]>,
        eraser: Eraser,
    ) -> Result<EditChange, StoreError> {
        self.erase_using(page_id, points, EraseTool::Manual(eraser))
    }

    pub fn erase_scribble(
        &mut self,
        page_id: u32,
        points: Vec<[f64; 2]>,
    ) -> Result<EditChange, StoreError> {
        self.erase_using(page_id, points, EraseTool::Scribble)
    }

    fn erase_using(
        &mut self,
        page_id: u32,
        points: Vec<[f64; 2]>,
        tool: EraseTool,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].erase(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            &self.notebook.page_strokes[index],
            points,
            tool,
        )
    }

    pub fn change_paper(&mut self, page_id: u32, paper: Paper) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let sequence = self.next_history_sequence()?;
        self.histories[index].change_paper(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            &self.notebook.manifest.pages[index],
            self.notebook.page_strokes[index].len() as u32,
            paper,
        )
    }

    pub fn step_history(&mut self, page_id: u32, redo: bool) -> Result<EditChange, StoreError> {
        self.index(page_id)?;
        let Some(index) = self.history_target(redo) else {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        };
        let sequence = self.next_history_sequence()?;
        // Only a transfer gives two pages the same non-legacy sequence.
        if let Some(position) = self.histories[index]
            .history_position(redo)
            .filter(|&seq| seq != 0)
            && let Some(other) = self.histories.iter().enumerate().find_map(|(i, history)| {
                (i != index && history.history_position(redo) == Some(position)).then_some(i)
            })
        {
            let (entry, bytes) = self.histories[index].prepare_step(
                sequence,
                self.notebook.page_strokes[index].len() as u32,
                redo,
            )?;
            let (other_entry, other_bytes) = self.histories[other].prepare_step(
                sequence,
                self.notebook.page_strokes[other].len() as u32,
                redo,
            )?;
            let page = &self.notebook.manifest.pages[index];
            let other_page = &self.notebook.manifest.pages[other];
            let durable = transaction::commit(
                &self.directory,
                [
                    (transaction::Target::Edits(page.id), &bytes),
                    (transaction::Target::Edits(other_page.id), &other_bytes),
                ],
            )?;
            let mut change = self.histories[index].apply(page, entry);
            let mut other_change = self.histories[other].apply(other_page, other_entry);
            other_change.page_id = Some(other_page.id);
            change.other_page = Some(Box::new(other_change));
            change.page_id = Some(page.id);
            change.durable = durable;
            return Ok(change);
        }
        let page = &self.notebook.manifest.pages[index];
        let mut change = self.histories[index].step(
            EditWrite {
                directory: &self.directory,
                sequence,
            },
            page,
            self.notebook.page_strokes[index].len() as u32,
            redo,
        )?;
        change.page_id = Some(page.id);
        Ok(change)
    }
}

fn load_histories(directory: &Path, notebook: &Notebook) -> Result<Vec<History>, StoreError> {
    notebook
        .manifest
        .pages
        .iter()
        .zip(notebook.page_strokes.iter().zip(&notebook.page_pastes))
        .map(|(page, (strokes, pastes))| History::read(directory, page, strokes, pastes))
        .collect()
}

pub(crate) fn lock_directory(directory: &Path, lock_name: &str) -> Result<File, StoreError> {
    if !fs::symlink_metadata(directory)?.is_dir() {
        return Err(StoreError::Incomplete);
    }
    let writer_lock = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(directory.join(lock_name))?;
    match writer_lock.try_lock() {
        Ok(()) => Ok(writer_lock),
        Err(std::fs::TryLockError::WouldBlock) => Err(StoreError::Busy),
        Err(std::fs::TryLockError::Error(error)) => Err(error.into()),
    }
}

pub(crate) fn lock_notebook(directory: &Path) -> Result<File, StoreError> {
    lock_directory(directory, LOCK_FILE)
}

pub(crate) fn read_manifest(directory: &Path) -> Result<Manifest, StoreError> {
    let bytes = read_limited(&directory.join(MANIFEST), MAX_MANIFEST_BYTES)?;
    #[derive(Deserialize)]
    struct Version {
        format_version: u32,
    }
    let version: Version = serde_json::from_slice(&bytes)?;
    let manifest = match version.format_version {
        FORMAT_VERSION => serde_json::from_slice(&bytes)?,
        LEGACY_FORMAT_VERSION => {
            if bytes.len() > 16 * 1024 {
                return Err(StoreError::Size);
            }
            let legacy: LegacyManifest = serde_json::from_slice(&bytes)?;
            let metadata = fs::metadata(directory.join(MANIFEST))?;
            Manifest {
                format_version: legacy.format_version,
                notebook_id: legacy.notebook_id,
                title: legacy.title,
                cover: None,
                created_ms: unix_ms(metadata.created().or_else(|_| metadata.modified())?),
                infinite_canvas: false,
                pages: vec![legacy.page],
                layout: None,
            }
        }
        unsupported => return Err(StoreError::UnsupportedVersion(unsupported)),
    };
    validate_manifest(&manifest)?;
    Ok(manifest)
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct LegacyManifest {
    format_version: u32,
    notebook_id: String,
    title: String,
    page: Page,
}

fn validate_manifest(manifest: &Manifest) -> Result<(), StoreError> {
    if manifest
        .cover
        .as_ref()
        .is_some_and(|cover| manifest.format_version != FORMAT_VERSION || !cover.valid())
        || manifest.notebook_id.is_empty()
        || manifest.notebook_id.len() > 128
        || manifest.title.trim().is_empty()
        || manifest.title.len() > 1024
        || manifest.created_ms < 0
        || manifest.pages.is_empty()
        || manifest.pages.len() > MAX_PAGES
        || (manifest.infinite_canvas
            && (manifest.format_version != FORMAT_VERSION
                || manifest.pages.len() != 1
                || manifest.pages[0].width != MAX_PAGE_DIMENSION
                || manifest.pages[0].height != MAX_PAGE_DIMENSION))
        || !matches!(
            manifest.format_version,
            LEGACY_FORMAT_VERSION | FORMAT_VERSION
        )
        || (manifest.format_version == LEGACY_FORMAT_VERSION && manifest.pages.len() != 1)
        || match &manifest.layout {
            None => manifest
                .pages
                .windows(2)
                .any(|pair| pair[0].id >= pair[1].id),
            // A canvas can retain its creation template, but has no page operations.
            Some(layout) if manifest.infinite_canvas => {
                layout.original != manifest.pages[0].id
                    || layout.last_id != layout.original
                    || layout.history_floor != 0
                    || !matches!(layout.retained_template, Some((1, _)))
            }
            Some(layout) => {
                manifest.format_version != FORMAT_VERSION
                    || layout.original == 0
                    || layout.original > layout.last_id
                    || manifest.pages.iter().enumerate().any(|(i, p)| {
                        p.id > layout.last_id || manifest.pages[..i].iter().any(|q| q.id == p.id)
                    })
            }
        }
        || manifest.pages.iter().any(|page| {
            page.id == 0
                || page.background.rgb().is_some_and(|c| c > 0xffffff)
                || !(1.0..=MAX_PAGE_DIMENSION).contains(&page.width)
                || !(1.0..=MAX_PAGE_DIMENSION).contains(&page.height)
        })
    {
        return Err(StoreError::InvalidManifest);
    }
    Ok(())
}

// Callers hold the notebook writer lock.
pub(crate) fn read_notebook(directory: &Path) -> Result<(Notebook, u64), StoreError> {
    transaction::finish(directory)?;
    let manifest = read_manifest(directory)?;
    let entries = journal_entries(directory, &manifest)?;
    read_records(directory, manifest, entries, ImageValidation::Full)
}

pub(crate) fn empty_notebook(manifest: Manifest) -> Notebook {
    Notebook {
        page_strokes: vec![Vec::new(); manifest.pages.len()],
        page_pastes: vec![BTreeMap::new(); manifest.pages.len()],
        manifest,
        stroke_count: 0,
        sample_count: 0,
    }
}

pub(crate) fn record_limit(is_paste: bool) -> u64 {
    if is_paste {
        MAX_PASTE_BYTES
    } else {
        MAX_STROKE_BYTES
    }
}

pub(crate) fn replay_record(
    notebook: &mut Notebook,
    page_index: usize,
    bytes: &[u8],
    is_paste: bool,
    images: ImageValidation,
) -> Result<(), StoreError> {
    if is_paste {
        let record = serde_json::from_slice(bytes)?;
        validate_paste(notebook, page_index, &record, images)?;
        append_paste(notebook, page_index, record);
    } else {
        let stroke: Stroke = serde_json::from_slice(bytes)?;
        validate_next_stroke(notebook, page_index, &stroke, images)?;
        notebook.append(page_index, stroke);
    }
    Ok(())
}

fn read_records(
    directory: &Path,
    manifest: Manifest,
    entries: impl IntoIterator<Item = JournalEntry>,
    images: ImageValidation,
) -> Result<(Notebook, u64), StoreError> {
    let mut notebook = empty_notebook(manifest);
    let mut journal_bytes = 0;
    for (page_id, id, is_paste) in entries {
        let original = notebook
            .manifest
            .layout
            .as_ref()
            .map_or(notebook.manifest.pages[0].id, |l| l.original);
        let page_index = notebook
            .page_index(page_id.unwrap_or(original))
            .ok_or(StoreError::Incomplete)?;
        if notebook
            .manifest
            .file_page(notebook.manifest.pages[page_index].id)
            != page_id
        {
            return Err(StoreError::Incomplete);
        }
        if id != notebook.next_stroke_id(page_index) {
            return Err(StoreError::Incomplete);
        }
        let bytes = read_limited(
            &directory.join(journal_name(page_id, id, is_paste)),
            record_limit(is_paste),
        )?;
        journal_bytes += bytes.len() as u64;
        if journal_bytes > MAX_JOURNAL_BYTES {
            return Err(StoreError::Size);
        }
        replay_record(&mut notebook, page_index, &bytes, is_paste, images)?;
    }
    Ok((notebook, journal_bytes))
}

pub(crate) fn modified_ms(directory: &Path, manifest: &Manifest) -> Result<i64, StoreError> {
    let mut latest = manifest
        .created_ms
        .max(unix_ms(fs::metadata(directory.join(MANIFEST))?.modified()?));
    for page in &manifest.pages {
        match fs::metadata(directory.join(edit::file_name(page.id))) {
            Ok(metadata) => latest = latest.max(unix_ms(metadata.modified()?)),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
    }
    // A damaged journal is still listed. Opening the notebook performs strict validation.
    let mut entries = match journal_entries(directory, manifest) {
        Ok(entries) => entries.into_iter().peekable(),
        Err(StoreError::Incomplete | StoreError::Size) => return Ok(latest),
        Err(error) => return Err(error),
    };
    while let Some((page, id, is_paste)) = entries.next() {
        if !entries.peek().is_some_and(|&(next, _, _)| next == page) {
            let time =
                fs::metadata(directory.join(journal_name(page, id, is_paste)))?.modified()?;
            latest = latest.max(unix_ms(time));
        }
    }
    Ok(latest)
}

pub(crate) fn preview(
    directory: &Path,
    manifest: &Manifest,
) -> Result<(Vec<StrokeGeometry>, Paper), StoreError> {
    // Later pages affect the cover only if their journal contains a
    // notebook-wide template command. Replay those pages to honor undo and redo.
    let first = &manifest.pages[0];
    let mut journals = BTreeMap::from([(0, edit::Journal::read(directory, first.id)?)]);
    let mut needed = std::collections::BTreeSet::from([manifest.file_page(first.id)]);
    for (index, page) in manifest.pages.iter().enumerate().skip(1) {
        let journal = edit::Journal::read(directory, page.id)?;
        if journal.has_notebook_template() {
            needed.insert(manifest.file_page(page.id));
            journals.insert(index, journal);
        }
    }
    let entries = journal_entries(directory, manifest)?
        .into_iter()
        .filter(|(id, _, _)| needed.contains(id));
    let (notebook, _) = read_records(
        directory,
        manifest.clone(),
        entries,
        ImageValidation::Preview,
    )?;
    let histories = journals
        .into_iter()
        .map(|(index, journal)| {
            let strokes = &notebook.page_strokes[index];
            History::replay(
                journal,
                &manifest.pages[index],
                strokes,
                &notebook.page_pastes[index],
            )
        })
        .collect::<Result<Vec<_>, _>>()?;
    let template = histories
        .iter()
        .filter_map(|h| h.template)
        .chain(manifest.layout.as_ref().and_then(|l| l.retained_template))
        .max_by_key(|(revision, _)| *revision);
    let history = &histories[0];
    let strokes = notebook.page_strokes[0]
        .iter()
        .filter(|s| history.visible(s.id))
        .map(|s| history.render(first, s))
        .collect();
    Ok((strokes, effective(history, template)))
}

fn validate_paste(
    notebook: &Notebook,
    index: usize,
    record: &PasteRecord,
    images: ImageValidation,
) -> Result<(), StoreError> {
    if record.paste.is_empty() {
        return Err(StoreError::Incomplete);
    }
    if notebook.stroke_count + record.paste.len() > MAX_STROKES {
        return Err(StoreError::Size);
    }
    let page = &notebook.manifest.pages[index];
    let original = Page {
        width: MAX_PAGE_DIMENSION,
        height: MAX_PAGE_DIMENSION,
        ..page.clone()
    };
    let first = notebook.next_stroke_id(index);
    let mut points = notebook.sample_count;
    // A regular paste has one sequence. A packed page copy has a
    // consecutive sequence on every item, preserving each undo step.
    let separate = record
        .paste
        .get(1)
        .is_some_and(|item| item.stroke.history_sequence != 0);
    let sequence = record.paste[0].stroke.history_sequence;
    if separate && sequence == 0 {
        return Err(StoreError::Incomplete);
    }
    for (offset, item) in record.paste.iter().enumerate() {
        if let Some(old) = item.geometry.replaces_text {
            use crate::media::Media;
            if record.paste.len() != 1
                || old == 0
                || old >= first
                || !matches!(
                    notebook.page_strokes[index][old as usize - 1].media,
                    Some(Media::Text { .. })
                )
                || !matches!(item.stroke.media, Some(Media::Text { .. }))
            {
                return Err(StoreError::InvalidEdit);
            }
        }
        let expected = if offset == 0 || separate {
            sequence
                .checked_add(offset as u64)
                .ok_or(StoreError::Incomplete)?
        } else {
            0
        };
        if item.stroke.id != first + offset as u32 || item.stroke.history_sequence != expected {
            return Err(StoreError::Incomplete);
        }
        item.stroke.validate(&original, images)?;
        points += item.stroke.point_budget();
        if points > MAX_NOTEBOOK_SAMPLES {
            return Err(StoreError::Size);
        }
        if !item.geometry.valid(&item.stroke, page) {
            return Err(StoreError::InvalidEdit);
        }
    }
    Ok(())
}

fn append_paste(notebook: &mut Notebook, index: usize, record: PasteRecord) {
    let first = notebook.next_stroke_id(index);
    let mut geometry = Vec::with_capacity(record.paste.len());
    for item in record.paste {
        notebook.append(index, item.stroke);
        geometry.push(item.geometry);
    }
    notebook.page_pastes[index].insert(first, geometry);
}

fn validate_next_stroke(
    notebook: &Notebook,
    page_index: usize,
    stroke: &Stroke,
    images: ImageValidation,
) -> Result<(), StoreError> {
    if stroke.id != notebook.next_stroke_id(page_index) {
        return Err(StoreError::Incomplete);
    }
    if notebook.stroke_count >= MAX_STROKES {
        return Err(StoreError::Size);
    }
    stroke.validate(&notebook.manifest.pages[page_index], images)?;
    if notebook.sample_count + stroke.point_budget() > MAX_NOTEBOOK_SAMPLES {
        return Err(StoreError::Size);
    }
    Ok(())
}

type JournalEntry = (Option<u32>, u32, bool);

fn journal_entries(directory: &Path, manifest: &Manifest) -> Result<Vec<JournalEntry>, StoreError> {
    let pages = &manifest.pages;
    let mut ids = Vec::new();
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        let name = entry.file_name();
        let name = name.to_str().ok_or(StoreError::Incomplete)?;
        if name == MANIFEST || name == LOCK_FILE || name.starts_with(PENDING_PREFIX) {
            continue;
        }
        let (page, stroke) = match name.strip_prefix("page-") {
            Some(suffix) => {
                let (page, stroke) = suffix.split_once('-').ok_or(StoreError::Incomplete)?;
                (
                    Some(page.parse::<u32>().map_err(|_| StoreError::Incomplete)?),
                    stroke,
                )
            }
            None => (None, name),
        };
        // A crash may leave files from a reserved duplicate or a deleted page.
        if let Some(layout) = &manifest.layout {
            let id = page.unwrap_or(layout.original);
            if id > 0 && id <= layout.last_id && !pages.iter().any(|p| p.id == id) {
                continue;
            }
        }
        if stroke == "edits.json" {
            if !page.is_some_and(|id| {
                name == edit::file_name(id) && pages.iter().any(|page| page.id == id)
            }) || !entry.file_type()?.is_file()
            {
                return Err(StoreError::Incomplete);
            }
            continue;
        }
        let is_paste = stroke.starts_with("paste-");
        let id = stroke
            .strip_prefix(if is_paste { "paste-" } else { "stroke-" })
            .and_then(|name| name.strip_suffix(".json"))
            .and_then(|number| number.parse::<u32>().ok())
            .ok_or(StoreError::Incomplete)?;
        if name != journal_name(page, id, is_paste) || !entry.file_type()?.is_file() {
            return Err(StoreError::Incomplete);
        }
        if ids.len() == MAX_STROKES {
            return Err(StoreError::Size);
        }
        ids.push((page, id, is_paste));
    }
    ids.sort_unstable();
    Ok(ids)
}

fn journal_name(page: Option<u32>, id: u32, paste: bool) -> String {
    if paste {
        paste_name(page, id)
    } else {
        stroke_name(page, id)
    }
}

pub(crate) fn paste_name(page: Option<u32>, id: u32) -> String {
    match page {
        Some(page) => format!("page-{page:010}-paste-{id:08}.json"),
        None => format!("paste-{id:08}.json"),
    }
}

pub(crate) fn stroke_name(page: Option<u32>, id: u32) -> String {
    match page {
        Some(page) => format!("page-{page:010}-stroke-{id:08}.json"),
        None => format!("stroke-{id:08}.json"),
    }
}

pub(crate) fn read_limited(path: &Path, limit: u64) -> Result<Vec<u8>, StoreError> {
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() {
        return Err(StoreError::Incomplete);
    }
    if metadata.len() > limit {
        return Err(StoreError::Size);
    }
    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    File::open(path)?.take(limit + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        return Err(StoreError::Size);
    }
    Ok(bytes)
}

pub(crate) fn write_manifest(
    directory: &Path,
    manifest: &Manifest,
    replace: bool,
) -> Result<bool, StoreError> {
    validate_manifest(manifest)?;
    let bytes = if manifest.format_version == LEGACY_FORMAT_VERSION {
        serde_json::to_vec(&LegacyManifest {
            format_version: LEGACY_FORMAT_VERSION,
            notebook_id: manifest.notebook_id.clone(),
            title: manifest.title.clone(),
            page: manifest.pages[0].clone(),
        })?
    } else {
        serde_json::to_vec(manifest)?
    };
    if bytes.len() as u64 > MAX_MANIFEST_BYTES {
        return Err(StoreError::Size);
    }
    publish(directory, MANIFEST, &bytes, replace)
}

pub(crate) fn publish(
    directory: &Path,
    name: &str,
    bytes: &[u8],
    replace: bool,
) -> Result<bool, StoreError> {
    transaction::finish(directory)?;
    publish_record(directory, name, bytes, replace)
}

fn publish_record(
    directory: &Path,
    name: &str,
    bytes: &[u8],
    replace: bool,
) -> Result<bool, StoreError> {
    publish_with(directory, name.as_ref(), replace, |file| {
        file.write_all(bytes)?;
        Ok(())
    })
}

fn publish_with(
    directory: &Path,
    name: &std::ffi::OsStr,
    replace: bool,
    write: impl FnOnce(&mut File) -> Result<(), StoreError>,
) -> Result<bool, StoreError> {
    let parent = File::open(directory)?;
    let mut temporary = Builder::new()
        .prefix(PENDING_PREFIX)
        .tempfile_in(directory)?;
    write(temporary.as_file_mut())?;
    temporary.as_file().sync_all()?;
    let target = directory.join(name);
    if replace {
        temporary.persist(target)
    } else {
        temporary.persist_noclobber(target)
    }
    .map_err(|error| error.error)?;
    Ok(parent.sync_all().is_ok())
}
mod pages;

mod transaction;
