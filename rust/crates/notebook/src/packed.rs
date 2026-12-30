//! Lossless binary encodings used by page files. JSON keeps the readable
//! form, so records from older notebooks still parse with the same types.

use std::{fmt, sync::Arc};

use serde::{Deserialize, Deserializer, Serialize, Serializer, de, de::Error as _};

use crate::ink::{InkPaths, InkPoint, Sample};

const SINGLE: u8 = 0;
const DOUBLE: u8 = 1;
const CONSTANT: u8 = 2;

/// Each column uses the smallest of three encodings that keeps every bit.
fn write_column(out: &mut Vec<u8>, values: impl Iterator<Item = f64> + Clone) {
    let Some(first) = values.clone().next() else {
        return;
    };
    if values.clone().all(|v| v.to_bits() == first.to_bits()) {
        out.push(CONSTANT);
        out.extend(first.to_le_bytes());
    } else if values
        .clone()
        .all(|v| f64::from(v as f32).to_bits() == v.to_bits())
    {
        out.push(SINGLE);
        values.for_each(|v| out.extend((v as f32).to_le_bytes()));
    } else {
        out.push(DOUBLE);
        values.for_each(|v| out.extend(v.to_le_bytes()));
    }
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.0.split_at_checked(count)?;
        self.0 = tail;
        Some(head)
    }

    fn count(&mut self) -> Option<usize> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?) as usize)
    }

    fn column(&mut self, count: usize) -> Option<Vec<f64>> {
        if count == 0 {
            return Some(Vec::new());
        }
        Some(match self.take(1)?[0] {
            CONSTANT => vec![f64::from_le_bytes(self.take(8)?.try_into().ok()?); count],
            SINGLE => self
                .take(count.checked_mul(4)?)?
                .as_chunks::<4>()
                .0
                .iter()
                .map(|v| f64::from(f32::from_le_bytes(*v)))
                .collect(),
            DOUBLE => self
                .take(count.checked_mul(8)?)?
                .as_chunks::<8>()
                .0
                .iter()
                .map(|v| f64::from_le_bytes(*v))
                .collect(),
            _ => return None,
        })
    }

    fn optional(&mut self, count: usize) -> Option<Vec<Option<f64>>> {
        Some(match self.take(1)?[0] {
            0 => vec![None; count],
            1 => self.column(count)?.into_iter().map(Some).collect(),
            2 => {
                let present = self.take(count)?;
                self.column(count)?
                    .into_iter()
                    .zip(present)
                    .map(|(value, &present)| (present == 1).then_some(value))
                    .collect()
            }
            _ => return None,
        })
    }
}

fn write_optional(out: &mut Vec<u8>, values: impl Iterator<Item = Option<f64>> + Clone) {
    let present = values.clone().flatten().count();
    if present == 0 {
        out.push(0);
        return;
    }
    if present == values.clone().count() {
        out.push(1);
    } else {
        out.push(2);
        out.extend(values.clone().map(|v| u8::from(v.is_some())));
    }
    write_column(out, values.map(|v| v.unwrap_or(0.0)));
}

fn pack_samples(samples: &[Sample]) -> Vec<u8> {
    let mut out = Vec::with_capacity(samples.len() * 32 + 8);
    out.extend((samples.len() as u32).to_le_bytes());
    write_column(&mut out, samples.iter().map(|s| s.x));
    write_column(&mut out, samples.iter().map(|s| s.y));
    write_column(&mut out, samples.iter().map(|s| s.pressure));
    write_column(&mut out, samples.iter().map(|s| f64::from(s.time_ms)));
    write_optional(&mut out, samples.iter().map(|s| s.tilt));
    write_optional(&mut out, samples.iter().map(|s| s.orientation));
    out
}

fn unpack_samples(bytes: &[u8]) -> Option<Vec<Sample>> {
    let mut reader = Reader(bytes);
    let count = reader.count()?;
    if count > crate::ink::MAX_STROKE_SAMPLES {
        return None;
    }
    let x = reader.column(count)?;
    let y = reader.column(count)?;
    let pressure = reader.column(count)?;
    let time = reader.column(count)?;
    let tilt = reader.optional(count)?;
    let orientation = reader.optional(count)?;
    if !reader.0.is_empty() {
        return None;
    }
    (0..count)
        .map(|i| {
            let time_ms = time[i] as u32;
            (f64::from(time_ms) == time[i]).then_some(Sample {
                x: x[i],
                y: y[i],
                pressure: pressure[i],
                time_ms,
                tilt: tilt[i],
                orientation: orientation[i],
            })
        })
        .collect()
}

fn pack_paths(paths: &[Vec<InkPoint>]) -> Vec<u8> {
    let points = || paths.iter().flatten();
    let mut out = Vec::with_capacity(points().count() * 24 + paths.len() * 4 + 8);
    out.extend((paths.len() as u32).to_le_bytes());
    for path in paths {
        out.extend((path.len() as u32).to_le_bytes());
    }
    write_column(&mut out, points().map(|p| p.x));
    write_column(&mut out, points().map(|p| p.y));
    write_column(&mut out, points().map(|p| p.radius));
    out
}

fn unpack_paths(bytes: &[u8]) -> Option<InkPaths> {
    let mut reader = Reader(bytes);
    let count = reader.count()?;
    let lengths: Vec<_> = reader
        .take(count.checked_mul(4)?)?
        .as_chunks::<4>()
        .0
        .iter()
        .map(|v| u32::from_le_bytes(*v) as usize)
        .collect();
    let total = lengths
        .iter()
        .try_fold(0_usize, |sum, &length| sum.checked_add(length))
        .filter(|&total| total <= crate::ink::MAX_RENDER_POINTS)?;
    let x = reader.column(total)?;
    let y = reader.column(total)?;
    let radius = reader.column(total)?;
    if !reader.0.is_empty() {
        return None;
    }
    let mut points = (0..total).map(|i| InkPoint {
        x: x[i],
        y: y[i],
        radius: radius[i],
    });
    Some(
        lengths
            .into_iter()
            .map(|length| points.by_ref().take(length).collect())
            .collect(),
    )
}

pub(crate) struct Bytes(pub Vec<u8>);

impl Serialize for Bytes {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_bytes(&self.0)
    }
}

impl<'de> Deserialize<'de> for Bytes {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Visitor;
        impl de::Visitor<'_> for Visitor {
            type Value = Bytes;
            fn expecting(&self, formatter: &mut fmt::Formatter) -> fmt::Result {
                formatter.write_str("bytes")
            }
            fn visit_bytes<E: de::Error>(self, bytes: &[u8]) -> Result<Bytes, E> {
                Ok(Bytes(bytes.to_vec()))
            }
            fn visit_byte_buf<E: de::Error>(self, bytes: Vec<u8>) -> Result<Bytes, E> {
                Ok(Bytes(bytes))
            }
        }
        deserializer.deserialize_byte_buf(Visitor)
    }
}

fn read<'de, D: Deserializer<'de>, T>(
    deserializer: D,
    unpack: impl FnOnce(&[u8]) -> Option<T>,
) -> Result<T, D::Error> {
    unpack(&Bytes::deserialize(deserializer)?.0)
        .ok_or_else(|| D::Error::custom("damaged ink coordinates"))
}

pub(crate) mod samples {
    use super::*;

    pub fn serialize<S: Serializer>(samples: &[Sample], serializer: S) -> Result<S::Ok, S::Error> {
        if serializer.is_human_readable() {
            samples.serialize(serializer)
        } else {
            serializer.serialize_bytes(&pack_samples(samples))
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(source: D) -> Result<Vec<Sample>, D::Error> {
        if source.is_human_readable() {
            Vec::deserialize(source)
        } else {
            read(source, unpack_samples)
        }
    }
}

/// Geometry left by the partial eraser, shared between the page and its history.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Paths(pub Arc<InkPaths>);

impl Serialize for Paths {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        paths::serialize(&self.0, serializer)
    }
}

impl<'de> Deserialize<'de> for Paths {
    fn deserialize<D: Deserializer<'de>>(source: D) -> Result<Self, D::Error> {
        Ok(Self(Arc::new(paths::deserialize(source)?)))
    }
}

pub(crate) mod paths {
    use super::*;

    pub fn serialize<S: Serializer>(
        paths: &[Vec<InkPoint>],
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        if serializer.is_human_readable() {
            paths.serialize(serializer)
        } else {
            serializer.serialize_bytes(&pack_paths(paths))
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(source: D) -> Result<InkPaths, D::Error> {
        if source.is_human_readable() {
            Vec::deserialize(source)
        } else {
            read(source, unpack_paths)
        }
    }
}

/// `Option` fields keep their absent form in both encodings.
pub(crate) mod shared_paths {
    use super::*;

    pub fn serialize<S: Serializer>(
        paths: &Option<Arc<InkPaths>>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        paths.clone().map(Paths).serialize(serializer)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(
        source: D,
    ) -> Result<Option<Arc<InkPaths>>, D::Error> {
        Ok(Option::<Paths>::deserialize(source)?.map(|paths| paths.0))
    }
}

pub(crate) mod shared_line {
    use super::*;

    type Line = Arc<Vec<InkPoint>>;

    pub fn serialize<S: Serializer>(line: &Option<Line>, serializer: S) -> Result<S::Ok, S::Error> {
        if serializer.is_human_readable() {
            line.serialize(serializer)
        } else {
            line.as_ref()
                .map(|line| Paths(Arc::new(vec![line.as_ref().clone()])))
                .serialize(serializer)
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(source: D) -> Result<Option<Line>, D::Error> {
        if source.is_human_readable() {
            return Option::deserialize(source);
        }
        Option::<Paths>::deserialize(source)?
            .map(|Paths(paths)| match &paths[..] {
                [line] => Ok(Arc::new(line.clone())),
                _ => Err(D::Error::custom("damaged ink coordinates")),
            })
            .transpose()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn samples_and_paths_keep_every_bit_and_reject_damage() {
        let samples: Vec<_> = (0..40)
            .map(|i| Sample {
                x: f64::from(i) * 0.1,
                y: if i == 3 { -0.0 } else { 0.0 },
                pressure: 0.5,
                time_ms: u32::MAX - i,
                tilt: (i % 3 == 0).then_some(f64::from(i) / 7.0),
                orientation: Some(f64::from(i) / 8.0),
            })
            .collect();
        for samples in [&samples[..], &samples[..1], &[]] {
            let bytes = pack_samples(samples);
            let copy = unpack_samples(&bytes).unwrap();
            assert_eq!(copy, samples);
            for (a, b) in copy.iter().zip(samples) {
                assert_eq!(a.y.to_bits(), b.y.to_bits());
            }
            for end in 0..bytes.len() {
                assert!(unpack_samples(&bytes[..end]).is_none(), "{end}");
            }
        }
        let point = |x| InkPoint {
            x,
            y: 0.1,
            radius: 1.5,
        };
        for paths in [
            vec![],
            vec![vec![point(1.0), point(0.3)], vec![point(f64::MIN)]],
        ] {
            let bytes = pack_paths(&paths);
            assert_eq!(unpack_paths(&bytes).unwrap(), paths);
            for end in 0..bytes.len() {
                assert!(unpack_paths(&bytes[..end]).is_none(), "{end}");
            }
        }
        assert!(unpack_paths(&[255; 12]).is_none());
    }
}
