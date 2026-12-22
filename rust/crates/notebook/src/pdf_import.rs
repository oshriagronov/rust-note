use std::{fs::File, io::Read, path::Path};

use hayro_syntax::{Pdf, page::Rotation};

/// Read the visible page boxes in the coordinate space used by Android's PDF renderer.
pub fn page_sizes(path: &Path, limit: usize) -> Option<Vec<Option<[f64; 2]>>> {
    const MAX_PDF_BYTES: u64 = 64 * 1024 * 1024;
    let mut bytes = Vec::new();
    File::open(path)
        .ok()?
        .take(MAX_PDF_BYTES + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    if bytes.len() as u64 > MAX_PDF_BYTES {
        return None;
    }
    let pdf = Pdf::new(bytes).ok()?;
    let pages = pdf.pages();
    if pages.is_empty() || pages.len() > limit {
        return None;
    }
    Some(
        pages
            .iter()
            .map(|page| {
                let crop = page.intersected_crop_box();
                let (mut width, mut height) = (crop.width(), crop.height());
                if matches!(
                    page.rotation(),
                    Rotation::Horizontal | Rotation::FlippedHorizontal
                ) {
                    std::mem::swap(&mut width, &mut height);
                }
                // PDFium measures the crop box in its coordinate units and ignores UserUnit.
                [width, height]
                    .into_iter()
                    .all(|side| side.is_finite() && side > 0.0)
                    .then_some([width, height])
            })
            .collect(),
    )
}
