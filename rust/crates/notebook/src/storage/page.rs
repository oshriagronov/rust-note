//! One page in memory, and the records that rebuild it.

use super::*;
use crate::edit::{Command, Mark, Snapshot, find};

#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct PageData {
    pub strokes: Vec<Stroke>,
    pub last_id: u32,
    pub samples: usize,
    pub history: History,
}

/// `floor` is the newest edit that undo could no longer reach when the record
/// was written. It keeps the undo depth the same after reopening.
// Built once per save and written at once, so its size does not matter.
#[allow(clippy::large_enum_variant)]
#[derive(Serialize)]
pub(super) enum NewRecord<'a> {
    Base {
        last_id: u32,
        strokes: &'a [Stroke],
        history: Snapshot,
    },
    Stroke {
        floor: u64,
        sequence: u64,
        stroke: &'a Stroke,
    },
    Paste {
        floor: u64,
        sequence: u64,
        paste: &'a [PastedStroke],
    },
    Edit {
        floor: u64,
        sequence: u64,
        command: &'a Command,
    },
}

#[derive(Deserialize)]
enum Record {
    Base {
        last_id: u32,
        strokes: Vec<Stroke>,
        history: Snapshot,
    },
    Stroke {
        floor: u64,
        sequence: u64,
        stroke: Stroke,
    },
    Paste {
        floor: u64,
        sequence: u64,
        paste: Vec<PastedStroke>,
    },
    Edit {
        floor: u64,
        sequence: u64,
        command: Command,
    },
}

impl NewRecord<'_> {
    pub fn encode(&self) -> Result<Vec<u8>, StoreError> {
        // Named fields let optional ones be left out and added later.
        Ok(rmp_serde::to_vec_named(self)?)
    }
}

/// What the notebook needs to know about a page without loading it.
#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub(super) struct Summary {
    pub log: page_file::Log,
    pub strokes: usize,
    pub samples: usize,
    pub has_text: bool,
    pub undo: Vec<Mark>,
    pub redo: Vec<Mark>,
    pub last_sequence: u64,
    pub last_edit: u64,
    pub last_revision: u64,
    pub floor: u64,
    pub paper: Paper,
    pub local: Option<(u64, Paper)>,
    pub template: Option<(u64, Paper)>,
    /// Edits were made permanent while the page was not loaded, so it can
    /// still hold ink that nothing can restore.
    pub unswept: bool,
}

impl Summary {
    pub fn update(&mut self, data: &PageData) {
        let history = &data.history;
        self.strokes = data.strokes.len();
        self.samples = data.samples;
        self.has_text = data
            .strokes
            .iter()
            .any(|stroke| matches!(stroke.media, Some(crate::media::Media::Text { .. })));
        self.undo = history.marks(false).collect();
        self.redo = history.marks(true).collect();
        self.last_sequence = history.last_sequence;
        self.last_edit = history.last_edit;
        self.last_revision = history.last_revision;
        self.paper = history.paper();
        self.local = history.local;
        self.template = history.template;
    }

    pub fn next(&self, redo: bool) -> Option<u64> {
        let marks = if redo { &self.redo } else { &self.undo };
        marks.last().map(|mark| mark.position)
    }

    /// Apply the notebook's history limits. Returns whether an edit was dropped.
    pub fn forget(&mut self, floor: u64, redo_floor: u64) -> bool {
        let before = self.undo.len() + self.redo.len();
        self.undo.retain(|mark| mark.origin > floor);
        self.redo.retain(|mark| mark.position >= redo_floor);
        self.undo.len() + self.redo.len() != before
    }
}

fn any_position(page: &Page) -> Page {
    Page {
        width: MAX_PAGE_DIMENSION,
        height: MAX_PAGE_DIMENSION,
        ..page.clone()
    }
}

impl PageData {
    pub fn next_id(&self) -> Result<u32, StoreError> {
        self.last_id.checked_add(1).ok_or(StoreError::Size)
    }

    pub fn stroke(&self, id: u32) -> Option<&Stroke> {
        find(&self.strokes, id)
    }

    pub fn append(&mut self, stroke: Stroke) {
        self.last_id = stroke.id;
        self.samples += stroke.point_budget();
        self.strokes.push(stroke);
    }

    pub fn check_stroke(
        &self,
        page: &Page,
        stroke: &Stroke,
        images: ImageValidation,
    ) -> Result<(), StoreError> {
        if stroke.id != self.next_id()? {
            return Err(StoreError::Incomplete);
        }
        Ok(stroke.validate(page, images)?)
    }

    pub fn check_paste(
        &self,
        page: &Page,
        paste: &[PastedStroke],
        images: ImageValidation,
    ) -> Result<(), StoreError> {
        use crate::media::Media;
        let original = any_position(page);
        let mut id = self.next_id()?;
        if paste.is_empty() {
            return Err(StoreError::Incomplete);
        }
        for item in paste {
            if let Some(old) = item.geometry.replaces_text
                && (paste.len() != 1
                    || !self.history.visible(old)
                    || !matches!(
                        self.stroke(old).map(|stroke| &stroke.media),
                        Some(Some(Media::Text { .. }))
                    )
                    || !matches!(item.stroke.media, Some(Media::Text { .. })))
            {
                return Err(StoreError::InvalidEdit);
            }
            if item.stroke.id != id {
                return Err(StoreError::Incomplete);
            }
            id = id.checked_add(1).ok_or(StoreError::Size)?;
            item.stroke.validate(&original, images)?;
            if !item.geometry.valid(&item.stroke, page) {
                return Err(StoreError::InvalidEdit);
            }
        }
        Ok(())
    }

    pub fn paste(&mut self, paste: Vec<PastedStroke>, sequence: u64) -> Vec<u32> {
        let first = self.last_id + 1;
        let mut geometry = Vec::with_capacity(paste.len());
        for item in paste {
            self.append(item.stroke);
            geometry.push(item.geometry);
        }
        self.history.paste(first, &geometry, sequence);
        (first..=self.last_id).collect()
    }

    pub fn encode(&self) -> Result<Vec<u8>, StoreError> {
        NewRecord::Base {
            last_id: self.last_id,
            strokes: &self.strokes,
            history: Snapshot::new(&self.history),
        }
        .encode()
    }

    /// Rebuild a page. The second value is the newest recorded undo floor.
    pub(super) fn read(
        records: &page_file::Records,
        page: &Page,
        images: ImageValidation,
    ) -> Result<(Self, u64), StoreError> {
        let mut data = Self::default();
        let mut newest = 0;
        for (index, payload) in records.iter().enumerate() {
            let (floor, sequence) = match rmp_serde::from_slice(payload)? {
                Record::Base {
                    last_id,
                    strokes,
                    history,
                } if index == 0 => {
                    data = Self::restore(page, last_id, strokes, history, images)?;
                    continue;
                }
                Record::Base { .. } => return Err(StoreError::Incomplete),
                Record::Stroke {
                    floor,
                    sequence,
                    stroke,
                } => {
                    data.check_sequence(sequence)?;
                    data.check_stroke(page, &stroke, images)?;
                    if stroke.is_document_page(page) {
                        return Err(StoreError::Incomplete);
                    }
                    let id = stroke.id;
                    data.append(stroke);
                    data.history.draw(id, sequence);
                    (floor, sequence)
                }
                Record::Paste {
                    floor,
                    sequence,
                    paste,
                } => {
                    data.check_sequence(sequence)?;
                    data.check_paste(page, &paste, images)?;
                    data.paste(paste, sequence);
                    (floor, sequence)
                }
                Record::Edit {
                    floor,
                    sequence,
                    command,
                } => {
                    data.check_sequence(sequence)?;
                    data.history
                        .replay(&command, &data.strokes, page, sequence)?;
                    (floor, sequence)
                }
            };
            if floor >= sequence {
                return Err(StoreError::Incomplete);
            }
            newest = newest.max(floor);
            if data.strokes.len() > MAX_STROKES || data.samples > MAX_NOTEBOOK_SAMPLES {
                return Err(StoreError::Size);
            }
        }
        Ok((data, newest))
    }

    fn check_sequence(&self, sequence: u64) -> Result<(), StoreError> {
        if sequence <= self.history.last_sequence {
            return Err(StoreError::Incomplete);
        }
        Ok(())
    }

    fn restore(
        page: &Page,
        last_id: u32,
        strokes: Vec<Stroke>,
        history: Snapshot,
        images: ImageValidation,
    ) -> Result<Self, StoreError> {
        if strokes.first().is_some_and(|stroke| stroke.id == 0)
            || strokes.windows(2).any(|pair| pair[0].id >= pair[1].id)
            || strokes.last().is_some_and(|stroke| stroke.id > last_id)
        {
            return Err(StoreError::Incomplete);
        }
        let samples = strokes.iter().map(Stroke::point_budget).sum();
        if strokes.len() > MAX_STROKES || samples > MAX_NOTEBOOK_SAMPLES {
            return Err(StoreError::Size);
        }
        let original = any_position(page);
        let history = history.restore(page, &strokes)?;
        for stroke in &strokes {
            stroke.validate(&original, images)?;
            if !history.fits_page(stroke, history.transform(stroke.id), page) {
                return Err(StoreError::Incomplete);
            }
        }
        Ok(Self {
            strokes,
            last_id,
            samples,
            history,
        })
    }

    /// Drop edits beyond the notebook's limits and any ink only they needed.
    pub fn forget(&mut self, floor: u64, redo_floor: u64) {
        self.history.forget(floor, redo_floor);
        if self.history.purge(&mut self.strokes) {
            self.samples = self.strokes.iter().map(Stroke::point_budget).sum();
        }
    }

    /// Approximate memory used, for deciding which pages stay loaded.
    pub fn weight(&self) -> u64 {
        self.samples as u64 * size_of::<Sample>() as u64
            + self.strokes.len() as u64 * size_of::<Stroke>() as u64
            + self.media_bytes()
            + self.history.geometry_bytes()
    }

    fn media_bytes(&self) -> u64 {
        self.strokes
            .iter()
            .filter_map(|stroke| stroke.media.as_ref())
            .map(|media| media.byte_len() as u64)
            .sum()
    }

    /// A rough lower estimate of the page's size once rewritten.
    pub fn compact_size(&self) -> u64 {
        self.samples as u64 * 14
            + self.strokes.len() as u64 * 64
            + self.media_bytes()
            + self.history.geometry_bytes() / 2
    }
}
