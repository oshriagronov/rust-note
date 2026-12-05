use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::document::Page;

pub const MAX_STROKE_SAMPLES: usize = 16_384;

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
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Brush {
    Pen,
    Highlighter,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Stroke {
    pub id: u32,
    pub style: Style,
    pub samples: Vec<Sample>,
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
}

impl Stroke {
    pub(crate) fn validate(&self, page: &Page) -> Result<(), InkError> {
        if self.samples.is_empty() || self.samples.len() > MAX_STROKE_SAMPLES {
            return Err(InkError::SampleCount);
        }
        let style = self.style;
        if !(0.25..=128.0).contains(&style.width)
            || style.rgb > 0xff_ff_ff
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
        Ok(())
    }

    pub fn geometry(&self) -> Vec<InkPoint> {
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
                let width_factor = match self.style.brush {
                    Brush::Pen => 0.35 + 0.65 * sample.pressure,
                    Brush::Highlighter => 1.0,
                };
                InkPoint {
                    x,
                    y,
                    radius: self.style.width * width_factor / 2.0,
                }
            })
            .collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkPoint {
    pub x: f64,
    pub y: f64,
    pub radius: f64,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smoothing_keeps_endpoints_and_limits_motion() {
        let stroke = Stroke {
            id: 1,
            style: Style {
                width: 4.0,
                rgb: 0,
                opacity: 1.0,
                brush: Brush::Pen,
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
            id: 1,
            style: Style {
                width: 18.0,
                rgb: 0xf1be49,
                opacity: 0.45,
                brush: Brush::Highlighter,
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
