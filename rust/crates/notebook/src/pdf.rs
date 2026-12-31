//! Vector PDF export of the committed notebook, using page units as PDF points.

use std::{
    collections::{BTreeMap, BTreeSet},
    io::{self, BufWriter, Write},
    panic::resume_unwind,
    sync::atomic::{AtomicUsize, Ordering},
    thread,
};

use flate2::{Compression, write::ZlibEncoder};

use crate::{
    document::Page,
    edit::{Paper, Transform},
    ink::{Brush, InkPoint, Stroke, StrokeGeometry},
    media::{self, Bounds, FACE, FONT_DATA, Media},
    storage::{PageView, Store, StoreError},
};

const MAX_EXPORT_BYTES: usize = 512 * 1024 * 1024;
/// Pages painted before their output joins the file and is released.
const PAGE_BATCH: usize = 16;
const CIRCLE_CONTROL: f64 = 0.552_284_749_830_793_6;

fn auto_ink_rgb(paper: u32) -> u32 {
    let linear = |byte: u8| {
        let v = f64::from(byte) / 255.;
        if v <= 0.04045 {
            v / 12.92
        } else {
            ((v + 0.055) / 1.055).powf(2.4)
        }
    };
    let [_, r, g, b] = paper.to_be_bytes();
    let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
    if (luminance + 0.05).powi(2) < 0.0525 {
        0xffffff
    } else {
        0
    }
}

#[test]
fn auto_ink_contrast() {
    assert_eq!(auto_ink_rgb(0x757575), 0xffffff);
    assert_eq!(auto_ink_rgb(0x767676), 0);
    assert_eq!(auto_ink_rgb(0x0000ff), 0xffffff);
    assert_eq!(auto_ink_rgb(0xffff00), 0);
}

pub fn export(store: &Store, page_id: Option<u32>) -> Result<Vec<u8>, StoreError> {
    export_pages(store, page_id.as_slice())
}

pub fn export_pages(store: &Store, ids: &[u32]) -> Result<Vec<u8>, StoreError> {
    let manifest = store.notebook().manifest();
    let pages: Vec<_> = manifest
        .pages
        .iter()
        .filter(|page| ids.is_empty() || ids.contains(&page.id))
        .collect();
    if pages.is_empty() || (!ids.is_empty() && pages.len() != ids.len()) {
        return Err(StoreError::PageNotFound);
    }

    let mut pdf = Pdf::new();
    let catalog = pdf.reserve();
    let tree = pdf.reserve();
    let info = pdf.reserve();
    pdf.object(catalog, format!("<</Type /Catalog /Pages {tree} 0 R>>"));
    let mut title = String::from("FEFF");
    for unit in manifest.title.encode_utf16() {
        use std::fmt::Write as _;
        write!(title, "{unit:04X}").unwrap();
    }
    pdf.object(info, format!("<</Title <{title}> /Creator (Rust Note)>>"));

    // Font character codes are shared between pages, so lay out text in page
    // order before painting the pages in parallel.
    let mut font = PdfFont::default();
    let mut jobs = Vec::with_capacity(pages.len());
    for page in pages {
        let mut texts = BTreeMap::new();
        // Loading a page only to find no text would read a long notebook twice.
        if !store.has_text(page.id)? {
            jobs.push((page, texts));
            continue;
        }
        let view = store.page(page.id)?;
        let (strokes, auto_rgb) = page_ink(&view, page);
        for stroke in strokes {
            if let Some(Media::Text {
                bounds,
                text,
                size,
                format,
                ..
            }) = &stroke.media
            {
                let mut content = Vec::new();
                font.write_text(
                    &mut content,
                    view.transform(stroke.id),
                    *bounds,
                    text,
                    (*size, *format),
                    ink_rgb(stroke.style.rgb, auto_rgb),
                )?;
                texts.insert(stroke.id, content);
            }
        }
        jobs.push((page, texts));
    }
    if jobs.iter().any(|(_, texts)| !texts.is_empty()) {
        font.object = Some(pdf.reserve());
    }

    let mut children = Vec::new();
    let mut grain_masks = None;
    let mut opacity_objects = BTreeMap::new();
    let mut painted = Vec::new();
    let mut batches = jobs.chunks(PAGE_BATCH);
    while let Some(painted) = next_page(store, &mut painted, &mut batches)? {
        let mut images = Vec::new();
        for (index, image) in painted.images.iter().enumerate() {
            images.push(format!("/I{index} {} 0 R", image.write(&mut pdf)));
        }
        let mut states = Vec::new();
        for (index, opacity) in painted.opacities.iter().enumerate() {
            let id = *opacity_objects.entry(opacity.to_bits()).or_insert_with(|| {
                let id = pdf.reserve();
                pdf.object(
                    id,
                    format!("<</Type /ExtGState /ca {opacity:.6} /CA {opacity:.6}>>"),
                );
                id
            });
            states.push(format!("/A{index} {id} 0 R"));
        }
        let mut patterns = Vec::new();
        for &rgb in &painted.pencils {
            let masks = match grain_masks {
                Some(masks) => masks,
                None => *grain_masks.insert(graphite_masks(&mut pdf)?),
            };
            for id in graphite_patterns(&mut pdf, masks, rgb, painted.scale, painted.origin)? {
                patterns.push(format!("/G{} {id} 0 R", patterns.len()));
            }
        }
        if painted.content.len() + pdf.bytes.len() > MAX_EXPORT_BYTES {
            return Err(StoreError::Size);
        }
        let stream = pdf.stream("/Filter /FlateDecode", &painted.content);
        let id = pdf.reserve();
        children.push(format!("{id} 0 R"));
        let font_resource = match font.object {
            Some(id) if painted.has_text => format!("/Font <</T {id} 0 R>>"),
            _ => String::new(),
        };
        let [width, height] = painted.size;
        pdf.object(
            id,
            format!(
                "<</Type /Page /Parent {tree} 0 R /MediaBox [0 0 {width:.3} {height:.3}] /Contents {stream} 0 R /Resources <</ExtGState <<{}>> /XObject <<{}>> {font_resource} /Pattern <<{}>>>>>>",
                states.join(" "), images.join(" "), patterns.join(" "),
            ),
        );
    }
    font.finish(&mut pdf)?;
    pdf.object(
        tree,
        format!(
            "<</Type /Pages /Count {} /Kids [{}]>>",
            children.len(),
            children.join(" ")
        ),
    );
    pdf.finish(catalog, info)
}

type PageJob<'a> = (&'a Page, BTreeMap<u32, Vec<u8>>);

/// A finished page. Resource names index these lists, so painting needs no
/// PDF object IDs and pages can be painted in any order.
struct PaintedPage {
    content: Vec<u8>,
    size: [f64; 2],
    scale: f64,
    origin: [f64; 2],
    opacities: Vec<f64>,
    pencils: Vec<u32>,
    images: Vec<PdfImage>,
    has_text: bool,
}

pub(crate) fn page_ink<'a>(view: &'a PageView, page: &Page) -> (Vec<&'a Stroke>, u32) {
    let strokes: Vec<_> = view.visible_strokes().collect();
    let auto_rgb = if strokes.iter().any(|s| s.is_document_page(page)) {
        0
    } else {
        auto_ink_rgb(page.background.rgb().unwrap_or(0xfffefa))
    };
    (strokes, auto_rgb)
}

// Match InkPath._coverage. A tile is solid only when round pen nibs
// cover all sixteen probes, regardless of how many times a line is traced.
type Coverage = BTreeMap<(i32, i32), u16>;

fn sample_coverage(
    stroke: &StrokeGeometry,
    cells: &mut Coverage,
    solid: &mut BTreeSet<(i32, i32)>,
) {
    for path in &stroke.paths {
        for (index, b) in path.iter().enumerate() {
            let a = &path[index.saturating_sub(1)];
            let (dx, dy) = (b.x - a.x, b.y - a.y);
            let steps = (dx.abs().max(dy.abs()) / 1.5).ceil().max(1.) as usize;
            for k in 1..=steps {
                let t = k as f64 / steps as f64;
                let (x, y, r) = (
                    a.x + dx * t,
                    a.y + dy * t,
                    a.radius * (1. - t) + b.radius * t,
                );
                let range = |c: f64| {
                    ((c - r - 1.5) / 3.).ceil() as i32..=((c + r - 1.5) / 3.).floor() as i32
                };
                for v in range(y) {
                    let oy = f64::from(v) * 3. + 1.5 - y;
                    for u in range(x) {
                        let ox = f64::from(u) * 3. + 1.5 - x;
                        if ox * ox + oy * oy <= r * r {
                            let cell = (u >> 2, v >> 2);
                            let mask = cells.entry(cell).or_default();
                            if *mask != u16::MAX {
                                *mask |= 1 << ((v & 3) * 4 + (u & 3));
                                if *mask == u16::MAX {
                                    solid.insert(cell);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

pub(crate) fn ink_rgb(rgb: u32, auto_rgb: u32) -> u32 {
    if rgb == crate::ink::AUTO_INK {
        auto_rgb
    } else {
        rgb
    }
}

fn index_of<T: PartialEq>(items: &mut Vec<T>, item: T) -> usize {
    items.iter().position(|i| *i == item).unwrap_or_else(|| {
        items.push(item);
        items.len() - 1
    })
}

fn next_page<'a>(
    store: &Store,
    painted: &mut Vec<PaintedPage>,
    batches: &mut impl Iterator<Item = &'a [PageJob<'a>]>,
) -> Result<Option<PaintedPage>, StoreError> {
    if painted.is_empty()
        && let Some(batch) = batches.next()
    {
        *painted = paint_pages(store, batch)?;
        painted.reverse();
    }
    Ok(painted.pop())
}

/// Paint on a few threads and return the pages in their original order.
fn paint_pages(store: &Store, jobs: &[PageJob]) -> Result<Vec<PaintedPage>, StoreError> {
    // Each thread can hold a decoded page image, so bound the memory they use.
    let threads = thread::available_parallelism()
        .map_or(1, usize::from)
        .min(4)
        .min(jobs.len());
    let next = AtomicUsize::new(0);
    let total = AtomicUsize::new(0);
    let work = || {
        let mut painted = Vec::new();
        while let Some(job) = jobs.get(next.fetch_add(1, Ordering::Relaxed)) {
            let page = paint_page(store, job).and_then(|page| {
                let images: usize = page.images.iter().map(PdfImage::len).sum();
                let bytes = page.content.len() + images;
                if total.fetch_add(bytes, Ordering::Relaxed) + bytes > MAX_EXPORT_BYTES {
                    return Err(StoreError::Size);
                }
                Ok(page)
            });
            if page.is_err() {
                // Stop the other threads after their current page.
                next.store(jobs.len(), Ordering::Relaxed);
            }
            painted.push((job.0.id, page));
        }
        painted
    };
    let painted = thread::scope(|scope| {
        let others: Vec<_> = (1..threads).map(|_| scope.spawn(work)).collect();
        let mut painted = work();
        for other in others {
            painted.extend(other.join().unwrap_or_else(|panic| resume_unwind(panic)));
        }
        painted
    });
    let mut pages = painted
        .into_iter()
        .map(|(id, page)| page.map(|page| (id, page)))
        .collect::<Result<BTreeMap<_, _>, _>>()?;
    Ok(jobs
        .iter()
        .map(|(page, _)| pages.remove(&page.id).unwrap())
        .collect())
}

fn paint_page(store: &Store, (page, texts): &PageJob) -> Result<PaintedPage, StoreError> {
    let mut content = BufWriter::new(ZlibEncoder::new(Vec::new(), Compression::fast()));
    let view = store.page(page.id)?;
    let (width, height, scale, origin) = if store.notebook().manifest().infinite_canvas {
        let crop = canvas_crop(&view, page);
        // Keep the longest edge within the standard PDF page limit.
        let scale = (14400.0 / crop.width.max(crop.height)).min(1.0);
        let width = crop.width * scale;
        let height = crop.height * scale;
        writeln!(content, "{scale:.10} 0 0 -{scale:.10} 0 {height:.3} cm")?;
        write_paper(
            &mut content,
            crop.width,
            crop.height,
            view.paper,
            page.background.rgb(),
        )?;
        writeln!(content, "1 0 0 1 {:.3} {:.3} cm", -crop.x, -crop.y)?;
        (
            width,
            height,
            scale,
            [-crop.x * scale, height + crop.y * scale],
        )
    } else {
        let (width, height) = (page.width, page.height);
        writeln!(content, "1 0 0 -1 0 {height:.3} cm")?;
        write_paper(
            &mut content,
            width,
            height,
            view.paper,
            page.background.rgb(),
        )?;
        (width, height, 1., [0., height])
    };
    let mut opacities = Vec::new();
    let mut pencils = Vec::new();
    let mut images = Vec::new();
    let mut image_bytes = 0;
    // Match inkPaintOrder. Preserve leading images, lay down the highlights,
    // then replay the journal with highlights clipped to prior solid pen.
    let (journal, auto_rgb) = page_ink(&view, page);
    let first = journal
        .iter()
        .position(|s| {
            !matches!(s.media, Some(Media::Image { .. })) && s.style.brush != Brush::Highlighter
        })
        .unwrap_or(journal.len());
    let tail = &journal[first..];
    let last = tail
        .iter()
        .rposition(|s| s.style.brush == Brush::Highlighter);
    let base = journal[..first]
        .iter()
        .chain(tail.iter().filter(|s| s.style.brush == Brush::Highlighter));
    let mut coverage = Coverage::new();
    let mut solid = BTreeSet::new();
    let mut wide: Vec<([f64; 4], StrokeGeometry)> = Vec::new();
    for (index, stroke) in base
        .map(|s| (None, s))
        .chain(tail.iter().enumerate().map(|(i, s)| (Some(i), s)))
    {
        let overlay = index.is_some() && stroke.style.brush == Brush::Highlighter;
        if overlay && solid.is_empty() && wide.is_empty() {
            continue;
        }
        match &stroke.media {
            Some(Media::Text { .. }) => content.write_all(&texts[&stroke.id])?,
            Some(Media::Image { bounds, png, .. }) => {
                let transform = view.transform(stroke.id);
                let image = PdfImage::encode(png)?;
                image_bytes += image.len();
                begin_media(&mut content, transform, *bounds)?;
                writeln!(
                    content,
                    "{:.6} 0 0 -{:.6} 0 {:.6} cm /I{} Do Q",
                    bounds.width,
                    bounds.height,
                    bounds.height,
                    images.len()
                )?;
                images.push(image);
            }
            None => {
                let mut stroke = view.render(stroke);
                stroke.style.rgb = ink_rgb(stroke.style.rgb, auto_rgb);
                let state = index_of(&mut opacities, stroke.style.opacity);
                let graphite = (stroke.style.brush == Brush::Pencil).then(|| {
                    let first = 5 * index_of(&mut pencils, stroke.style.rgb);
                    std::array::from_fn(|layer| first + layer)
                });
                if overlay {
                    let [left, top, right, bottom] = ink_bounds(&stroke);
                    let mut dense = solid
                        .iter()
                        .copied()
                        .filter(|&(x, y)| {
                            let (x, y) = (f64::from(x) * 12., f64::from(y) * 12.);
                            x < right && x + 12. > left && y < bottom && y + 12. > top
                        })
                        .peekable();
                    let mut outlines = wide
                        .iter()
                        .filter(|(bounds, _)| {
                            let [x0, y0, x1, y1] = *bounds;
                            x0 < right && x1 > left && y0 < bottom && y1 > top
                        })
                        .peekable();
                    if dense.peek().is_none() && outlines.peek().is_none() {
                        continue;
                    }
                    writeln!(content, "q")?;
                    for (_, pen) in outlines {
                        append_outline(&mut content, pen, 1.)?;
                    }
                    for (x, y) in dense {
                        writeln!(content, "{} {} 12 12 re", x * 12, y * 12)?;
                    }
                    writeln!(content, "W n")?;
                }
                write_ink(&mut content, &stroke, state, graphite)?;
                if stroke.style.brush == Brush::Pen
                    && stroke.style.opacity >= 0.95
                    && index.zip(last).is_some_and(|(i, end)| i < end)
                {
                    // Match Flutter's continuous clip for a cell-wide nib.
                    if stroke.paths.iter().flatten().any(|p| p.radius >= 6.) {
                        wide.push((ink_bounds(&stroke), stroke));
                    } else {
                        sample_coverage(&stroke, &mut coverage, &mut solid);
                    }
                }
                if overlay {
                    writeln!(content, "Q")?;
                }
            }
        }
        if content.get_ref().get_ref().len() + image_bytes > MAX_EXPORT_BYTES {
            return Err(StoreError::Size);
        }
    }
    let content = content
        .into_inner()
        .map_err(io::IntoInnerError::into_error)?
        .finish()?;
    Ok(PaintedPage {
        content,
        size: [width, height],
        scale,
        origin,
        opacities,
        pencils,
        images,
        has_text: !texts.is_empty(),
    })
}

fn canvas_crop(view: &PageView, page: &Page) -> Bounds {
    let (mut left, mut top, mut right, mut bottom) = (page.width, page.height, 0.0_f64, 0.0_f64);
    let mut include = |[x, y]: [f64; 2], radius: f64| {
        left = left.min(x - radius);
        top = top.min(y - radius);
        right = right.max(x + radius);
        bottom = bottom.max(y + radius);
    };
    for stroke in view.visible_strokes() {
        if let Some(media) = &stroke.media {
            let transform = view.transform(stroke.id);
            for corner in media.bounds().corners() {
                include(transform.point(corner), 0.0);
            }
        } else {
            for point in view.render(stroke).paths.iter().flatten() {
                include([point.x, point.y], point.radius);
            }
        }
    }
    if left > right {
        return Bounds {
            x: 0.,
            y: 0.,
            width: 768.,
            height: 1024.,
        };
    }
    // Round outward to the paper grid so lines retain their page-space phase.
    let start = |v: f64| ((v / 32.).floor() * 32. - 32.).max(0.);
    let end = |v: f64| (v / 32.).ceil() * 32. + 32.;
    let (x, y) = (start(left), start(top));
    Bounds {
        x,
        y,
        width: end(right).min(page.width) - x,
        height: end(bottom).min(page.height) - y,
    }
}

fn write_paper(
    content: &mut impl Write,
    width: f64,
    height: f64,
    paper: Paper,
    rgb: Option<u32>,
) -> io::Result<()> {
    if let Some(rgb) = rgb {
        let [_, r, g, b] = rgb.to_be_bytes();
        writeln!(
            content,
            "{:.6} {:.6} {:.6} rg 0 0 {width:.3} {height:.3} re f",
            f64::from(r) / 255.,
            f64::from(g) / 255.,
            f64::from(b) / 255.
        )?;
    } else {
        writeln!(
            content,
            "1 .996078 .980392 rg 0 0 {width:.3} {height:.3} re f"
        )?;
    }
    if paper == Paper::Blank {
        return Ok(());
    }
    if paper == Paper::Dots {
        // Round caps on zero-length dashes keep large canvas exports compact.
        content.write_all(b"q .604 .651 .753 RG 3 w 1 J [0 32] 0 d\n")?;
        let mut y = 16.0;
        while y < height && width > 16.0 {
            writeln!(content, "16 {y} m {width:.3} {y} l S")?;
            y += 32.0;
        }
        return content.write_all(b"Q\n");
    }
    let spacing = if paper == Paper::DenseGrid {
        16.0
    } else {
        32.0
    };
    content.write_all(b".847059 .866667 .913725 RG .9 w\n")?;
    let mut y = 0.0;
    while y < height {
        writeln!(content, "0 {y} m {width:.3} {y} l")?;
        y += spacing;
    }
    if matches!(paper, Paper::Grid | Paper::DenseGrid) {
        let mut x = 0.0;
        while x < width {
            writeln!(content, "{x} 0 m {x} {height:.3} l")?;
            x += spacing;
        }
    }
    content.write_all(b"S\n")
}

fn write_ink(
    content: &mut impl Write,
    stroke: &StrokeGeometry,
    state: usize,
    graphite: Option<[usize; 5]>,
) -> io::Result<()> {
    if let Some(patterns) = graphite {
        write_graphite(content, stroke, state, patterns)?;
    } else {
        let [red, green, blue] = pdf_rgb(stroke.style.rgb);
        if stroke.style.brush == Brush::Pen
            && let Some(radius) = round_radius(stroke)
        {
            writeln!(
                content,
                "q /A{state} gs {red:.6} {green:.6} {blue:.6} RG 1 J 1 j"
            )?;
            writeln!(content, "{:.6} w", 2.0 * radius)?;
            write_centerlines(content, stroke)?;
            return content.write_all(b"Q\n");
        }
        writeln!(content, "q /A{state} gs {red:.6} {green:.6} {blue:.6} rg")?;
        // Runs overlap where they meet, which only opaque ink can hide.
        if stroke.style.brush == Brush::Pen && stroke.style.opacity >= 1.0 {
            writeln!(content, "{red:.6} {green:.6} {blue:.6} RG 1 J 1 j")?;
            write_pressure(content, stroke)?;
            return content.write_all(b"Q\n");
        }
        write_outline(
            content,
            stroke,
            if stroke.style.brush == Brush::Fountain {
                0.18
            } else {
                1.
            },
        )?;
    }
    content.write_all(b"Q\n")
}

fn write_graphite(
    content: &mut impl Write,
    stroke: &StrokeGeometry,
    state: usize,
    patterns: [usize; 5],
) -> io::Result<()> {
    let layers = patterns.into_iter().zip([1., 0.91, 0.82, 0.71, 0.55]);
    if let Some(radius) = round_radius(stroke) {
        writeln!(content, "q /A{state} gs 1 J 1 j /Pattern CS")?;
        for (id, scale) in layers {
            writeln!(
                content,
                "/G{id} SCN {width:.6} w",
                width = 2.0 * radius * scale
            )?;
            write_centerlines(content, stroke)?;
        }
    } else {
        writeln!(content, "q /A{state} gs /Pattern cs")?;
        for (id, scale) in layers {
            writeln!(content, "/G{id} scn")?;
            write_outline(content, stroke, scale)?;
        }
    }
    Ok(())
}

/// The largest error in a drawn radius, about 0.007 mm on paper.
const RADIUS_TOLERANCE: f64 = 0.02;

/// Draw pressure changes as round lines, starting another one whenever the
/// radius drifts. An outline of every sample would be ten times larger.
fn write_pressure(content: &mut impl Write, stroke: &StrokeGeometry) -> io::Result<()> {
    for path in &stroke.paths {
        if path
            .windows(2)
            .all(|p| p[0].x == p[1].x && p[0].y == p[1].y)
        {
            // Viewers differ on lines without length, so fill dots.
            for &point in path {
                write_circle(content, point)?;
            }
            content.write_all(b"f ")?;
            continue;
        }
        let mut start = 0;
        while start + 1 < path.len() {
            let (mut low, mut high) = (path[start].radius, path[start].radius);
            let mut end = start;
            while let Some(next) = path.get(end + 1) {
                let range = (low.min(next.radius), high.max(next.radius));
                // Always take one segment, however quickly it widens.
                if end > start && range.1 - range.0 > 2.0 * RADIUS_TOLERANCE {
                    break;
                }
                (low, high) = range;
                end += 1;
            }
            if high - low > 2.0 * RADIUS_TOLERANCE {
                let segment = StrokeGeometry {
                    paths: vec![path[start..=end].to_vec()],
                    media: None,
                    ..*stroke
                };
                write_outline(content, &segment, 1.0)?;
            } else {
                let first = path[start];
                writeln!(
                    content,
                    "{:.3} w {:.3} {:.3} m",
                    low + high,
                    first.x,
                    first.y
                )?;
                for point in &path[start + 1..=end] {
                    writeln!(content, "{:.3} {:.3} l", point.x, point.y)?;
                }
                content.write_all(b"S\n")?;
            }
            start = end;
        }
    }
    Ok(())
}

fn write_centerlines(content: &mut impl Write, stroke: &StrokeGeometry) -> io::Result<()> {
    for path in &stroke.paths {
        let first = path[0];
        writeln!(content, "{:.6} {:.6} m", first.x, first.y)?;
        for point in &path[1..] {
            writeln!(content, "{:.6} {:.6} l", point.x, point.y)?;
        }
    }
    content.write_all(b"S\n")
}

// A round PDF stroke covers the same strips and disks as the editor for a
// constant radius. Keep the fill for pressure changes and standalone dots.
fn round_radius(stroke: &StrokeGeometry) -> Option<f64> {
    let radius = stroke.paths.first()?.first()?.radius;
    stroke
        .paths
        .iter()
        .all(|path| {
            path.iter().all(|point| point.radius == radius)
                && path
                    .windows(2)
                    .any(|pair| pair[0].x != pair[1].x || pair[0].y != pair[1].y)
        })
        .then_some(radius)
}

fn ink_bounds(stroke: &StrokeGeometry) -> [f64; 4] {
    let mut bounds = [
        f64::INFINITY,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NEG_INFINITY,
    ];
    for p in stroke.paths.iter().flatten() {
        bounds[0] = bounds[0].min(p.x - p.radius);
        bounds[1] = bounds[1].min(p.y - p.radius);
        bounds[2] = bounds[2].max(p.x + p.radius);
        bounds[3] = bounds[3].max(p.y + p.radius);
    }
    bounds
}

fn write_outline(content: &mut impl Write, stroke: &StrokeGeometry, scale: f64) -> io::Result<()> {
    append_outline(content, stroke, scale)?;
    content.write_all(b"f ")
}

fn append_outline(content: &mut impl Write, stroke: &StrokeGeometry, scale: f64) -> io::Result<()> {
    for path in &stroke.paths {
        if stroke.style.brush == Brush::Fountain {
            write_nib(content, path)?;
        }
        for point in path {
            write_circle(
                content,
                InkPoint {
                    radius: point.radius * scale,
                    ..*point
                },
            )?;
        }
        for pair in path.windows(2) {
            let [mut a, mut b] = [pair[0], pair[1]];
            a.radius *= scale;
            b.radius *= scale;
            let dx = b.x - a.x;
            let dy = b.y - a.y;
            let length = dx.hypot(dy);
            if length == 0.0 {
                continue;
            }
            let nx = -dy / length;
            let ny = dx / length;
            writeln!(
                content,
                "{:.3} {:.3} m {:.3} {:.3} l {:.3} {:.3} l {:.3} {:.3} l h",
                a.x - nx * a.radius,
                a.y - ny * a.radius,
                b.x - nx * b.radius,
                b.y - ny * b.radius,
                b.x + nx * b.radius,
                b.y + ny * b.radius,
                a.x + nx * a.radius,
                a.y + ny * a.radius,
            )?;
        }
    }
    Ok(())
}

// Sweep the same angled edge as InkPath, keeping subpaths clockwise.
fn write_nib(out: &mut impl Write, path: &[InkPoint]) -> io::Result<()> {
    let edge = |p: InkPoint, sign: f64| {
        (
            p.x + 0.8660254 * sign * p.radius,
            p.y - 0.5 * sign * p.radius,
        )
    };
    for &p in path {
        let (x, y) = edge(p, -1.);
        let (u, v) = edge(p, 1.);
        let (dx, dy) = (0.09 * p.radius, 0.156 * p.radius);
        writeln!(
            out,
            "{x:.3} {y:.3} m {:.3} {:.3} l {u:.3} {v:.3} l {:.3} {:.3} l h",
            p.x - dx,
            p.y - dy,
            p.x + dx,
            p.y + dy
        )?;
    }
    for pair in path.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        let sign = if -0.5 * (b.x - a.x) - 0.8660254 * (b.y - a.y) < 0. {
            -1.
        } else {
            1.
        };
        let (x, y) = edge(a, -sign);
        writeln!(out, "{x:.3} {y:.3} m")?;
        for (u, v) in [edge(b, -sign), edge(b, sign), edge(a, sign)] {
            writeln!(out, "{u:.3} {v:.3} l")?;
        }
        out.write_all(b"h\n")?;
    }
    Ok(())
}

// Each shared grayscale mask supplies interpolated coverage directly to a
// color tile, so PDF viewers can paint the grain without a transparency group.
fn graphite_masks(pdf: &mut Pdf) -> io::Result<[usize; 5]> {
    let mut masks = [0; 5];
    for (index, density) in [33, 64, 92, 100, 69].into_iter().enumerate() {
        let mut seed = 17 + index as u32;
        let coverage = (0..128 * 128)
            .map(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                if seed >> 24 < density { 255 } else { 0 }
            })
            .collect::<Vec<_>>();
        let gray = "/Type /XObject /Subtype /Image /Width 128 /Height 128 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Interpolate true";
        masks[index] = pdf.stream(gray, &compress(&coverage)?);
    }
    Ok(masks)
}

fn pdf_rgb(rgb: u32) -> [f64; 3] {
    let [_, red, green, blue] = rgb.to_be_bytes();
    [red, green, blue].map(|color| f64::from(color) / 255.0)
}

// Store the tint inside the pattern so PDF engines render it consistently.
// The matrix places every tile in notebook coordinates, even on a cropped canvas.
fn graphite_patterns(
    pdf: &mut Pdf,
    masks: [usize; 5],
    rgb: u32,
    scale: f64,
    origin: [f64; 2],
) -> io::Result<[usize; 5]> {
    let pitch = 0.2 * scale;
    let [x, y] = origin;
    let [_, red, green, blue] = rgb.to_be_bytes();
    let data = compress(&[red, green, blue].repeat(128 * 128))?;
    let mut patterns = [0; 5];
    for (index, mask) in masks.into_iter().enumerate() {
        let tile = pdf.stream(
            &format!("/Type /XObject /Subtype /Image /Width 128 /Height 128 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Interpolate true /SMask {mask} 0 R"),
            &data,
        );
        patterns[index] = pdf.stream(
            &format!("/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 2 /BBox [0 0 128 128] /XStep 128 /YStep 128 /Matrix [{pitch:.10} 0 0 {pitch:.10} {x:.6} {y:.6}] /Resources <</XObject <</Grain {tile} 0 R>>>>"),
            b"128 0 0 128 0 0 cm /Grain Do",
        );
    }
    Ok(patterns)
}

fn write_circle(content: &mut impl Write, point: InkPoint) -> io::Result<()> {
    let (x, y, r) = (point.x, point.y, point.radius);
    let c = r * CIRCLE_CONTROL;
    writeln!(content, "{:.3} {y:.3} m", x + r)?;
    for &(a, b, d, e, g, h) in &[
        (r, c, c, r, 0.0, r),
        (-c, r, -r, c, -r, 0.0),
        (-r, -c, -c, -r, 0.0, -r),
        (c, -r, r, -c, r, 0.0),
    ] {
        writeln!(
            content,
            "{:.3} {:.3} {:.3} {:.3} {:.3} {:.3} c",
            x + a,
            y + b,
            x + d,
            y + e,
            x + g,
            y + h
        )?;
    }
    content.write_all(b"h\n")
}

struct Pdf {
    bytes: Vec<u8>,
    offsets: Vec<usize>,
}

impl Pdf {
    fn new() -> Self {
        Self {
            bytes: b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n".to_vec(),
            offsets: vec![0],
        }
    }

    fn reserve(&mut self) -> usize {
        let id = self.offsets.len();
        self.offsets.push(0);
        id
    }

    fn start(&mut self, id: usize) {
        self.offsets[id] = self.bytes.len();
        writeln!(self.bytes, "{id} 0 obj").unwrap();
    }

    fn stream(&mut self, dictionary: &str, data: &[u8]) -> usize {
        let id = self.reserve();
        self.start(id);
        writeln!(
            self.bytes,
            "<</Length {} {dictionary}>>\nstream",
            data.len()
        )
        .unwrap();
        self.bytes.extend_from_slice(data);
        self.bytes.extend_from_slice(b"\nendstream\nendobj\n");
        id
    }

    fn object(&mut self, id: usize, value: String) {
        self.start(id);
        writeln!(self.bytes, "{value}\nendobj").unwrap();
    }

    fn finish(mut self, catalog: usize, info: usize) -> Result<Vec<u8>, StoreError> {
        let xref = self.bytes.len();
        let count = self.offsets.len();
        writeln!(self.bytes, "xref\n0 {count}\n0000000000 65535 f ").unwrap();
        for offset in &self.offsets[1..] {
            writeln!(self.bytes, "{offset:010} 00000 n ").unwrap();
        }
        writeln!(self.bytes,
            "trailer\n<</Size {count} /Root {catalog} 0 R /Info {info} 0 R>>\nstartxref\n{xref}\n%%EOF",
        ).unwrap();
        if self.bytes.len() > MAX_EXPORT_BYTES {
            return Err(StoreError::Size);
        }
        Ok(self.bytes)
    }
}

fn begin_media(out: &mut impl Write, t: Transform, bounds: Bounds) -> io::Result<()> {
    let [x, y] = t.point([bounds.x, bounds.y]);
    writeln!(
        out,
        "q {:.8} {:.8} {:.8} {:.8} {x:.6} {y:.6} cm",
        t.a, t.b, -t.b, t.a
    )
}

fn compress(bytes: &[u8]) -> io::Result<Vec<u8>> {
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::fast());
    encoder.write_all(bytes)?;
    encoder.finish()
}

struct PdfImage {
    dictionary: String,
    rgb: Vec<u8>,
    alpha: Option<Vec<u8>>,
}

impl PdfImage {
    fn encode(png: &[u8]) -> Result<Self, StoreError> {
        let image = media::decode_png(png)?;
        let (width, height) = (image.width(), image.height());
        let alpha = image
            .color()
            .has_alpha()
            .then(|| compress(&image.to_rgba8().pixels().map(|p| p[3]).collect::<Vec<_>>()))
            .transpose()?;
        Ok(Self {
            dictionary: format!(
                "/Type /XObject /Subtype /Image /Width {width} /Height {height} /BitsPerComponent 8 /Filter /FlateDecode"
            ),
            rgb: compress(image.into_rgb8().as_raw())?,
            alpha,
        })
    }

    fn len(&self) -> usize {
        self.rgb.len() + self.alpha.as_ref().map_or(0, Vec::len)
    }

    fn write(&self, pdf: &mut Pdf) -> usize {
        let dictionary = &self.dictionary;
        let mask = self.alpha.as_ref().map_or(String::new(), |alpha| {
            let id = pdf.stream(&format!("{dictionary} /ColorSpace /DeviceGray"), alpha);
            format!("/SMask {id} 0 R")
        });
        pdf.stream(
            &format!("{dictionary} /ColorSpace /DeviceRGB {mask}"),
            &self.rgb,
        )
    }
}

#[derive(Default)]
struct PdfFont {
    object: Option<usize>,
    // A shaped glyph may represent a ligature or have several Unicode mappings.
    cids: BTreeMap<(u16, String), u16>,
}

impl PdfFont {
    fn write_text(
        &mut self,
        out: &mut impl Write,
        transform: Transform,
        bounds: Bounds,
        text: &str,
        (size, format): (f64, media::TextFormat),
        rgb: u32,
    ) -> Result<(), StoreError> {
        begin_media(out, transform, bounds)?;
        let [_, red, green, blue] = rgb.to_be_bytes();
        writeln!(
            out,
            "{:.6} {:.6} {:.6} rg BT /T {size:.6} Tf",
            f64::from(red) / 255.0,
            f64::from(green) / 255.0,
            f64::from(blue) / 255.0
        )?;
        let slant = if format.italic { "0.18" } else { "0" };
        for line in media::layout_text(text, size, bounds.width, format).lines {
            if format.underline {
                writeln!(
                    out,
                    "ET {:.6} {:.6} {:.6} {:.6} re f BT /T {size:.6} Tf",
                    line.left,
                    line.baseline + size * 0.1,
                    line.width,
                    size * 0.05
                )?;
            }
            for glyph in line.glyphs {
                let next = self.cids.len() + 1;
                let cid = match self.cids.entry((glyph.id.0, glyph.source.to_owned())) {
                    std::collections::btree_map::Entry::Occupied(entry) => *entry.get(),
                    std::collections::btree_map::Entry::Vacant(entry) => {
                        *entry.insert(u16::try_from(next).map_err(|_| StoreError::Size)?)
                    }
                };
                // The page coordinate space points down, but font coordinates point up.
                writeln!(
                    out,
                    "1 0 {slant} -1 {:.6} {:.6} Tm <{cid:04X}> Tj",
                    glyph.x, glyph.y
                )?;
                if format.bold {
                    writeln!(
                        out,
                        "1 0 {slant} -1 {:.6} {:.6} Tm <{cid:04X}> Tj",
                        glyph.x + size * 0.035,
                        glyph.y
                    )?;
                }
            }
        }
        out.write_all(b"ET Q\n")?;
        Ok(())
    }

    fn finish(self, pdf: &mut Pdf) -> Result<(), StoreError> {
        let Some(font) = self.object else {
            return Ok(());
        };
        let mut widths = vec![0; self.cids.len() + 1];
        let mut glyphs = vec![0; widths.len() * 2];
        let mut mappings = Vec::new();
        let units = f64::from(FACE.units_per_em());
        let in_pdf_units = |n: i16| (1000.0 * f64::from(n) / units).round() as i32;
        for ((glyph, source), cid) in self.cids {
            let index = usize::from(cid);
            glyphs[2 * index..2 * index + 2].copy_from_slice(&glyph.to_be_bytes());
            let advance = FACE
                .glyph_hor_advance(rustybuzz::ttf_parser::GlyphId(glyph))
                .unwrap_or(0);
            widths[index] = (1000.0 * f64::from(advance) / units).round() as u32;
            if !source.is_empty() {
                let unicode = source
                    .encode_utf16()
                    .map(|unit| format!("{unit:04X}"))
                    .collect::<String>();
                mappings.push(format!("<{cid:04X}> <{unicode}>"));
            }
        }
        let mut cmap = b"/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo <</Registry (Adobe) /Ordering (UCS) /Supplement 0>> def\n/CMapName /DejaVuSans-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n".to_vec();
        for chunk in mappings.chunks(100) {
            writeln!(
                cmap,
                "{} beginbfchar\n{}\nendbfchar",
                chunk.len(),
                chunk.join("\n")
            )?;
        }
        cmap.extend_from_slice(
            b"endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n",
        );
        let unicode = pdf.stream("/Filter /FlateDecode", &compress(&cmap)?);
        let cid_map = pdf.stream("/Filter /FlateDecode", &compress(&glyphs)?);
        let file = pdf.stream(
            &format!("/Length1 {} /Filter /FlateDecode", FONT_DATA.len()),
            &compress(FONT_DATA)?,
        );
        let descriptor = pdf.reserve();
        let bbox = FACE.global_bounding_box();
        let [left, bottom, right, top] =
            [bbox.x_min, bbox.y_min, bbox.x_max, bbox.y_max].map(in_pdf_units);
        let ascent = in_pdf_units(FACE.ascender());
        let descent = in_pdf_units(FACE.descender());
        let cap = in_pdf_units(FACE.capital_height().unwrap_or(FACE.ascender()));
        pdf.object(descriptor, format!("<</Type /FontDescriptor /FontName /DejaVuSans /Flags 32 /FontBBox [{left} {bottom} {right} {top}] /ItalicAngle 0 /Ascent {ascent} /Descent {descent} /CapHeight {cap} /StemV 80 /FontFile2 {file} 0 R>>"));
        let descendant = pdf.reserve();
        let widths = widths
            .iter()
            .map(u32::to_string)
            .collect::<Vec<_>>()
            .join(" ");
        pdf.object(descendant, format!("<</Type /Font /Subtype /CIDFontType2 /BaseFont /DejaVuSans /CIDSystemInfo <</Registry (Adobe) /Ordering (Identity) /Supplement 0>> /FontDescriptor {descriptor} 0 R /CIDToGIDMap {cid_map} 0 R /W [0 [{widths}]]>>"));
        pdf.object(font, format!("<</Type /Font /Subtype /Type0 /BaseFont /DejaVuSans /Encoding /Identity-H /DescendantFonts [{descendant} 0 R] /ToUnicode {unicode} 0 R>>"));
        Ok(())
    }
}
