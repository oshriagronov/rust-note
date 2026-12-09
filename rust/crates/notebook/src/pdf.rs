//! Vector PDF export of the committed notebook, using page units as PDF points.

use std::{
    collections::{BTreeMap, BTreeSet},
    io::{self, BufWriter, Write},
};

use flate2::{Compression, write::ZlibEncoder};

use crate::{
    edit::Paper,
    ink::{InkPoint, StrokeGeometry},
    storage::{Store, StoreError},
};

const MAX_EXPORT_BYTES: usize = 128 * 1024 * 1024;
const CIRCLE_CONTROL: f64 = 0.552_284_749_830_793_6;

pub fn export(store: &Store, page_id: Option<u32>) -> Result<Vec<u8>, StoreError> {
    let manifest = store.notebook().manifest();
    let pages: Vec<_> = manifest
        .pages
        .iter()
        .filter(|page| page_id.is_none_or(|id| id == page.id))
        .collect();
    if pages.is_empty() {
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

    let mut children = Vec::new();
    let mut opacity_objects = BTreeMap::new();
    for page in pages {
        let mut content = BufWriter::new(ZlibEncoder::new(Vec::new(), Compression::fast()));
        let width = page.width;
        let height = page.height;
        // Page-space coordinates, with positive y pointing down.
        writeln!(content, "1 0 0 -1 0 {height:.3} cm")?;
        write_paper(&mut content, width, height, store.edit_state(page.id)?.0)?;
        let mut resources = BTreeSet::new();
        for stroke in store.visible_strokes(page.id)? {
            let stroke = store.render_stroke(page.id, stroke.id)?;
            let opacity = stroke.style.opacity;
            let state = *opacity_objects.entry(opacity.to_bits()).or_insert_with(|| {
                let id = pdf.reserve();
                pdf.object(id, format!("<</Type /ExtGState /ca {opacity:.6}>>"));
                id
            });
            resources.insert(state);
            write_ink(&mut content, &stroke, state)?;
            if content.get_ref().get_ref().len() + pdf.bytes.len() > MAX_EXPORT_BYTES {
                return Err(StoreError::Size);
            }
        }
        let content = content
            .into_inner()
            .map_err(io::IntoInnerError::into_error)?
            .finish()?;
        if content.len() + pdf.bytes.len() > MAX_EXPORT_BYTES {
            return Err(StoreError::Size);
        }
        let stream = pdf.reserve();
        pdf.start(stream);
        writeln!(
            pdf.bytes,
            "<</Length {} /Filter /FlateDecode>>\nstream",
            content.len()
        )
        .unwrap();
        pdf.bytes.extend_from_slice(&content);
        pdf.bytes.extend_from_slice(b"\nendstream\nendobj\n");

        let id = pdf.reserve();
        children.push(format!("{id} 0 R"));
        let states: Vec<_> = resources
            .iter()
            .map(|id| format!("/A{id} {id} 0 R"))
            .collect();
        pdf.object(
            id,
            format!(
                "<</Type /Page /Parent {tree} 0 R /MediaBox [0 0 {width:.3} {height:.3}] /Contents {stream} 0 R /Resources <</ExtGState <<{}>>>>>>",
                states.join(" "),
            ),
        );
    }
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

fn write_paper(content: &mut impl Write, width: f64, height: f64, paper: Paper) -> io::Result<()> {
    writeln!(
        content,
        "1 .996078 .980392 rg 0 0 {width:.3} {height:.3} re f"
    )?;
    if paper == Paper::Blank {
        return Ok(());
    }
    content.write_all(b".847059 .866667 .913725 RG .9 w\n")?;
    let mut y = 0.0;
    while y < height {
        writeln!(content, "0 {y} m {width:.3} {y} l")?;
        y += 32.0;
    }
    if paper == Paper::Grid {
        let mut x = 0.0;
        while x < width {
            writeln!(content, "{x} 0 m {x} {height:.3} l")?;
            x += 32.0;
        }
    }
    content.write_all(b"S\n")
}

fn write_ink(content: &mut impl Write, stroke: &StrokeGeometry, state: usize) -> io::Result<()> {
    let [_, red, green, blue] = stroke.style.rgb.to_be_bytes();
    let rgb = [red, green, blue].map(|color| f64::from(color) / 255.0);
    writeln!(
        content,
        "q /A{state} gs {:.6} {:.6} {:.6} rg",
        rgb[0], rgb[1], rgb[2]
    )?;
    for path in &stroke.paths {
        for point in path {
            write_circle(content, *point)?;
        }
        for pair in path.windows(2) {
            let [a, b] = [pair[0], pair[1]];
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
    // One fill per stroke keeps overlapping pieces at the stroke's opacity.
    content.write_all(b"f Q\n")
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
