//! Render legacy PowerPoint pictures once per media part, before slide layout.
use rustybuzz::ttf_parser::{Face, OutlineBuilder};
use threers_metafile::{Op, Seg};
use tiny_skia::{FillRule, Paint, PathBuilder, Pixmap, Stroke, Transform};

fn word(b: &[u8], at: usize) -> Option<usize> {
    Some(u16::from_le_bytes(b.get(at..at + 2)?.try_into().ok()?) as usize)
}
fn dword(b: &[u8], at: usize) -> Option<usize> {
    Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?) as usize)
}

// Bound the allocations driven by counts and embedded bitmap headers before
// handing the records to the reader, which tolerates truncated input.
fn bitmap(info: &[u8], budget: &mut usize) -> Option<()> {
    if dword(info, 0)? < 40
        || dword(info, 32)? > 256
        || !matches!(word(info, 14)?, 1 | 4 | 8 | 16 | 24 | 32)
    {
        return None;
    }
    let height = (dword(info, 8)? as i32).unsigned_abs() as usize;
    *budget = budget.checked_sub(dword(info, 4)?.checked_mul(height)?)?;
    Some(())
}

fn prepare(bytes: &mut [u8]) -> Option<()> {
    if bytes.len() > 64 * 1024 * 1024 || !threers_metafile::is_metafile(bytes) {
        return None;
    }
    let emf = dword(bytes, 0)? == 1 && dword(bytes, 40)? == 0x464d4520;
    let mut at = if emf {
        0
    } else {
        let start = if dword(bytes, 0)? == 0x9ac6cdd7 {
            22
        } else {
            0
        };
        if word(bytes, start + 2)? != 9 {
            return None;
        }
        start + 18
    };
    let mut extent = None;
    let mut depth = 0usize;
    // Office may include a second representation of the entire drawing in
    // escape/comment records. Charge only records the renderer interprets.
    let mut drawing_bytes = 8 * 1024 * 1024usize;
    let mut pixels = 4_000_000;
    for _ in 0..100_000 {
        let tail = bytes.get_mut(at..)?;
        let size = dword(tail, if emf { 4 } else { 0 })?.checked_mul(if emf { 1 } else { 2 })?;
        let r = tail.get_mut(..size)?;
        if emf {
            if size < 8 {
                return None;
            }
            let kind = dword(r, 0)?;
            if kind != 70 {
                // EMR_GDICOMMENT
                drawing_bytes = drawing_bytes.checked_sub(size)?;
            }
            match kind {
                14 => return Some(()),
                2..=6 | 85..=89 => {
                    r.get(28 + dword(r, 24)? * if kind < 85 { 8 } else { 4 }..)?;
                }
                7 | 8 | 90 | 91 => {
                    r.get(
                        32 + 4 * dword(r, 24)? + dword(r, 28)? * if kind < 90 { 8 } else { 4 }..,
                    )?;
                }
                76 | 77 | 80 | 81 | 114 => {
                    let offset = if matches!(kind, 80 | 81) { 48 } else { 84 };
                    if dword(r, offset + 4)? != 0 {
                        let info = r.get(dword(r, offset)?..)?;
                        bitmap(info, &mut pixels)?;
                        // Opaque AlphaBlend has the same bitmap layout and
                        // destination as StretchBlt. Preserve its drawing order.
                        if kind == 114 {
                            let start = dword(r, 92)?;
                            let data = r.get(start..start.checked_add(dword(r, 96)?)?)?;
                            if word(info, 14)? != 32
                                || r[42] != 255
                                || data.as_chunks::<4>().0.iter().any(|p| p[3] != 255)
                            {
                                return None;
                            }
                            r[..4].copy_from_slice(&77u32.to_le_bytes());
                        }
                    }
                }
                _ => {}
            }
        } else {
            let p = r.get(6..)?;
            let kind = word(r, 4)?;
            if kind != 0x626 {
                // META_ESCAPE
                drawing_bytes = drawing_bytes.checked_sub(size)?;
            }
            match kind {
                0 => return Some(()),
                0x1e => depth += 1,
                0x127 => depth = depth.saturating_sub(1),
                0x20c => {
                    // Nested WMF snippets can move the origin and set a
                    // smaller logical window without changing the viewport.
                    // The reader otherwise expands it to the full picture.
                    if depth == 0 {
                        extent = Some(<[u8; 4]>::try_from(p.get(..4)?).ok()?);
                    } else if let Some(outer) = extent {
                        r.get_mut(6..10)?.copy_from_slice(&outer);
                    }
                }
                0x324 | 0x325 => {
                    p.get(2 + 4 * word(p, 0)?..)?;
                }
                0x538 => {
                    let end = 2 + 2 * word(p, 0)?;
                    let count = p
                        .get(2..end)?
                        .as_chunks::<2>()
                        .0
                        .iter()
                        .map(|v| u16::from_le_bytes([v[0], v[1]]) as usize)
                        .sum::<usize>();
                    p.get(end + count * 4..)?;
                }
                0xf43 => bitmap(p.get(22..)?, &mut pixels)?,
                0xb41 => bitmap(p.get(20..)?, &mut pixels)?,
                0x940 if p.len() > 18 => bitmap(p.get(16..)?, &mut pixels)?,
                _ => {}
            }
        }
        at += size;
    }
    None
}

// Old Equation Editor files put several unrelated glyphs into one text
// record and locate them with MoveTo and explicit character advances.
// Expand these into positioned runs since the reader only uses total advance.
fn positioned_text(bytes: &[u8]) -> Option<Vec<u8>> {
    let start = if dword(bytes, 0)? == 0x9ac6cdd7 {
        40
    } else {
        18
    };
    let mut output = bytes.get(..start)?.to_vec();
    let mut at = start;
    let mut update = false;
    let mut position = None;
    loop {
        let size = dword(bytes, at)?.checked_mul(2)?;
        let record = bytes.get(at..at + size)?;
        let kind = word(record, 4)?;
        let p = record.get(6..)?;
        match kind {
            0 => {
                output.extend_from_slice(record);
                return Some(output);
            }
            // Do not duplicate skipped compatibility payloads in the text pass.
            0x626 => {
                at += size;
                continue;
            }
            0x12e => update = word(p, 0)? & 1 != 0,
            0x214 => position = Some((word(p, 2)? as i16, word(p, 0)? as i16)),
            0xa32 if update && word(p, 6)? == 0 => {
                let n = word(p, 4)?;
                let advances = 8 + n.next_multiple_of(2);
                if let Some((mut x, y)) = position
                    && p.len() >= advances + 2 * n
                {
                    for (index, ch) in p.get(8..8 + n)?.iter().enumerate() {
                        if output.len() > 16 * 1024 * 1024 {
                            return None;
                        }
                        for value in [
                            8u16,
                            0,
                            kind as u16,
                            y as u16,
                            x as u16,
                            1,
                            0,
                            u16::from(*ch),
                        ] {
                            output.extend_from_slice(&value.to_le_bytes());
                        }
                        x = x.wrapping_add(word(p, advances + 2 * index)? as i16);
                    }
                    position = Some((x, y));
                    at += size;
                    continue;
                }
            }
            _ => {}
        }
        output.extend_from_slice(record);
        at += size;
    }
}

struct Glyph(PathBuilder);
impl OutlineBuilder for Glyph {
    fn move_to(&mut self, x: f32, y: f32) {
        self.0.move_to(x, y)
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.0.line_to(x, y)
    }
    fn quad_to(&mut self, x: f32, y: f32, a: f32, b: f32) {
        self.0.quad_to(x, y, a, b)
    }
    fn curve_to(&mut self, x: f32, y: f32, a: f32, b: f32, c: f32, d: f32) {
        self.0.cubic_to(x, y, a, b, c, d)
    }
    fn close(&mut self) {
        self.0.close()
    }
}

fn paint([r, g, b, a]: [u8; 4]) -> Paint<'static> {
    let mut p = Paint::default();
    p.set_color_rgba8(r, g, b, a);
    p
}

pub fn render(mut bytes: Vec<u8>) -> Option<Vec<u8>> {
    prepare(&mut bytes)?;
    if dword(&bytes, 0)? != 1 {
        bytes = positioned_text(&bytes)?;
    }
    let drawing = threers_metafile::read(&bytes).ok()?;
    let (w, h) = (drawing.width, drawing.height);
    if !(w > 0. && h > 0.) || drawing.ops.is_empty() {
        return None;
    }
    let scale = (w.max(h) * 4.).clamp(384., 1920.) / w.max(h);
    let mut canvas = Pixmap::new((w * scale).ceil() as u32, (h * scale).ceil() as u32)?;
    let view = Transform::from_scale(scale, scale);
    let font = Face::parse(crate::media::FONT_DATA, 0).ok()?;
    for op in drawing.ops {
        match op {
            Op::Path {
                segs,
                fill,
                stroke,
                even_odd,
            } => {
                let mut path = PathBuilder::new();
                for seg in segs {
                    match seg {
                        Seg::Move(x, y) => path.move_to(x, y),
                        Seg::Line(x, y) => path.line_to(x, y),
                        Seg::Cubic(a, b, c, d, x, y) => path.cubic_to(a, b, c, d, x, y),
                        Seg::Close => path.close(),
                    }
                }
                let Some(path) = path.finish() else { continue };
                if let Some(c) = fill {
                    canvas.fill_path(
                        &path,
                        &paint(c),
                        if even_odd {
                            FillRule::EvenOdd
                        } else {
                            FillRule::Winding
                        },
                        view,
                        None,
                    );
                }
                if let Some((c, width)) = stroke {
                    canvas.stroke_path(
                        &path,
                        &paint(c),
                        &Stroke {
                            width: width.max(1. / scale),
                            ..Default::default()
                        },
                        view,
                        None,
                    );
                }
            }
            Op::Text {
                x,
                y,
                text,
                size,
                color,
                bold,
                italic,
                angle,
                stretch,
                family,
            } => {
                let em = size / f32::from(font.units_per_em());
                // Legacy equation editors position subscripts individually.
                // Match the narrower advances of their serif and Symbol fonts.
                let stretch = stretch
                    * if family.eq_ignore_ascii_case("Times New Roman") {
                        0.8
                    } else if threers_metafile::symbol::is_symbol(&family) {
                        0.88
                    } else {
                        1.
                    };
                let base =
                    view.pre_translate(x, y)
                        .pre_rotate(-angle)
                        .pre_concat(Transform::from_row(
                            em * stretch,
                            0.,
                            if italic { em * stretch * 0.18 } else { 0. },
                            -em,
                            0.,
                            0.,
                        ));
                let mut cursor = 0.;
                for ch in text.chars().filter(|c| !c.is_control()) {
                    let id = font.glyph_index(ch)?;
                    let mut glyph = Glyph(PathBuilder::new());
                    font.outline_glyph(id, &mut glyph);
                    if let Some(path) = glyph.0.finish() {
                        let matrix = base.pre_translate(cursor, 0.);
                        canvas.fill_path(&path, &paint(color), FillRule::Winding, matrix, None);
                        if bold {
                            canvas.stroke_path(
                                &path,
                                &paint(color),
                                &Stroke {
                                    width: 45.,
                                    ..Default::default()
                                },
                                matrix,
                                None,
                            );
                        }
                    }
                    cursor += f32::from(font.glyph_hor_advance(id)?);
                }
            }
            Op::Image {
                x,
                y,
                w,
                h,
                width,
                height,
                rgba,
            } => {
                let image = Pixmap::from_vec(rgba, tiny_skia::IntSize::from_wh(width, height)?)?;
                let matrix = view
                    .pre_translate(x, y)
                    .pre_scale(w / width as f32, h / height as f32);
                canvas.draw_pixmap(0, 0, image.as_ref(), &Default::default(), matrix, None);
            }
        }
    }
    if !canvas.pixels().iter().any(|p| p.alpha() != 0) {
        return None;
    }
    canvas.encode_png().ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use threers_metafile::tests_support::{sample_emf, sample_wmf};

    #[test]
    fn metafile_duplicate_payloads_do_not_count_as_drawing_commands() {
        let original = sample_wmf();
        let mut large = original[..40].to_vec();
        // Office splits compatibility data over many META_ESCAPE records.
        let mut record = vec![0u8; 8192];
        record[..4].copy_from_slice(&4096u32.to_le_bytes());
        record[4..6].copy_from_slice(&0x626u16.to_le_bytes());
        for _ in 0..1024 {
            large.extend_from_slice(&record);
        }
        large.extend_from_slice(&original[40..]);
        let expected = render(original).unwrap();
        assert_eq!(render(large.clone()).unwrap(), expected);

        // Charging the same bytes as active records must still hit the limit.
        for i in 0..1024 {
            let offset = 40 + i * record.len() + 4;
            large[offset..offset + 2].copy_from_slice(&0x214u16.to_le_bytes());
        }
        assert!(prepare(&mut large).is_none());
    }

    #[test]
    fn metafile_preserves_equation_character_positions() {
        let mut data = sample_wmf()[..40].to_vec();
        // TA_UPDATECP, MoveTo(150,300), ExtTextOut("xy", dx=[210,60]), EOF.
        for value in [
            4u16, 0, 0x12e, 25, 5, 0, 0x214, 300, 150, 10, 0, 0xa32, 0, 0, 2, 0, 0x7978, 210, 60,
            3, 0, 0,
        ] {
            data.extend_from_slice(&value.to_le_bytes());
        }
        prepare(&mut data).unwrap();
        let expanded = positioned_text(&data).unwrap();
        for (offset, x, letter) in [(58, 150, b'x'), (74, 360, b'y')] {
            assert_eq!(word(&expanded, offset + 6), Some(300));
            assert_eq!(word(&expanded, offset + 8), Some(x));
            assert_eq!(expanded[offset + 14], letter);
        }
    }

    #[test]
    fn metafile_pictures_keep_aspect_color_and_transparency() {
        for (bytes, h, channel) in [(sample_wmf(), 192, 1), (sample_emf(), 384, 0)] {
            let image = crate::media::decode_png(&render(bytes).unwrap())
                .unwrap()
                .into_rgba8();
            assert_eq!(image.dimensions(), (384, h));
            assert_eq!(image.get_pixel(0, 0)[3], 0);
            assert_eq!(image.get_pixel(112, 78)[channel], 255);
        }
    }

    #[test]
    fn metafile_rejects_truncation_and_invalid_point_counts() {
        for mut bytes in [sample_wmf(), sample_emf()] {
            bytes.pop();
            assert!(render(bytes).is_none());
        }
        let mut bytes = sample_emf();
        bytes[88..92].copy_from_slice(&85u32.to_le_bytes());
        assert!(render(bytes).is_none());
    }
}
