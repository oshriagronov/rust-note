//! An append-only log of checksummed records, one file per page.

use std::ops::Range;

use super::*;

const MAGIC: [u8; 8] = *b"RNPAGE\x03\n";
/// The magic followed by the generation.
pub(super) const HEADER: u64 = 16;
const FRAME_MAGIC: [u8; 4] = *b"\xa5RN\x5a";
/// Frame magic, payload length, and a checksum over the length and payload.
const FRAME_HEADER: usize = 12;

/// The part of a page file known to hold complete records. The generation
/// changes whenever the file is rewritten.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Serialize)]
pub(super) struct Log {
    pub generation: u64,
    pub len: u64,
}

pub(super) fn name(page_id: u32) -> String {
    format!("page-{page_id:010}.ink")
}

pub(super) fn page_id(name: &str) -> Option<u32> {
    let id = name.strip_prefix("page-")?.strip_suffix(".ink")?;
    (id.len() == 10).then(|| id.parse().ok())?
}

/// Encode a payload that stands alone in a file of its own.
pub(super) fn seal(payload: &[u8]) -> Result<Vec<u8>, StoreError> {
    frame(payload)
}

pub(super) fn unseal(bytes: &[u8]) -> Option<&[u8]> {
    let payload = frame_at(bytes, 0)?;
    (payload.end == bytes.len()).then(|| &bytes[payload])
}

fn checksum(length: [u8; 4], payload: &[u8]) -> [u8; 4] {
    let mut crc = flate2::Crc::new();
    crc.update(&length);
    crc.update(payload);
    crc.sum().to_le_bytes()
}

fn frame(payload: &[u8]) -> Result<Vec<u8>, StoreError> {
    if payload.is_empty() {
        return Err(StoreError::Incomplete);
    }
    let length = u32::try_from(payload.len())
        .map_err(|_| StoreError::Size)?
        .to_le_bytes();
    let mut bytes = Vec::with_capacity(FRAME_HEADER + payload.len());
    bytes.extend(FRAME_MAGIC);
    bytes.extend(length);
    bytes.extend(checksum(length, payload));
    bytes.extend(payload);
    Ok(bytes)
}

fn frame_at(bytes: &[u8], start: usize) -> Option<Range<usize>> {
    let header = bytes.get(start..start.checked_add(FRAME_HEADER)?)?;
    if header[..4] != FRAME_MAGIC {
        return None;
    }
    let length: [u8; 4] = header[4..8].try_into().unwrap();
    let start = start + FRAME_HEADER;
    let end = start.checked_add(u32::from_le_bytes(length) as usize)?;
    let payload = bytes.get(start..end)?;
    (!payload.is_empty() && header[8..] == checksum(length, payload)).then_some(start..end)
}

/// Atomically replace a page file with an optional first record.
pub(super) fn write(
    directory: &Path,
    page_id: u32,
    payload: Option<&[u8]>,
) -> Result<(Log, bool), StoreError> {
    let generation = uuid::Uuid::new_v4().as_u64_pair().0;
    let frame = payload.map(frame).transpose()?.unwrap_or_default();
    let durable = publish_with(directory, name(page_id).as_ref(), true, |file| {
        file.write_all(&MAGIC)?;
        file.write_all(&generation.to_le_bytes())?;
        file.write_all(&frame)?;
        Ok(())
    })?;
    let len = HEADER + frame.len() as u64;
    Ok((Log { generation, len }, durable))
}

pub(super) fn frame_len(payload: &[u8]) -> u64 {
    (FRAME_HEADER + payload.len()) as u64
}

/// Append one record. A failure leaves the log at its previous length.
pub(super) fn append(
    directory: &Path,
    page_id: u32,
    log: Log,
    payload: &[u8],
) -> Result<Log, StoreError> {
    let bytes = frame(payload)?;
    let mut file = OpenOptions::new()
        .read(true)
        .write(true)
        .open(directory.join(name(page_id)))?;
    let actual = file.metadata()?.len();
    if actual < log.len || read_header(&mut file)? != log.generation {
        return Err(StoreError::Incomplete);
    }
    // An interrupted append can leave part of a record behind.
    if actual > log.len {
        file.set_len(log.len)?;
    }
    let result = file
        .seek(io::SeekFrom::Start(log.len))
        .and_then(|_| file.write_all(&bytes))
        .and_then(|()| file.sync_data());
    if let Err(error) = result {
        let _ = file.set_len(log.len);
        return Err(error.into());
    }
    Ok(Log {
        len: log.len + bytes.len() as u64,
        ..log
    })
}

fn read_header(file: &mut File) -> Result<u64, StoreError> {
    let mut header = [0; HEADER as usize];
    file.read_exact(&mut header)
        .map_err(|error| match error.kind() {
            io::ErrorKind::UnexpectedEof => StoreError::Incomplete,
            _ => error.into(),
        })?;
    if header[..8] != MAGIC {
        return Err(StoreError::Incomplete);
    }
    Ok(u64::from_le_bytes(header[8..].try_into().unwrap()))
}

/// The generation and size on disk, without reading any records.
pub(super) fn stat(directory: &Path, page_id: u32) -> Result<Log, StoreError> {
    let mut file = open(directory, page_id)?;
    let len = file.metadata()?.len();
    let generation = read_header(&mut file)?;
    Ok(Log { generation, len })
}

fn open(directory: &Path, page_id: u32) -> Result<File, StoreError> {
    let path = directory.join(name(page_id));
    match fs::symlink_metadata(&path) {
        Ok(metadata) if metadata.len() > MAX_NOTEBOOK_BYTES => Err(StoreError::Size),
        Ok(metadata) if metadata.is_file() => Ok(File::open(path)?),
        Ok(_) => Err(StoreError::Incomplete),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Err(StoreError::Incomplete),
        Err(error) => Err(error.into()),
    }
}

pub(super) struct Records {
    bytes: Vec<u8>,
    payloads: Vec<Range<usize>>,
    pub log: Log,
}

impl Records {
    pub fn iter(&self) -> impl Iterator<Item = &[u8]> {
        self.payloads.iter().map(|range| &self.bytes[range.clone()])
    }
}

pub(super) fn read(directory: &Path, page_id: u32) -> Result<Records, StoreError> {
    let mut file = open(directory, page_id)?;
    let size = file.metadata()?.len();
    let generation = read_header(&mut file)?;
    file.rewind()?;
    let mut bytes = Vec::with_capacity(size as usize);
    file.take(size).read_to_end(&mut bytes)?;
    let mut end = HEADER as usize;
    let mut payloads = Vec::new();
    while let Some(payload) = frame_at(&bytes, end) {
        end = payload.end;
        payloads.push(payload);
    }
    // Only the last append can be unfinished. A complete record after the
    // damaged one means that saved data was changed.
    let rest = &bytes[end..];
    if (1..rest.len())
        .filter(|&at| rest[at..].starts_with(&FRAME_MAGIC))
        .any(|at| frame_at(rest, at).is_some())
    {
        return Err(StoreError::Incomplete);
    }
    Ok(Records {
        bytes,
        payloads,
        log: Log {
            generation,
            len: end as u64,
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn payloads(directory: &Path) -> Result<Vec<Vec<u8>>, StoreError> {
        Ok(read(directory, 1)?.iter().map(<[u8]>::to_vec).collect())
    }

    #[test]
    fn every_interrupted_append_keeps_the_records_before_it() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let (log, _) = write(path, 1, Some(b"base")).unwrap();
        let log = append(path, 1, log, b"first").unwrap();
        let complete = fs::read(path.join(name(1))).unwrap();
        let end = append(path, 1, log, b"second").unwrap();
        let all = fs::read(path.join(name(1))).unwrap();
        assert_eq!(all.len() as u64, end.len);
        for cut in complete.len()..all.len() {
            // Both a short write and one whose pages were never flushed.
            for padding in [0, all.len() - cut] {
                let mut bytes = all[..cut].to_vec();
                bytes.resize(cut + padding, 0);
                fs::write(path.join(name(1)), &bytes).unwrap();
                let records = read(path, 1).unwrap();
                assert_eq!(records.log, log);
                append(path, 1, records.log, b"again").unwrap();
                assert_eq!(payloads(path).unwrap(), [&b"base"[..], b"first", b"again"]);
            }
        }
    }

    #[test]
    fn damage_before_the_last_record_is_reported() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let (mut log, _) = write(path, 1, None).unwrap();
        assert!(payloads(path).unwrap().is_empty());
        for payload in [&b"one"[..], b"two", b"three"] {
            log = append(path, 1, log, payload).unwrap();
        }
        let all = fs::read(path.join(name(1))).unwrap();
        let last = all.len() - FRAME_HEADER - 5;
        for at in 8..last {
            let mut bytes = all.clone();
            bytes[at] ^= 0x40;
            fs::write(path.join(name(1)), &bytes).unwrap();
            if at < HEADER as usize {
                assert_ne!(read(path, 1).unwrap().log.generation, log.generation);
                assert!(append(path, 1, log, b"four").is_err());
            } else {
                assert!(matches!(read(path, 1), Err(StoreError::Incomplete)), "{at}");
            }
        }
        fs::remove_file(path.join(name(1))).unwrap();
        assert!(matches!(read(path, 1), Err(StoreError::Incomplete)));
    }
}
