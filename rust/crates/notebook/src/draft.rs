//! Small page pictures for the page browser, painted off the UI thread.
//!
//! They stand in while the browser scrolls and until Flutter has painted the
//! full thumbnail, so this trades detail for speed. Pencil grain, fountain nib
//! angles and highlights repeated over solid ink are left to that thumbnail.

use image::imageops::FilterType;
use tiny_skia::{
    Color, FillRule, FilterQuality, LineCap, LineJoin, Paint, PathBuilder, Pixmap, PixmapPaint,
    PixmapRef, Stroke as Line, Transform as View,
};

use crate::{
    edit::{Paper, Transform},
    ink::{Brush, InkPoint, StrokeGeometry},
    media::{self, Bounds, Media},
    pdf::{ink_rgb, page_ink},
    storage::PageCopy,
};

/// Share of the paper that pencil grain covers, on average.
const GRAPHITE: f32 = 0.6;
/// Average width of the slanted nib relative to its long edge.
const NIB: f64 = 0.6;

pub struct Draft {
    pub width: u32,
    pub height: u32,
    /// Opaque RGBA rows.
    pub rgba: Vec<u8>,
}

/// Paint a page with its longest side at `edge` pixels.
pub fn paint(copy: &PageCopy, edge: u32) -> Option<Draft> {
    let page = &copy.page;
    let view = copy.view();
    let scale = f64::from(edge) / page.width.max(page.height);
    let pixels = |side: f64| ((side * scale).round() as u32).max(1);
    let mut canvas = Pixmap::new(pixels(page.width), pixels(page.height))?;
    let to_pixels = View::from_scale(scale as f32, scale as f32);

    let paper = page.background.rgb().unwrap_or(0xff_fefa);
    canvas.fill(color(paper, 1.0));
    paint_paper(
        &mut canvas,
        view.paper,
        [page.width, page.height],
        to_pixels,
    );

    // Keep leading images at the bottom and highlights behind other ink.
    let (journal, auto_rgb) = page_ink(&view, page);
    let is_image = |media: &Option<Media>| matches!(media, Some(Media::Image { .. }));
    let first = journal
        .iter()
        .position(|s| !is_image(&s.media) && s.style.brush != Brush::Highlighter)
        .unwrap_or(journal.len());
    let (base, rest) = journal.split_at(first);
    let marker = |s: &&&crate::ink::Stroke| s.style.brush == Brush::Highlighter;
    let ordered = base
        .iter()
        .chain(rest.iter().filter(marker))
        .chain(rest.iter().filter(|s| !marker(s)));
    for stroke in ordered {
        let rgb = ink_rgb(stroke.style.rgb, auto_rgb);
        match &stroke.media {
            Some(Media::Image { bounds, png, .. }) => {
                let place = placed(view.transform(stroke.id), *bounds, to_pixels);
                paint_image(&mut canvas, png, *bounds, place);
            }
            Some(Media::Text {
                bounds,
                text,
                size,
                format,
                ..
            }) => {
                let outline = media::text_outline(text, *size, bounds.width, *format);
                if let Some(path) = outline_path(&outline) {
                    let place = placed(view.transform(stroke.id), *bounds, to_pixels);
                    let ink = solid(rgb, stroke.style.opacity as f32);
                    canvas.fill_path(&path, &ink, FillRule::Winding, place, None);
                }
            }
            None => paint_ink(&mut canvas, &view.render(stroke), rgb, scale, to_pixels),
        }
    }
    Some(Draft {
        width: canvas.width(),
        height: canvas.height(),
        rgba: canvas.take(),
    })
}

fn color(rgb: u32, opacity: f32) -> Color {
    let [_, r, g, b] = rgb.to_be_bytes();
    let mut color = Color::from_rgba8(r, g, b, 255);
    color.set_alpha(opacity);
    color
}

fn solid(rgb: u32, opacity: f32) -> Paint<'static> {
    let mut paint = Paint {
        anti_alias: true,
        ..Paint::default()
    };
    paint.set_color(color(rgb, opacity));
    paint
}

/// Map a media box, whose content starts at its own corner, to pixels.
fn placed(t: Transform, bounds: Bounds, to_pixels: View) -> View {
    let page = View::from_row(
        t.a as f32,
        t.b as f32,
        -t.b as f32,
        t.a as f32,
        t.tx as f32,
        t.ty as f32,
    );
    to_pixels
        .pre_concat(page)
        .pre_translate(bounds.x as f32, bounds.y as f32)
}

fn paint_paper(canvas: &mut Pixmap, paper: Paper, [width, height]: [f64; 2], view: View) {
    let (width, height) = (width as f32, height as f32);
    let steps = |start: f32, step: f32, end: f32| {
        (0..)
            .map(move |i| start + i as f32 * step)
            .take_while(move |&at| at < end)
    };
    let mut path = PathBuilder::new();
    if paper == Paper::Dots {
        for y in steps(16., 32., height) {
            for x in steps(16., 32., width) {
                path.push_circle(x, y, 1.5);
            }
        }
        if let Some(path) = path.finish() {
            let ink = solid(0x9a_a6c0, 1.);
            canvas.fill_path(&path, &ink, FillRule::Winding, view, None);
        }
        return;
    }
    let spacing = if paper == Paper::DenseGrid { 16. } else { 32. };
    if paper != Paper::Blank {
        for y in steps(0., spacing, height) {
            path.move_to(0., y);
            path.line_to(width, y);
        }
    }
    if matches!(paper, Paper::Grid | Paper::DenseGrid) {
        for x in steps(0., spacing, width) {
            path.move_to(x, 0.);
            path.line_to(x, height);
        }
    }
    if let Some(path) = path.finish() {
        let line = Line {
            width: 0.9,
            ..Line::default()
        };
        canvas.stroke_path(&path, &solid(0xd8_dde9, 1.), &line, view, None);
    }
}

fn paint_image(canvas: &mut Pixmap, png: &[u8], bounds: Bounds, place: View) {
    // A damaged image leaves a gap here. The full thumbnail reports it.
    let Ok(image) = media::decode_png(png) else {
        return;
    };
    let zoom = f64::from(place.sx.hypot(place.ky));
    let fit = |side: f64, limit: u32| ((side * zoom).ceil() as u32).clamp(1, limit);
    let (width, height) = (
        fit(bounds.width, image.width()),
        fit(bounds.height, image.height()),
    );
    let mut pixels = image
        .resize_exact(width, height, FilterType::Triangle)
        .into_rgba8()
        .into_raw();
    for pixel in pixels.as_chunks_mut::<4>().0 {
        let alpha = u16::from(pixel[3]);
        for channel in &mut pixel[..3] {
            *channel = (u16::from(*channel) * alpha / 255) as u8;
        }
    }
    let Some(image) = PixmapRef::from_bytes(&pixels, width, height) else {
        return;
    };
    let place = place.pre_scale(
        bounds.width as f32 / width as f32,
        bounds.height as f32 / height as f32,
    );
    let paint = PixmapPaint {
        quality: FilterQuality::Bilinear,
        ..PixmapPaint::default()
    };
    canvas.draw_pixmap(0, 0, image, &paint, place, None);
}

/// Read the path commands from [`media::text_outline`].
fn outline_path(commands: &[f32]) -> Option<tiny_skia::Path> {
    let mut path = PathBuilder::new();
    let mut rest = commands;
    while let [opcode, tail @ ..] = rest {
        rest = match (*opcode as u8, tail) {
            (0, [x, y, tail @ ..]) => {
                path.move_to(*x, *y);
                tail
            }
            (1, [x, y, tail @ ..]) => {
                path.line_to(*x, *y);
                tail
            }
            (2, [a, b, x, y, tail @ ..]) => {
                path.quad_to(*a, *b, *x, *y);
                tail
            }
            (3, [a, b, c, d, x, y, tail @ ..]) => {
                path.cubic_to(*a, *b, *c, *d, *x, *y);
                tail
            }
            (4, tail) => {
                path.close();
                tail
            }
            _ => return None,
        };
    }
    path.finish()
}

fn paint_ink(canvas: &mut Pixmap, stroke: &StrokeGeometry, rgb: u32, scale: f64, view: View) {
    let opacity = stroke.style.opacity as f32;
    let (opacity, nib) = match stroke.style.brush {
        Brush::Pencil => (opacity * GRAPHITE, 1.),
        Brush::Fountain => (opacity, NIB),
        Brush::Pen | Brush::Highlighter => (opacity, 1.),
    };
    let ink = solid(rgb, opacity);
    // Overlapping runs would darken translucent ink, so give it one width.
    let tolerance = if opacity < 1. {
        f64::INFINITY
    } else {
        0.5 / scale
    };
    let mut dots = PathBuilder::new();
    for points in &stroke.paths {
        let mut rest = points.as_slice();
        while let Some((run, radius)) = next_run(&mut rest, tolerance) {
            let radius = (radius * nib) as f32;
            let Some(path) = polyline(run, 0.75 / scale) else {
                dots.push_circle(run[0].x as f32, run[0].y as f32, radius);
                continue;
            };
            let line = Line {
                width: radius * 2.,
                line_cap: LineCap::Round,
                line_join: LineJoin::Round,
                ..Line::default()
            };
            canvas.stroke_path(&path, &ink, &line, view, None);
        }
    }
    if let Some(path) = dots.finish() {
        canvas.fill_path(&path, &ink, FillRule::Winding, view, None);
    }
}

/// Split off the points whose radius stays within `tolerance`, with their
/// middle radius. The next run starts where this one ends.
fn next_run<'a>(rest: &mut &'a [InkPoint], tolerance: f64) -> Option<(&'a [InkPoint], f64)> {
    let points = *rest;
    let radius = points.first()?.radius;
    let (mut low, mut high) = (radius, radius);
    let mut end = 0;
    while let Some(next) = points.get(end + 1) {
        let range = (low.min(next.radius), high.max(next.radius));
        // Always take one segment, however quickly it widens.
        if end > 0 && range.1 - range.0 > tolerance {
            break;
        }
        (low, high) = range;
        end += 1;
    }
    *rest = if end + 1 == points.len() {
        &[]
    } else {
        &points[end..]
    };
    Some((&points[..=end], (low + high) / 2.))
}

/// Join the points, skipping those too close together to show. A run that
/// never leaves its first point has no line.
fn polyline(points: &[InkPoint], step: f64) -> Option<tiny_skia::Path> {
    let (first, last) = (points.first()?, points.last()?);
    if points.iter().all(|p| p.x == first.x && p.y == first.y) {
        return None;
    }
    let mut path = PathBuilder::with_capacity(points.len() + 1, points.len() + 1);
    path.move_to(first.x as f32, first.y as f32);
    let mut previous = first;
    for point in &points[1..] {
        if (point.x - previous.x).hypot(point.y - previous.y) >= step {
            path.line_to(point.x as f32, point.y as f32);
            previous = point;
        }
    }
    path.line_to(last.x as f32, last.y as f32);
    path.finish()
}
