use std::{
    borrow::Cow,
    collections::{BTreeMap, BTreeSet},
    io,
    path::Path,
    sync::Arc,
};

use serde::{Deserialize, Serialize};

use crate::{
    document::{MAX_PAGE_DIMENSION, Page},
    erase::{self, Point},
    ink::{
        Brush, InkPaths, InkPoint, LineStyle, MAX_RENDER_POINTS, MAX_STROKE_SAMPLES, Stroke,
        StrokeGeometry,
    },
    storage::{StoreError, publish, read_limited},
};

pub(crate) const MAX_BYTES: u64 = 8 * 1024 * 1024;

pub(crate) fn is_zero(value: &u64) -> bool {
    *value == 0
}

pub(crate) struct EditWrite<'a> {
    pub directory: &'a Path,
    pub sequence: u64,
}
#[derive(Clone, Copy)]
pub struct Eraser {
    pub width: f64,
    pub partial: bool,
}

pub(crate) enum EraseTool {
    Manual(Eraser),
    Scribble,
}

/// A uniform scale and rotation followed by a page-space translation.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Transform {
    pub a: f64,
    pub b: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Transform {
    pub(crate) const IDENTITY: Self = Self::translation([0.0; 2]);

    const fn translation([tx, ty]: Point) -> Self {
        Self {
            a: 1.0,
            b: 0.0,
            tx,
            ty,
        }
    }

    pub(crate) fn point(self, [x, y]: Point) -> Point {
        [
            self.a * x - self.b * y + self.tx,
            self.b * x + self.a * y + self.ty,
        ]
    }

    fn scale(self) -> f64 {
        self.a.hypot(self.b)
    }

    fn then(self, next: Self) -> Self {
        let [tx, ty] = next.point([self.tx, self.ty]);
        Self {
            a: next.a * self.a - next.b * self.b,
            b: next.b * self.a + next.a * self.b,
            tx,
            ty,
        }
    }

    fn inverse_point(self, [x, y]: Point) -> Point {
        let x = x - self.tx;
        let y = y - self.ty;
        let norm = self.a * self.a + self.b * self.b;
        [
            (self.a * x + self.b * y) / norm,
            (self.a * y - self.b * x) / norm,
        ]
    }

    fn inverse_sweep(self, sweep: &[(Point, Point)]) -> Cow<'_, [(Point, Point)]> {
        if self == Self::IDENTITY {
            return Cow::Borrowed(sweep);
        }
        Cow::Owned(
            sweep
                .iter()
                .map(|&(a, b)| (self.inverse_point(a), self.inverse_point(b)))
                .collect(),
        )
    }

    fn valid(self) -> bool {
        let limit = 128.0 * MAX_PAGE_DIMENSION;
        (1.0 / 64.0..=64.0).contains(&self.scale())
            && (-limit..=limit).contains(&self.tx)
            && (-limit..=limit).contains(&self.ty)
    }
}

// Before RN-254 a selection transform scaled both positions and radii.
// Keep that recorded width through new resizes, undo and clipboard transfers.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Placement {
    transform: Transform,
    ink_scale: f64,
}

impl Placement {
    const IDENTITY: Self = Self {
        transform: Transform::IDENTITY,
        ink_scale: 1.,
    };
}

#[derive(Clone, Copy)]
struct Bounds {
    min: Point,
    max: Point,
}

impl Bounds {
    const EMPTY: Self = Self {
        min: [f64::INFINITY; 2],
        max: [f64::NEG_INFINITY; 2],
    };

    fn include(&mut self, [x, y]: Point) {
        self.min = [self.min[0].min(x), self.min[1].min(y)];
        self.max = [self.max[0].max(x), self.max[1].max(y)];
    }

    fn inflate(self, by: f64) -> Self {
        Self {
            min: self.min.map(|v| v - by),
            max: self.max.map(|v| v + by),
        }
    }

    fn overlaps(self, other: Self) -> bool {
        (0..2).all(|i| self.min[i] <= other.max[i] && other.min[i] <= self.max[i])
    }

    /// Keep the segments that can reach these bounds, in their original order.
    fn nearby(self, sweep: &[(Point, Point)]) -> Vec<(Point, Point)> {
        sweep
            .iter()
            .copied()
            .filter(|&(a, b)| {
                let mut segment = Self::EMPTY;
                segment.include(a);
                segment.include(b);
                self.overlaps(segment)
            })
            .collect()
    }
}

type SharedPaths = Arc<InkPaths>;

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct PasteGeometry {
    // Only the journal entry carries this link. Copies start independent histories.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub(crate) replaces_text: Option<u32>,
    transform: Transform,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    ink_scale: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    trimmed: Option<SharedPaths>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    centerline: Option<Arc<Vec<InkPoint>>>,
}

impl PasteGeometry {
    pub(crate) fn points<'a>(&'a self, stroke: &'a Stroke) -> impl Iterator<Item = Point> + 'a {
        let shape = (self.trimmed.is_none() && stroke.shape.is_some()).then(|| stroke.geometry());
        let samples =
            (self.trimmed.is_none() && stroke.shape.is_none()).then_some(stroke.samples.as_slice());
        let media = stroke.media.as_ref().map(|media| media.bounds().corners());
        self.trimmed
            .iter()
            .flat_map(|paths| paths.iter().flatten().map(|p| [p.x, p.y]))
            .chain(
                self.centerline
                    .iter()
                    .flat_map(|line| line.iter().map(|p| [p.x, p.y])),
            )
            .chain(shape.into_iter().flatten().map(|p| [p.x, p.y]))
            .chain(samples.into_iter().flatten().map(|p| [p.x, p.y]))
            .chain(media.into_iter().flatten())
            .map(|point| self.transform.point(point))
    }

    pub(crate) fn translated(&self, delta: Point) -> Self {
        Self {
            replaces_text: None,
            transform: self.transform.then(Transform::translation(delta)),
            ink_scale: self.ink_scale,
            trimmed: self.trimmed.clone(),
            centerline: self.centerline.clone(),
        }
    }

    pub(crate) fn valid(&self, stroke: &Stroke, page: &Page) -> bool {
        self.transform.valid()
            && self
                .ink_scale
                .is_none_or(|scale| (1. / 64.0..=64.).contains(&scale))
            && self
                .centerline
                .as_ref()
                .is_none_or(|line| self.trimmed.is_some() && valid_line(line, self.transform, page))
            && self.trimmed.as_ref().is_none_or(|paths| {
                stroke.media.is_none()
                    && !paths.is_empty()
                    && valid_paths(paths, self.transform, page)
            })
            && fits_page(stroke, self.trimmed.as_deref(), self.transform, page)
    }
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct TrimmedStroke {
    id: u32,
    paths: InkPaths,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    centerline: Option<Arc<Vec<InkPoint>>>,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Paper {
    #[default]
    Blank,
    Lined,
    Grid,
    Dots,
    DenseGrid,
}

#[derive(Debug)]
enum Action {
    Draw(u32),
    Paste(Vec<u32>),
    EditText {
        old: u32,
        new: u32,
    },
    Erase(Vec<u32>),
    Trim(Vec<(u32, PasteGeometry, PasteGeometry)>),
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

#[derive(Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum Command {
    Erase(Vec<u32>),
    Trim(Vec<TrimmedStroke>),
    Move { ids: Vec<u32>, delta: Point },
    Transform { ids: Vec<u32>, transform: Transform },
    Resize { ids: Vec<u32>, transform: Transform },
    Paper(Paper),
    Template { revision: u64, paper: Paper },
    PageTemplate { revision: u64, paper: Paper },
    Undo,
    Redo,
}

impl Command {
    fn transformation(&self, page: &Page) -> Option<(&[u32], Transform)> {
        match self {
            Self::Move { ids, delta } if valid_offset(*delta, page) => {
                Some((ids, Transform::translation(*delta)))
            }
            Self::Transform { ids, transform } | Self::Resize { ids, transform } => {
                Some((ids, *transform))
            }
            _ => None,
        }
    }
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Entry {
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

impl Journal {
    pub(crate) fn read(directory: &Path, page_id: u32) -> Result<Self, StoreError> {
        match read_limited(&directory.join(file_name(page_id)), MAX_BYTES) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
            Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => {
                Ok(Self::default())
            }
            Err(error) => Err(error),
        }
    }

    pub(crate) fn has_notebook_template(&self) -> bool {
        self.entries
            .iter()
            .any(|entry| matches!(entry.command, Command::Template { .. }))
    }
}

#[derive(Debug, Default)]
pub(crate) struct History {
    journal: Journal,
    undo: Vec<(u64, Action)>,
    redo: Vec<(u64, Action)>,
    fixed: BTreeSet<u32>,
    pub(crate) last_sequence: u64,
    pub(crate) last_edit: u64,
    hidden: BTreeSet<u32>,
    transforms: BTreeMap<u32, Placement>,
    trimmed: BTreeMap<u32, SharedPaths>,
    centerlines: BTreeMap<u32, Arc<Vec<InkPoint>>>,
    paper: Paper,
    pub(crate) local: Option<(u64, Paper)>,
    pub(crate) template: Option<(u64, Paper)>,
    pub(crate) last_revision: u64,
}

#[derive(Default)]
pub struct EditChange {
    pub page_id: Option<u32>,
    pub template_changed: bool,
    pub other_page: Option<Box<EditChange>>,
    pub removed: Vec<u32>,
    pub restored: Vec<u32>,
    pub durable: bool,
}

impl History {
    pub(crate) fn archive_journal(&self) -> Option<&Journal> {
        (!self.journal.entries.is_empty()).then_some(&self.journal)
    }

    pub(crate) fn read(
        directory: &Path,
        page: &Page,
        strokes: &[Stroke],
        pastes: &BTreeMap<u32, Vec<PasteGeometry>>,
    ) -> Result<Self, StoreError> {
        Self::replay(Journal::read(directory, page.id)?, page, strokes, pastes)
    }

    pub(crate) fn replay(
        journal: Journal,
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
            if let Command::Trim(trims) = &entry.command
                && trims.iter().any(|trim| {
                    strokes
                        .get(trim.id.wrapping_sub(1) as usize)
                        .is_some_and(|stroke| stroke.media.is_some())
                })
            {
                return Err(StoreError::Incomplete);
            }
            history.action(&entry.command, last, page, entry.history_sequence)?;
            if let Some((ids, _)) = entry.command.transformation(page)
                && ids.iter().any(|&id| {
                    let stroke = &strokes[id as usize - 1];
                    !history.fits_page(stroke, history.transform(id), page)
                })
            {
                return Err(StoreError::Incomplete);
            }
        }
        history.record_draws(strokes, last + 1, stroke_count, pastes, &fixed)?;
        if history.last_sequence == 0 {
            history.protect_sources(fixed);
        }
        history.journal = journal;
        Ok(history)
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
            stack.retain_mut(|(_, action)| match action {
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

    pub(crate) fn protect_source(&mut self, id: u32) {
        self.fixed.insert(id);
    }

    pub(crate) fn draw(&mut self, id: u32, sequence: u64) {
        self.undo.push((sequence, Action::Draw(id)));
        self.redo.clear();
        self.last_sequence = sequence;
        self.last_edit = sequence;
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

    pub(crate) fn paste(&mut self, first: u32, geometry: &[PasteGeometry], sequence: u64) {
        let ids = first..first + geometry.len() as u32;
        for (id, item) in ids.clone().zip(geometry) {
            let placement = Placement {
                transform: item.transform,
                ink_scale: item.ink_scale.unwrap_or_else(|| item.transform.scale()),
            };
            if placement != Placement::IDENTITY {
                self.transforms.insert(id, placement);
            }
            if let Some(paths) = &item.trimmed {
                self.trimmed.insert(id, paths.clone());
                if let Some(line) = &item.centerline {
                    self.centerlines.insert(id, line.clone());
                }
            }
        }
        let action = if let Some(old) = geometry[0].replaces_text {
            self.hidden.insert(old);
            Action::EditText { old, new: first }
        } else {
            Action::Paste(ids.collect())
        };
        self.undo.push((sequence, action));
        self.redo.clear();
        self.last_sequence = sequence;
        self.last_edit = sequence;
    }

    pub(crate) fn copy_geometry(&self, id: u32) -> PasteGeometry {
        PasteGeometry {
            replaces_text: None,
            transform: self.transform(id),
            ink_scale: Some(self.placement(id).ink_scale),
            trimmed: self.trimmed.get(&id).cloned(),
            centerline: self.centerlines.get(&id).cloned(),
        }
    }

    pub(crate) fn visible(&self, id: u32) -> bool {
        !self.hidden.contains(&id) && self.trimmed.get(&id).is_none_or(|paths| !paths.is_empty())
    }

    pub(crate) fn offset(&self, id: u32) -> Point {
        self.transform(id).point([0.0; 2])
    }

    pub(crate) fn transform(&self, id: u32) -> Transform {
        self.placement(id).transform
    }

    fn placement(&self, id: u32) -> Placement {
        self.transforms
            .get(&id)
            .copied()
            .unwrap_or(Placement::IDENTITY)
    }

    /// Conservative page bounds of handwriting, including its painted width.
    /// Hit tests use them to skip distant strokes before building geometry.
    fn ink_bounds(&self, stroke: &Stroke) -> Bounds {
        let mut local = Bounds::EMPTY;
        let radius = if let Some(paths) = self.trimmed.get(&stroke.id) {
            let mut radius = 0.0_f64;
            for point in paths.iter().flatten() {
                local.include([point.x, point.y]);
                radius = radius.max(point.radius);
            }
            radius
        } else {
            for sample in &stroke.samples {
                local.include([sample.x, sample.y]);
            }
            stroke.style.width / 2.0
        };
        // Smoothing moves a sample by at most one unit. The same margin
        // absorbs rounding in transformed and curved geometry.
        let Bounds { min, max } = local.inflate(1.0);
        let placement = self.placement(stroke.id);
        let mut page = Bounds::EMPTY;
        for corner in [min, [max[0], min[1]], max, [min[0], max[1]]] {
            page.include(placement.transform.point(corner));
        }
        page.inflate(radius * placement.ink_scale)
    }

    fn paths(&self, stroke: &Stroke) -> SharedPaths {
        self.trimmed
            .get(&stroke.id)
            .cloned()
            .unwrap_or_else(|| Arc::new(stroke.paths()))
    }

    pub(crate) fn render(&self, page: &Page, stroke: &Stroke) -> StrokeGeometry {
        let transform = self.transform(stroke.id);
        let mut paths = Arc::unwrap_or_clone(self.paths(stroke));
        let scale = self.placement(stroke.id).ink_scale;
        if transform != Transform::IDENTITY || scale != 1.0 {
            for point in paths.iter_mut().flatten() {
                [point.x, point.y] = transform.point([point.x, point.y]);
                point.radius *= scale;
            }
        }
        StrokeGeometry {
            id: stroke.id,
            style: stroke.style,
            paths,
            media: stroke.media.clone().map(|media| (media, transform)),
            fixed_media: stroke.is_document_page(page),
        }
    }

    pub(crate) fn valid_ids(&self, ids: &[u32], count: u32) -> bool {
        !ids.is_empty()
            && ids.windows(2).all(|pair| pair[0] < pair[1])
            && ids
                .iter()
                .all(|&id| id != 0 && id <= count && self.visible(id) && !self.fixed.contains(&id))
    }

    pub(crate) fn editable_ids(&self, page: &Page, strokes: &[Stroke], ids: &[u32]) -> bool {
        self.valid_ids(ids, strokes.len() as u32)
            && ids
                .iter()
                .all(|&id| !strokes[id as usize - 1].is_document_page(page))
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
        for stroke in strokes
            .iter()
            .filter(|stroke| self.visible(stroke.id) && !stroke.is_document_page(page))
        {
            let transform = self.transform(stroke.id);
            if let Some(media) = &stroke.media {
                let corners = media.bounds().corners().map(|p| transform.point(p));
                let border = rectangle_edges(corners);
                if corners.iter().any(|&p| inside_polygon(p, &edges))
                    || polygon.iter().any(|&p| inside_polygon(p, &border))
                    || border
                        .iter()
                        .any(|&(a, b)| edges.iter().any(|&(c, d)| touches(a, b, c, d, 0.0)))
                {
                    selected.push(stroke.id);
                }
                continue;
            }
            if !self.ink_bounds(stroke).overlaps(Bounds { min, max }) {
                continue;
            }
            let scale = self.placement(stroke.id).ink_scale;
            if self.paths(stroke).iter().any(|geometry| {
                let a = geometry[0];
                inside_polygon(transform.point([a.x, a.y]), &edges)
                    || geometry
                        .iter()
                        .zip(geometry.iter().skip(1).chain(geometry.last()))
                        .any(|(a, b)| {
                            let radius = scale * a.radius.max(b.radius);
                            let a = transform.point([a.x, a.y]);
                            let b = transform.point([b.x, b.y]);
                            bounds_overlap(a, b, min, max, radius)
                                && edges.iter().any(|&(c, d)| touches(a, b, c, d, radius))
                        })
            }) {
                selected.push(stroke.id);
            }
        }
        Ok(selected)
    }

    pub(crate) fn move_selection(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
        delta: Point,
    ) -> Result<EditChange, StoreError> {
        if !valid_offset(delta, page) {
            return Err(StoreError::InvalidEdit);
        }
        self.commit_transform(write, page, strokes, Command::Move { ids, delta })
    }

    fn local_outline(&self, stroke: &Stroke) -> Option<(Vec<InkPoint>, LineStyle)> {
        if stroke.media.is_some() || !self.visible(stroke.id) {
            return None;
        }
        let (line, style) = if let Some(line) = self.centerlines.get(&stroke.id) {
            (line.as_ref().clone(), stroke.style.line_style)
        } else if let Some(paths) = self.trimmed.get(&stroke.id) {
            // Never reconnect gaps left by the partial eraser.
            if paths.len() != 1 {
                return None;
            }
            (paths[0].clone(), LineStyle::Fixed)
        } else {
            let mut line = stroke.geometry();
            // Hold correction repeats each interior vertex three times.
            // The outer samples get smoothed, but the middle one is exact.
            if stroke.shape.is_none()
                && line.len() >= 5
                && (line.len() - 2).is_multiple_of(3)
                && stroke.samples[1..line.len() - 1]
                    .as_chunks::<3>()
                    .0
                    .iter()
                    .all(|triple| triple[0] == triple[1] && triple[1] == triple[2])
            {
                let end = line.len() - 1;
                for corner in line[1..end].as_chunks_mut::<3>().0 {
                    corner[0] = corner[1];
                    corner[2] = corner[1];
                }
            }
            (line, stroke.style.line_style)
        };
        Some((line, style))
    }

    pub(crate) fn editable_outline(&self, stroke: &Stroke) -> Option<(Vec<InkPoint>, LineStyle)> {
        let (mut line, style) = self.local_outline(stroke)?;
        let transform = self.transform(stroke.id);
        for point in &mut line {
            [point.x, point.y] = transform.point([point.x, point.y]);
            point.radius *= self.placement(stroke.id).ink_scale;
        }
        Some((line, style))
    }

    pub(crate) fn reshape(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        id: u32,
        points: Vec<Point>,
    ) -> Result<EditChange, StoreError> {
        if !self.valid_ids(&[id], strokes.len() as u32) {
            return Err(StoreError::InvalidEdit);
        }
        let stroke = &strokes[id as usize - 1];
        let (mut line, style) = self.local_outline(stroke).ok_or(StoreError::InvalidEdit)?;
        let transform = self.transform(id);
        if points.len() != line.len() || points.len() < 2 {
            return Err(StoreError::InvalidEdit);
        }
        for (point, position) in line.iter_mut().zip(points) {
            [point.x, point.y] = transform.inverse_point(position);
        }
        if !valid_line(&line, transform, page) {
            return Err(StoreError::InvalidEdit);
        }
        let (paths, centerline) = match style {
            LineStyle::Dashed | LineStyle::Dotted => {
                (stroke.pattern(line.clone()), Some(Arc::new(line)))
            }
            _ => (vec![line], None),
        };
        if !valid_paths(&paths, transform, page) {
            return Err(StoreError::InvalidEdit);
        }
        self.commit(
            write,
            page,
            strokes.len() as u32,
            Command::Trim(vec![TrimmedStroke {
                id,
                paths,
                centerline,
            }]),
        )
    }

    pub(crate) fn transform_selection(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
        transform: Transform,
    ) -> Result<EditChange, StoreError> {
        self.commit_transform(write, page, strokes, Command::Resize { ids, transform })
    }

    fn fits_page(&self, stroke: &Stroke, transform: Transform, page: &Page) -> bool {
        // A patterned stroke can end inside a gap beyond the last visible dash.
        fits_page(
            stroke,
            self.trimmed.get(&stroke.id).map(AsRef::as_ref),
            transform,
            page,
        ) && self
            .centerlines
            .get(&stroke.id)
            .is_none_or(|line| valid_line(line, transform, page))
    }

    fn commit_transform(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        command: Command,
    ) -> Result<EditChange, StoreError> {
        let count = strokes.len() as u32;
        let (ids, transform) = command
            .transformation(page)
            .ok_or(StoreError::InvalidEdit)?;
        if !self.editable_ids(page, strokes, ids)
            || !transform.valid()
            || ids.iter().any(|&id| {
                let composed = self.transform(id).then(transform);
                !composed.valid() || !self.fits_page(&strokes[id as usize - 1], composed, page)
            })
        {
            return Err(StoreError::InvalidEdit);
        }
        if transform == Transform::IDENTITY {
            return Ok(EditChange {
                durable: true,
                ..Default::default()
            });
        }
        self.commit(write, page, count, command)
    }

    pub(crate) fn delete_selection(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
    ) -> Result<EditChange, StoreError> {
        if !self.editable_ids(page, strokes, &ids) {
            return Err(StoreError::InvalidEdit);
        }
        self.commit(write, page, strokes.len() as u32, Command::Erase(ids))
    }

    pub(crate) fn paper(&self) -> Paper {
        self.paper
    }

    pub(crate) fn history_position(&self, redo: bool) -> Option<u64> {
        let stack = if redo { &self.redo } else { &self.undo };
        stack.last().map(|(sequence, _)| *sequence)
    }

    pub(crate) fn set_template(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        count: u32,
        revision: u64,
        paper: Paper,
        local: bool,
    ) -> Result<EditChange, StoreError> {
        self.commit(
            write,
            page,
            count,
            if local {
                Command::PageTemplate { revision, paper }
            } else {
                Command::Template { revision, paper }
            },
        )
    }

    pub(crate) fn change_paper(
        &mut self,
        write: EditWrite<'_>,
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
        self.commit(write, page, count, Command::Paper(paper))
    }

    pub(crate) fn step(
        &mut self,
        write: EditWrite<'_>,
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
            write,
            page,
            count,
            if redo { Command::Redo } else { Command::Undo },
        )
    }

    pub(crate) fn erase(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        strokes: &[Stroke],
        points: Vec<Point>,
        tool: EraseTool,
    ) -> Result<EditChange, StoreError> {
        let eraser = match tool {
            EraseTool::Manual(eraser) => eraser,
            // Keep the hit tolerance independent of the selected eraser preset.
            EraseTool::Scribble => Eraser {
                width: 2.0,
                partial: false,
            },
        };
        if points.is_empty()
            || points.len() > MAX_STROKE_SAMPLES
            || points.iter().any(|&point| !in_page(point, page))
            || !(0.25..=128.0).contains(&eraser.width)
        {
            return Err(StoreError::InvalidEdit);
        }
        let sweep: Vec<_> = erase::segments(&points).collect();
        let radius = eraser.width / 2.0;
        let mut sweep_bounds = Bounds::EMPTY;
        for &point in &points {
            sweep_bounds.include(point);
        }
        let erasable = strokes
            .iter()
            .filter(|stroke| stroke.media.is_none() && self.visible(stroke.id))
            .filter(|stroke| match tool {
                EraseTool::Manual(_) => true,
                EraseTool::Scribble => {
                    stroke.shape.is_none() && stroke.style.brush != Brush::Highlighter
                }
            })
            .filter_map(|stroke| {
                let bounds = self.ink_bounds(stroke).inflate(radius);
                if !bounds.overlaps(sweep_bounds) {
                    return None;
                }
                let sweep = bounds.nearby(&sweep);
                (!sweep.is_empty()).then_some((stroke, sweep))
            });
        let command = if eraser.partial {
            let mut trims = Vec::new();
            // Bound geometry accumulated before the journal's serialized size check.
            let mut points_left = MAX_BYTES as usize / std::mem::size_of::<crate::ink::InkPoint>();
            for (stroke, sweep) in erasable {
                let transform = self.transform(stroke.id);
                let local_sweep = transform.inverse_sweep(&sweep);
                if let Some(paths) = erase::remaining(
                    &self.paths(stroke),
                    &local_sweep,
                    radius / transform.scale(),
                    self.placement(stroke.id).ink_scale / transform.scale(),
                )? {
                    let trim = TrimmedStroke {
                        id: stroke.id,
                        paths,
                        centerline: None,
                    };
                    if !valid_paths(&trim.paths, transform, page) {
                        return Err(StoreError::Size);
                    }
                    points_left = points_left
                        .checked_sub(trim.paths.iter().map(Vec::len).sum())
                        .ok_or(StoreError::Size)?;
                    trims.push(trim);
                }
            }
            if trims.is_empty() {
                return Ok(EditChange {
                    durable: true,
                    ..Default::default()
                });
            }
            Command::Trim(trims)
        } else {
            let ids: Vec<_> = erasable
                .filter(|(stroke, sweep)| {
                    let transform = self.transform(stroke.id);
                    let local_sweep = transform.inverse_sweep(sweep);
                    hits(
                        &self.paths(stroke),
                        &local_sweep,
                        radius / transform.scale(),
                        self.placement(stroke.id).ink_scale / transform.scale(),
                    )
                })
                .map(|(stroke, _)| stroke.id)
                .collect();
            if ids.is_empty() {
                return Ok(EditChange {
                    durable: true,
                    ..Default::default()
                });
            }
            Command::Erase(ids)
        };
        self.commit(write, page, strokes.len() as u32, command)
    }

    fn commit(
        &mut self,
        write: EditWrite<'_>,
        page: &Page,
        count: u32,
        command: Command,
    ) -> Result<EditChange, StoreError> {
        let (entry, bytes) = self.prepare(write.sequence, count, command)?;
        let durable = publish(write.directory, &file_name(page.id), &bytes, true)?;
        let mut change = self.apply(page, entry);
        change.durable = durable;
        Ok(change)
    }

    pub(crate) fn prepare_erase(
        &mut self,
        sequence: u64,
        count: u32,
        ids: Vec<u32>,
    ) -> Result<(Entry, Vec<u8>), StoreError> {
        self.prepare(sequence, count, Command::Erase(ids))
    }

    pub(crate) fn prepare_step(
        &mut self,
        sequence: u64,
        count: u32,
        redo: bool,
    ) -> Result<(Entry, Vec<u8>), StoreError> {
        self.prepare(
            sequence,
            count,
            if redo { Command::Redo } else { Command::Undo },
        )
    }

    fn prepare(
        &mut self,
        sequence: u64,
        count: u32,
        command: Command,
    ) -> Result<(Entry, Vec<u8>), StoreError> {
        self.journal.entries.push(Entry {
            history_sequence: sequence,
            after_stroke: count,
            command,
        });
        let bytes = serde_json::to_vec(&self.journal);
        let entry = self.journal.entries.pop().unwrap();
        let bytes = bytes?;
        if bytes.len() as u64 > MAX_BYTES {
            return Err(StoreError::Size);
        }
        Ok((entry, bytes))
    }

    pub(crate) fn apply(&mut self, page: &Page, entry: Entry) -> EditChange {
        let change = self
            .action(
                &entry.command,
                entry.after_stroke,
                page,
                entry.history_sequence,
            )
            .expect("validated editor command");
        self.journal.entries.push(entry);
        change
    }

    fn action(
        &mut self,
        command: &Command,
        count: u32,
        page: &Page,
        sequence: u64,
    ) -> Result<EditChange, StoreError> {
        let (action, forward, target) = match command {
            Command::Undo => (
                self.undo.pop().ok_or(StoreError::Incomplete)?.1,
                false,
                &mut self.redo,
            ),
            Command::Redo => (
                self.redo.pop().ok_or(StoreError::Incomplete)?.1,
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
            Command::Trim(strokes) => {
                let ids: Vec<_> = strokes.iter().map(|stroke| stroke.id).collect();
                if !self.valid_ids(&ids, count)
                    || strokes.iter().any(|stroke| {
                        !valid_paths(&stroke.paths, self.transform(stroke.id), page)
                            || stroke.centerline.as_ref().is_some_and(|line| {
                                stroke.paths.is_empty()
                                    || !valid_line(line, self.transform(stroke.id), page)
                            })
                    })
                {
                    return Err(StoreError::Incomplete);
                }
                let edits = strokes
                    .iter()
                    .map(|stroke| {
                        (
                            stroke.id,
                            self.copy_geometry(stroke.id),
                            PasteGeometry {
                                replaces_text: None,
                                transform: self.transform(stroke.id),
                                ink_scale: Some(self.placement(stroke.id).ink_scale),
                                trimmed: Some(Arc::new(stroke.paths.clone())),
                                centerline: stroke.centerline.clone(),
                            },
                        )
                    })
                    .collect();
                self.redo.clear();
                (Action::Trim(edits), true, &mut self.undo)
            }
            Command::Move { .. } | Command::Transform { .. } | Command::Resize { .. } => {
                let (ids, transform) =
                    command.transformation(page).ok_or(StoreError::Incomplete)?;
                if !self.valid_ids(ids, count)
                    || !transform.valid()
                    || transform == Transform::IDENTITY
                {
                    return Err(StoreError::Incomplete);
                }
                let transforms: Vec<_> = ids
                    .iter()
                    .map(|&id| {
                        let before = self.placement(id);
                        let composed = before.transform.then(transform);
                        let ink_scale = if matches!(command, Command::Transform { .. }) {
                            composed.scale()
                        } else {
                            before.ink_scale
                        };
                        (
                            id,
                            before,
                            Placement {
                                transform: composed,
                                ink_scale,
                            },
                        )
                    })
                    .collect();
                if transforms
                    .iter()
                    .any(|&(_, _, after)| !after.transform.valid())
                {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (Action::Transform(transforms), true, &mut self.undo)
            }
            Command::Template { revision, paper } | Command::PageTemplate { revision, paper } => {
                let local = matches!(command, Command::PageTemplate { .. });
                if *revision <= self.last_revision {
                    return Err(StoreError::Incomplete);
                }
                self.last_revision = *revision;
                self.redo.clear();
                (
                    Action::Template {
                        local,
                        before: if local { self.local } else { self.template },
                        after: (*revision, *paper),
                    },
                    true,
                    &mut self.undo,
                )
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
            Action::Paste(ids) => (ids.as_slice(), forward),
            Action::EditText { old, new } => {
                let (hide, show) = if forward { (old, new) } else { (new, old) };
                self.hidden.insert(*hide);
                change.removed.push(*hide);
                (std::slice::from_ref(show), true)
            }
            Action::Erase(ids) => (ids.as_slice(), !forward),
            Action::Trim(edits) => {
                for (id, before, after) in edits {
                    let geometry = if forward { after } else { before };
                    let paths = geometry.trimmed.as_ref();
                    if let Some(line) = &geometry.centerline {
                        self.centerlines.insert(*id, line.clone());
                    } else {
                        self.centerlines.remove(id);
                    }
                    if let Some(paths) = paths {
                        self.trimmed.insert(*id, paths.clone());
                    } else {
                        self.trimmed.remove(id);
                    }
                    change.removed.push(*id);
                    if paths.is_none_or(|paths| !paths.is_empty()) {
                        change.restored.push(*id);
                    }
                }
                (&[][..], false)
            }
            Action::Transform(transforms) => {
                for &(id, before, after) in transforms {
                    let transform = if forward { after } else { before };
                    if transform == Placement::IDENTITY {
                        self.transforms.remove(&id);
                    } else {
                        self.transforms.insert(id, transform);
                    }
                    change.removed.push(id);
                    change.restored.push(id);
                }
                (&[][..], false)
            }
            Action::Template {
                before,
                after,
                local,
            } => {
                let target = if *local {
                    &mut self.local
                } else {
                    &mut self.template
                };
                *target = if forward { Some(*after) } else { *before };
                change.template_changed = true;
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
        target.push((sequence, action));
        self.last_sequence = sequence;
        if !matches!(command, Command::Undo | Command::Redo) {
            self.last_edit = sequence;
        }
        Ok(change)
    }
}

pub(crate) fn file_name(page_id: u32) -> String {
    format!("page-{page_id:010}-edits.json")
}

pub(crate) fn in_page([x, y]: Point, page: &Page) -> bool {
    (0.0..=page.width).contains(&x) && (0.0..=page.height).contains(&y)
}

fn fits_page(stroke: &Stroke, paths: Option<&InkPaths>, transform: Transform, page: &Page) -> bool {
    let fits = |x, y| in_transformed_page(transform.point([x, y]), page);
    if let Some(media) = &stroke.media {
        return media
            .bounds()
            .corners()
            .into_iter()
            .all(|[x, y]| fits(x, y));
    }
    match paths {
        Some(paths) => paths.iter().flatten().all(|p| fits(p.x, p.y)),
        None if stroke.shape.is_some() => stroke.geometry().iter().all(|p| fits(p.x, p.y)),
        None => stroke.samples.iter().all(|p| fits(p.x, p.y)),
    }
}

fn valid_line(line: &[InkPoint], transform: Transform, page: &Page) -> bool {
    (2..=MAX_RENDER_POINTS).contains(&line.len())
        && line
            .windows(2)
            .any(|pair| pair[0].x != pair[1].x || pair[0].y != pair[1].y)
        && line.iter().all(|p| valid_point(p, transform, page))
}

fn valid_paths(paths: &InkPaths, transform: Transform, page: &Page) -> bool {
    paths.iter().map(Vec::len).sum::<usize>() <= MAX_RENDER_POINTS
        && !paths.iter().any(Vec::is_empty)
        && paths
            .iter()
            .flatten()
            .all(|p| valid_point(p, transform, page))
}

fn valid_point(p: &InkPoint, transform: Transform, page: &Page) -> bool {
    // After moving or rotating, an on-page handle can cross the original
    // local origin. Bound local magnitudes and check the actual page below.
    let limit = MAX_PAGE_DIMENSION * 64.;
    (-limit..=limit).contains(&p.x)
        && (-limit..=limit).contains(&p.y)
        && in_transformed_page(transform.point([p.x, p.y]), page)
        && (0.0 < p.radius && p.radius <= 64.0)
}

fn in_transformed_page([x, y]: Point, page: &Page) -> bool {
    const TOLERANCE: f64 = 1e-8;
    (-TOLERANCE..=page.width + TOLERANCE).contains(&x)
        && (-TOLERANCE..=page.height + TOLERANCE).contains(&y)
}

fn valid_offset([x, y]: Point, page: &Page) -> bool {
    (-page.width..=page.width).contains(&x) && (-page.height..=page.height).contains(&y)
}

fn rectangle_edges([a, b, c, d]: [Point; 4]) -> [(Point, Point); 4] {
    [(a, b), (b, c), (c, d), (d, a)]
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

fn hits(paths: &InkPaths, eraser: &[(Point, Point)], radius: f64, ink_scale: f64) -> bool {
    paths.iter().any(|geometry| {
        geometry
            .iter()
            .zip(geometry.iter().skip(1).chain(geometry.last()))
            .any(|(a, b)| {
                let radius = radius + ink_scale * a.radius.max(b.radius);
                eraser
                    .iter()
                    .any(|&(c, d)| touches([a.x, a.y], [b.x, b.y], c, d, radius))
            })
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        document::Background,
        ink::{Sample, Shape, Style},
    };

    // The broad phase may only skip ink that the exact tests would miss.
    #[test]
    fn ink_bounds_never_reject_an_exact_hit() {
        let page = Page {
            id: 1,
            width: 768.,
            height: 1024.,
            background: Background::Blank,
        };
        let mut seed = 7_u32;
        let mut random = |limit: f64| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            f64::from(seed >> 8) / f64::from(1 << 24) * limit
        };
        let (mut touched, mut skipped) = (0, 0);
        for round in 0..3000_u32 {
            let shape = [
                None,
                None,
                Some(Shape::Line),
                Some(Shape::Ellipse),
                Some(Shape::Rectangle),
            ][round as usize % 5];
            let line_style = match (shape, round % 3) {
                (Some(_), _) => LineStyle::Fixed,
                (_, 0) => LineStyle::Legacy,
                (_, 1) => LineStyle::Dashed,
                _ => LineStyle::Dotted,
            };
            let (x, y) = (random(700.), random(950.));
            let stroke = Stroke {
                id: 1,
                history_sequence: 0,
                style: Style {
                    width: 0.25 + random(40.),
                    rgb: 0,
                    opacity: 1.,
                    brush: Brush::Pen,
                    line_style,
                },
                samples: (0..if shape.is_some() { 2 } else { 8 })
                    .map(|time_ms| Sample {
                        x: x + random(60.),
                        y: y + random(60.),
                        pressure: random(1.),
                        time_ms,
                        tilt: None,
                        orientation: None,
                    })
                    .collect(),
                shape,
                media: None,
            };
            let mut history = History::default();
            if round % 2 == 1 {
                let (scale, angle) = (0.25 + random(3.), random(6.));
                history.transforms.insert(
                    1,
                    Placement {
                        transform: Transform {
                            a: scale * angle.cos(),
                            b: scale * angle.sin(),
                            tx: random(200.) - 100.,
                            ty: random(200.) - 100.,
                        },
                        ink_scale: 0.5 + random(2.),
                    },
                );
            }
            if round % 7 == 0 {
                let mut paths = stroke.paths();
                paths[0].truncate(2);
                history.trimmed.insert(1, Arc::new(paths));
            }

            let bounds = history.ink_bounds(&stroke);
            let mut rendered = Bounds::EMPTY;
            for point in history.render(&page, &stroke).paths.iter().flatten() {
                for by in [-point.radius, point.radius] {
                    rendered.include([point.x + by, point.y + by]);
                }
            }
            for i in 0..2 {
                assert!(bounds.min[i] <= rendered.min[i], "round {round}");
                assert!(bounds.max[i] >= rendered.max[i], "round {round}");
            }

            // Start near the ink so both outcomes are well represented.
            let mut tip = [
                rendered.min[0] + random(300.) - 100.,
                rendered.min[1] + random(300.) - 100.,
            ];
            let points: Vec<_> = (0..12)
                .map(|_| {
                    tip = [tip[0] + random(60.) - 30., tip[1] + random(60.) - 30.];
                    tip
                })
                .collect();
            let sweep: Vec<_> = erase::segments(&points).collect();
            let radius = 0.2 + random(16.);
            let near = bounds.inflate(radius).nearby(&sweep);
            let transform = history.transform(1);
            let scale = transform.scale();
            let ink_scale = history.placement(1).ink_scale / scale;
            let paths = history.paths(&stroke);
            let hit = |sweep: &[(Point, Point)]| {
                let local = transform.inverse_sweep(sweep);
                (
                    hits(&paths, &local, radius / scale, ink_scale),
                    erase::remaining(&paths, &local, radius / scale, ink_scale).unwrap(),
                )
            };
            let exact = hit(&sweep);
            assert_eq!(hit(&near), exact, "round {round}");
            touched += u32::from(exact.0);
            skipped += u32::from(near.is_empty());
        }
        assert!(touched > 300 && skipped > 300, "{touched} {skipped}");
    }
}
