use std::{
    fs::{self, File},
    io::{self, BufRead, BufReader, Read, Write},
    path::Path,
};

use flate2::{Compression, bufread::GzDecoder, write::GzEncoder};
use serde::{Deserialize, Serialize};

use crate::{
    document::{FORMAT_VERSION, MAX_NOTEBOOK_SAMPLES, MAX_STROKES, Manifest},
    library::validate_id,
    media::ImageValidation,
    storage::{
        LEGACY_EDIT_LIMIT, LegacyBudget, LegacyReader, MAX_MANIFEST_BYTES, MAX_NOTEBOOK_BYTES,
        StoreError, legacy_record_limit, stage_page, stage_page_file, upgrade_manifest,
        write_manifest,
    },
};

/// Version 1 held the JSON records of older notebooks.
const JSON_ARCHIVE_VERSION: u32 = 1;
const ARCHIVE_VERSION: u32 = 2;
const MAX_HEADER_BYTES: u64 = MAX_MANIFEST_BYTES + 16 * 1024;
const MAX_EXPANDED_BYTES: u64 = MAX_HEADER_BYTES + 1 + MAX_NOTEBOOK_BYTES;
pub(crate) const MAX_FILE_BYTES: u64 = MAX_EXPANDED_BYTES + MAX_EXPANDED_BYTES / 1000 + 64 * 1024;

/// A line of JSON. The page files follow it in order.
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Header {
    archive_version: u32,
    manifest: Manifest,
    page_bytes: Vec<u64>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct JsonHeader {
    #[serde(rename = "archive_version")]
    _version: u32,
    manifest: Manifest,
    journals: Vec<PageJournal>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PageJournal {
    strokes: u32,
    edits: bool,
}

/// Copy page files as they are, so only one buffer is in memory.
pub(crate) fn write(
    file: &mut File,
    manifest: &Manifest,
    page_bytes: Vec<u64>,
    open: impl Fn(u32) -> Result<File, StoreError>,
) -> Result<(), StoreError> {
    let header = Header {
        archive_version: ARCHIVE_VERSION,
        manifest: manifest.clone(),
        page_bytes,
    };
    let mut line = serde_json::to_vec(&header)?;
    if line.len() as u64 > MAX_HEADER_BYTES {
        return Err(StoreError::Size);
    }
    line.push(b'\n');
    let mut encoder = GzEncoder::new(file, Compression::fast());
    encoder.write_all(&line)?;
    for (page, &size) in manifest.pages.iter().zip(&header.page_bytes) {
        if io::copy(&mut open(page.id)?.take(size), &mut encoder)? != size {
            return Err(StoreError::Incomplete);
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
    let check = |manifest: &Manifest, format, pages| {
        if manifest.format_version != format {
            return Err(StoreError::UnsupportedVersion(manifest.format_version));
        }
        validate_id(&manifest.notebook_id)?;
        if expected.is_some_and(|id| id != manifest.notebook_id) || pages != manifest.pages.len() {
            return Err(StoreError::InvalidArchive);
        }
        Ok(())
    };
    let mut manifest = match version.archive_version {
        ARCHIVE_VERSION => {
            let header: Header = serde_json::from_slice(&record)?;
            let manifest = header.manifest;
            check(&manifest, FORMAT_VERSION, header.page_bytes.len())?;
            let total = header
                .page_bytes
                .iter()
                .try_fold(0_u64, |sum, &size| sum.checked_add(size));
            if total.is_none_or(|total| total > MAX_NOTEBOOK_BYTES) {
                return Err(StoreError::Size);
            }
            // Check the manifest before trusting its page list.
            write_manifest(directory, &manifest, false)?;
            let (mut strokes, mut samples) = (0, 0);
            for (page, size) in manifest.pages.iter().zip(header.page_bytes) {
                let used = stage_page_file(directory, page, size, &mut decoder)?;
                strokes += used.0;
                samples += used.1;
                if strokes > MAX_STROKES || samples > MAX_NOTEBOOK_SAMPLES {
                    return Err(StoreError::Size);
                }
            }
            manifest
        }
        JSON_ARCHIVE_VERSION => {
            let header: JsonHeader = serde_json::from_slice(&record)?;
            let mut manifest = header.manifest;
            check(&manifest, 2, header.journals.len())?;
            upgrade_manifest(&mut manifest)?;
            write_manifest(directory, &manifest, false)?;
            stage_json(directory, &manifest, header.journals, &mut decoder)?;
            manifest
        }
        version => return Err(StoreError::UnsupportedArchiveVersion(version)),
    };
    // Reading to EOF verifies the gzip CRC and length. The original reader then
    // exposes any bytes after the single expected gzip member.
    if !decoder.fill_buf()?.is_empty() || !decoder.into_inner().into_inner().fill_buf()?.is_empty()
    {
        return Err(StoreError::InvalidArchive);
    }
    manifest.notebook_id = new_id;
    write_manifest(directory, &manifest, true)?;
    Ok(manifest)
}

/// Convert the records of an older backup, one page at a time.
fn stage_json(
    directory: &Path,
    manifest: &Manifest,
    journals: Vec<PageJournal>,
    decoder: &mut impl BufRead,
) -> Result<(), StoreError> {
    let mut record = Vec::new();
    let mut budget = LegacyBudget::default();
    for (page, journal) in manifest.pages.iter().zip(journals) {
        let mut reader = LegacyReader::new(page, ImageValidation::Full);
        while reader.next_id() <= journal.strokes {
            read_line(decoder, &mut record, legacy_record_limit(true))?;
            // Only a paste batch may use the larger limit read above.
            if record.len() as u64 > legacy_record_limit(false)
                && !record.starts_with(b"{\"paste\":")
            {
                return Err(StoreError::Size);
            }
            #[derive(Deserialize)]
            struct RecordKind {
                paste: Option<serde::de::IgnoredAny>,
            }
            let kind: RecordKind = serde_json::from_slice(&record)?;
            reader.add(&record, kind.paste.is_some(), &mut budget)?;
            if reader.next_id() > journal.strokes + 1 {
                return Err(StoreError::InvalidArchive);
            }
        }
        let edits = if journal.edits {
            read_line(decoder, &mut record, LEGACY_EDIT_LIMIT)?;
            Some(record.as_slice())
        } else {
            None
        };
        stage_page(directory, page, &reader.finish(edits)?)?;
    }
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
