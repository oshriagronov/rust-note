//! The state a page file starts from once its older edits are folded together.

use super::*;
use crate::packed::Paths;

#[derive(Deserialize, Serialize)]
struct SharedGeometry {
    transform: Transform,
    ink_scale: Option<f64>,
    trimmed: Option<u32>,
    centerline: Option<u32>,
}

#[derive(Deserialize, Serialize)]
enum SavedAction {
    Draw(u32),
    Paste(Vec<u32>),
    EditText {
        old: u32,
        new: u32,
    },
    Erase(Vec<u32>),
    Trim(Vec<(u32, SharedGeometry, SharedGeometry)>),
    Transform(Vec<(u32, Placement, Placement)>),
    Paper {
        before: Paper,
        after: Paper,
    },
    Template {
        local: bool,
        before: Option<(u64, Paper)>,
        after: (u64, Paper),
    },
}

#[derive(Deserialize, Serialize)]
struct SavedStep {
    position: u64,
    origin: u64,
    action: SavedAction,
}

#[derive(Deserialize, Serialize)]
pub(crate) struct Snapshot {
    undo: Vec<SavedStep>,
    redo: Vec<SavedStep>,
    fixed: BTreeSet<u32>,
    last_sequence: u64,
    last_edit: u64,
    hidden: BTreeSet<u32>,
    transforms: BTreeMap<u32, Placement>,
    trimmed: BTreeMap<u32, u32>,
    centerlines: BTreeMap<u32, u32>,
    paper: Paper,
    local: Option<(u64, Paper)>,
    template: Option<(u64, Paper)>,
    last_revision: u64,
    // Consecutive trims share the outline between them, so save each once.
    paths: Vec<Paths>,
    lines: Vec<Paths>,
}

struct Pool<T> {
    indices: BTreeMap<*const T, u32>,
    items: Vec<Arc<T>>,
}

impl<T> Pool<T> {
    fn new() -> Self {
        Self {
            indices: BTreeMap::new(),
            items: Vec::new(),
        }
    }

    fn add(&mut self, item: &Arc<T>) -> u32 {
        *self.indices.entry(Arc::as_ptr(item)).or_insert_with(|| {
            self.items.push(Arc::clone(item));
            self.items.len() as u32 - 1
        })
    }
}

fn get<T>(items: &[Arc<T>], index: u32) -> Result<Arc<T>, StoreError> {
    items
        .get(index as usize)
        .cloned()
        .ok_or(StoreError::Incomplete)
}

impl Snapshot {
    pub(crate) fn new(history: &History) -> Self {
        let mut paths = Pool::new();
        let mut lines = Pool::new();
        let trimmed = history
            .trimmed
            .iter()
            .map(|(&id, item)| (id, paths.add(item)))
            .collect();
        let centerlines = history
            .centerlines
            .iter()
            .map(|(&id, item)| (id, lines.add(item)))
            .collect();
        let mut geometry = |item: &PasteGeometry| SharedGeometry {
            transform: item.transform,
            ink_scale: item.ink_scale,
            trimmed: item.trimmed.as_ref().map(|item| paths.add(item)),
            centerline: item.centerline.as_ref().map(|item| lines.add(item)),
        };
        let mut steps = |steps: &[Step]| {
            steps
                .iter()
                .map(|step| SavedStep {
                    position: step.position,
                    origin: step.origin,
                    action: match &step.action {
                        Action::Draw(id) => SavedAction::Draw(*id),
                        Action::Paste(ids) => SavedAction::Paste(ids.clone()),
                        &Action::EditText { old, new } => SavedAction::EditText { old, new },
                        Action::Erase(ids) => SavedAction::Erase(ids.clone()),
                        Action::Trim(edits) => SavedAction::Trim(
                            edits
                                .iter()
                                .map(|(id, a, b)| (*id, geometry(a), geometry(b)))
                                .collect(),
                        ),
                        Action::Transform(edits) => SavedAction::Transform(edits.clone()),
                        &Action::Paper { before, after } => SavedAction::Paper { before, after },
                        &Action::Template {
                            local,
                            before,
                            after,
                        } => SavedAction::Template {
                            local,
                            before,
                            after,
                        },
                    },
                })
                .collect()
        };
        let undo = steps(&history.undo);
        let redo = steps(&history.redo);
        Self {
            undo,
            redo,
            fixed: history.fixed.clone(),
            last_sequence: history.last_sequence,
            last_edit: history.last_edit,
            hidden: history.hidden.clone(),
            transforms: history.transforms.clone(),
            trimmed,
            centerlines,
            paper: history.paper,
            local: history.local,
            template: history.template,
            last_revision: history.last_revision,
            paths: paths.items.into_iter().map(Paths).collect(),
            lines: lines
                .items
                .into_iter()
                .map(|line| Paths(Arc::new(vec![line.as_ref().clone()])))
                .collect(),
        }
    }

    pub(crate) fn restore(self, page: &Page, strokes: &[Stroke]) -> Result<History, StoreError> {
        let paths: Vec<_> = self.paths.into_iter().map(|paths| paths.0).collect();
        let lines = self
            .lines
            .into_iter()
            .map(|line| match &line.0[..] {
                [line] => Ok(Arc::new(line.clone())),
                _ => Err(StoreError::Incomplete),
            })
            .collect::<Result<Vec<_>, _>>()?;
        let stroke = |id| find(strokes, id).ok_or(StoreError::Incomplete);
        let geometry = |id, item: SharedGeometry| -> Result<PasteGeometry, StoreError> {
            let geometry = PasteGeometry {
                replaces_text: None,
                transform: item.transform,
                ink_scale: item.ink_scale,
                trimmed: item.trimmed.map(|index| get(&paths, index)).transpose()?,
                centerline: item
                    .centerline
                    .map(|index| get(&lines, index))
                    .transpose()?,
            };
            let stroke = stroke(id)?;
            // A fully erased outline is empty, which a paste never is.
            let erased = geometry.trimmed.as_ref().is_some_and(|p| p.is_empty())
                && geometry.centerline.is_none()
                && geometry.transform.valid();
            if stroke.media.is_some() || !(erased || geometry.valid(stroke, page)) {
                return Err(StoreError::Incomplete);
            }
            Ok(geometry)
        };
        let known = |ids: &[u32]| ids.iter().try_for_each(|&id| stroke(id).map(|_| ()));
        let steps = |saved: Vec<SavedStep>| -> Result<Vec<Step>, StoreError> {
            let mut last = 0;
            saved
                .into_iter()
                .map(|step| {
                    if step.position <= last || step.origin > step.position {
                        return Err(StoreError::Incomplete);
                    }
                    last = step.position;
                    let action = match step.action {
                        SavedAction::Draw(id) => {
                            known(&[id])?;
                            Action::Draw(id)
                        }
                        SavedAction::Paste(ids) => {
                            known(&ids)?;
                            Action::Paste(ids)
                        }
                        SavedAction::EditText { old, new } => {
                            known(&[old, new])?;
                            Action::EditText { old, new }
                        }
                        SavedAction::Erase(ids) => {
                            known(&ids)?;
                            Action::Erase(ids)
                        }
                        SavedAction::Trim(edits) => Action::Trim(
                            edits
                                .into_iter()
                                .map(|(id, a, b)| Ok((id, geometry(id, a)?, geometry(id, b)?)))
                                .collect::<Result<_, StoreError>>()?,
                        ),
                        SavedAction::Transform(edits) => {
                            for (id, before, after) in &edits {
                                stroke(*id)?;
                                if !before.valid() || !after.valid() {
                                    return Err(StoreError::Incomplete);
                                }
                            }
                            Action::Transform(edits)
                        }
                        SavedAction::Paper { before, after } => Action::Paper { before, after },
                        SavedAction::Template {
                            local,
                            before,
                            after,
                        } => Action::Template {
                            local,
                            before,
                            after,
                        },
                    };
                    Ok(Step {
                        position: step.position,
                        origin: step.origin,
                        action,
                    })
                })
                .collect()
        };
        let history = History {
            undo: steps(self.undo)?,
            redo: steps(self.redo)?,
            fixed: self.fixed,
            last_sequence: self.last_sequence,
            last_edit: self.last_edit,
            hidden: self.hidden,
            transforms: self.transforms,
            trimmed: self
                .trimmed
                .into_iter()
                .map(|(id, index)| Ok((id, get(&paths, index)?)))
                .collect::<Result<_, StoreError>>()?,
            centerlines: self
                .centerlines
                .into_iter()
                .map(|(id, index)| Ok((id, get(&lines, index)?)))
                .collect::<Result<_, StoreError>>()?,
            paper: self.paper,
            local: self.local,
            template: self.template,
            last_revision: self.last_revision,
        };
        let newest = [&history.undo, &history.redo]
            .into_iter()
            .filter_map(|steps| Some(steps.last()?.position))
            .max()
            .unwrap_or(0);
        if newest > history.last_sequence || history.last_edit > history.last_sequence {
            return Err(StoreError::Incomplete);
        }
        for id in history.hidden.iter().chain(&history.fixed) {
            stroke(*id)?;
        }
        for (&id, placement) in &history.transforms {
            if !placement.valid() || !history.fits_page(stroke(id)?, placement.transform, page) {
                return Err(StoreError::Incomplete);
            }
        }
        for (&id, paths) in &history.trimmed {
            if stroke(id)?.media.is_some() || !valid_paths(paths, history.transform(id), page) {
                return Err(StoreError::Incomplete);
            }
        }
        for (&id, line) in &history.centerlines {
            if !history.trimmed.contains_key(&id) || !valid_line(line, history.transform(id), page)
            {
                return Err(StoreError::Incomplete);
            }
        }
        Ok(history)
    }
}
