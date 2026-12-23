use super::*;

// The marker is the commit point. Keep both staged files until the target
// entries are durable and the removal of the marker has been synced.
const MARKER: &str = "page-transfer.json";
const STAGED: [&str; 2] = [".pending-transfer-0", ".pending-transfer-1"];

#[derive(Deserialize, Serialize, PartialEq, Eq)]
pub(super) enum Target {
    Edits(u32),
    Paste(Option<u32>, u32),
}

impl Target {
    fn name_and_limit(&self) -> (String, u64) {
        match *self {
            Self::Edits(page) => (edit::file_name(page), edit::MAX_BYTES),
            Self::Paste(page, first) => (paste_name(page, first), MAX_STROKE_BYTES),
        }
    }
}

pub(super) fn commit(
    directory: &Path,
    [(first, first_bytes), (second, second_bytes)]: [(Target, &[u8]); 2],
) -> Result<bool, StoreError> {
    finish(directory)?;
    for target in [&first, &second] {
        if matches!(target, Target::Paste(..))
            && directory.join(target.name_and_limit().0).try_exists()?
        {
            return Err(StoreError::Incomplete);
        }
    }
    File::open(directory)?.sync_all()?;
    let marker = serde_json::to_vec(&[first, second])?;
    for (name, bytes) in STAGED.into_iter().zip([first_bytes, second_bytes]) {
        if !publish_record(directory, name, bytes, true)? {
            return Err(StoreError::Incomplete);
        }
    }
    publish_record(directory, MARKER, &marker, false)?;
    // Once published, the move is visible to this session. Recovery can
    // install the files again if a sync or replacement fails here.
    Ok(finish(directory).is_ok())
}

pub(super) fn finish(directory: &Path) -> Result<(), StoreError> {
    let marker = directory.join(MARKER);
    let bytes = match read_limited(&marker, 256) {
        Ok(bytes) => bytes,
        Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    let targets: [Target; 2] = serde_json::from_slice(&bytes)?;
    if targets[0] == targets[1] {
        return Err(StoreError::Incomplete);
    }
    let parent = File::open(directory)?;
    parent.sync_all()?;
    let replacements = targets
        .iter()
        .zip(STAGED)
        .map(|(target, staged)| {
            let (name, limit) = target.name_and_limit();
            Ok((name, read_limited(&directory.join(staged), limit)?))
        })
        .collect::<Result<Vec<_>, StoreError>>()?;
    for (name, bytes) in replacements {
        if !publish_record(directory, &name, &bytes, true)? {
            return Err(StoreError::Incomplete);
        }
    }
    fs::remove_file(marker)?;
    parent.sync_all()?;
    for staged in STAGED {
        let _ = fs::remove_file(directory.join(staged));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finishes_an_interrupted_publication_before_reusing_staging_files() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path();
        let first = Target::Edits(1);
        let second = Target::Paste(Some(2), 1);
        let first_name = first.name_and_limit().0;
        let second_name = second.name_and_limit().0;

        fs::write(path.join(&first_name), b"new first").unwrap();
        fs::write(path.join(STAGED[0]), b"new first").unwrap();
        fs::write(path.join(STAGED[1]), b"new second").unwrap();
        fs::write(
            path.join(MARKER),
            serde_json::to_vec(&[first, second]).unwrap(),
        )
        .unwrap();

        finish(path).unwrap();
        finish(path).unwrap();
        assert_eq!(fs::read(path.join(first_name)).unwrap(), b"new first");
        assert_eq!(fs::read(path.join(second_name)).unwrap(), b"new second");
        assert!(!path.join(MARKER).exists());
        assert!(STAGED.iter().all(|stage| !path.join(stage).exists()));
    }
}
