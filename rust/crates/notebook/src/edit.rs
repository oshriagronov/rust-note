mod legacy;
mod snapshot;

use std::{
    borrow::Cow,
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
};

pub(crate) use legacy::{Journal, sequenced};
pub(crate) use snapshot::Snapshot;

use serde::{Deserialize, Serialize};

use crate::{
    document::{MAX_PAGE_DIMENSION, Page},
    erase::{self, Point},
    ink::{
        Brush, InkPaths, InkPoint, LineStyle, MAX_RENDER_POINTS, MAX_STROKE_SAMPLES, Stroke,
        StrokeGeometry,
    },
    storage::{MAX_RECORD_BYTES, StoreError},
};

/// Edits kept for undo and redo across a whole notebook. Older edits become
/// permanent, and ink they erased is removed from storage.
pub const UNDO_LIMIT: usize = 100;

pub(crate) fn is_zero(value: &u64) -> bool {
    *value == 0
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
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
struct Placement {
    transform: Transform,
    ink_scale: f64,
}

impl Placement {
    const IDENTITY: Self = Self {
        transform: Transform::IDENTITY,
        ink_scale: 1.,
    };

    fn valid(self) -> bool {
        self.transform.valid() && self.ink_scale > 0.0 && self.ink_scale.is_finite()
    }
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
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        with = "crate::packed::shared_paths"
    )]
    trimmed: Option<SharedPaths>,
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        with = "crate::packed::shared_line"
    )]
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
pub(crate) struct TrimmedStroke {
    id: u32,
    #[serde(with = "crate::packed::paths")]
    paths: InkPaths,
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        with = "crate::packed::shared_line"
    )]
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

#[derive(Clone, Debug, PartialEq)]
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
pub(crate) enum Command {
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

/// One undoable edit. Undo and redo give it a new position, while the origin
/// stays the sequence at which the edit was made.
#[derive(Clone, Debug, PartialEq)]
struct Step {
    position: u64,
    origin: u64,
    action: Action,
}

/// The position and origin of an undoable edit, without its content.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub(crate) struct Mark {
    pub position: u64,
    pub origin: u64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct History {
    undo: Vec<Step>,
    redo: Vec<Step>,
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

pub(crate) fn find(strokes: &[Stroke], id: u32) -> Option<&Stroke> {
    let index = strokes.binary_search_by_key(&id, |stroke| stroke.id).ok()?;
    Some(&strokes[index])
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
    pub(crate) fn protect_source(&mut self, id: u32) {
        self.fixed.insert(id);
    }

    fn record(&mut self, sequence: u64, action: Action) {
        self.undo.push(Step {
            position: sequence,
            origin: sequence,
            action,
        });
        self.redo.clear();
    }

    pub(crate) fn draw(&mut self, id: u32, sequence: u64) {
        self.record(sequence, Action::Draw(id));
        self.last_sequence = sequence;
        self.last_edit = sequence;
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
        self.record(sequence, action);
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

    fn valid_ids(&self, ids: &[u32], strokes: &[Stroke]) -> bool {
        !ids.is_empty()
            && ids.windows(2).all(|pair| pair[0] < pair[1])
            && ids.iter().all(|&id| {
                find(strokes, id).is_some() && self.visible(id) && !self.fixed.contains(&id)
            })
    }

    pub(crate) fn editable_ids(&self, page: &Page, strokes: &[Stroke], ids: &[u32]) -> bool {
        self.valid_ids(ids, strokes)
            && ids
                .iter()
                .all(|&id| find(strokes, id).is_some_and(|s| !s.is_document_page(page)))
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
        &self,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
        delta: Point,
    ) -> Result<Option<Command>, StoreError> {
        if !valid_offset(delta, page) {
            return Err(StoreError::InvalidEdit);
        }
        self.checked_transform(page, strokes, Command::Move { ids, delta })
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
        &self,
        page: &Page,
        strokes: &[Stroke],
        id: u32,
        points: Vec<Point>,
    ) -> Result<Option<Command>, StoreError> {
        if !self.valid_ids(&[id], strokes) {
            return Err(StoreError::InvalidEdit);
        }
        let stroke = find(strokes, id).ok_or(StoreError::InvalidEdit)?;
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
        Ok(Some(Command::Trim(vec![TrimmedStroke {
            id,
            paths,
            centerline,
        }])))
    }

    pub(crate) fn transform_selection(
        &self,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
        transform: Transform,
    ) -> Result<Option<Command>, StoreError> {
        self.checked_transform(page, strokes, Command::Resize { ids, transform })
    }

    pub(crate) fn fits_page(&self, stroke: &Stroke, transform: Transform, page: &Page) -> bool {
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

    fn checked_transform(
        &self,
        page: &Page,
        strokes: &[Stroke],
        command: Command,
    ) -> Result<Option<Command>, StoreError> {
        let (ids, transform) = command
            .transformation(page)
            .ok_or(StoreError::InvalidEdit)?;
        if !self.editable_ids(page, strokes, ids)
            || !transform.valid()
            || ids.iter().any(|&id| {
                let composed = self.transform(id).then(transform);
                !composed.valid()
                    || !find(strokes, id)
                        .is_some_and(|stroke| self.fits_page(stroke, composed, page))
            })
        {
            return Err(StoreError::InvalidEdit);
        }
        if transform == Transform::IDENTITY {
            return Ok(None);
        }
        Ok(Some(command))
    }

    pub(crate) fn delete_selection(
        &self,
        page: &Page,
        strokes: &[Stroke],
        ids: Vec<u32>,
    ) -> Result<Option<Command>, StoreError> {
        if !self.editable_ids(page, strokes, &ids) {
            return Err(StoreError::InvalidEdit);
        }
        Ok(Some(Command::Erase(ids)))
    }

    pub(crate) fn paper(&self) -> Paper {
        self.paper
    }

    pub(crate) fn erase(
        &self,
        page: &Page,
        strokes: &[Stroke],
        points: Vec<Point>,
        tool: EraseTool,
    ) -> Result<Option<Command>, StoreError> {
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
            // Bound geometry accumulated before the record's serialized size check.
            let mut points_left =
                MAX_RECORD_BYTES as usize / std::mem::size_of::<crate::ink::InkPoint>();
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
                return Ok(None);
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
                return Ok(None);
            }
            Command::Erase(ids)
        };
        Ok(Some(command))
    }

    /// Apply a command read from storage.
    pub(crate) fn replay(
        &mut self,
        command: &Command,
        strokes: &[Stroke],
        page: &Page,
        sequence: u64,
    ) -> Result<(), StoreError> {
        if let Command::Trim(trims) = command
            && trims
                .iter()
                .any(|trim| find(strokes, trim.id).is_some_and(|stroke| stroke.media.is_some()))
        {
            return Err(StoreError::Incomplete);
        }
        self.action(command, strokes, page, sequence)?;
        if let Some((ids, _)) = command.transformation(page)
            && ids.iter().any(|&id| {
                !find(strokes, id)
                    .is_some_and(|stroke| self.fits_page(stroke, self.transform(id), page))
            })
        {
            return Err(StoreError::Incomplete);
        }
        Ok(())
    }

    pub(crate) fn marks(&self, redo: bool) -> impl Iterator<Item = Mark> + '_ {
        (if redo { &self.redo } else { &self.undo })
            .iter()
            .map(|step| Mark {
                position: step.position,
                origin: step.origin,
            })
    }

    /// Make edits up to `floor` permanent and drop redos that a newer edit
    /// elsewhere replaced. Returns whether anything was dropped.
    pub(crate) fn forget(&mut self, floor: u64, redo_floor: u64) -> bool {
        let before = self.undo.len() + self.redo.len();
        self.undo.retain(|step| step.origin > floor);
        self.redo.retain(|step| step.position >= redo_floor);
        self.undo.len() + self.redo.len() != before
    }

    /// Remove invisible ink that neither undo nor redo can restore.
    pub(crate) fn purge(&mut self, strokes: &mut Vec<Stroke>) -> bool {
        let mut gone: BTreeSet<u32> = self.hidden.clone();
        gone.extend(
            self.trimmed
                .iter()
                .filter(|(_, paths)| paths.is_empty())
                .map(|(id, _)| id),
        );
        for step in self.undo.iter().chain(&self.redo) {
            if gone.is_empty() {
                return false;
            }
            match &step.action {
                Action::Draw(id) => {
                    gone.remove(id);
                }
                Action::Paste(ids) | Action::Erase(ids) => {
                    for id in ids {
                        gone.remove(id);
                    }
                }
                Action::EditText { old, new } => {
                    gone.remove(old);
                    gone.remove(new);
                }
                Action::Trim(edits) => {
                    for (id, _, _) in edits {
                        gone.remove(id);
                    }
                }
                Action::Transform(edits) => {
                    for (id, _, _) in edits {
                        gone.remove(id);
                    }
                }
                Action::Paper { .. } | Action::Template { .. } => {}
            }
        }
        if gone.is_empty() {
            return false;
        }
        strokes.retain(|stroke| !gone.contains(&stroke.id));
        for id in &gone {
            self.hidden.remove(id);
            self.fixed.remove(id);
            self.transforms.remove(id);
            self.trimmed.remove(id);
            self.centerlines.remove(id);
        }
        true
    }

    /// Bytes of outline geometry held by the page and its edits, counting
    /// outlines shared between them once.
    pub(crate) fn geometry_bytes(&self) -> u64 {
        let mut seen = BTreeSet::new();
        let mut points = 0;
        let steps = self.undo.iter().chain(&self.redo);
        let edits = steps.filter_map(|step| match &step.action {
            Action::Trim(edits) => Some(edits),
            _ => None,
        });
        for paths in edits
            .flatten()
            .flat_map(|(_, before, after)| [&before.trimmed, &after.trimmed])
            .flatten()
            .chain(self.trimmed.values())
        {
            if seen.insert(Arc::as_ptr(paths)) {
                points += paths.iter().map(Vec::len).sum::<usize>();
            }
        }
        (points * size_of::<InkPoint>()) as u64
    }

    /// Start the history of a copied page. Each copied element stays its own
    /// undo step, except for an imported page image, which is permanent.
    pub(crate) fn copy_element(
        &mut self,
        id: u32,
        geometry: &PasteGeometry,
        sequence: Option<u64>,
    ) {
        self.paste(id, std::slice::from_ref(geometry), sequence.unwrap_or(0));
        if sequence.is_none() {
            self.undo.pop();
            self.fixed.insert(id);
        }
    }

    /// Apply a command. Anything invalid is reported before the page changes,
    /// so the same check covers new edits and records read from storage.
    pub(crate) fn action(
        &mut self,
        command: &Command,
        strokes: &[Stroke],
        page: &Page,
        sequence: u64,
    ) -> Result<EditChange, StoreError> {
        let (origin, action, forward) = match command {
            Command::Undo => {
                let step = self.undo.pop().ok_or(StoreError::Incomplete)?;
                (step.origin, step.action, false)
            }
            Command::Redo => {
                let step = self.redo.pop().ok_or(StoreError::Incomplete)?;
                (step.origin, step.action, true)
            }
            Command::Erase(ids) => {
                if !self.valid_ids(ids, strokes) {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (sequence, Action::Erase(ids.clone()), true)
            }
            Command::Trim(trims) => {
                let ids: Vec<_> = trims.iter().map(|trim| trim.id).collect();
                if !self.valid_ids(&ids, strokes)
                    || trims.iter().any(|stroke| {
                        !valid_paths(&stroke.paths, self.transform(stroke.id), page)
                            || stroke.centerline.as_ref().is_some_and(|line| {
                                stroke.paths.is_empty()
                                    || !valid_line(line, self.transform(stroke.id), page)
                            })
                    })
                {
                    return Err(StoreError::Incomplete);
                }
                let edits = trims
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
                (sequence, Action::Trim(edits), true)
            }
            Command::Move { .. } | Command::Transform { .. } | Command::Resize { .. } => {
                let (ids, transform) =
                    command.transformation(page).ok_or(StoreError::Incomplete)?;
                if !self.valid_ids(ids, strokes)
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
                (sequence, Action::Transform(transforms), true)
            }
            Command::Template { revision, paper } | Command::PageTemplate { revision, paper } => {
                let local = matches!(command, Command::PageTemplate { .. });
                if *revision <= self.last_revision {
                    return Err(StoreError::Incomplete);
                }
                self.last_revision = *revision;
                self.redo.clear();
                (
                    sequence,
                    Action::Template {
                        local,
                        before: if local { self.local } else { self.template },
                        after: (*revision, *paper),
                    },
                    true,
                )
            }
            Command::Paper(after) => {
                if *after == self.paper {
                    return Err(StoreError::Incomplete);
                }
                self.redo.clear();
                (
                    sequence,
                    Action::Paper {
                        before: self.paper,
                        after: *after,
                    },
                    true,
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
        let target = if forward {
            &mut self.undo
        } else {
            &mut self.redo
        };
        target.push(Step {
            position: sequence,
            origin,
            action,
        });
        self.last_sequence = sequence;
        if !matches!(command, Command::Undo | Command::Redo) {
            self.last_edit = sequence;
        }
        Ok(change)
    }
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
