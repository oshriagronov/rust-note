use std::{
    collections::{BTreeMap, BTreeSet},
    io,
    path::Path,
};

use serde::{Deserialize, Serialize};

use crate::{
    document::Page,
    ink::{MAX_STROKE_SAMPLES, Stroke},
    storage::{StoreError, publish, read_limited},
};

const MAX_BYTES: u64 = 8 * 1024 * 1024;
const ERASER_RADIUS: f64 = 8.0;

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Paper {
    #[default]
    Blank,
    Lined,
    Grid,
}

#[derive(Debug)]
enum Action {
    Draw(u32),
    Erase(Vec<u32>),
    Move(Vec<(u32, Point, Point)>),
    Paper { before: Paper, after: Paper },
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum Command {
    Erase(Vec<u32>),
    Move { ids: Vec<u32>, delta: Point },
    Paper(Paper),
    Undo,
    Redo,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Entry {
    after_stroke: u32,
    command: Command,
}

#[derive(Debug, Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Journal {
    entries: Vec<Entry>,
}

#[derive(Debug, Default)]
pub(crate) struct History {
    journal: Journal,
    undo: Vec<Action>,
    redo: Vec<Action>,
    hidden: BTreeSet<u32>,
    offsets: BTreeMap<u32, Point>,
    paper: Paper,
}

#[derive(Default)]
pub struct EditChange {
    pub removed: Vec<u32>,
    pub restored: Vec<u32>,
    pub durable: bool,
}

impl History {
    pub(crate) fn read(
        directory: &Path,
        page: &Page,
        stroke_count: u32,
        strokes: Option<&[Stroke]>,
    ) -> Result<Self, StoreError> {
        let journal = match read_limited(&directory.join(file_name(page.id)), MAX_BYTES) {
            Ok(bytes) => serde_json::from_slice(&bytes)?,
            Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => {
                Journal::default()
            }
            Err(error) => return Err(error),
        };
        let mut history = Self::default();
        let mut last = 0;
        for entry in &journal.entries {
            if entry.after_stroke < last || entry.after_stroke > stroke_count {
                return Err(StoreError::Incomplete);
            }
            for id in last + 1..=entry.after_stroke {
                history.draw(id);
            }
            last = entry.after_stroke;
            history.action(&entry.command, last, page)?;
            if let (Command::Move { ids, .. }, Some(strokes)) = (&entry.command, strokes)
                && ids.iter().any(|&id| {
                    !valid_translation(&strokes[id as usize - 1], history.offset(id), page)
                })
            {
                return Err(StoreError::Incomplete);
            }
        }
        for id in last + 1..=stroke_count {
            history.draw(id);
        }
        history.journal = journal;
        Ok(history)
    }

    pub(crate) fn draw(&mut self, id: u32) {
        self.undo.push(Action::Draw(id));
        self.redo.clear();
    }

    pub(crate) fn visible(&self, id: u32) -> bool {
        !self.hidden.contains(&id)
    }

    pub(crate) fn offset(&self, id: u32) -> Point {
        self.offsets.get(&id).copied().unwrap_or_default()
    }

    fn valid_ids(&self, ids: &[u32], count: u32) -> bool {
        !ids.is_empty()
            && ids.windows(2).all(|pair| pair[0] < pair[1])
            && ids
                .iter()
                .all(|&id| id != 0 && id <= count && self.visible(id))
    }

    pub(crate) fn select(
        &self,
        page: &Page,
        strokes: &[Stroke],
        polygon: &[Point],
    ) -> Result<Vec<u32>, StoreError> {
        if !(3..=256).contains(&polygon.len()) || polygon.iter().any(|&p| !in_page(p, page)) {
            return Err(StoreError::InvalidEdit);
        }
        let origin = polygon[0];
        let Some(&direction) = polygon.iter().find(|&&point| point != origin) else {
            return Ok(Vec::new());
        };
        if polygon
            .iter()
            .all(|&point| cross(origin, direction, point).abs() < 1e-9)
        {
            return Ok(Vec::new());
        }
        let (min, max) = polygon
            .iter()
            .fold((origin, origin), |(min, max), &[x, y]| {
                (
                    [min[0].min(x), min[1].min(y)],
                    [max[0].max(x), max[1].max(y)],
                )
            });
        let edges: Vec<_> = polygon
            .iter()
            .copied()
            .zip(polygon.iter().copied().cycle().skip(1))
            .collect();
        let mut selected = Vec::new();
        for stroke in strokes.iter().filter(|stroke| self.visible(stroke.id)) {
            let [dx, dy] = self.offset(stroke.id);
            let geometry = stroke.geometry();
            let a = geometry[0];
            if inside_polygon([a.x + dx, a.y + dy], &edges)
                || geometry
                    .iter()
                    .zip(geometry.iter().skip(1).chain(geometry.last()))
                    .any(|(a, b)| {
                        let radius = a.radius.max(b.radius);
                        let a = [a.x + dx, a.y + dy];
                        let b = [b.x + dx, b.y + dy];
                        bounds_overlap(a, b, min, max, radius)
                            && edges.iter().any(|&(c, d)| touches(a, b, c, d, radius))
                    })
            {
                selected.push(stroke.id);
            }
        }
        Ok(selected)
    }

    pub(crate) fn move_selection(
        &mut self,
        directory: &Path,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
        delta: Point,
    ) -> Result<EditChange, StoreError> {
        let count = strokes.len() as u32;
        if !self.valid_ids(&ids, count)
            || !valid_offset(delta, page)
            || ids.iter().any(|&id| {
                !valid_translation(&strokes[id as usize - 1], add(self.offset(id), delta), page)
            })
        {
            return Err(StoreError::InvalidEdit);
        }
        if delta == [0.0; 2] {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        self.commit(directory, page, count, Command::Move { ids, delta })
    }

    pub(crate) fn state(&self) -> (Paper, bool, bool) {
        (self.paper, !self.undo.is_empty(), !self.redo.is_empty())
    }

    pub(crate) fn change_paper(
        &mut self,
        directory: &Path,
        page: &Page,
        count: u32,
        paper: Paper,
    ) -> Result<EditChange, StoreError> {
        if self.paper == paper {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        self.commit(directory, page, count, Command::Paper(paper))
    }

    pub(crate) fn step(
        &mut self,
        directory: &Path,
        page: &Page,
        count: u32,
        redo: bool,
    ) -> Result<EditChange, StoreError> {
        if (if redo { &self.redo } else { &self.undo }).is_empty() {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        self.commit(
            directory,
            page,
            count,
            if redo { Command::Redo } else { Command::Undo },
        )
    }

    pub(crate) fn erase(
        &mut self,
        directory: &Path,
        page: &Page,
        strokes: &[Stroke],
        points: Vec<[f64; 2]>,
    ) -> Result<EditChange, StoreError> {
        if points.is_empty()
            || points.len() > MAX_STROKE_SAMPLES
            || points.iter().any(|&point| !in_page(point, page))
        {
            return Err(StoreError::InvalidEdit);
        }
        let segments: Vec<_> = segments(&points).collect();
        let ids: Vec<_> = strokes
            .iter()
            .filter(|stroke| {
                self.visible(stroke.id) && hits(stroke, self.offset(stroke.id), &segments)
            })
            .map(|stroke| stroke.id)
            .collect();
        if ids.is_empty() {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        self.commit(directory, page, strokes.len() as u32, Command::Erase(ids))
    }

    fn commit(
        &mut self,
        directory: &Path,
        page: &Page,
        count: u32,
        command: Command,
    ) -> Result<EditChange, StoreError> {
        self.journal.entries.push(Entry {
            after_stroke: count,
            command,
        });
        let result = (|| {
            let bytes = serde_json::to_vec(&self.journal)?;
            if bytes.len() as u64 > MAX_BYTES {
                return Err(StoreError::Size);
            }
            publish(directory, &file_name(page.id), &bytes, true)
        })();
        let entry = self.journal.entries.pop().unwrap();
        let durable = result?;
        let mut change = self
            .action(&entry.command, count, page)
            .expect("validated editor command");
        change.durable = durable;
        self.journal.entries.push(entry);
        Ok(change)
    }

    fn action(
        &mut self,
        command: &Command,
        count: u32,
        page: &Page,
    ) -> Result<EditChange, StoreError> {
        let (action, forward, target) = match command {
            Command::Undo => (
                self.undo.pop().ok_or(StoreError::Incomplete)?,
                false,
                &mut self.redo,
            ),
            Command::Redo => (
                self.redo.pop().ok_or(StoreError::Incomplete)?,
                true,
                &mut self.undo,
            ),
            Command::Erase(ids) => {
                if !self.valid_ids(ids, count) {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (Action::Erase(ids.clone()), true, &mut self.undo)
            }
            Command::Move { ids, delta } => {
                if !self.valid_ids(ids, count) || !valid_offset(*delta, page) || *delta == [0.0; 2]
                {
                    return Err(StoreError::Incomplete);
                }
                let offsets: Vec<_> = ids
                    .iter()
                    .map(|&id| {
                        let before = self.offset(id);
                        (id, before, add(before, *delta))
                    })
                    .collect();
                if offsets
                    .iter()
                    .any(|&(_, _, after)| !valid_offset(after, page))
                {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (Action::Move(offsets), true, &mut self.undo)
            }
            Command::Paper(after) => {
                if *after == self.paper {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (
                    Action::Paper {
                        before: self.paper,
                        after: *after,
                    },
                    true,
                    &mut self.undo,
                )
            }
        };
        let mut change = EditChange::default();
        let (ids, show) = match &action {
            Action::Draw(id) => (std::slice::from_ref(id), forward),
            Action::Erase(ids) => (ids.as_slice(), !forward),
            Action::Move(offsets) => {
                for &(id, before, after) in offsets {
                    let offset = if forward { after } else { before };
                    if offset == [0.0; 2] {
                        self.offsets.remove(&id);
                    } else {
                        self.offsets.insert(id, offset);
                    }
                    change.removed.push(id);
                    change.restored.push(id);
                }
                (&[][..], false)
            }
            Action::Paper { before, after } => {
                self.paper = if forward { *after } else { *before };
                (&[][..], false)
            }
        };
        if show {
            for id in ids {
                self.hidden.remove(id);
            }
            change.restored.extend_from_slice(ids);
        } else {
            self.hidden.extend(ids);
            change.removed.extend_from_slice(ids);
        }
        target.push(action);
        Ok(change)
    }
}

pub(crate) fn file_name(page_id: u32) -> String {
    format!("page-{page_id:010}-edits.json")
}

type Point = [f64; 2];

fn add([x, y]: Point, [dx, dy]: Point) -> Point {
    [x + dx, y + dy]
}

pub(crate) fn in_page([x, y]: Point, page: &Page) -> bool {
    (0.0..=page.width).contains(&x) && (0.0..=page.height).contains(&y)
}

fn valid_offset([x, y]: Point, page: &Page) -> bool {
    (-page.width..=page.width).contains(&x) && (-page.height..=page.height).contains(&y)
}

fn valid_translation(stroke: &Stroke, offset: Point, page: &Page) -> bool {
    valid_offset(offset, page)
        && stroke
            .samples
            .iter()
            .all(|sample| in_page(add([sample.x, sample.y], offset), page))
}

fn cross(p: Point, q: Point, r: Point) -> f64 {
    (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])
}

fn bounds_overlap(a: Point, b: Point, c: Point, d: Point, radius: f64) -> bool {
    (0..2).all(|i| {
        a[i].min(b[i]) <= c[i].max(d[i]) + radius && c[i].min(d[i]) <= a[i].max(b[i]) + radius
    })
}

fn inside_polygon([x, y]: Point, edges: &[(Point, Point)]) -> bool {
    edges.iter().fold(false, |inside, &([ax, ay], [bx, by])| {
        if (ay > y) != (by > y) && x < (bx - ax) * (y - ay) / (by - ay) + ax {
            !inside
        } else {
            inside
        }
    })
}

fn segments(points: &[Point]) -> impl Iterator<Item = (Point, Point)> {
    points
        .iter()
        .copied()
        .zip(points.iter().skip(1).copied().chain(points.last().copied()))
}

fn hits(stroke: &Stroke, [dx, dy]: Point, eraser: &[(Point, Point)]) -> bool {
    let geometry = stroke.geometry();
    geometry
        .iter()
        .zip(geometry.iter().skip(1).chain(geometry.last()))
        .any(|(a, b)| {
            let radius = ERASER_RADIUS + a.radius.max(b.radius);
            eraser
                .iter()
                .any(|&(c, d)| touches([a.x + dx, a.y + dy], [b.x + dx, b.y + dy], c, d, radius))
        })
}

fn touches(a: Point, b: Point, c: Point, d: Point, radius: f64) -> bool {
    if !bounds_overlap(a, b, c, d, radius) {
        return false;
    }
    (cross(a, b, c) * cross(a, b, d) < 0.0 && cross(c, d, a) * cross(c, d, b) < 0.0)
        || [(a, c, d), (b, c, d), (c, a, b), (d, a, b)]
            .into_iter()
            .any(|(p, s, e)| {
                let dx = e[0] - s[0];
                let dy = e[1] - s[1];
                let length = dx * dx + dy * dy;
                let t = if length == 0.0 {
                    0.0
                } else {
                    (((p[0] - s[0]) * dx + (p[1] - s[1]) * dy) / length).clamp(0.0, 1.0)
                };
                (p[0] - s[0] - t * dx).powi(2) + (p[1] - s[1] - t * dy).powi(2) <= radius * radius
            })
}
