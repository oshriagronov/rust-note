use std::{
    fs::{self, File},
    io::{BufRead, BufReader, Read, Write},
    path::Path,
};

use flate2::{Compression, bufread::GzDecoder, write::GzEncoder};
use serde::{Deserialize, Serialize};

use crate::{
    document::{FORMAT_VERSION, MAX_PAGES, MAX_STROKES, Manifest, Notebook},
    edit::{self, History},
    library::validate_id,
    storage::{
        MAX_JOURNAL_BYTES, MAX_MANIFEST_BYTES, MAX_PASTE_BYTES, MAX_STROKE_BYTES, PasteRecord,
        PastedStroke, StoreError, empty_notebook, paste_name, record_limit, replay_record,
        stroke_name, write_manifest,
    },
};

const ARCHIVE_VERSION: u32 = 1;
const MAX_HEADER_BYTES: u64 = MAX_MANIFEST_BYTES + 16 * 1024;
const MAX_EXPANDED_BYTES: u64 = MAX_HEADER_BYTES
    + MAX_JOURNAL_BYTES
    + (edit::MAX_BYTES + 1) * MAX_PAGES as u64
    + MAX_STROKES as u64
    + 1;
pub(crate) const MAX_FILE_BYTES: u64 = MAX_EXPANDED_BYTES + MAX_EXPANDED_BYTES / 1000 + 64 * 1024;

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Header {
    archive_version: u32,
    manifest: Manifest,
    journals: Vec<PageJournal>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct PageJournal {
    strokes: u32,
    edits: bool,
}

pub(crate) fn write(
    file: &mut File,
    notebook: &Notebook,
    histories: &[History],
    mut manifest: Manifest,
) -> Result<(), StoreError> {
    manifest.format_version = FORMAT_VERSION;
    let indices: Vec<_> = manifest
        .pages
        .iter()
        .map(|p| notebook.page_index(p.id).unwrap())
        .collect();
    let header = Header {
        archive_version: ARCHIVE_VERSION,
        manifest,
        journals: indices
            .iter()
            .map(|&i| (&notebook.page_strokes[i], &histories[i]))
            .map(|(strokes, history)| PageJournal {
                strokes: strokes.len() as u32,
                edits: history.archive_journal().is_some(),
            })
            .collect(),
    };

    let mut encoder = GzEncoder::new(file, Compression::fast());
    let mut record = Vec::new();
    write_line(&mut encoder, &mut record, &header, MAX_HEADER_BYTES)?;
    let mut remaining_stroke_bytes = MAX_JOURNAL_BYTES;
    for index in indices {
        let strokes = &notebook.page_strokes[index];
        let history = &histories[index];
        let mut next = 0;
        while let Some(stroke) = strokes.get(next) {
            let pasted = notebook.page_pastes[index].get(&stroke.id);
            let limit = record_limit(pasted.is_some()).min(remaining_stroke_bytes);
            if let Some(geometry) = pasted {
                let end = next + geometry.len();
                let paste = strokes[next..end]
                    .iter()
                    .cloned()
                    .zip(geometry.iter().cloned())
                    .map(|(stroke, geometry)| PastedStroke { stroke, geometry })
                    .collect();
                write_line(&mut encoder, &mut record, &PasteRecord { paste }, limit)?;
                next = end;
            } else {
                write_line(&mut encoder, &mut record, stroke, limit)?;
                next += 1;
            }
            remaining_stroke_bytes -= record.len() as u64;
        }
        if let Some(journal) = history.archive_journal() {
            write_line(&mut encoder, &mut record, journal, edit::MAX_BYTES)?;
        }
    }
    encoder.finish()?;
    Ok(())
}

pub(crate) fn stage(
    source: &Path,
    directory: &Path,
    new_id: String,
    expected: Option<&str>,
) -> Result<Manifest, StoreError> {
    let metadata = fs::symlink_metadata(source)?;
    if !metadata.is_file() {
        return Err(StoreError::InvalidArchive);
    }
    if metadata.len() > MAX_FILE_BYTES {
        return Err(StoreError::Size);
    }
    let file = BufReader::new(File::open(source)?.take(MAX_FILE_BYTES + 1));
    let mut decoder = BufReader::new(GzDecoder::new(file));
    let mut record = Vec::new();
    read_line(&mut decoder, &mut record, MAX_HEADER_BYTES)?;
    #[derive(Deserialize)]
    struct Version {
        archive_version: u32,
    }
    let version: Version = serde_json::from_slice(&record)?;
    if version.archive_version != ARCHIVE_VERSION {
        return Err(StoreError::UnsupportedArchiveVersion(
            version.archive_version,
        ));
    }
    let Header {
        mut manifest,
        journals,
        ..
    } = serde_json::from_slice(&record)?;
    if manifest.format_version != FORMAT_VERSION {
        return Err(StoreError::UnsupportedVersion(manifest.format_version));
    }
    validate_id(&manifest.notebook_id)?;
    if expected.is_some_and(|id| id != manifest.notebook_id) {
        return Err(StoreError::InvalidArchive);
    }
    if journals.len() != manifest.pages.len() {
        return Err(StoreError::InvalidArchive);
    }
    if journals
        .iter()
        .map(|page| u64::from(page.strokes))
        .sum::<u64>()
        > MAX_STROKES as u64
    {
        return Err(StoreError::Size);
    }
    manifest.notebook_id = new_id;
    write_manifest(directory, &manifest, false)?;

    let mut remaining_stroke_bytes = MAX_JOURNAL_BYTES;
    let mut notebook = empty_notebook(manifest);
    for (index, journal) in journals.into_iter().enumerate() {
        let page = notebook.manifest.pages[index].id;
        let mut id = 1;
        while id <= journal.strokes {
            read_line(
                &mut decoder,
                &mut record,
                MAX_PASTE_BYTES.min(remaining_stroke_bytes),
            )?;
            remaining_stroke_bytes -= record.len() as u64;
            // Only a paste batch may use the larger limit read above.
            if record.len() as u64 > MAX_STROKE_BYTES && !record.starts_with(b"{\"paste\":") {
                return Err(StoreError::Size);
            }
            #[derive(Deserialize)]
            struct RecordKind {
                paste: Option<serde::de::IgnoredAny>,
            }
            let kind: RecordKind = serde_json::from_slice(&record)?;
            let page_id = notebook.manifest.file_page(page);
            let is_paste = kind.paste.is_some();
            replay_record(
                &mut notebook,
                index,
                &record,
                is_paste,
                crate::media::ImageValidation::Full,
            )?;
            let name = if is_paste {
                paste_name(page_id, id)
            } else {
                stroke_name(page_id, id)
            };
            id = notebook.next_stroke_id(index);
            if id > journal.strokes + 1 {
                return Err(StoreError::InvalidArchive);
            }
            write_staged(directory, &name, &record)?;
        }
        if journal.edits {
            read_line(&mut decoder, &mut record, edit::MAX_BYTES)?;
            write_staged(directory, &edit::file_name(page), &record)?;
        }
        // Edits and paste groups are page-local. Retain notebook-wide budgets,
        // but release each validated page before decoding the next one.
        History::read(
            directory,
            &notebook.manifest.pages[index],
            &notebook.page_strokes[index],
            &notebook.page_pastes[index],
        )?;
        notebook.page_strokes[index] = Vec::new();
        notebook.page_pastes[index].clear();
    }
    // Reading to EOF verifies the gzip CRC and length. The original reader then
    // exposes any bytes after the single expected gzip member.
    if !decoder.fill_buf()?.is_empty() || !decoder.into_inner().into_inner().fill_buf()?.is_empty()
    {
        return Err(StoreError::InvalidArchive);
    }
    Ok(notebook.manifest)
}

fn write_line(
    writer: &mut impl Write,
    record: &mut Vec<u8>,
    value: &impl Serialize,
    limit: u64,
) -> Result<(), StoreError> {
    record.clear();
    serde_json::to_writer(&mut *record, value)?;
    if record.len() as u64 > limit {
        return Err(StoreError::Size);
    }
    writer.write_all(record)?;
    writer.write_all(b"\n")?;
    Ok(())
}

fn read_line(
    reader: &mut impl BufRead,
    record: &mut Vec<u8>,
    limit: u64,
) -> Result<(), StoreError> {
    record.clear();
    reader.take(limit + 1).read_until(b'\n', record)?;
    if record.pop() != Some(b'\n') || record.is_empty() {
        return Err(if record.len() as u64 >= limit {
            StoreError::Size
        } else {
            StoreError::InvalidArchive
        });
    }
    Ok(())
}

fn write_staged(directory: &Path, name: &str, bytes: &[u8]) -> Result<(), StoreError> {
    let mut file = File::create_new(directory.join(name))?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(())
}
