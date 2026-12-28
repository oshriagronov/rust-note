use super::*;
use std::{
    collections::HashMap,
    io::{Read, Write},
};
use zip::{CompressionMethod, ZipArchive, ZipWriter, write::SimpleFileOptions};

const INDEX: &str = "library-v1.json";
const STAGING: &str = ".creating-restore";
const PLAN: &str = "publish.json";

fn invalid(_: zip::result::ZipError) -> StoreError {
    StoreError::InvalidArchive
}

impl Library {
    pub fn export_library(
        &self,
        destination: impl AsRef<Path>,
        pdf: bool,
    ) -> Result<(), StoreError> {
        let _lock = self.lock()?;
        let mut workspace = self.live_workspace()?;
        let (books, _) = self.manifests_locked(false)?;
        if pdf && books.is_empty() {
            return Err(StoreError::Incomplete);
        }
        let mut organization = std::mem::take(&mut workspace.notebooks);
        for book in &books {
            let id = &book.notebook_id;
            workspace
                .notebooks
                .insert(id.clone(), organization.remove(id).unwrap_or_default());
        }
        workspace.preferences = Preferences::default();
        let destination = destination.as_ref();
        let mut output =
            tempfile::NamedTempFile::new_in(destination.parent().ok_or(StoreError::Incomplete)?)?;
        let mut zip = ZipWriter::new(output.as_file_mut());
        let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
        if !pdf {
            let index = serde_json::to_vec(&workspace)?;
            if index.len() as u64 > MAX_WORKSPACE_BYTES {
                return Err(StoreError::Size);
            }
            zip.start_file(INDEX, options).map_err(invalid)?;
            zip.write_all(&index)?;
        }
        let scratch = Builder::new()
            .prefix(CREATE_PREFIX)
            .tempdir_in(&self.directory)?;
        let file = scratch.path().join("book");
        for (i, id) in workspace.notebooks.keys().enumerate() {
            let store = self.open_locked(id)?;
            if pdf {
                let title: String = store
                    .notebook()
                    .manifest()
                    .title
                    .chars()
                    .take(60)
                    .map(|c| {
                        if c.is_control() || r#"<>:"/\|?*"#.contains(c) {
                            '_'
                        } else {
                            c
                        }
                    })
                    .collect();
                zip.start_file(format!("{} - {title}.pdf", i + 1), options)
                    .map_err(invalid)?;
                zip.write_all(&crate::pdf::export(&store, None)?)?;
            } else {
                zip.start_file(format!("{id}.rustnote"), options)
                    .map_err(invalid)?;
                store.write_archive(&file)?;
                io::copy(&mut File::open(&file)?, &mut zip)?;
                fs::remove_file(&file)?;
            }
        }
        zip.finish().map_err(invalid)?.sync_all()?;
        output.persist_noclobber(destination).map_err(|e| e.error)?;
        Ok(())
    }

    pub fn restore_library(&self, source: impl AsRef<Path>) -> Result<bool, StoreError> {
        let _lock = self.lock()?;
        let mut zip = ZipArchive::new(io::BufReader::new(File::open(source)?)).map_err(invalid)?;
        let mut bytes = Vec::new();
        zip.by_name(INDEX)
            .map_err(invalid)?
            .take(MAX_WORKSPACE_BYTES + 1)
            .read_to_end(&mut bytes)?;
        if bytes.len() as u64 > MAX_WORKSPACE_BYTES {
            return Err(StoreError::Size);
        }
        let incoming: Workspace = serde_json::from_slice(&bytes)?;
        incoming.validate()?;
        if zip.len() != incoming.notebooks.len() + 1 {
            return Err(StoreError::InvalidArchive);
        }
        let mut target = self.live_workspace()?;
        let folders: HashMap<_, _> = incoming
            .folders
            .keys()
            .map(|id| (id.clone(), Uuid::new_v4().to_string()))
            .collect();
        for (old, mut folder) in incoming.folders {
            folder.id = folders[&old].clone();
            folder.parent_id = folder.parent_id.map(|id| folders[&id].clone());
            target.folders.insert(folder.id.clone(), folder);
        }
        let staging = self.directory.join(STAGING);
        fs::create_dir(&staging)?;
        let result = (|| {
            let mut ids = Vec::new();
            let file = staging.join("book");
            for (old, mut org) in incoming.notebooks {
                let (id, _) = self.new_notebook_path()?;
                let path = staging.join(&id);
                fs::create_dir(&path)?;
                let mut entry = zip
                    .by_name(&format!("{old}.rustnote"))
                    .map_err(invalid)?
                    .take(crate::archive::MAX_FILE_BYTES + 1);
                io::copy(&mut entry, &mut File::create(&file)?)?;
                crate::archive::stage(&file, &path, id.clone(), Some(&old))?;
                fs::remove_file(&file)?;
                File::open(&path)?.sync_all()?;
                org.folder_id = org.folder_id.map(|key| folders[&key].clone());
                target.notebooks.insert(id.clone(), org);
                ids.push(id);
            }
            target.validate()?;
            if serde_json::to_vec(&target)?.len() as u64 > MAX_WORKSPACE_BYTES {
                return Err(StoreError::Size);
            }
            if !publish(&staging, PLAN, &serde_json::to_vec(&ids)?, false)? {
                return Err(StoreError::Incomplete);
            }
            let root = File::open(&self.directory)?;
            root.sync_all()?;
            for id in ids {
                fs::rename(staging.join(&id), self.directory.join(id))?;
            }
            root.sync_all()?;
            target.write(&self.directory)
        })();
        let cleanup = self.finish_restore();
        result.map(|durable| durable && cleanup.is_ok())
    }

    // The atomic workspace replacement commits every new ID together. A crash
    // before that point leaves only unreferenced copies to roll back.
    pub(super) fn finish_restore(&self) -> Result<(), StoreError> {
        let staging = self.directory.join(STAGING);
        if !path_exists(&staging)? {
            return Ok(());
        }
        let plan = staging.join(PLAN);
        if path_exists(&plan)? {
            let ids: Vec<String> =
                serde_json::from_slice(&read_limited(&plan, MAX_WORKSPACE_BYTES)?)?;
            let workspace = Workspace::read(&self.directory)?;
            for id in ids {
                let path = self.path_for_id(&id)?;
                if !workspace.notebooks.contains_key(&id) && path_exists(&path)? {
                    fs::rename(path, staging.join(id))?;
                }
            }
            File::open(&self.directory)?.sync_all()?;
        }
        fs::remove_dir_all(staging)?;
        Ok(())
    }
}
