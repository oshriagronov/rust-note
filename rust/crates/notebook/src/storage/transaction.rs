use super::{page_file::Log, *};

// The marker holds both records and is the commit point. Recovery appends
// them again at their recorded offsets, so repeating it is harmless.
const MARKER: &str = "page-transfer.bin";
const MAX_MARKER_BYTES: u64 = 2 * MAX_RECORD_BYTES + 1024;

#[derive(Deserialize, Serialize)]
struct Append {
    page: u32,
    log: Log,
    payload: Bytes,
}

pub(super) fn commit(
    directory: &Path,
    appends: [(u32, Log, Vec<u8>); 2],
) -> Result<bool, StoreError> {
    finish(directory)?;
    let appends = appends.map(|(page, log, payload)| Append {
        page,
        log,
        payload: Bytes(payload),
    });
    let marker = rmp_serde::to_vec(&appends)?;
    if marker.len() as u64 > MAX_MARKER_BYTES {
        return Err(StoreError::Size);
    }
    publish_record(directory, MARKER, &marker, false)?;
    // Once published, the move is visible to this session. Recovery can
    // append the records again if a write or sync fails here.
    Ok(finish(directory).is_ok())
}

pub(super) fn finish(directory: &Path) -> Result<(), StoreError> {
    let marker = directory.join(MARKER);
    let bytes = match read_limited(&marker, MAX_MARKER_BYTES) {
        Ok(bytes) => bytes,
        Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    let appends: [Append; 2] = rmp_serde::from_slice(&bytes)?;
    if appends[0].page == appends[1].page {
        return Err(StoreError::Incomplete);
    }
    let parent = File::open(directory)?;
    parent.sync_all()?;
    for append in appends {
        page_file::append(directory, append.page, append.log, &append.payload.0)?;
    }
    fs::remove_file(marker)?;
    parent.sync_all()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recovery_finishes_a_move_from_every_interruption() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let logs = [1, 2].map(|page| page_file::write(path, page, Some(b"base")).unwrap().0);
        let before = [1, 2].map(|page| fs::read(path.join(page_file::name(page))).unwrap());
        let appends = || {
            [
                (1, logs[0], b"erase".to_vec()),
                (2, logs[1], b"paste".to_vec()),
            ]
        };
        assert!(commit(path, appends()).unwrap());
        let after = [1, 2].map(|page| fs::read(path.join(page_file::name(page))).unwrap());
        assert!(!path.join(MARKER).exists());

        let marker = rmp_serde::to_vec(&appends().map(|(page, log, payload)| Append {
            page,
            log,
            payload: Bytes(payload),
        }))
        .unwrap();
        for first in before[0].len()..=after[0].len() {
            for second in before[1].len()..=after[1].len() {
                fs::write(path.join(page_file::name(1)), &after[0][..first]).unwrap();
                fs::write(path.join(page_file::name(2)), &after[1][..second]).unwrap();
                fs::write(path.join(MARKER), &marker).unwrap();
                finish(path).unwrap();
                finish(path).unwrap();
                for (page, expected) in [1, 2].into_iter().zip(&after) {
                    assert_eq!(
                        &fs::read(path.join(page_file::name(page))).unwrap(),
                        expected
                    );
                }
            }
        }
    }
}
