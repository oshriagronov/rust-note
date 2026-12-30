//! Bounds, normalized images, and shared typography for embedded page elements.

use std::{io::Cursor, sync::LazyLock};

use image::{DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits};
use rustybuzz::{Direction, Face, UnicodeBuffer, ttf_parser::GlyphId};
use serde::{Deserialize, Serialize};
use unicode_bidi::{BidiInfo, Level};
use unicode_linebreak::linebreaks;
use unicode_segmentation::UnicodeSegmentation;

use crate::{document::Page, ink::InkError};

#[derive(Clone, Copy)]
pub(crate) enum ImageValidation {
    Full,
    Preview,
}

pub const MAX_IMAGE_INPUT: usize = 16 * 1024 * 1024;
fn decode_photo(bytes: Vec<u8>) -> Result<DynamicImage, InkError> {
    if bytes.len() > MAX_IMAGE_INPUT {
        return Err(InkError::Image);
    }
    let mut reader = ImageReader::new(Cursor::new(bytes))
        .with_guessed_format()
        .map_err(|_| InkError::Image)?;
    if !matches!(reader.format(), Some(ImageFormat::Png | ImageFormat::Jpeg)) {
        return Err(InkError::Image);
    }
    let mut limits = Limits::default();
    limits.max_image_width = Some(12_000);
    limits.max_image_height = Some(12_000);
    limits.max_alloc = Some(96 * 1024 * 1024);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|_| InkError::Image)?;
    let (width, height) = decoder.dimensions();
    if u64::from(width) * u64::from(height) > 20_000_000 {
        return Err(InkError::Image);
    }
    let orientation = decoder.orientation().map_err(|_| InkError::Image)?;
    let mut image = DynamicImage::from_decoder(decoder).map_err(|_| InkError::Image)?;
    image.apply_orientation(orientation);
    Ok(image)
}

// Leave room for all 256 page records in the 64 KiB manifest.
pub(crate) const MAX_COVER_BYTES: usize = 20 * 1024;

pub(crate) fn cover_jpeg(bytes: Vec<u8>) -> Result<Vec<u8>, InkError> {
    let image = decode_photo(bytes)?;
    for edge in [256, 192, 128] {
        let thumb = image.thumbnail(edge, edge).into_rgb8();
        let mut jpeg = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 84)
            .encode_image(&thumb)
            .map_err(|_| InkError::Image)?;
        if jpeg.len() <= MAX_COVER_BYTES {
            return Ok(jpeg);
        }
    }
    Err(InkError::Image)
}

const MAX_IMAGE_EDGE: u32 = 800;
const DOCUMENT_PAGE_EDGE: f64 = 1024.0;
const MAX_TEXT_BYTES: usize = 4096;
const MAX_TEXT_CHARS: usize = 1024;
const MIN_FONT_SIZE: f64 = 8.0;
pub(crate) const FONT_DATA: &[u8] = include_bytes!("../assets/DejaVuSans.ttf");
pub(crate) static FACE: LazyLock<Face<'static>> =
    LazyLock::new(|| Face::from_slice(FONT_DATA, 0).expect("bundled DejaVu Sans"));

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Bounds {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// An optional user-sized box, in the same local coordinates as the text.
pub struct TextOptions {
    pub format: TextFormat,
    pub frame: Option<Bounds>,
}

impl From<TextFormat> for TextOptions {
    fn from(format: TextFormat) -> Self {
        Self {
            format,
            frame: None,
        }
    }
}

impl Bounds {
    pub fn corners(self) -> [[f64; 2]; 4] {
        let Self {
            x,
            y,
            width,
            height,
        } = self;
        [
            [x, y],
            [x + width, y],
            [x + width, y + height],
            [x, y + height],
        ]
    }
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TextFormat {
    /// 0 follows paragraph direction, 1 left, 2 center, 3 right.
    #[serde(default, skip_serializing_if = "automatic_alignment")]
    pub alignment: u8,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub spacing: u8,
}
fn automatic_alignment(value: &u8) -> bool {
    *value == 0
}

impl Default for TextFormat {
    fn default() -> Self {
        Self {
            alignment: 0,
            bold: false,
            italic: false,
            underline: false,
            spacing: 10,
        }
    }
}
impl TextFormat {
    fn plain(&self) -> bool {
        *self == Self::default()
    }
    fn validate(self) -> Result<(), InkError> {
        if self.alignment <= 3 && matches!(self.spacing, 10 | 12 | 15 | 20) {
            Ok(())
        } else {
            Err(InkError::MediaBounds)
        }
    }
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case", deny_unknown_fields)]
pub enum Media {
    Text {
        bounds: Bounds,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        manual_box: bool,
        text: String,
        size: f64,
        #[serde(default, skip_serializing_if = "TextFormat::plain")]
        format: TextFormat,
    },
    Image {
        bounds: Bounds,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        source_page: bool,
        #[serde(with = "image_bytes")]
        png: Vec<u8>,
    },
}

/// One raster staged by the platform importer, with optional PDF dimensions in points.
pub struct StagedPage {
    pub path: String,
    pub points: Option<[f64; 2]>,
}

impl From<String> for StagedPage {
    fn from(path: String) -> Self {
        Self { path, points: None }
    }
}

impl Media {
    /// Bytes that dominate the size of this element.
    pub(crate) fn byte_len(&self) -> usize {
        match self {
            Self::Text { text, .. } => text.len(),
            Self::Image { png, .. } => png.len(),
        }
    }

    pub(crate) fn is_document_page(&self, page: &Page) -> bool {
        // RN-211 source images fill a page with a 1024-unit long edge.
        // Photos are inserted at up to 320 units. Compare saved bounds before transforms.
        matches!(self, Self::Image { bounds, source_page, .. }
            if bounds.x == 0. && bounds.y == 0.
                && bounds.width == page.width && bounds.height == page.height
                && (*source_page || (bounds.width.max(bounds.height) - DOCUMENT_PAGE_EDGE).abs() < 1e-8))
    }

    pub fn bounds(&self) -> Bounds {
        match self {
            Self::Text { bounds, .. } | Self::Image { bounds, .. } => *bounds,
        }
    }

    pub(crate) fn text(
        page: &Page,
        [x, y]: [f64; 2],
        text: String,
        size: f64,
        TextOptions { format, frame }: TextOptions,
    ) -> Result<Self, InkError> {
        format.validate()?;
        let text = text
            .replace("\r\n", "\n")
            .replace('\r', "\n")
            .replace('\t', "    ");
        validate_text(&text, size)?;
        if !x.is_finite() || !y.is_finite() {
            return Err(InkError::MediaBounds);
        }
        if let Some(frame) = frame {
            if !frame.width.is_finite()
                || !frame.height.is_finite()
                || frame.width <= 0.
                || frame.height <= 0.
            {
                return Err(InkError::MediaBounds);
            }
            let layout = layout_text(&text, size, frame.width, format);
            let bounds = place(
                page,
                [frame.x, frame.y],
                frame.width,
                frame.height.max(layout.height),
            )?;
            return Ok(Self::Text {
                bounds,
                manual_box: true,
                text,
                size,
                format,
            });
        }
        let width = page
            .width
            .min((page.width - x).max((size * 6.0).min(320.0)))
            .min(420.0);
        let measured = layout_text(&text, size, width, format);
        let width = if format.alignment == 0 {
            width.min(measured.width.ceil() + 2.0)
        } else {
            width
        };
        let bounds = place(page, [x, y], width, measured.height)?;
        Ok(Self::Text {
            bounds,
            manual_box: false,
            text,
            size,
            format,
        })
    }

    pub(crate) fn image(page: &Page, [x, y]: [f64; 2], bytes: Vec<u8>) -> Result<Self, InkError> {
        let mut image = decode_photo(bytes)?;
        if image.width().max(image.height()) > MAX_IMAGE_EDGE {
            image = image.resize(
                MAX_IMAGE_EDGE,
                MAX_IMAGE_EDGE,
                image::imageops::FilterType::Triangle,
            );
        }
        let (width, height) = (f64::from(image.width()), f64::from(image.height()));
        let scale = (page.width.min(320.0) / width)
            .min(page.height.min(320.0) / height)
            .min(1.0);
        let (width, height) = (width * scale, height * scale);
        let bounds = place(page, [x - width / 2.0, y - height / 2.0], width, height)?;
        let image = if image.color().has_alpha() {
            DynamicImage::ImageRgba8(image.into_rgba8())
        } else {
            DynamicImage::ImageRgb8(image.into_rgb8())
        };
        let mut png = Cursor::new(Vec::new());
        image
            .write_to(&mut png, ImageFormat::Png)
            .map_err(|_| InkError::Image)?;
        Ok(Self::Image {
            source_page: false,
            bounds,
            png: png.into_inner(),
        })
    }

    pub(crate) fn document_page(
        bytes: Vec<u8>,
        points: Option<[f64; 2]>,
    ) -> Result<Self, InkError> {
        // Renderers already supply page-sized PNGs. Read only their geometry
        // here. validate_next_stroke fully decodes the PNG before publication.
        let (width, height) = ImageReader::with_format(Cursor::new(&bytes), ImageFormat::Png)
            .into_dimensions()
            .map_err(|_| InkError::Image)?;
        let scale = DOCUMENT_PAGE_EDGE / f64::from(width.max(height));
        let [width, height] =
            points.unwrap_or([f64::from(width) * scale, f64::from(height) * scale]);
        if ![width, height]
            .into_iter()
            .all(|v| (1.0..=crate::document::MAX_PAGE_DIMENSION).contains(&v))
        {
            return Err(InkError::MediaBounds);
        }
        let bounds = Bounds {
            x: 0.,
            y: 0.,
            width,
            height,
        };
        // Leave room for Base64 expansion and metadata in the 4 MiB journal record.
        const MAX_PAGE_PNG: usize = 3_000_000;
        if bytes.len() <= MAX_PAGE_PNG {
            return Ok(Self::Image {
                bounds,
                source_page: points.is_some(),
                png: bytes,
            });
        }
        let mut image = decode_png(&bytes)?.into_rgb8();
        loop {
            let mut png = Cursor::new(Vec::new());
            image
                .write_to(&mut png, ImageFormat::Png)
                .map_err(|_| InkError::Image)?;
            if png.get_ref().len() <= MAX_PAGE_PNG {
                return Ok(Self::Image {
                    source_page: points.is_some(),
                    bounds,
                    png: png.into_inner(),
                });
            }
            image = image::imageops::resize(
                &image,
                (image.width() * 3 / 4).max(1),
                (image.height() * 3 / 4).max(1),
                image::imageops::FilterType::Lanczos3,
            );
        }
    }

    pub(crate) fn validate(&self, page: &Page, images: ImageValidation) -> Result<(), InkError> {
        let bounds = self.bounds();
        if bounds.width <= 0.0
            || bounds.height <= 0.0
            || bounds.corners().iter().any(|&[x, y]| {
                !(0.0..=page.width).contains(&x) || !(0.0..=page.height).contains(&y)
            })
        {
            return Err(InkError::MediaBounds);
        }
        match self {
            Self::Text {
                text, size, format, ..
            } => {
                format.validate()?;
                validate_text(text, *size)?;
                let layout = layout_text(text, *size, bounds.width, *format);
                if layout.height > bounds.height + 1e-6 || layout.width > bounds.width + 1e-6 {
                    return Err(InkError::MediaBounds);
                }
            }
            Self::Image { png, .. } => match images {
                ImageValidation::Full => {
                    decode_png(png)?;
                }
                ImageValidation::Preview => {
                    png_reader(png)
                        .into_decoder()
                        .map_err(|_| InkError::Image)?;
                }
            },
        }
        Ok(())
    }
}

fn place(page: &Page, [x, y]: [f64; 2], width: f64, height: f64) -> Result<Bounds, InkError> {
    if !x.is_finite() || !y.is_finite() || width > page.width || height > page.height {
        return Err(InkError::MediaBounds);
    }
    Ok(Bounds {
        x: x.clamp(0.0, page.width - width),
        y: y.clamp(0.0, page.height - height),
        width,
        height,
    })
}

fn validate_text(text: &str, size: f64) -> Result<(), InkError> {
    if !(MIN_FONT_SIZE..=72.0).contains(&size)
        || text.len() > MAX_TEXT_BYTES
        || text.chars().count() > MAX_TEXT_CHARS
        || text.trim().is_empty()
        || text.chars().any(|c| c.is_control() && c != '\n')
    {
        return Err(InkError::Text);
    }
    Ok(())
}

pub(crate) fn decode_png(png: &[u8]) -> Result<DynamicImage, InkError> {
    png_reader(png).decode().map_err(|_| InkError::Image)
}

fn png_reader(png: &[u8]) -> ImageReader<Cursor<&[u8]>> {
    let mut reader = ImageReader::with_format(Cursor::new(png), ImageFormat::Png);
    let mut limits = Limits::default();
    limits.max_image_width = Some(1920);
    limits.max_image_height = Some(1920);
    limits.max_alloc = Some(24 * 1024 * 1024);
    reader.limits(limits);
    reader
}

pub(crate) struct Glyph<'a> {
    pub id: GlyphId,
    pub x: f64,
    pub y: f64,
    pub source: &'a str,
}

pub(crate) struct TextLine<'a> {
    pub left: f64,
    pub baseline: f64,
    pub width: f64,
    pub glyphs: Vec<Glyph<'a>>,
}

pub(crate) struct TextLayout<'a> {
    pub lines: Vec<TextLine<'a>>,
    pub width: f64,
    pub height: f64,
}

pub(crate) fn layout_text(text: &str, size: f64, width: f64, format: TextFormat) -> TextLayout<'_> {
    let scale = size / f64::from(FACE.units_per_em());
    let ascent = f64::from(FACE.ascender()) * scale;
    let line_height =
        (f64::from(FACE.height()) * scale).max(size * 1.2) * f64::from(format.spacing) / 10.;
    let mut lines = Vec::new();
    let mut widest = 0.0_f64;
    for paragraph in text.split('\n') {
        let bidi = BidiInfo::new(paragraph, None);
        let base = bidi.paragraphs.first().map_or(Level::ltr(), |p| p.level);
        let mut start = 0;
        let mut end = 0;
        for (next, _) in linebreaks(paragraph) {
            let (_, measured) = shape_line(paragraph[start..next].trim_end(), base, scale);
            if measured <= width {
                end = next;
                continue;
            }
            if end > start {
                push_line(
                    paragraph[start..end].trim_end(),
                    base,
                    scale,
                    width,
                    ascent,
                    line_height,
                    &mut lines,
                    &mut widest,
                );
                start = end;
            }
            // Break a long word at grapheme boundaries so combining marks stay attached.
            let word_start = start;
            let mut previous = start;
            for (index, _) in paragraph[word_start..next].grapheme_indices(true) {
                let boundary = word_start + index;
                if previous > start
                    && shape_line(paragraph[start..boundary].trim_end(), base, scale).1 > width
                {
                    push_line(
                        paragraph[start..previous].trim_end(),
                        base,
                        scale,
                        width,
                        ascent,
                        line_height,
                        &mut lines,
                        &mut widest,
                    );
                    start = previous;
                }
                previous = boundary;
            }
            if previous > start
                && shape_line(paragraph[start..next].trim_end(), base, scale).1 > width
            {
                push_line(
                    paragraph[start..previous].trim_end(),
                    base,
                    scale,
                    width,
                    ascent,
                    line_height,
                    &mut lines,
                    &mut widest,
                );
                start = previous;
            }
            end = next;
        }
        push_line(
            paragraph[start..].trim_end(),
            base,
            scale,
            width,
            ascent,
            line_height,
            &mut lines,
            &mut widest,
        );
    }
    if format.alignment != 0 {
        for line in &mut lines {
            let remaining = (width - line.width).max(0.);
            let left = match format.alignment {
                2 => remaining / 2.,
                3 => remaining,
                _ => 0.,
            };
            for glyph in &mut line.glyphs {
                glyph.x += left - line.left;
            }
            line.left = left;
        }
    }
    TextLayout {
        width: widest,
        height: line_height * lines.len() as f64,
        lines,
    }
}

#[expect(
    clippy::too_many_arguments,
    reason = "line layout shares font metrics and output"
)]
fn push_line<'a>(
    text: &'a str,
    base: Level,
    scale: f64,
    width: f64,
    ascent: f64,
    line_height: f64,
    lines: &mut Vec<TextLine<'a>>,
    widest: &mut f64,
) {
    let (mut glyphs, measured) = shape_line(text, base, scale);
    let left = if base.is_rtl() {
        (width - measured).max(0.0)
    } else {
        0.0
    };
    let baseline = ascent + lines.len() as f64 * line_height;
    for glyph in &mut glyphs {
        glyph.x += left;
        glyph.y += baseline;
    }
    *widest = widest.max(measured);
    lines.push(TextLine {
        glyphs,
        left,
        baseline,
        width: measured,
    });
}

#[test]
fn text_alignment_preserves_legacy_direction_and_aligns_mixed_lines() {
    let old: TextFormat =
        serde_json::from_str(r#"{"bold":true,"italic":false,"underline":false,"spacing":10}"#)
            .unwrap();
    assert_eq!(old.alignment, 0);
    assert!(!serde_json::to_string(&old).unwrap().contains("alignment"));
    let text = "English שלום\nשלום 123";
    let automatic = layout_text(text, 20., 400., old);
    assert_eq!(automatic.lines[0].left, 0.);
    assert!(automatic.lines[1].left > 0.);
    for (alignment, fraction) in [(1, 0.), (2, 0.5), (3, 1.)] {
        let layout = layout_text(text, 20., 400., TextFormat { alignment, ..old });
        for (line, original) in layout.lines.iter().zip(&automatic.lines) {
            assert_eq!(line.left, (400. - line.width) * fraction);
            assert!(
                (line.glyphs[0].x - line.left - original.glyphs[0].x + original.left).abs() < 1e-6
            );
        }
    }
    assert!(
        TextFormat {
            alignment: 4,
            ..old
        }
        .validate()
        .is_err()
    );
}

fn shape_line(text: &str, base: Level, scale: f64) -> (Vec<Glyph<'_>>, f64) {
    let bidi = BidiInfo::new(text, Some(base));
    let Some(para) = bidi.paragraphs.first() else {
        return (Vec::new(), 0.0);
    };
    let (levels, runs) = bidi.visual_runs(para, para.range.clone());
    let mut glyphs = Vec::new();
    let mut x = 0.0;
    for run in runs {
        let mut buffer = UnicodeBuffer::new();
        let rtl = levels[run.start].is_rtl();
        let run_text = &text[run];
        buffer.push_str(run_text);
        buffer.set_direction(if rtl {
            Direction::RightToLeft
        } else {
            Direction::LeftToRight
        });
        buffer.guess_segment_properties();
        let shaped = rustybuzz::shape(&FACE, &[], buffer);
        let infos = shaped.glyph_infos();
        let mut stops = infos.iter().map(|g| g.cluster as usize).collect::<Vec<_>>();
        stops.push(run_text.len());
        stops.sort_unstable();
        stops.dedup();
        let mut previous = None;
        for (info, position) in infos.iter().zip(shaped.glyph_positions()) {
            let start = info.cluster as usize;
            let source = if previous == Some(start) {
                ""
            } else {
                &run_text[start..stops[stops.partition_point(|&i| i <= start)]]
            };
            previous = Some(start);
            glyphs.push(Glyph {
                id: GlyphId(info.glyph_id as u16),
                x: x + f64::from(position.x_offset) * scale,
                y: -f64::from(position.y_offset) * scale,
                source,
            });
            x += f64::from(position.x_advance) * scale;
        }
    }
    (glyphs, x)
}

mod image_bytes {
    use base64::{Engine, engine::general_purpose::STANDARD};
    use serde::{Deserialize, Deserializer, Serializer, de::Error};

    pub fn serialize<S: Serializer>(bytes: &[u8], serializer: S) -> Result<S::Ok, S::Error> {
        if serializer.is_human_readable() {
            serializer.serialize_str(&STANDARD.encode(bytes))
        } else {
            serializer.serialize_bytes(bytes)
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Vec<u8>, D::Error> {
        if !deserializer.is_human_readable() {
            return Ok(crate::packed::Bytes::deserialize(deserializer)?.0);
        }
        let value = <&str>::deserialize(deserializer)?;
        STANDARD.decode(value).map_err(D::Error::custom)
    }
}

/// Path commands in local text-box units. The opcodes are move, line, quadratic,
/// cubic, and close, followed by the corresponding coordinate pairs.
pub fn text_outline(text: &str, size: f64, width: f64, format: TextFormat) -> Vec<f32> {
    let scale = (size / f64::from(FACE.units_per_em())) as f32;
    let mut outline = TextOutline {
        commands: Vec::new(),
        x: 0.0,
        y: 0.0,
        scale,
        slant: if format.italic { 0.18 } else { 0. },
    };
    for line in layout_text(text, size, width, format).lines {
        if format.underline {
            let left = line.left as f32;
            let right = (line.left + line.width) as f32;
            let top = (line.baseline + size * 0.1) as f32;
            let bottom = top + size as f32 * 0.05;
            outline.commands.extend([
                0., left, top, 1., right, top, 1., right, bottom, 1., left, bottom, 4.,
            ]);
        }
        for glyph in line.glyphs {
            outline.x = glyph.x as f32;
            outline.y = glyph.y as f32;
            FACE.outline_glyph(glyph.id, &mut outline);
            if format.bold {
                outline.x += size as f32 * 0.035;
                FACE.outline_glyph(glyph.id, &mut outline);
            }
        }
    }
    outline.commands
}

struct TextOutline {
    commands: Vec<f32>,
    x: f32,
    y: f32,
    scale: f32,
    slant: f32,
}

impl TextOutline {
    fn command(&mut self, opcode: f32, points: &[[f32; 2]]) {
        self.commands.push(opcode);
        for &[x, y] in points {
            self.commands.extend([
                self.x + (x + y * self.slant) * self.scale,
                self.y - y * self.scale,
            ]);
        }
    }
}

impl rustybuzz::ttf_parser::OutlineBuilder for TextOutline {
    fn move_to(&mut self, x: f32, y: f32) {
        self.command(0.0, &[[x, y]]);
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.command(1.0, &[[x, y]]);
    }
    fn quad_to(&mut self, x1: f32, y1: f32, x: f32, y: f32) {
        self.command(2.0, &[[x1, y1], [x, y]]);
    }
    fn curve_to(&mut self, x1: f32, y1: f32, x2: f32, y2: f32, x: f32, y: f32) {
        self.command(3.0, &[[x1, y1], [x2, y2], [x, y]]);
    }
    fn close(&mut self) {
        self.command(4.0, &[]);
    }
}

/// Encode a page already composited onto opaque paper by the editor.
pub fn encode_page_jpeg(width: u32, height: u32, mut rgba: Vec<u8>) -> image::ImageResult<Vec<u8>> {
    if !(1..=3072).contains(&width)
        || !(1..=3072).contains(&height)
        || rgba.len() != (width * height * 4) as usize
    {
        return Err(image::ImageError::Parameter(
            image::error::ParameterError::from_kind(
                image::error::ParameterErrorKind::DimensionMismatch,
            ),
        ));
    }
    // Reuse the input allocation for RGB rather than copying a second frame.
    for i in 0..rgba.len() / 4 {
        rgba.copy_within(i * 4..i * 4 + 3, i * 3);
    }
    rgba.truncate((width * height * 3) as usize);
    let mut output = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut output, 92).encode(
        &rgba,
        width,
        height,
        image::ExtendedColorType::Rgb8,
    )?;
    Ok(output)
}
