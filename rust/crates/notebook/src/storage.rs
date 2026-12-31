mod legacy;
mod page;
mod page_file;
mod pages;
mod transaction;

use std::{
    collections::BTreeSet,
    fs::{self, File, OpenOptions},
    io::{self, Read, Seek, Write},
    ops::Deref,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, MutexGuard, PoisonError,
        atomic::{AtomicU64, Ordering},
    },
};

use serde::{Deserialize, Serialize};
use tempfile::Builder;
use thiserror::Error;

use crate::{
    document::{
        FIRST_FORMAT_VERSION, FORMAT_VERSION, MAX_NOTEBOOK_SAMPLES, MAX_PAGE_DIMENSION, MAX_PAGES,
        MAX_STROKES, Manifest, PAGED_FORMAT_VERSION, Page, PageLayout, unix_ms,
    },
    edit::{
        self, Command, EditChange, EraseTool, Eraser, History, Paper, PasteGeometry, Transform,
        UNDO_LIMIT,
    },
    ink::{InkError, Sample, Shape, Stroke, StrokeGeometry, Style},
    media::ImageValidation,
    packed::Bytes,
};

pub(crate) use legacy::{
    Budget as LegacyBudget, EDIT_LIMIT as LEGACY_EDIT_LIMIT, Reader as LegacyReader,
    record_limit as legacy_record_limit, upgrade_manifest,
};
pub(crate) use page::PageData;
use page::{NewRecord, Summary};
use page_file::Log;

pub(crate) const MANIFEST: &str = "manifest.json";
const LOCK_FILE: &str = ".writer.lock";
/// Summaries of every page, saved when a notebook closes. It can be missing or
/// out of date, in which case the affected pages are read again.
const INDEX: &str = "pages.index";
const MAX_INDEX_BYTES: u64 = 4 * 1024 * 1024;
pub(crate) const PENDING_PREFIX: &str = ".pending-";
pub(crate) const MAX_MANIFEST_BYTES: u64 = 64 * 1024;
pub(crate) const MAX_STROKE_BYTES: u64 = 4 * 1024 * 1024;
// One batch holds a whole selection, which can be a full page of ink.
pub(crate) const MAX_PASTE_BYTES: u64 = 32 * 1024 * 1024;
/// The largest single edit, for example one pass of the partial eraser.
pub(crate) const MAX_RECORD_BYTES: u64 = 32 * 1024 * 1024;
pub(crate) const MAX_NOTEBOOK_BYTES: u64 = 1024 * 1024 * 1024;
/// Memory for pages that stay loaded after use. The current page always stays.
const LOADED_BYTES: u64 = 64 * 1024 * 1024;
/// Rewrite a page file once this much of it, and half its size, is unused.
const MIN_WASTE: u64 = 64 * 1024;

#[derive(Debug, Error)]
pub enum StoreError {
    #[error("Could not access local notebook storage: {0}")]
    Io(#[from] io::Error),
    #[error("Could not read notebook JSON: {0}")]
    Json(#[from] serde_json::Error),
    #[error("Could not read a notebook page: {0}")]
    Page(#[from] rmp_serde::decode::Error),
    #[error("Could not save a notebook page: {0}")]
    Encode(#[from] rmp_serde::encode::Error),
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
    /// The app translates this message, so change both together.
    #[error("A notebook can hold up to {MAX_PAGES} pages.")]
    PageLimit,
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

struct Slot {
    summary: Summary,
    data: Mutex<Option<Arc<PageData>>>,
    used: AtomicU64,
    /// File size below which another attempt to shrink it is not worthwhile.
    compact_at: u64,
}

impl Slot {
    fn new(summary: Summary, data: Option<Arc<PageData>>) -> Self {
        Self {
            summary,
            data: Mutex::new(data),
            used: AtomicU64::new(0),
            compact_at: 0,
        }
    }

    fn data(&self) -> MutexGuard<'_, Option<Arc<PageData>>> {
        self.data.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn loaded(&mut self) -> &mut PageData {
        let data = self.data.get_mut().unwrap_or_else(PoisonError::into_inner);
        Arc::make_mut(data.as_mut().expect("the page is loaded before an edit"))
    }
}

pub struct Store {
    directory: PathBuf,
    _writer_lock: File,
    manifest: Manifest,
    slots: Vec<Slot>,
    /// Edits up to this sequence are permanent.
    floor: u64,
    clock: AtomicU64,
    index_current: bool,
}

pub struct Commit {
    pub id: u32,
    /// The command is visible. False means the filesystem did not confirm the directory sync.
    pub durable: bool,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct PastedStroke {
    pub stroke: Stroke,
    pub geometry: PasteGeometry,
}

pub struct SelectionClipboard {
    paste: Vec<PastedStroke>,
    min: [f64; 2],
    max: [f64; 2],
}

/// A read-only view of a notebook that loads pages as they are used.
#[derive(Clone, Copy)]
pub struct Notebook<'a>(&'a Store);

impl<'a> Notebook<'a> {
    pub fn manifest(self) -> &'a Manifest {
        &self.0.manifest
    }

    pub fn strokes(self) -> Result<Strokes, StoreError> {
        self.strokes_on(self.0.manifest.pages[0].id)
    }

    /// Every stored element of a page, including ink that undo can restore.
    pub fn strokes_on(self, page_id: u32) -> Result<Strokes, StoreError> {
        Ok(Strokes(self.0.load(self.0.index(page_id)?)?))
    }
}

#[derive(Debug)]
pub struct Strokes(Arc<PageData>);

impl Deref for Strokes {
    type Target = [Stroke];

    fn deref(&self) -> &[Stroke] {
        &self.0.strokes
    }
}

impl<T: AsRef<[Stroke]>> PartialEq<T> for Strokes {
    fn eq(&self, other: &T) -> bool {
        self.0.strokes == other.as_ref()
    }
}

/// One loaded page. It stays readable while the store loads others.
pub struct PageView<'a> {
    page: &'a Page,
    data: Arc<PageData>,
    pub paper: Paper,
}

impl PageView<'_> {
    pub fn visible_strokes(&self) -> impl Iterator<Item = &Stroke> {
        self.data
            .strokes
            .iter()
            .filter(|stroke| self.data.history.visible(stroke.id))
    }

    pub fn render(&self, stroke: &Stroke) -> StrokeGeometry {
        self.data.history.render(self.page, stroke)
    }

    pub(crate) fn transform(&self, stroke_id: u32) -> Transform {
        self.data.history.transform(stroke_id)
    }
}

/// A page that stays readable after the notebook is unlocked.
pub struct PageCopy {
    pub page: Page,
    data: Arc<PageData>,
    paper: Paper,
}

impl PageCopy {
    pub fn view(&self) -> PageView<'_> {
        PageView {
            page: &self.page,
            data: Arc::clone(&self.data),
            paper: self.paper,
        }
    }
}

fn effective(paper: Paper, local: Option<(u64, Paper)>, global: Option<(u64, Paper)>) -> Paper {
    local
        .into_iter()
        .chain(global)
        .max_by_key(|t| t.0)
        .map_or(paper, |t| t.1)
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

/// Page files written before the manifest that makes them reachable. Unless
/// kept, they are removed, so a failed change leaves no partial page behind.
struct PendingPages<'a> {
    directory: &'a Path,
    files: Vec<PathBuf>,
}

impl<'a> PendingPages<'a> {
    fn new(directory: &'a Path) -> Self {
        Self {
            directory,
            files: Vec::new(),
        }
    }

    /// Write a page and check that it reads back unchanged.
    fn write(&mut self, page: &Page, data: &PageData) -> Result<Log, StoreError> {
        let payload = data.encode()?;
        self.files
            .push(self.directory.join(page_file::name(page.id)));
        let (log, durable) = page_file::write(self.directory, page.id, Some(&payload))?;
        let records = page_file::read(self.directory, page.id)?;
        let (copy, _) = PageData::read(&records, page, ImageValidation::Preview)?;
        if !durable || records.log != log || copy != *data {
            return Err(StoreError::Incomplete);
        }
        Ok(log)
    }

    fn keep(mut self) {
        self.files.clear();
    }
}

impl Drop for PendingPages<'_> {
    fn drop(&mut self) {
        for path in &self.files {
            let _ = fs::remove_file(path);
        }
    }
}

impl Drop for Store {
    fn drop(&mut self) {
        if !self.index_current {
            // The pages remain the source of truth if this fails.
            let _ = self.write_index();
        }
    }
}

impl Store {
    pub fn open(directory: impl AsRef<Path>) -> Result<Self, StoreError> {
        let directory = directory.as_ref();
        let writer_lock = lock_notebook(directory)?;
        let manifest = open_manifest(directory)?;
        Self::load_pages(directory, manifest, writer_lock)
    }

    pub fn create(directory: impl AsRef<Path>, manifest: &Manifest) -> Result<Self, StoreError> {
        let directory = directory.as_ref();
        let mut manifest = manifest.clone();
        manifest.format_version = FORMAT_VERSION;
        validate_manifest(&manifest)?;
        match fs::create_dir(directory) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error.into()),
        }
        let writer_lock = lock_notebook(directory)?;
        for entry in fs::read_dir(directory)? {
            if !entry?
                .file_name()
                .to_str()
                .is_some_and(|name| name == LOCK_FILE || name.starts_with(PENDING_PREFIX))
            {
                return Err(StoreError::Incomplete);
            }
        }
        let parent = directory
            .parent()
            .filter(|path| !path.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        File::open(parent)?.sync_all()?;
        for page in &manifest.pages {
            page_file::write(directory, page.id, None)?;
        }
        if !write_manifest(directory, &manifest, false)? {
            File::open(directory)?.sync_all()?;
        }
        Self::load_pages(directory, manifest, writer_lock)
    }

    fn load_pages(
        directory: &Path,
        manifest: Manifest,
        writer_lock: File,
    ) -> Result<Self, StoreError> {
        let (slots, index_current) = read_slots(directory, &manifest)?;
        let mut store = Self {
            directory: directory.into(),
            _writer_lock: writer_lock,
            manifest,
            slots,
            floor: 0,
            clock: AtomicU64::new(0),
            index_current,
        };
        store.settle();
        store.check_size(0, 0, 0)?;
        Ok(store)
    }

    pub(crate) fn relocate(&mut self, directory: &Path) -> Result<(), StoreError> {
        fs::rename(&self.directory, directory)?;
        self.directory = directory.into();
        Ok(())
    }

    pub fn notebook(&self) -> Notebook<'_> {
        Notebook(self)
    }

    pub fn write_archive(&self, destination: &Path) -> Result<(), StoreError> {
        self.write_pages(destination, &[])
    }

    pub fn write_pages(&self, destination: &Path, ids: &[u32]) -> Result<(), StoreError> {
        let mut manifest = self.manifest.clone();
        if !ids.is_empty() {
            if !manifest.infinite_canvas {
                manifest = self.editable_layout()?;
            }
            manifest.pages.retain(|p| ids.contains(&p.id));
            if manifest.pages.len() != ids.len() {
                return Err(StoreError::PageNotFound);
            }
        }
        let directory = destination.parent().filter(|p| !p.as_os_str().is_empty());
        let directory = directory.unwrap_or(Path::new("."));
        let name = destination.file_name().ok_or(StoreError::InvalidArchive)?;
        transaction::finish(&self.directory)?;
        let durable = publish_with(directory, name, false, |file| {
            let pages = manifest
                .pages
                .iter()
                .map(|page| Ok(self.slots[self.index(page.id)?].summary.log.len))
                .collect::<Result<_, StoreError>>()?;
            crate::archive::write(file, &manifest, pages, |page| {
                Ok(File::open(self.directory.join(page_file::name(page)))?)
            })
        })?;
        if !durable {
            File::open(directory)?.sync_all()?;
        }
        Ok(())
    }

    pub fn reopen(&mut self) -> Result<(), StoreError> {
        transaction::finish(&self.directory)?;
        let manifest = read_manifest(&self.directory)?;
        if manifest.notebook_id != self.manifest.notebook_id {
            return Err(StoreError::InvalidManifest);
        }
        let (slots, _) = read_slots(&self.directory, &manifest)?;
        self.manifest = manifest;
        self.slots = slots;
        self.floor = 0;
        self.index_current = false;
        self.settle();
        Ok(())
    }

    fn write_index(&self) -> Result<(), StoreError> {
        let pages: Vec<_> = self
            .manifest
            .pages
            .iter()
            .zip(&self.slots)
            .map(|(page, slot)| (page.id, &slot.summary))
            .collect();
        let bytes = page_file::seal(&rmp_serde::to_vec(&pages)?)?;
        let mut file = Builder::new()
            .prefix(PENDING_PREFIX)
            .tempfile_in(&self.directory)?;
        // Every summary names the exact page file it describes, so a lost or
        // reordered write here can only cause a page to be read again.
        file.write_all(&bytes)?;
        file.persist(self.directory.join(INDEX))
            .map_err(|error| error.error)?;
        Ok(())
    }

    /// Read a page, from memory if it is loaded.
    fn load(&self, index: usize) -> Result<Arc<PageData>, StoreError> {
        let slot = &self.slots[index];
        let now = self.clock.fetch_add(1, Ordering::Relaxed) + 1;
        slot.used.store(now, Ordering::Relaxed);
        let mut loaded = slot.data();
        if let Some(data) = &*loaded {
            return Ok(Arc::clone(data));
        }
        let data = Arc::new(self.read(index, ImageValidation::Full)?);
        *loaded = Some(Arc::clone(&data));
        drop(loaded);
        self.unload(LOADED_BYTES);
        Ok(data)
    }

    fn read(&self, index: usize, images: ImageValidation) -> Result<PageData, StoreError> {
        let page = &self.manifest.pages[index];
        let records = page_file::read(&self.directory, page.id)?;
        if records.log != self.slots[index].summary.log {
            return Err(StoreError::Incomplete);
        }
        let (mut data, _) = PageData::read(&records, page, images)?;
        data.forget(self.floor, self.redo_floor());
        Ok(data)
    }

    /// Copy a page for reading without keeping it loaded, so going through a
    /// whole notebook does not release the pages being edited.
    pub fn peek_page(&self, page_id: u32) -> Result<PageCopy, StoreError> {
        let index = self.index(page_id)?;
        let loaded = self.slots[index].data().clone();
        Ok(PageCopy {
            page: self.manifest.pages[index].clone(),
            data: match loaded {
                Some(data) => data,
                None => Arc::new(self.read(index, ImageValidation::Preview)?),
            },
            paper: self.paper(index),
        })
    }

    /// Release the least recently used pages. Everything on them is saved.
    fn unload(&self, limit: u64) {
        let mut loaded: Vec<_> = self
            .slots
            .iter()
            .filter_map(|slot| {
                let weight = slot.data().as_ref()?.weight();
                Some((slot.used.load(Ordering::Relaxed), weight, slot))
            })
            .collect();
        loaded.sort_unstable_by_key(|&(used, _, _)| std::cmp::Reverse(used));
        let mut total = 0;
        for (index, (_, weight, slot)) in loaded.into_iter().enumerate() {
            total += weight;
            if index > 0 && total > limit {
                *slot.data() = None;
            }
        }
    }

    pub fn page(&self, page_id: u32) -> Result<PageView<'_>, StoreError> {
        let index = self.index(page_id)?;
        Ok(PageView {
            page: &self.manifest.pages[index],
            data: self.load(index)?,
            paper: self.paper(index),
        })
    }

    pub(crate) fn has_text(&self, page_id: u32) -> Result<bool, StoreError> {
        Ok(self.slots[self.index(page_id)?].summary.has_text)
    }

    fn append(&mut self, index: usize, payload: &[u8]) -> Result<(), StoreError> {
        // Making room can release this page. The caller edits it next.
        self.load(index)?;
        transaction::finish(&self.directory)?;
        let slot = &mut self.slots[index];
        slot.summary.log = page_file::append(
            &self.directory,
            self.manifest.pages[index].id,
            slot.summary.log,
            payload,
        )?;
        Ok(())
    }

    /// Finish a saved change: bring the summaries and history limits up to
    /// date, then shrink the page file if most of it is no longer needed.
    fn saved(&mut self, index: usize, floor: u64) {
        let slot = &mut self.slots[index];
        slot.summary.floor = slot.summary.floor.max(floor);
        self.refresh(index);
        self.settle();
        self.compact(index);
    }

    fn refresh(&mut self, index: usize) {
        self.index_current = false;
        let slot = &mut self.slots[index];
        let data = slot.data.get_mut().unwrap_or_else(PoisonError::into_inner);
        if let Some(data) = data {
            slot.summary.update(data);
        }
    }

    fn settle(&mut self) {
        let redo_floor = self.redo_floor();
        let manifest_floor = self.manifest.layout.as_ref().map_or(0, |l| l.undo_floor);
        self.floor = self
            .slots
            .iter()
            .map(|slot| slot.summary.floor)
            .fold(self.floor.max(manifest_floor), u64::max);
        // A move between pages is one edit with the same origin on both.
        let mut undo = BTreeSet::new();
        let mut redo = BTreeSet::new();
        for slot in &self.slots {
            let summary = &slot.summary;
            undo.extend(
                summary
                    .undo
                    .iter()
                    .map(|m| m.origin)
                    .filter(|&origin| origin > self.floor),
            );
            redo.extend(
                summary
                    .redo
                    .iter()
                    .filter(|m| m.position >= redo_floor)
                    .map(|m| m.origin),
            );
        }
        let extra = (undo.len() + redo.len()).saturating_sub(UNDO_LIMIT);
        if let Some(&origin) = extra.checked_sub(1).and_then(|last| undo.iter().nth(last)) {
            self.floor = origin;
        }
        for slot in &mut self.slots {
            if !slot.summary.forget(self.floor, redo_floor) {
                continue;
            }
            self.index_current = false;
            let data = slot.data.get_mut().unwrap_or_else(PoisonError::into_inner);
            if let Some(data) = data {
                Arc::make_mut(data).forget(self.floor, redo_floor);
                slot.summary.update(data);
            } else {
                slot.summary.unswept = true;
            }
        }
    }

    /// The floor to save with the next new edit, which replaces every redo.
    fn next_floor(&self) -> u64 {
        let origins: BTreeSet<_> = self
            .slots
            .iter()
            .flat_map(|slot| slot.summary.undo.iter().map(|mark| mark.origin))
            .collect();
        let extra = (origins.len() + 1).saturating_sub(UNDO_LIMIT);
        extra
            .checked_sub(1)
            .and_then(|last| origins.iter().nth(last))
            .map_or(self.floor, |&origin| origin.max(self.floor))
    }

    fn compact(&mut self, index: usize) {
        let slot = &mut self.slots[index];
        let len = slot.summary.log.len;
        let data = slot.data.get_mut().unwrap_or_else(PoisonError::into_inner);
        let Some(data) = data else { return };
        let worthwhile = |size: u64| len >= size + MIN_WASTE && len >= size * 2;
        if len < slot.compact_at || !worthwhile(data.compact_size()) {
            return;
        }
        // Everything is already saved, so a failure only postpones this. An
        // unfinished move still has to append to the page as it is now.
        if transaction::finish(&self.directory).is_err() {
            return;
        }
        let page = &self.manifest.pages[index];
        slot.compact_at = len + len / 4 + MIN_WASTE;
        let Ok(payload) = data.encode() else { return };
        if !worthwhile(page_file::HEADER + page_file::frame_len(&payload)) {
            return;
        }
        if let Ok((log, _)) = page_file::write(&self.directory, page.id, Some(&payload)) {
            slot.summary.log = log;
            slot.summary.unswept = false;
            slot.compact_at = 0;
        }
    }

    /// Check room for new content, first removing ink that only dropped edits
    /// still needed.
    fn make_room(&mut self, strokes: usize, samples: usize, bytes: u64) -> Result<(), StoreError> {
        if self.check_size(strokes, samples, bytes).is_ok() {
            return Ok(());
        }
        for index in 0..self.slots.len() {
            let slot = &mut self.slots[index];
            if slot.summary.unswept || slot.summary.log.len > MIN_WASTE {
                self.load(index)?;
                self.refresh(index);
                self.slots[index].summary.unswept = false;
                self.compact(index);
            }
        }
        self.check_size(strokes, samples, bytes)
    }

    fn check_size(&self, strokes: usize, samples: usize, bytes: u64) -> Result<(), StoreError> {
        let summaries = || self.slots.iter().map(|slot| &slot.summary);
        if summaries().map(|s| s.strokes).sum::<usize>() + strokes > MAX_STROKES
            || summaries().map(|s| s.samples).sum::<usize>() + samples > MAX_NOTEBOOK_SAMPLES
            || summaries().map(|s| s.log.len).sum::<u64>() + bytes > MAX_NOTEBOOK_BYTES
        {
            return Err(StoreError::Size);
        }
        Ok(())
    }

    fn check_record(
        &mut self,
        strokes: &[&Stroke],
        bytes: &[u8],
        limit: u64,
    ) -> Result<(), StoreError> {
        if bytes.len() as u64 > limit {
            return Err(StoreError::Size);
        }
        let samples = strokes.iter().map(|stroke| stroke.point_budget()).sum();
        self.make_room(strokes.len(), samples, page_file::frame_len(bytes))
    }

    fn save_edit(
        &mut self,
        index: usize,
        command: Option<Command>,
    ) -> Result<EditChange, StoreError> {
        let Some(command) = command else {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        };
        let sequence = self.next_history_sequence()?;
        let floor = if matches!(command, Command::Undo | Command::Redo) {
            self.floor
        } else {
            self.next_floor()
        };
        let payload = encode_edit(floor, sequence, &command)?;
        // Undo must keep working in a full notebook.
        if !matches!(command, Command::Undo | Command::Redo) {
            self.check_record(&[], &payload, MAX_RECORD_BYTES)?;
        }
        self.append(index, &payload)?;
        let mut change = self.apply_edit(index, &command, sequence);
        self.saved(index, floor);
        change.durable = true;
        Ok(change)
    }

    fn apply_edit(&mut self, index: usize, command: &Command, sequence: u64) -> EditChange {
        let page = &self.manifest.pages[index];
        let data = self.slots[index].loaded();
        data.history
            .action(command, &data.strokes, page, sequence)
            .expect("validated editor command")
    }

    pub fn commit(&mut self, style: Style, samples: Vec<Sample>) -> Result<Commit, StoreError> {
        let page_id = self.manifest.pages[0].id;
        self.commit_on_page(page_id, style, samples)
    }

    pub fn add_page(&mut self) -> Result<Commit, StoreError> {
        if self.manifest.infinite_canvas {
            return Err(StoreError::InvalidEdit);
        }
        if self.manifest.pages.len() >= MAX_PAGES {
            return Err(StoreError::PageLimit);
        }
        let mut manifest = self.manifest.clone();
        let mut page = manifest.pages.last().unwrap().clone();
        page.id = next_page_id(&mut manifest)?;
        let id = page.id;
        let directory = self.directory.clone();
        let mut pending = PendingPages::new(&directory);
        let data = PageData::default();
        let log = pending.write(&page, &data)?;
        manifest.pages.push(page);
        let durable = write_manifest(&self.directory, &manifest, true)?;
        pending.keep();
        self.manifest = manifest;
        self.slots.push(new_slot(log, data));
        self.index_current = false;
        self.load(self.slots.len() - 1)?;
        self.unload(LOADED_BYTES);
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
        let page = &self.manifest.pages[self.index(page_id)?];
        let media = crate::media::Media::text(page, position, text, size, options.into())?;
        self.commit_media(page_id, media, rgb)
    }

    /// Save the new text and its predecessor in one record.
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
        let data = self.load(index)?;
        let page = &self.manifest.pages[index];
        if !data.history.editable_ids(page, &data.strokes, &[id]) {
            return Err(StoreError::InvalidEdit);
        }
        let mut stroke = data.stroke(id).ok_or(StoreError::InvalidEdit)?.clone();
        let Some(crate::media::Media::Text { bounds, .. }) = &stroke.media else {
            return Err(StoreError::InvalidEdit);
        };
        stroke.media = Some(crate::media::Media::text(
            page,
            [bounds.x, bounds.y],
            text,
            size,
            options.into(),
        )?);
        stroke.style.rgb = rgb;
        stroke.id = data.next_id()?;
        let mut geometry = data.history.copy_geometry(id);
        geometry.replaces_text = Some(id);
        drop(data);
        let mut change = self.save_paste(index, vec![PastedStroke { stroke, geometry }])?;
        change.removed.push(id);
        Ok(change)
    }

    pub fn commit_image(
        &mut self,
        page_id: u32,
        center: [f64; 2],
        bytes: Vec<u8>,
    ) -> Result<Commit, StoreError> {
        let page = &self.manifest.pages[self.index(page_id)?];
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
        let index = self.index(page_id)?;
        let data = self.load(index)?;
        let id = data.next_id()?;
        let stroke = Stroke {
            history_sequence: 0,
            id,
            style,
            samples,
            shape,
            media,
        };
        data.check_stroke(&self.manifest.pages[index], &stroke, ImageValidation::Full)?;
        drop(data);
        let sequence = self.next_history_sequence()?;
        let floor = self.next_floor();
        let payload = NewRecord::Stroke {
            floor,
            sequence,
            stroke: &stroke,
        }
        .encode()?;
        self.check_record(&[&stroke], &payload, MAX_STROKE_BYTES)?;
        self.append(index, &payload)?;
        let data = self.slots[index].loaded();
        data.append(stroke);
        data.history.draw(id, sequence);
        self.saved(index, floor);
        Ok(Commit { id, durable: true })
    }

    fn index(&self, page_id: u32) -> Result<usize, StoreError> {
        self.manifest
            .pages
            .iter()
            .position(|page| page.id == page_id)
            .ok_or(StoreError::PageNotFound)
    }

    fn paper(&self, index: usize) -> Paper {
        let summary = &self.slots[index].summary;
        effective(summary.paper, summary.local, self.template())
    }

    pub fn edit_state(&self, page_id: u32) -> Result<(Paper, bool, bool), StoreError> {
        Ok((
            self.paper(self.index(page_id)?),
            self.history_target(false).is_some(),
            self.history_target(true).is_some(),
        ))
    }

    // A new edit anywhere discards every older redo. Keep that boundary even
    // if its page is deleted or excluded from a page backup.
    fn redo_floor(&self) -> u64 {
        self.slots
            .iter()
            .map(|slot| slot.summary.last_edit)
            .chain(self.manifest.layout.as_ref().map(|l| l.history_floor))
            .max()
            .unwrap_or(0)
    }

    fn next_history_sequence(&self) -> Result<u64, StoreError> {
        self.slots
            .iter()
            .map(|slot| slot.summary.last_sequence)
            .chain(self.manifest.layout.as_ref().map(|l| l.history_floor))
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(StoreError::Size)
    }

    /// The page that holds the next edit to undo or redo.
    fn history_target(&self, redo: bool) -> Option<usize> {
        self.slots
            .iter()
            .enumerate()
            .filter_map(|(index, slot)| Some((slot.summary.next(redo)?, index)))
            .max()
            .map(|(_, index)| index)
    }

    fn template(&self) -> Option<(u64, Paper)> {
        self.slots
            .iter()
            .filter_map(|slot| slot.summary.template)
            .chain(
                self.manifest
                    .layout
                    .as_ref()
                    .and_then(|layout| layout.retained_template),
            )
            .max_by_key(|(revision, _)| *revision)
    }

    pub fn page_papers(&self) -> Vec<Paper> {
        (0..self.slots.len())
            .map(|index| self.paper(index))
            .collect()
    }

    pub fn set_template(&mut self, page_id: u32, paper: Paper) -> Result<EditChange, StoreError> {
        self.apply_template(page_id, paper, false)
    }

    fn next_revision(&self) -> Result<u64, StoreError> {
        self.slots
            .iter()
            .map(|slot| slot.summary.last_revision)
            .chain(
                self.manifest
                    .layout
                    .as_ref()
                    .and_then(|l| l.retained_template.map(|t| t.0)),
            )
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
        let unchanged = if local {
            self.paper(index) == paper
        } else {
            self.template().is_some_and(|(_, p)| p == paper)
                && self.page_papers().iter().all(|p| *p == paper)
        };
        let revision = self.next_revision()?;
        self.load(index)?;
        self.save_edit(
            index,
            (!unchanged).then_some(if local {
                Command::PageTemplate { revision, paper }
            } else {
                Command::Template { revision, paper }
            }),
        )
    }

    /// Copies of the visible elements. Use [`Self::page`] to read them in place.
    pub fn visible_strokes(
        &self,
        page_id: u32,
    ) -> Result<impl Iterator<Item = Stroke> + use<>, StoreError> {
        let strokes: Vec<_> = self.page(page_id)?.visible_strokes().cloned().collect();
        Ok(strokes.into_iter())
    }

    pub fn stroke_offset(&self, page_id: u32, stroke_id: u32) -> Result<[f64; 2], StoreError> {
        Ok(self.page(page_id)?.data.history.offset(stroke_id))
    }

    pub fn render_stroke(
        &self,
        page_id: u32,
        stroke_id: u32,
    ) -> Result<StrokeGeometry, StoreError> {
        let page = self.page(page_id)?;
        let stroke = page.data.stroke(stroke_id).ok_or(StoreError::InvalidEdit)?;
        Ok(page.render(stroke))
    }

    pub fn select_ink(&self, page_id: u32, polygon: &[[f64; 2]]) -> Result<Vec<u32>, StoreError> {
        let page = self.page(page_id)?;
        page.data
            .history
            .select(page.page, &page.data.strokes, polygon)
    }

    /// Plan an edit against the current page, then save it.
    fn edit(
        &mut self,
        page_id: u32,
        plan: impl FnOnce(&History, &Page, &[Stroke]) -> Result<Option<Command>, StoreError>,
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let data = self.load(index)?;
        let command = plan(&data.history, &self.manifest.pages[index], &data.strokes)?;
        drop(data);
        self.save_edit(index, command)
    }

    pub fn move_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
        delta: [f64; 2],
    ) -> Result<EditChange, StoreError> {
        self.edit(page_id, |history, page, strokes| {
            history.move_selection(page, strokes, ids, delta)
        })
    }

    pub fn editable_outline(
        &self,
        page_id: u32,
        id: u32,
    ) -> Result<Option<(Vec<crate::ink::InkPoint>, crate::ink::LineStyle)>, StoreError> {
        let data = self.load(self.index(page_id)?)?;
        let stroke = data.stroke(id).ok_or(StoreError::InvalidEdit)?;
        Ok(data.history.editable_outline(stroke))
    }

    pub fn reshape(
        &mut self,
        page_id: u32,
        id: u32,
        points: Vec<[f64; 2]>,
    ) -> Result<EditChange, StoreError> {
        self.edit(page_id, |history, page, strokes| {
            history.reshape(page, strokes, id, points)
        })
    }

    pub fn transform_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
        transform: Transform,
    ) -> Result<EditChange, StoreError> {
        self.edit(page_id, |history, page, strokes| {
            history.transform_selection(page, strokes, ids, transform)
        })
    }

    pub fn delete_selection(
        &mut self,
        page_id: u32,
        ids: Vec<u32>,
    ) -> Result<EditChange, StoreError> {
        self.edit(page_id, |history, page, strokes| {
            history.delete_selection(page, strokes, ids)
        })
    }

    pub fn copy_selection(
        &self,
        page_id: u32,
        ids: &[u32],
    ) -> Result<SelectionClipboard, StoreError> {
        let index = self.index(page_id)?;
        let data = self.load(index)?;
        let page = &self.manifest.pages[index];
        if !data.history.editable_ids(page, &data.strokes, ids) {
            return Err(StoreError::InvalidEdit);
        }
        let mut min = [f64::INFINITY; 2];
        let mut max = [f64::NEG_INFINITY; 2];
        let paste: Vec<_> = ids
            .iter()
            .filter_map(|&id| {
                let stroke = data.stroke(id)?.clone();
                let geometry = data.history.copy_geometry(id);
                for [x, y] in geometry.points(&stroke) {
                    min = [min[0].min(x), min[1].min(y)];
                    max = [max[0].max(x), max[1].max(y)];
                }
                Some(PastedStroke { stroke, geometry })
            })
            .collect();
        // Check the record size before a cut can remove the selection. Leave room for IDs and offsets.
        let bytes = NewRecord::Paste {
            floor: 0,
            sequence: 0,
            paste: &paste,
        }
        .encode()?;
        if bytes.len() as u64 + ids.len() as u64 * 64 > MAX_PASTE_BYTES {
            return Err(StoreError::Size);
        }
        Ok(SelectionClipboard { paste, min, max })
    }

    pub fn paste_selection(
        &mut self,
        page_id: u32,
        clipboard: &SelectionClipboard,
        position: [f64; 2],
    ) -> Result<EditChange, StoreError> {
        let index = self.index(page_id)?;
        let paste = self.place(index, clipboard, position)?;
        self.save_paste(index, paste)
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
        let paste = self.place(destination, &clipboard, position)?;
        let sequence = self.next_history_sequence()?;
        let floor = self.next_floor();
        let erase = Command::Erase(ids);
        let erase_bytes = encode_edit(floor, sequence, &erase)?;
        let paste_bytes = self.encode_paste(destination, floor, sequence, &paste)?;
        self.load_both(source, destination)?;
        let durable = self.append_both([(source, erase_bytes), (destination, paste_bytes)])?;
        let mut source_change = self.apply_edit(source, &erase, sequence);
        source_change.page_id = Some(source_id);
        let restored = self.slots[destination].loaded().paste(paste, sequence);
        self.refresh(source);
        self.saved(destination, floor);
        self.compact(source);
        Ok(EditChange {
            page_id: Some(destination_id),
            restored,
            durable,
            other_page: Some(Box::new(source_change)),
            ..Default::default()
        })
    }

    /// Load two pages at once, whatever the memory limit.
    fn load_both(&self, first: usize, second: usize) -> Result<(), StoreError> {
        let data = [self.load(first)?, self.load(second)?];
        for (index, data) in [first, second].into_iter().zip(data) {
            *self.slots[index].data() = Some(data);
        }
        Ok(())
    }

    fn append_both(&mut self, records: [(usize, Vec<u8>); 2]) -> Result<bool, StoreError> {
        let logs = records.each_ref().map(|(index, payload)| {
            let log = self.slots[*index].summary.log;
            let len = log.len + page_file::frame_len(payload);
            (*index, Log { len, ..log })
        });
        let appends = records.map(|(index, payload)| {
            let log = self.slots[index].summary.log;
            (self.manifest.pages[index].id, log, payload)
        });
        let durable = transaction::commit(&self.directory, appends)?;
        for (index, log) in logs {
            self.slots[index].summary.log = log;
        }
        Ok(durable)
    }

    /// Give copied elements their place and IDs on a page.
    fn place(
        &self,
        index: usize,
        clipboard: &SelectionClipboard,
        position: [f64; 2],
    ) -> Result<Vec<PastedStroke>, StoreError> {
        let page = &self.manifest.pages[index];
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
        let first = self.load(index)?.next_id()?;
        if first.checked_add(clipboard.paste.len() as u32).is_none() {
            return Err(StoreError::Size);
        }
        Ok((first..)
            .zip(&clipboard.paste)
            .map(|(id, item)| PastedStroke {
                stroke: Stroke {
                    id,
                    ..item.stroke.clone()
                },
                geometry: item.geometry.translated(delta),
            })
            .collect())
    }

    fn encode_paste(
        &mut self,
        index: usize,
        floor: u64,
        sequence: u64,
        paste: &[PastedStroke],
    ) -> Result<Vec<u8>, StoreError> {
        self.load(index)?
            .check_paste(&self.manifest.pages[index], paste, ImageValidation::Full)?;
        let payload = NewRecord::Paste {
            floor,
            sequence,
            paste,
        }
        .encode()?;
        let strokes: Vec<_> = paste.iter().map(|item| &item.stroke).collect();
        self.check_record(&strokes, &payload, MAX_PASTE_BYTES)?;
        Ok(payload)
    }

    fn save_paste(
        &mut self,
        index: usize,
        paste: Vec<PastedStroke>,
    ) -> Result<EditChange, StoreError> {
        let sequence = self.next_history_sequence()?;
        let floor = self.next_floor();
        let payload = self.encode_paste(index, floor, sequence, &paste)?;
        self.load(index)?;
        self.append(index, &payload)?;
        let restored = self.slots[index].loaded().paste(paste, sequence);
        self.saved(index, floor);
        Ok(EditChange {
            restored,
            durable: true,
            ..Default::default()
        })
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
        self.edit(page_id, |history, page, strokes| {
            history.erase(page, strokes, points, tool)
        })
    }

    pub fn change_paper(&mut self, page_id: u32, paper: Paper) -> Result<EditChange, StoreError> {
        self.edit(page_id, |history, _, _| {
            Ok((history.paper() != paper).then_some(Command::Paper(paper)))
        })
    }

    pub fn step_history(&mut self, page_id: u32, redo: bool) -> Result<EditChange, StoreError> {
        self.index(page_id)?;
        let Some(index) = self.history_target(redo) else {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        };
        let command = if redo { Command::Redo } else { Command::Undo };
        let position = self.slots[index].summary.next(redo);
        let other = self
            .slots
            .iter()
            .position(|slot| slot.summary.next(redo) == position)
            .filter(|&other| other != index);
        // Only a move between pages gives two of them the same position.
        let Some(other) = other else {
            self.load(index)?;
            let mut change = self.save_edit(index, Some(command))?;
            change.page_id = Some(self.manifest.pages[index].id);
            return Ok(change);
        };
        let sequence = self.next_history_sequence()?;
        let payload = encode_edit(self.floor, sequence, &command)?;
        self.load_both(index, other)?;
        let durable = self.append_both([(index, payload.clone()), (other, payload)])?;
        let mut change = self.apply_edit(index, &command, sequence);
        let mut other_change = self.apply_edit(other, &command, sequence);
        self.refresh(other);
        self.saved(index, self.floor);
        change.page_id = Some(self.manifest.pages[index].id);
        change.durable = durable;
        other_change.page_id = Some(self.manifest.pages[other].id);
        change.other_page = Some(Box::new(other_change));
        Ok(change)
    }
}

fn encode_edit(floor: u64, sequence: u64, command: &Command) -> Result<Vec<u8>, StoreError> {
    NewRecord::Edit {
        floor,
        sequence,
        command,
    }
    .encode()
}

fn new_slot(log: Log, data: PageData) -> Slot {
    let mut summary = Summary {
        log,
        ..Summary::default()
    };
    summary.update(&data);
    Slot::new(summary, Some(Arc::new(data)))
}

/// Read the manifest, finishing any interrupted change and converting older
/// formats. Callers hold the notebook writer lock.
pub(crate) fn open_manifest(directory: &Path) -> Result<Manifest, StoreError> {
    let manifest = read_manifest(directory)?;
    let manifest = if manifest.format_version == FORMAT_VERSION {
        transaction::finish(directory)?;
        manifest
    } else {
        legacy::upgrade(directory, manifest)?
    };
    remove_unused(directory, &manifest);
    Ok(manifest)
}

/// Remove files that a finished conversion or an interrupted change left.
fn remove_unused(directory: &Path, manifest: &Manifest) {
    let Ok(entries) = fs::read_dir(directory) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        let unused = legacy::is_legacy_file(name)
            || name.starts_with(PENDING_PREFIX)
            || page_file::page_id(name)
                .is_some_and(|id| manifest.pages.iter().all(|page| page.id != id));
        if unused && entry.file_type().is_ok_and(|kind| kind.is_file()) {
            let _ = fs::remove_file(entry.path());
        }
    }
}

fn read_index(directory: &Path) -> Vec<(u32, Summary)> {
    read_limited(&directory.join(INDEX), MAX_INDEX_BYTES)
        .ok()
        .and_then(|bytes| rmp_serde::from_slice(page_file::unseal(&bytes)?).ok())
        .unwrap_or_default()
}

/// A page's summary, with its content when it had to be read anyway.
type ReadPage = (Summary, Option<PageData>);

/// Describe every page, reading only those that changed since the index was
/// saved. The second value tells whether the index covered all of them.
fn read_summaries(
    directory: &Path,
    manifest: &Manifest,
    images: ImageValidation,
) -> Result<(Vec<ReadPage>, bool), StoreError> {
    let mut index: std::collections::HashMap<_, _> = read_index(directory).into_iter().collect();
    let mut current = true;
    let mut loaded = 0;
    let summaries = manifest
        .pages
        .iter()
        .map(|page| {
            let log = page_file::stat(directory, page.id)?;
            if let Some(summary) = index.remove(&page.id).filter(|summary| summary.log == log) {
                return Ok((summary, None));
            }
            current = false;
            let records = page_file::read(directory, page.id)?;
            let (data, floor) = PageData::read(&records, page, images)?;
            let mut summary = Summary {
                log: records.log,
                floor,
                ..Summary::default()
            };
            summary.update(&data);
            loaded += data.weight();
            Ok((summary, (loaded <= LOADED_BYTES).then_some(data)))
        })
        .collect::<Result<_, StoreError>>()?;
    Ok((summaries, current))
}

fn read_slots(directory: &Path, manifest: &Manifest) -> Result<(Vec<Slot>, bool), StoreError> {
    let (summaries, current) = read_summaries(directory, manifest, ImageValidation::Full)?;
    let slots = summaries
        .into_iter()
        .map(|(summary, data)| Slot::new(summary, data.map(Arc::new)))
        .collect();
    Ok((slots, current))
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
        version @ (FIRST_FORMAT_VERSION | PAGED_FORMAT_VERSION) => {
            legacy::read_manifest(directory, &bytes, version)?
        }
        unsupported => return Err(StoreError::UnsupportedVersion(unsupported)),
    };
    validate_manifest(&manifest)?;
    Ok(manifest)
}

fn validate_manifest(manifest: &Manifest) -> Result<(), StoreError> {
    if manifest
        .cover
        .as_ref()
        .is_some_and(|cover| manifest.format_version == FIRST_FORMAT_VERSION || !cover.valid())
        || manifest.notebook_id.is_empty()
        || manifest.notebook_id.len() > 128
        || manifest.title.trim().is_empty()
        || manifest.title.len() > 1024
        || manifest.created_ms < 0
        || manifest.pages.is_empty()
        || manifest.pages.len() > MAX_PAGES
        || (manifest.infinite_canvas
            && (manifest.format_version == FIRST_FORMAT_VERSION
                || manifest.pages.len() != 1
                || manifest.pages[0].width != MAX_PAGE_DIMENSION
                || manifest.pages[0].height != MAX_PAGE_DIMENSION))
        || !matches!(
            manifest.format_version,
            FIRST_FORMAT_VERSION | PAGED_FORMAT_VERSION | FORMAT_VERSION
        )
        || (manifest.format_version == FIRST_FORMAT_VERSION && manifest.pages.len() != 1)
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
                    || layout.undo_floor != 0
                    || !matches!(layout.retained_template, Some((1, _)))
            }
            Some(layout) => {
                manifest.format_version == FIRST_FORMAT_VERSION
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

/// Read every page to check a notebook before it returns to the library.
/// Callers hold the notebook writer lock.
pub(crate) fn check_notebook(directory: &Path) -> Result<(), StoreError> {
    let manifest = open_manifest(directory)?;
    for page in &manifest.pages {
        let records = page_file::read(directory, page.id)?;
        PageData::read(&records, page, ImageValidation::Full)?;
    }
    Ok(())
}

pub(crate) fn modified_ms(directory: &Path, manifest: &Manifest) -> Result<i64, StoreError> {
    let latest = manifest
        .created_ms
        .max(unix_ms(fs::metadata(directory.join(MANIFEST))?.modified()?));
    if manifest.format_version != FORMAT_VERSION {
        return Ok(latest.max(legacy::modified_ms(directory, manifest)?));
    }
    manifest.pages.iter().try_fold(latest, |latest, page| {
        match fs::metadata(directory.join(page_file::name(page.id))) {
            Ok(metadata) => Ok(latest.max(unix_ms(metadata.modified()?))),
            // A damaged notebook is still listed. Opening it reports the problem.
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(latest),
            Err(error) => Err(error.into()),
        }
    })
}

/// The first page for a cover. The notebook may be open elsewhere, so this
/// reads what is saved without finishing or converting anything.
pub(crate) fn preview(
    directory: &Path,
    manifest: &Manifest,
) -> Result<(Vec<StrokeGeometry>, Paper), StoreError> {
    let first = &manifest.pages[0];
    let (data, template) = if manifest.format_version == FORMAT_VERSION {
        let (summaries, _) = read_summaries(directory, manifest, ImageValidation::Preview)?;
        let template = summaries
            .iter()
            .filter_map(|(summary, _)| summary.template)
            .max_by_key(|(revision, _)| *revision);
        let data = match summaries.into_iter().next() {
            Some((_, Some(data))) => data,
            _ => {
                let records = page_file::read(directory, first.id)?;
                PageData::read(&records, first, ImageValidation::Preview)?.0
            }
        };
        (data, template)
    } else {
        legacy::preview(directory, manifest)?
    };
    let template = template
        .into_iter()
        .chain(manifest.layout.as_ref().and_then(|l| l.retained_template))
        .max_by_key(|(revision, _)| *revision);
    let history = &data.history;
    let strokes = data
        .strokes
        .iter()
        .filter(|s| history.visible(s.id))
        .map(|s| history.render(first, s))
        .collect();
    let paper = effective(history.paper(), history.local, template);
    Ok((strokes, paper))
}

/// Write a validated page into a notebook that is still being restored.
pub(crate) fn stage_page(directory: &Path, page: &Page, data: &PageData) -> Result<(), StoreError> {
    let mut pending = PendingPages::new(directory);
    pending.write(page, data)?;
    pending.keep();
    Ok(())
}

/// Write a page file from a backup and check everything in it.
pub(crate) fn stage_page_file(
    directory: &Path,
    page: &Page,
    size: u64,
    source: &mut impl Read,
) -> Result<(usize, usize), StoreError> {
    let mut file = File::create_new(directory.join(page_file::name(page.id)))?;
    if io::copy(&mut source.take(size), &mut file)? != size {
        return Err(StoreError::InvalidArchive);
    }
    file.sync_all()?;
    let records = page_file::read(directory, page.id)?;
    if records.log.len != size {
        return Err(StoreError::InvalidArchive);
    }
    let (data, _) = PageData::read(&records, page, ImageValidation::Full)?;
    Ok((data.strokes.len(), data.samples))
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
    transaction::finish(directory)?;
    publish_manifest(directory, manifest, replace)
}

fn publish_manifest(
    directory: &Path,
    manifest: &Manifest,
    replace: bool,
) -> Result<bool, StoreError> {
    if manifest.format_version != FORMAT_VERSION {
        return Err(StoreError::InvalidManifest);
    }
    validate_manifest(manifest)?;
    let bytes = serde_json::to_vec(manifest)?;
    if bytes.len() as u64 > MAX_MANIFEST_BYTES {
        return Err(StoreError::Size);
    }
    publish_record(directory, MANIFEST, &bytes, replace)
}

pub(crate) fn publish(
    directory: &Path,
    name: &str,
    bytes: &[u8],
    replace: bool,
) -> Result<bool, StoreError> {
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        ink::{Brush, LineStyle},
        library::{Library, filled_notebooks::COURSE_TITLE},
    };

    const PEN: Style = Style {
        width: 2.4,
        rgb: 0x292842,
        opacity: 1.0,
        brush: Brush::Pen,
        line_style: LineStyle::Variable,
    };

    fn letter(index: u32) -> Vec<Sample> {
        let x = 40.0 + f64::from(index % 28) * 24.0;
        let y = 112.0 + f64::from(index / 28 % 28) * 32.0;
        (0..36)
            .map(|step| {
                let t = f64::from(step) / 35.0;
                Sample {
                    x: x + 17.0 * t,
                    y: y + 7.0 * (t * 8.0 + f64::from(index)).sin(),
                    pressure: 0.35 + 0.3 * (t * 3.0).sin(),
                    time_ms: step * 8,
                    tilt: Some(0.6),
                    orientation: Some(0.3),
                }
            })
            .collect()
    }

    fn visible(store: &Store) -> Vec<usize> {
        let pages = store.manifest.pages.iter();
        pages
            .map(|page| store.page(page.id).unwrap().visible_strokes().count())
            .collect()
    }

    fn loaded(store: &Store) -> usize {
        let slots = store.slots.iter();
        slots.filter(|slot| slot.data().is_some()).count()
    }

    #[test]
    fn edits_and_undo_work_while_pages_leave_memory() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::create(dir.path(), &Manifest::default()).unwrap();
        store.add_page().unwrap();
        store.add_page().unwrap();
        let mut states = vec![visible(&store)];
        for index in 0..60 {
            let page = index % 3 + 1;
            store.unload(0);
            // Empty pages take no memory, so they can stay.
            assert!(index < 3 || loaded(&store) <= 1);
            if index % 10 == 9 {
                let ids = store.page(page).unwrap();
                let ids = ids.visible_strokes().map(|stroke| stroke.id).collect();
                store.unload(0);
                store
                    .transfer_selection(page, page % 3 + 1, ids, [380.0, 500.0])
                    .unwrap();
            } else {
                store.commit_on_page(page, PEN, letter(index)).unwrap();
            }
            states.push(visible(&store));
        }
        for reopen in [false, true] {
            if reopen {
                drop(store);
                store = Store::open(dir.path()).unwrap();
                assert_eq!(loaded(&store), 0, "the index avoids reading pages");
            }
            for state in states.iter().rev().skip(1) {
                store.unload(0);
                store.step_history(1, false).unwrap();
                assert_eq!(visible(&store), *state);
            }
            for state in &states[1..] {
                store.unload(0);
                store.step_history(1, true).unwrap();
                assert_eq!(visible(&store), *state);
            }
        }
    }

    /// Too slow without optimization, so CONTRIBUTING.md lists it separately.
    #[test]
    #[ignore = "run with --release before merging storage or PDF changes"]
    fn a_full_course_opens_edits_exports_and_restores() {
        let support = tempfile::tempdir().unwrap();
        let library = Library::open(support.path()).unwrap();
        library.add_filled_notebooks().unwrap();
        library.add_filled_notebooks().unwrap();
        let entries = library.list().unwrap();
        assert_eq!(entries.len(), 2, "they are added once");
        let course = entries.iter().find(|e| e.title == COURSE_TITLE).unwrap();
        let open = || library.open_notebook(&course.id).unwrap();

        let mut store = open();
        assert_eq!(loaded(&store), 0);
        // 784 strokes and a title.
        let strokes = 785;
        assert_eq!(visible(&store), vec![strokes; MAX_PAGES]);
        assert!(loaded(&store) < MAX_PAGES / 2, "pages stay in memory");
        // Twenty edits more than undo keeps, spread over every page.
        let edits = UNDO_LIMIT as u32 + 20;
        for index in 0..edits {
            let page = index * 37 % MAX_PAGES as u32 + 1;
            store.commit_on_page(page, PEN, letter(index)).unwrap();
        }
        drop(store);
        let mut store = open();
        for redo in [false, true] {
            for _ in 0..UNDO_LIMIT {
                store.step_history(1, redo).unwrap();
            }
            let (_, undo, can_redo) = store.edit_state(1).unwrap();
            assert_eq!((undo, can_redo), (redo, !redo));
            let kept = if redo { edits as usize } else { 20 };
            let total: usize = visible(&store).iter().sum();
            assert_eq!(total, strokes * MAX_PAGES + kept);
        }
        let pdf = crate::pdf::export(&store, None).unwrap();
        assert!(pdf.len() < 200 * 1024 * 1024, "{} bytes", pdf.len());
        let backup = support.path().join("course.rustnote");
        store.write_archive(&backup).unwrap();
        let id = library.restore_backup(&backup).unwrap().entry.id;
        assert_eq!(
            visible(&library.open_notebook(&id).unwrap()),
            visible(&store)
        );
    }
}
