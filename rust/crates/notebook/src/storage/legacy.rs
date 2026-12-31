//! Notebooks from format versions 1 and 2, which kept one JSON file per
//! element and one edit journal per page. They are read once and converted.

use std::collections::BTreeMap;

use super::{page::PageData, *};
use crate::{
    document::PAGED_FORMAT_VERSION,
    edit::{Journal, PasteGeometry, sequenced},
};

const MARKER: &str = "page-transfer.json";
const STAGED: [&str; 2] = [".pending-transfer-0", ".pending-transfer-1"];
const MAX_EDIT_BYTES: u64 = 8 * 1024 * 1024;
const MAX_LEGACY_STROKES: usize = 20_000;
const MAX_LEGACY_SAMPLES: usize = 1_000_000;
const MAX_JOURNAL_BYTES: u64 = 256 * 1024 * 1024;

/// Totals an old notebook could hold. They bound what a damaged one can load.
#[derive(Default)]
pub(crate) struct Budget {
    strokes: usize,
    samples: usize,
    bytes: u64,
}

impl Budget {
    fn add_bytes(&mut self, bytes: usize) -> Result<(), StoreError> {
        self.bytes += bytes as u64;
        if self.bytes > MAX_JOURNAL_BYTES {
            return Err(StoreError::Size);
        }
        Ok(())
    }

    fn add(&mut self, stroke: &Stroke) -> Result<(), StoreError> {
        self.strokes += 1;
        self.samples += stroke.point_budget();
        if self.strokes > MAX_LEGACY_STROKES || self.samples > MAX_LEGACY_SAMPLES {
            return Err(StoreError::Size);
        }
        Ok(())
    }
}

/// Elements of one page in the order they were added.
pub(crate) struct Reader<'a> {
    page: &'a Page,
    images: ImageValidation,
    strokes: Vec<Stroke>,
    pastes: BTreeMap<u32, Vec<PasteGeometry>>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PasteRecord {
    paste: Vec<PastedStroke>,
}

impl<'a> Reader<'a> {
    pub fn new(page: &'a Page, images: ImageValidation) -> Self {
        Self {
            page,
            images,
            strokes: Vec::new(),
            pastes: BTreeMap::new(),
        }
    }

    pub fn next_id(&self) -> u32 {
        self.strokes.len() as u32 + 1
    }

    pub fn add(
        &mut self,
        bytes: &[u8],
        is_paste: bool,
        budget: &mut Budget,
    ) -> Result<(), StoreError> {
        budget.add_bytes(bytes.len())?;
        if is_paste {
            let record: PasteRecord = serde_json::from_slice(bytes)?;
            self.check_paste(&record.paste, budget)?;
            let first = self.next_id();
            let mut geometry = Vec::with_capacity(record.paste.len());
            for item in record.paste {
                self.strokes.push(item.stroke);
                geometry.push(item.geometry);
            }
            self.pastes.insert(first, geometry);
        } else {
            let stroke: Stroke = serde_json::from_slice(bytes)?;
            if stroke.id != self.next_id() {
                return Err(StoreError::Incomplete);
            }
            stroke.validate(self.page, self.images)?;
            budget.add(&stroke)?;
            self.strokes.push(stroke);
        }
        Ok(())
    }

    fn check_paste(&self, paste: &[PastedStroke], budget: &mut Budget) -> Result<(), StoreError> {
        use crate::media::Media;
        if paste.is_empty() {
            return Err(StoreError::Incomplete);
        }
        let original = Page {
            width: MAX_PAGE_DIMENSION,
            height: MAX_PAGE_DIMENSION,
            ..self.page.clone()
        };
        let first = self.next_id();
        // A regular paste has one sequence. A packed page copy has a
        // consecutive sequence on every item, preserving each undo step.
        let separate = paste
            .get(1)
            .is_some_and(|item| item.stroke.history_sequence != 0);
        let sequence = paste[0].stroke.history_sequence;
        if separate && sequence == 0 {
            return Err(StoreError::Incomplete);
        }
        for (offset, item) in paste.iter().enumerate() {
            if let Some(old) = item.geometry.replaces_text
                && (paste.len() != 1
                    || old == 0
                    || old >= first
                    || !matches!(
                        self.strokes[old as usize - 1].media,
                        Some(Media::Text { .. })
                    )
                    || !matches!(item.stroke.media, Some(Media::Text { .. })))
            {
                return Err(StoreError::InvalidEdit);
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
            item.stroke.validate(&original, self.images)?;
            budget.add(&item.stroke)?;
            if !item.geometry.valid(&item.stroke, self.page) {
                return Err(StoreError::InvalidEdit);
            }
        }
        Ok(())
    }

    pub fn finish(self, journal: Option<&[u8]>) -> Result<PageData, StoreError> {
        let journal = match journal {
            Some(bytes) => serde_json::from_slice(bytes)?,
            None => Journal::default(),
        };
        self.replay(&journal)
    }

    fn replay(self, journal: &Journal) -> Result<PageData, StoreError> {
        let history = History::replay_journal(journal, self.page, &self.strokes, &self.pastes)?;
        let mut data = PageData {
            history,
            ..PageData::default()
        };
        for mut stroke in self.strokes {
            stroke.history_sequence = 0;
            data.append(stroke);
        }
        Ok(data)
    }
}

pub(crate) fn record_limit(is_paste: bool) -> u64 {
    if is_paste {
        MAX_PASTE_BYTES
    } else {
        MAX_STROKE_BYTES
    }
}

pub(crate) const EDIT_LIMIT: u64 = MAX_EDIT_BYTES;

/// Sequences in the manifest move with the ones in the pages.
pub(crate) fn upgrade_manifest(manifest: &mut Manifest) -> Result<(), StoreError> {
    manifest.format_version = FORMAT_VERSION;
    if let Some(layout) = &mut manifest.layout {
        layout.history_floor = sequenced(layout.history_floor)?;
    }
    Ok(())
}

/// Convert a notebook in place. The manifest replacement is the commit point:
/// until then the old files are the notebook, and afterwards they are unused.
/// Callers hold the notebook writer lock.
pub(super) fn upgrade(directory: &Path, mut manifest: Manifest) -> Result<Manifest, StoreError> {
    finish_transfer(directory)?;
    let entries = entries(directory, &manifest)?;
    let mut staged = PendingPages::new(directory);
    let mut budget = Budget::default();
    for page in &manifest.pages {
        let data = read_page(
            directory,
            &manifest,
            page,
            &entries,
            &mut budget,
            ImageValidation::Full,
        )?;
        staged.write(page, &data)?;
    }
    upgrade_manifest(&mut manifest)?;
    File::open(directory)?.sync_all()?;
    if !publish_manifest(directory, &manifest, true)? {
        File::open(directory)?.sync_all()?;
    }
    staged.keep();
    Ok(manifest)
}

fn read_page(
    directory: &Path,
    manifest: &Manifest,
    page: &Page,
    entries: &[Entry],
    budget: &mut Budget,
    images: ImageValidation,
) -> Result<PageData, StoreError> {
    let file_page = manifest.file_page(page.id);
    let mut reader = Reader::new(page, images);
    for &(_, id, is_paste) in entries.iter().filter(|(page, _, _)| *page == file_page) {
        if id != reader.next_id() {
            return Err(StoreError::Incomplete);
        }
        let name = entry_name(file_page, id, is_paste);
        let bytes = read_limited(&directory.join(name), record_limit(is_paste))?;
        reader.add(&bytes, is_paste, budget)?;
    }
    reader.replay(&read_journal(directory, page.id)?)
}

fn read_journal(directory: &Path, page_id: u32) -> Result<Journal, StoreError> {
    match read_limited(&directory.join(journal_name(page_id)), MAX_EDIT_BYTES) {
        Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
        Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => {
            Ok(Journal::default())
        }
        Err(error) => Err(error),
    }
}

type Entry = (Option<u32>, u32, bool);

fn entries(directory: &Path, manifest: &Manifest) -> Result<Vec<Entry>, StoreError> {
    let pages = &manifest.pages;
    let mut ids = Vec::new();
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        let name = entry.file_name();
        let name = name.to_str().ok_or(StoreError::Incomplete)?;
        // An interrupted conversion can leave new page files behind.
        if name == MANIFEST
            || name == LOCK_FILE
            || name.starts_with(PENDING_PREFIX)
            || page_file::page_id(name).is_some()
        {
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
                name == journal_name(id) && pages.iter().any(|page| page.id == id)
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
        if name != entry_name(page, id, is_paste) || !entry.file_type()?.is_file() {
            return Err(StoreError::Incomplete);
        }
        if ids.len() == MAX_LEGACY_STROKES {
            return Err(StoreError::Size);
        }
        if !pages.iter().any(|p| manifest.file_page(p.id) == page) {
            return Err(StoreError::Incomplete);
        }
        ids.push((page, id, is_paste));
    }
    ids.sort_unstable();
    Ok(ids)
}

/// Whether a file belongs to an old notebook, so it can go once converted.
pub(super) fn is_legacy_file(name: &str) -> bool {
    let digits =
        |text: &str, count| text.len() == count && text.bytes().all(|b| b.is_ascii_digit());
    let name = match name.strip_prefix("page-") {
        Some(rest) => match rest.split_once('-') {
            Some((page, "edits.json")) if digits(page, 10) => return true,
            Some((page, rest)) if digits(page, 10) => rest,
            _ => return false,
        },
        None => name,
    };
    name.strip_prefix("stroke-")
        .or_else(|| name.strip_prefix("paste-"))
        .and_then(|rest| rest.strip_suffix(".json"))
        .is_some_and(|id| digits(id, 8))
}

fn entry_name(page: Option<u32>, id: u32, paste: bool) -> String {
    let kind = if paste { "paste" } else { "stroke" };
    match page {
        Some(page) => format!("page-{page:010}-{kind}-{id:08}.json"),
        None => format!("{kind}-{id:08}.json"),
    }
}

fn journal_name(page_id: u32) -> String {
    format!("page-{page_id:010}-edits.json")
}

/// Complete a move between two pages that the old app did not finish.
fn finish_transfer(directory: &Path) -> Result<(), StoreError> {
    #[derive(Deserialize, PartialEq, Eq)]
    enum Target {
        Edits(u32),
        Paste(Option<u32>, u32),
    }
    let marker = directory.join(MARKER);
    let bytes = match read_limited(&marker, 256) {
        Ok(bytes) => bytes,
        Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    let targets: [Target; 2] = serde_json::from_slice(&bytes)?;
    if targets[0] == targets[1] {
        return Err(StoreError::Incomplete);
    }
    let parent = File::open(directory)?;
    parent.sync_all()?;
    let replacements = targets
        .iter()
        .zip(STAGED)
        .map(|(target, staged)| {
            let (name, limit) = match *target {
                Target::Edits(page) => (journal_name(page), MAX_EDIT_BYTES),
                Target::Paste(page, first) => (entry_name(page, first, true), MAX_PASTE_BYTES),
            };
            Ok((name, read_limited(&directory.join(staged), limit)?))
        })
        .collect::<Result<Vec<_>, StoreError>>()?;
    for (name, bytes) in replacements {
        if !publish_record(directory, &name, &bytes, true)? {
            return Err(StoreError::Incomplete);
        }
    }
    fs::remove_file(marker)?;
    parent.sync_all()?;
    for staged in STAGED {
        let _ = fs::remove_file(directory.join(staged));
    }
    Ok(())
}

pub(super) fn modified_ms(directory: &Path, manifest: &Manifest) -> Result<i64, StoreError> {
    let mut latest = 0;
    for page in &manifest.pages {
        match fs::metadata(directory.join(journal_name(page.id))) {
            Ok(metadata) => latest = latest.max(unix_ms(metadata.modified()?)),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
    }
    // A damaged journal is still listed. Opening the notebook performs strict validation.
    let mut entries = match entries(directory, manifest) {
        Ok(entries) => entries.into_iter().peekable(),
        Err(StoreError::Incomplete | StoreError::Size) => return Ok(latest),
        Err(error) => return Err(error),
    };
    while let Some((page, id, is_paste)) = entries.next() {
        if !entries.peek().is_some_and(|&(next, _, _)| next == page) {
            let time = fs::metadata(directory.join(entry_name(page, id, is_paste)))?.modified()?;
            latest = latest.max(unix_ms(time));
        }
    }
    Ok(latest)
}

/// The first page and the newest notebook-wide template, for a cover.
pub(super) fn preview(
    directory: &Path,
    manifest: &Manifest,
) -> Result<(PageData, Option<(u64, Paper)>), StoreError> {
    let entries = entries(directory, manifest)?;
    let mut budget = Budget::default();
    let mut template = None;
    let mut first = None;
    for (index, page) in manifest.pages.iter().enumerate() {
        // Later pages affect the cover only if their journal contains a
        // notebook-wide template command. Replay those pages to honor undo and redo.
        if index > 0 && !read_journal(directory, page.id)?.has_notebook_template() {
            continue;
        }
        let images = ImageValidation::Preview;
        let data = read_page(directory, manifest, page, &entries, &mut budget, images)?;
        template = template
            .into_iter()
            .chain(data.history.template)
            .max_by_key(|(revision, _)| *revision);
        first.get_or_insert(data);
    }
    Ok((first.ok_or(StoreError::InvalidManifest)?, template))
}

/// Version 1 manifests describe a single page.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct FirstManifest {
    format_version: u32,
    notebook_id: String,
    title: String,
    page: Page,
}

pub(super) fn read_manifest(
    directory: &Path,
    bytes: &[u8],
    version: u32,
) -> Result<Manifest, StoreError> {
    if version == PAGED_FORMAT_VERSION {
        return Ok(serde_json::from_slice(bytes)?);
    }
    if bytes.len() > 16 * 1024 {
        return Err(StoreError::Size);
    }
    let first: FirstManifest = serde_json::from_slice(bytes)?;
    let metadata = fs::metadata(directory.join(MANIFEST))?;
    Ok(Manifest {
        format_version: first.format_version,
        notebook_id: first.notebook_id,
        title: first.title,
        cover: None,
        created_ms: unix_ms(metadata.created().or_else(|_| metadata.modified())?),
        infinite_canvas: false,
        pages: vec![first.page],
        layout: None,
    })
}
