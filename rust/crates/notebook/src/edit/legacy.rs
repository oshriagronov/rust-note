//! Edit journals from format versions 1 and 2.

use super::*;

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Entry {
    #[serde(default, skip_serializing_if = "is_zero")]
    history_sequence: u64,
    after_stroke: u32,
    command: Command,
}

#[derive(Debug, Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Journal {
    entries: Vec<Entry>,
}

/// Sequences from old notebooks move above this value. Edits that predate
/// sequences are numbered below it, ordered by page and then by age.
const SEQUENCED: u64 = 1 << 56;

pub(crate) fn sequenced(sequence: u64) -> Result<u64, StoreError> {
    if sequence >= SEQUENCED {
        return Err(StoreError::Incomplete);
    }
    Ok(if sequence == 0 {
        0
    } else {
        sequence + SEQUENCED
    })
}

impl Journal {
    pub(crate) fn has_notebook_template(&self) -> bool {
        self.entries
            .iter()
            .any(|entry| matches!(entry.command, Command::Template { .. }))
    }
}

impl History {
    pub(crate) fn replay_journal(
        journal: &Journal,
        page: &Page,
        strokes: &[Stroke],
        pastes: &BTreeMap<u32, Vec<PasteGeometry>>,
    ) -> Result<Self, StoreError> {
        let fixed = strokes
            .iter()
            .filter(|s| s.is_document_page(page))
            .map(|s| s.id)
            .collect();
        let mut history = Self::default();
        let mut last = 0;
        let stroke_count = strokes.len() as u32;
        for entry in &journal.entries {
            if entry.after_stroke < last || entry.after_stroke > stroke_count {
                return Err(StoreError::Incomplete);
            }
            history.record_draws(strokes, last + 1, entry.after_stroke, pastes, &fixed)?;
            last = entry.after_stroke;
            history.replay_sequence(entry.history_sequence, &fixed)?;
            history.replay(
                &entry.command,
                &strokes[..last as usize],
                page,
                entry.history_sequence,
            )?;
        }
        history.record_draws(strokes, last + 1, stroke_count, pastes, &fixed)?;
        if history.last_sequence == 0 {
            history.protect_sources(fixed);
        }
        history.renumber(page.id)?;
        Ok(history)
    }

    /// Give every remaining edit a unique position without changing the order
    /// in which undo and redo visit pages.
    fn renumber(&mut self, page_id: u32) -> Result<(), StoreError> {
        let old = |index: usize| (u64::from(page_id) << 24) | (index as u64 + 1);
        let undone = self.undo.len();
        let total = undone + self.redo.len();
        if total >= 1 << 24 {
            return Err(StoreError::Size);
        }
        let number = |sequence, index| -> Result<u64, StoreError> {
            Ok(match sequenced(sequence)? {
                0 => old(index),
                sequence => sequence,
            })
        };
        for (index, step) in self.undo.iter_mut().enumerate() {
            step.position = number(step.position, index)?;
            step.origin = number(step.origin, index)?;
        }
        for (index, step) in self.redo.iter_mut().enumerate() {
            step.position = number(step.position, index)?;
            step.origin = number(step.origin, total - 1 - index)?;
        }
        self.last_sequence = number(self.last_sequence, total)?;
        self.last_edit = sequenced(self.last_edit)?;
        Ok(())
    }

    // Replay older journals with their original stack semantics up to the
    // first sequenced record, then make imported source images permanent.
    fn replay_sequence(&mut self, sequence: u64, fixed: &BTreeSet<u32>) -> Result<(), StoreError> {
        if sequence != 0 && self.last_sequence == 0 {
            self.protect_sources(fixed.clone());
        } else if self.last_sequence != 0 && sequence <= self.last_sequence {
            return Err(StoreError::Incomplete);
        }
        Ok(())
    }

    fn protect_sources(&mut self, fixed: BTreeSet<u32>) {
        if fixed.is_empty() {
            return;
        }
        for id in &fixed {
            self.hidden.remove(id);
            self.transforms.remove(id);
        }
        for stack in [&mut self.undo, &mut self.redo] {
            stack.retain_mut(|step| match &mut step.action {
                Action::Draw(id) => !fixed.contains(id),
                Action::Paste(ids) | Action::Erase(ids) => {
                    ids.retain(|id| !fixed.contains(id));
                    !ids.is_empty()
                }
                Action::Transform(edits) => {
                    edits.retain(|(id, _, _)| !fixed.contains(id));
                    !edits.is_empty()
                }
                _ => true,
            });
        }
        self.fixed = fixed;
    }

    fn record_draws(
        &mut self,
        strokes: &[Stroke],
        mut first: u32,
        last: u32,
        pastes: &BTreeMap<u32, Vec<PasteGeometry>>,
        fixed: &BTreeSet<u32>,
    ) -> Result<(), StoreError> {
        while first <= last {
            let sequence = strokes[first as usize - 1].history_sequence;
            self.replay_sequence(sequence, fixed)?;
            if let Some(geometry) = pastes.get(&first) {
                let end = first + geometry.len() as u32;
                if end > last + 1 || (sequence != 0 && (first..end).any(|id| fixed.contains(&id))) {
                    return Err(StoreError::Incomplete);
                }
                if let Some(old) = geometry[0].replaces_text
                    && (!self.visible(old) || sequence == 0)
                {
                    return Err(StoreError::InvalidEdit);
                }
                // validate_paste checks that packed duplicate sequences are consecutive.
                if geometry.len() > 1 && strokes[first as usize].history_sequence != 0 {
                    for (id, item) in (first..end).zip(geometry) {
                        self.paste(
                            id,
                            std::slice::from_ref(item),
                            strokes[id as usize - 1].history_sequence,
                        );
                    }
                } else {
                    self.paste(first, geometry, sequence);
                }
                first = end;
            } else {
                if sequence != 0 && fixed.contains(&first) {
                    return Err(StoreError::Incomplete);
                }
                self.draw(first, sequence);
                first += 1;
            }
        }
        Ok(())
    }
}
