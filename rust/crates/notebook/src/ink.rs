use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::{document::Page, edit::Transform, media::Media};

// Reserved outside literal 24-bit RGB. Keep in sync with Flutter autoInk.
pub const AUTO_INK: u32 = 0x0141_5554;

pub const MAX_STROKE_SAMPLES: usize = 16_384;
pub(crate) const MAX_RENDER_POINTS: usize = 65_536;
const MAX_PATTERN_REPEATS: f64 = 4096.0;

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum LineStyle {
    #[default]
    Legacy,
    Variable,
    Fixed,
    Dashed,
    Dotted,
}

impl LineStyle {
    fn is_legacy(&self) -> bool {
        *self == Self::Legacy
    }
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Sample {
    pub x: f64,
    pub y: f64,
    pub pressure: f64,
    pub time_ms: u32,
    pub tilt: Option<f64>,
    pub orientation: Option<f64>,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Style {
    pub width: f64,
    pub rgb: u32,
    pub opacity: f64,
    pub brush: Brush,
    #[serde(default, skip_serializing_if = "LineStyle::is_legacy")]
    pub line_style: LineStyle,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Brush {
    Pen,
    Highlighter,
    Fountain,
    Pencil,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Shape {
    Line,
    Rectangle,
    Ellipse,
    Triangle,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Stroke {
    pub id: u32,
    #[serde(default, skip_serializing_if = "crate::edit::is_zero")]
    pub history_sequence: u64,
    pub style: Style,
    #[serde(with = "crate::packed::samples")]
    pub samples: Vec<Sample>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shape: Option<Shape>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub media: Option<Media>,
}

#[derive(Debug, Error)]
pub enum InkError {
    #[error("A stroke must contain 1 to {MAX_STROKE_SAMPLES} samples.")]
    SampleCount,
    #[error("The stroke style is outside the supported range.")]
    Style,
    #[error("Stroke sample {0} contains invalid coordinates or stylus data.")]
    Sample(usize),
    #[error("Stroke samples must start at time zero and be ordered by time.")]
    TimeOrder,
    #[error("A shape needs valid vertices and a fixed-width outline.")]
    Shape,
    #[error("The text or image does not fit on the page.")]
    MediaBounds,
    #[error("Enter 1 to 1024 characters of text using a supported font size.")]
    Text,
    #[error("Choose a readable PNG or JPEG image under 16 MiB.")]
    Image,
}

impl Stroke {
    pub(crate) fn is_document_page(&self, page: &Page) -> bool {
        self.media
            .as_ref()
            .is_some_and(|media| media.is_document_page(page))
    }

    pub(crate) fn validate(
        &self,
        page: &Page,
        images: crate::media::ImageValidation,
    ) -> Result<(), InkError> {
        if let Some(media) = &self.media {
            if self.shape.is_some() || !self.samples.is_empty() {
                return Err(InkError::MediaBounds);
            }
            media.validate(page, images)?;
        } else if self.samples.is_empty() || self.samples.len() > MAX_STROKE_SAMPLES {
            return Err(InkError::SampleCount);
        }
        let style = self.style;
        if !(0.25..=128.0).contains(&style.width)
            || (style.rgb > 0xff_ff_ff
                && (style.rgb != AUTO_INK
                    || style.brush == Brush::Highlighter
                    || matches!(self.media, Some(Media::Image { .. }))))
            || !(0.0 < style.opacity && style.opacity <= 1.0)
        {
            return Err(InkError::Style);
        }

        let mut previous_time = 0;
        for (index, sample) in self.samples.iter().enumerate() {
            if !(0.0..=page.width).contains(&sample.x)
                || !(0.0..=page.height).contains(&sample.y)
                || !(0.0..=1.0).contains(&sample.pressure)
                || sample
                    .tilt
                    .is_some_and(|value| !(0.0..=std::f64::consts::FRAC_PI_2).contains(&value))
                || sample.orientation.is_some_and(|value| {
                    !(-std::f64::consts::PI..=std::f64::consts::PI).contains(&value)
                })
            {
                return Err(InkError::Sample(index));
            }
            if (index == 0 && sample.time_ms != 0) || sample.time_ms < previous_time {
                return Err(InkError::TimeOrder);
            }
            previous_time = sample.time_ms;
        }
        if let Some(shape) = self.shape {
            let valid = match (shape, self.samples.as_slice()) {
                (Shape::Triangle, [a, b, c]) => {
                    (b.x - a.x) * (c.y - a.y) != (b.y - a.y) * (c.x - a.x)
                }
                (Shape::Line, [a, b]) => a.x != b.x || a.y != b.y,
                (Shape::Rectangle | Shape::Ellipse, [a, b]) => a.x != b.x && a.y != b.y,
                _ => false,
            };
            if style.line_style != LineStyle::Fixed || !valid {
                return Err(InkError::Shape);
            }
        }
        Ok(())
    }

    pub fn geometry(&self) -> Vec<InkPoint> {
        if let Some(shape) = self.shape {
            return self.shape_geometry(shape);
        }
        self.samples
            .iter()
            .enumerate()
            .map(|(index, sample)| {
                let (x, y) = match (
                    index
                        .checked_sub(1)
                        .and_then(|before| self.samples.get(before)),
                    self.samples.get(index + 1),
                ) {
                    (Some(before), Some(after)) => {
                        // Limit the correction so corner smoothing cannot visibly pull the end of
                        // a sparse or fast gesture away from the active preview.
                        let dx = (before.x + after.x - 2.0 * sample.x) * 0.125;
                        let dy = (before.y + after.y - 2.0 * sample.y) * 0.125;
                        let scale = 1.0 / dx.hypot(dy).max(1.0);
                        (sample.x + dx * scale, sample.y + dy * scale)
                    }
                    _ => (sample.x, sample.y),
                };
                let variable = self.style.line_style == LineStyle::Variable
                    || (self.style.line_style == LineStyle::Legacy
                        && self.style.brush == Brush::Pen);
                let width_factor = if variable {
                    0.35 + 0.65 * sample.pressure
                } else {
                    1.0
                };
                InkPoint {
                    x,
                    y,
                    radius: self.style.width * width_factor / 2.0,
                }
            })
            .collect()
    }

    pub(crate) fn point_budget(&self) -> usize {
        match self.shape {
            None | Some(Shape::Line) => self.samples.len(),
            Some(Shape::Triangle) => 4,
            Some(Shape::Rectangle) => 5,
            Some(Shape::Ellipse) => self.ellipse_segments() + 1,
        }
    }

    fn ellipse_segments(&self) -> usize {
        let a = &self.samples[0];
        let b = &self.samples[1];
        let radius = (b.x - a.x).abs().max((b.y - a.y).abs()) / 2.0;
        (radius.sqrt() as usize * 4).clamp(32, 512)
    }

    fn shape_geometry(&self, shape: Shape) -> Vec<InkPoint> {
        let a = &self.samples[0];
        let b = &self.samples[1];
        let point = |x, y| InkPoint {
            x,
            y,
            radius: self.style.width / 2.0,
        };
        match shape {
            Shape::Line => vec![point(a.x, a.y), point(b.x, b.y)],
            Shape::Triangle => {
                let c = &self.samples[2];
                vec![
                    point(a.x, a.y),
                    point(b.x, b.y),
                    point(c.x, c.y),
                    point(a.x, a.y),
                ]
            }
            Shape::Rectangle => vec![
                point(a.x, a.y),
                point(b.x, a.y),
                point(b.x, b.y),
                point(a.x, b.y),
                point(a.x, a.y),
            ],
            Shape::Ellipse => {
                let (rx, ry) = ((b.x - a.x).abs() / 2.0, (b.y - a.y).abs() / 2.0);
                let (cx, cy) = ((a.x + b.x) / 2.0, (a.y + b.y) / 2.0);
                let segments = self.ellipse_segments();
                let mut points: Vec<_> = (0..segments)
                    .map(|index| {
                        let angle = std::f64::consts::TAU * index as f64 / segments as f64;
                        let (sin, cos) = angle.sin_cos();
                        point(cx + rx * cos, cy + ry * sin)
                    })
                    .collect();
                points.push(points[0]);
                points
            }
        }
    }

    pub(crate) fn paths(&self) -> InkPaths {
        self.pattern(self.geometry())
    }

    pub(crate) fn pattern(&self, points: Vec<InkPoint>) -> InkPaths {
        let (marked, gap) = match self.style.line_style {
            LineStyle::Dashed => (self.style.width * 2.5, self.style.width * 1.8),
            LineStyle::Dotted => (0.0, self.style.width * 2.2),
            _ => return vec![points],
        };
        let length: f64 = points
            .windows(2)
            .map(|pair| pair[0].distance(pair[1]))
            .sum();
        let scale = (length / (MAX_PATTERN_REPEATS * (marked + gap))).max(1.0);
        let (marked, period) = (marked * scale, (marked + gap) * scale);
        let mut paths = vec![vec![points[0]]];
        let mut distance = 0.0;
        let mut limit = if marked == 0.0 { period } else { marked };
        let mut drawing = marked != 0.0;
        for pair in points.windows(2) {
            let (a, b) = (pair[0], pair[1]);
            let length = a.distance(b);
            if length == 0.0 {
                continue;
            }
            let end = distance + length;
            while limit <= end {
                let point = a.lerp(b, (limit - distance) / length);
                if drawing {
                    paths.last_mut().unwrap().push(point);
                    limit += period - marked;
                } else {
                    paths.push(vec![point]);
                    limit += if marked == 0.0 { period } else { marked };
                }
                if marked != 0.0 {
                    drawing = !drawing;
                }
            }
            if drawing {
                paths.last_mut().unwrap().push(b);
            }
            distance = end;
        }
        paths
    }
}

pub type InkPaths = Vec<Vec<InkPoint>>;

pub struct StrokeGeometry {
    pub id: u32,
    pub style: Style,
    pub paths: InkPaths,
    pub media: Option<(Media, Transform)>,
    pub fixed_media: bool,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct InkPoint {
    pub x: f64,
    pub y: f64,
    pub radius: f64,
}

impl InkPoint {
    fn distance(self, other: Self) -> f64 {
        (other.x - self.x).hypot(other.y - self.y)
    }

    pub(crate) fn lerp(self, other: Self, t: f64) -> Self {
        if t <= 0.0 {
            return self;
        }
        if t >= 1.0 {
            return other;
        }
        Self {
            x: self.x + (other.x - self.x) * t,
            y: self.y + (other.y - self.y) * t,
            radius: self.radius + (other.radius - self.radius) * t,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smoothing_keeps_endpoints_and_limits_motion() {
        let stroke = Stroke {
            history_sequence: 0,
            shape: None,
            media: None,
            id: 1,
            style: Style {
                width: 4.0,
                rgb: 0,
                opacity: 1.0,
                brush: Brush::Pen,
                line_style: LineStyle::Legacy,
            },
            samples: [(0.0, 0.0, 0.0), (100.0, 50.0, 0.5), (200.0, 0.0, 1.0)]
                .into_iter()
                .enumerate()
                .map(|(index, (x, y, pressure))| Sample {
                    x,
                    y,
                    pressure,
                    time_ms: index as u32,
                    tilt: None,
                    orientation: None,
                })
                .collect(),
        };

        let points = stroke.geometry();
        assert_eq!(
            points[0],
            InkPoint {
                x: 0.0,
                y: 0.0,
                radius: 0.7
            }
        );
        assert_eq!(
            points[1],
            InkPoint {
                x: 100.0,
                y: 49.0,
                radius: 1.35
            }
        );
        assert_eq!(
            points[2],
            InkPoint {
                x: 200.0,
                y: 0.0,
                radius: 2.0
            }
        );
    }

    #[test]
    fn a_single_highlighter_sample_keeps_its_full_width() {
        let stroke = Stroke {
            history_sequence: 0,
            shape: None,
            media: None,
            id: 1,
            style: Style {
                width: 18.0,
                rgb: 0xf1be49,
                opacity: 0.45,
                brush: Brush::Highlighter,
                line_style: LineStyle::Legacy,
            },
            samples: vec![Sample {
                x: 12.0,
                y: 8.0,
                pressure: 0.0,
                time_ms: 0,
                tilt: None,
                orientation: None,
            }],
        };

        assert_eq!(
            stroke.geometry(),
            vec![InkPoint {
                x: 12.0,
                y: 8.0,
                radius: 9.0
            }]
        );
    }
}
