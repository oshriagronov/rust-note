mod backup;
#[cfg(any(test, feature = "filled-notebooks"))]
pub(crate) mod filled_notebooks;

use std::{
    collections::HashSet,
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use tempfile::Builder;
use uuid::{Uuid, Variant, Version};

use crate::{
    document::{DEFAULT_TITLE, LEGACY_NOTEBOOK_ID, Manifest, Page, now_ms},
    ink::StrokeGeometry,
    storage::{
        MANIFEST, PENDING_PREFIX, Store, StoreError, check_notebook, lock_directory, lock_notebook,
        modified_ms, open_manifest, preview, publish, read_limited, read_manifest, write_manifest,
    },
    workspace::{
        Folder, MAX_WORKSPACE_BYTES, Organization, Preferences, WORKSPACE_FILE, Workspace,
    },
};

const LIBRARY_DIRECTORY: &str = "notebooks-v1";
const LEGACY_DIRECTORY: &str = "notebook-v1";
const LIBRARY_LOCK: &str = ".library.lock";
const CREATE_PREFIX: &str = ".creating-";
const DELETED_PREFIX: &str = ".deleted-";
const FOLDER_DELETION_FILE: &str = ".folder-deletion.json";

const PURGING_PREFIX: &str = ".deleted-purging-";

pub struct Library {
    directory: PathBuf,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct NotebookEntry {
    pub id: String,
    pub title: String,
}

pub struct NotebookChange {
    pub entry: NotebookEntry,
    /// The change is visible. False means the filesystem did not confirm the directory sync.
    pub durable: bool,
}

pub struct WorkspaceNotebook {
    pub cover: Option<crate::document::Cover>,
    pub entry: NotebookEntry,
    pub organization: Organization,
    pub created_ms: i64,
    pub modified_ms: i64,
    pub infinite_canvas: bool,
    pub page_count: u32,
}

pub struct WorkspaceSnapshot {
    pub notebooks: Vec<WorkspaceNotebook>,
    pub unreadable_notebooks: u32,
    pub folders: Vec<Folder>,
    pub preferences: Preferences,
}

pub enum FolderContents {
    MoveUp,
    Delete,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct FolderDeletion {
    folder_id: String,
    notebook_ids: Vec<String>,
}

impl Library {
    pub fn open(application_support: impl AsRef<Path>) -> Result<Self, StoreError> {
        let support = application_support.as_ref();
        let library = Self {
            directory: support.join(LIBRARY_DIRECTORY),
        };
        match fs::create_dir(&library.directory) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error.into()),
        }

        let _lock = library.lock()?;
        library.migrate_legacy(support)?;
        // Finish only removals already confirmed and staged before interruption.
        for child in fs::read_dir(&library.directory)? {
            let child = child?;
            if child
                .file_name()
                .to_str()
                .and_then(|name| name.strip_prefix(PURGING_PREFIX))
                .is_some_and(|id| validate_id(id).is_ok())
                && child.file_type()?.is_dir()
            {
                let _ = fs::remove_dir_all(child.path());
            }
        }
        // Confirm both directory entries after migration, including a retry.
        File::open(&library.directory)?.sync_all()?;
        File::open(support)?.sync_all()?;
        Ok(library)
    }

    pub fn list(&self) -> Result<Vec<NotebookEntry>, StoreError> {
        let _lock = self.lock()?;
        self.list_locked()
    }

    pub fn workspace(&self) -> Result<WorkspaceSnapshot, StoreError> {
        let _lock = self.lock()?;
        let mut workspace = Workspace::read(&self.directory)?;
        let (manifests, unreadable_notebooks) = self.manifests_locked(true)?;
        let notebooks = manifests
            .into_iter()
            .map(|manifest| {
                Ok(WorkspaceNotebook {
                    modified_ms: modified_ms(
                        &self.directory.join(&manifest.notebook_id),
                        &manifest,
                    )?,
                    created_ms: manifest.created_ms,
                    infinite_canvas: manifest.infinite_canvas,
                    page_count: manifest.pages.len() as u32,
                    organization: workspace
                        .notebooks
                        .remove(&manifest.notebook_id)
                        .unwrap_or_default(),
                    entry: entry_from_manifest(&manifest),
                    cover: manifest.cover,
                })
            })
            .collect::<Result<_, StoreError>>()?;
        Ok(WorkspaceSnapshot {
            notebooks,
            unreadable_notebooks,
            folders: workspace.folders.into_values().collect(),
            preferences: workspace.preferences,
        })
    }

    pub fn thumbnail(
        &self,
        id: &str,
    ) -> Result<(Page, Vec<StrokeGeometry>, crate::edit::Paper), StoreError> {
        let path = self.active_path(id)?;
        let manifest = manifest_for_id(&path, id)?;
        let (strokes, paper) = preview(&path, &manifest)?;
        let page = manifest
            .pages
            .into_iter()
            .next()
            .ok_or(StoreError::InvalidManifest)?;
        Ok((page, strokes, paper))
    }

    pub fn create_folder(
        &self,
        name: String,
        parent_id: Option<String>,
        color: Option<u32>,
        emoji: Option<String>,
    ) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            workspace.create_folder(name, parent_id, color, emoji)?;
            Ok(())
        })
    }

    pub fn edit_folder(
        &self,
        id: &str,
        name: &str,
        color: Option<u32>,
        emoji: Option<String>,
    ) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            let folder = workspace
                .folders
                .get_mut(id)
                .ok_or(StoreError::FolderNotFound)?;
            folder.name = name.trim().to_owned();
            folder.color = color;
            folder.emoji = emoji;
            Ok(())
        })
    }

    pub fn move_folder(&self, id: &str, parent_id: Option<String>) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            workspace.check_folder(parent_id.as_deref())?;
            let folder = workspace
                .folders
                .get_mut(id)
                .ok_or(StoreError::FolderNotFound)?;
            // Workspace validation checks cycles and the depth of every descendant before publication.
            folder.parent_id = parent_id;
            Ok(())
        })
    }

    pub fn delete_folder(&self, id: &str, contents: FolderContents) -> Result<bool, StoreError> {
        let _lock = self.lock()?;
        let mut workspace = self.live_workspace()?;
        let Some(folder) = workspace.folders.get(id) else {
            return Ok(true);
        };
        let parent = folder.parent_id.clone();
        let mut removed = HashSet::from([id.to_owned()]);
        let delete_contents = matches!(contents, FolderContents::Delete);
        if delete_contents {
            for folder in workspace.folders.values() {
                let mut ancestors = std::iter::successors(folder.parent_id.as_ref(), |parent_id| {
                    workspace.folders.get(*parent_id)?.parent_id.as_ref()
                });
                if ancestors.any(|ancestor| ancestor == id) {
                    removed.insert(folder.id.clone());
                }
            }
        }
        workspace.folders.retain(|folder_id, folder| {
            if folder.parent_id.as_deref() == Some(id) {
                folder.parent_id.clone_from(&parent);
            }
            !removed.contains(folder_id)
        });

        let mut deletion = FolderDeletion {
            folder_id: id.to_owned(),
            notebook_ids: Vec::new(),
        };
        let mut moves = Vec::new();
        for (book_id, organization) in &mut workspace.notebooks {
            if !organization
                .folder_id
                .as_ref()
                .is_some_and(|id| removed.contains(id))
            {
                continue;
            }
            organization.folder_id.clone_from(&parent);
            if delete_contents && path_exists(&self.path_for_id(book_id)?)? {
                let active = self.active_path(book_id)?;
                let deleted = self.deleted_path(book_id)?;
                if path_exists(&deleted)? {
                    return Err(StoreError::Incomplete);
                }
                // Opening a new editor also takes the library lock, so this
                // check can release each writer before checking the next one.
                let _writer = lock_notebook(&active)?;
                manifest_for_id(&active, book_id)?;
                moves.push((active, deleted));
                deletion.notebook_ids.push(book_id.clone());
            }
        }
        if moves.is_empty() {
            return workspace.write(&self.directory);
        }

        // The old workspace remains the rollback marker until every rename is durable.
        let bytes = serde_json::to_vec(&deletion)?;
        if !publish(&self.directory, FOLDER_DELETION_FILE, &bytes, false)? {
            return Err(io::Error::other("Could not sync the folder deletion record").into());
        }
        let result = (|| {
            for (active, deleted) in moves {
                fs::rename(active, deleted)?;
            }
            File::open(&self.directory)?.sync_all()?;
            workspace.write(&self.directory)
        })();
        match result {
            Ok(durable) => Ok(durable && self.clear_folder_deletion().is_ok()),
            Err(error) => {
                self.rollback_folder_deletion(&deletion)?;
                Err(error)
            }
        }
    }

    pub fn move_notebook(&self, id: &str, folder_id: Option<String>) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            self.active_path(id)?;
            workspace.check_folder(folder_id.as_deref())?;
            workspace
                .notebooks
                .entry(id.to_owned())
                .or_default()
                .folder_id = folder_id;
            Ok(())
        })
    }

    pub fn set_favorite(&self, id: &str, favorite: bool) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            self.active_path(id)?;
            workspace
                .notebooks
                .entry(id.to_owned())
                .or_default()
                .favorite = favorite;
            Ok(())
        })
    }

    pub fn mark_opened(&self, id: &str) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            self.active_path(id)?;
            workspace
                .notebooks
                .entry(id.to_owned())
                .or_default()
                .opened_ms = Some(now_ms());
            Ok(())
        })
    }

    pub fn remember_page(&self, id: &str, page_id: u32) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            self.active_path(id)?;
            workspace
                .notebooks
                .entry(id.to_owned())
                .or_default()
                .last_viewed_page = Some(page_id);
            Ok(())
        })
    }

    pub fn set_preferences(&self, preferences: Preferences) -> Result<bool, StoreError> {
        self.update_workspace(|workspace| {
            workspace.preferences = preferences;
            Ok(())
        })
    }

    fn update_workspace(
        &self,
        update: impl FnOnce(&mut Workspace) -> Result<(), StoreError>,
    ) -> Result<bool, StoreError> {
        let _lock = self.lock()?;
        let mut workspace = self.live_workspace()?;
        update(&mut workspace)?;
        workspace.write(&self.directory)
    }

    fn live_workspace(&self) -> Result<Workspace, StoreError> {
        let mut workspace = Workspace::read(&self.directory)?;
        let mut stale = Vec::new();
        for id in workspace.notebooks.keys() {
            if !path_exists(&self.path_for_id(id)?)? && !path_exists(&self.deleted_path(id)?)? {
                stale.push(id.clone());
            }
        }
        for id in stale {
            workspace.notebooks.remove(&id);
        }
        Ok(workspace)
    }

    pub fn create(&self, title: &str) -> Result<NotebookChange, StoreError> {
        self.create_in_folder(title, None)
    }

    pub fn create_in_folder(
        &self,
        title: &str,
        folder_id: Option<&str>,
    ) -> Result<NotebookChange, StoreError> {
        self.create_with_layout(title, folder_id, false)
    }

    pub fn create_with_layout(
        &self,
        title: &str,
        folder_id: Option<&str>,
        infinite_canvas: bool,
    ) -> Result<NotebookChange, StoreError> {
        self.create_with_cover(title, folder_id, infinite_canvas, None)
    }

    pub fn create_with_cover(
        &self,
        title: &str,
        folder_id: Option<&str>,
        infinite_canvas: bool,
        cover: Option<crate::document::Cover>,
    ) -> Result<NotebookChange, StoreError> {
        let _lock = self.lock()?;
        let (store, durable) =
            self.create_store_locked(title, folder_id, infinite_canvas, cover)?;
        Ok(NotebookChange {
            entry: entry_from_manifest(store.notebook().manifest()),
            durable,
        })
    }

    /// Publish only after every source page has been imported successfully.
    pub fn import_document(
        &self,
        title: &str,
        paths: Vec<crate::media::StagedPage>,
    ) -> Result<(Store, bool), StoreError> {
        let _lock = self.lock()?;
        let (id, path) = self.new_notebook_path()?;
        let temporary = Builder::new()
            .prefix(CREATE_PREFIX)
            .tempdir_in(&self.directory)?;
        let manifest = Manifest::new(id, title.into());
        let mut store = Store::create(temporary.path(), &manifest)?;
        store.stage_pages(paths, true)?;
        File::open(temporary.path())?.sync_all()?;
        store.relocate(&path)?;
        // Keep the validated pages and writer lock for the editor instead of
        // replaying the entire newly published journal from disk.
        Ok((store, sync_directory(&self.directory)))
    }

    pub fn open_default(&self) -> Result<Store, StoreError> {
        let _lock = self.lock()?;
        let entries = self.list_locked()?;
        let id = match entries.first() {
            Some(entry) => &entry.id,
            None => {
                return self
                    .create_store_locked(DEFAULT_TITLE, None, false, None)
                    .map(|(store, _)| store);
            }
        };
        self.open_locked(id)
    }

    pub fn open_notebook(&self, id: &str) -> Result<Store, StoreError> {
        let _lock = self.lock()?;
        self.open_locked(id)
    }

    pub fn wait_for_notebook(&self, id: &str, timeout: Duration) -> Result<Store, StoreError> {
        // An outgoing editor can still have bridge calls in flight. Release
        // the library lock between attempts and revalidate the path each time.
        let deadline = Instant::now() + timeout;
        let mut delay = Duration::from_millis(5);
        loop {
            match self.open_notebook(id) {
                Err(StoreError::Busy | StoreError::LibraryBusy) if Instant::now() < deadline => {
                    thread::sleep(delay.min(deadline.saturating_duration_since(Instant::now())));
                    delay = (delay * 2).min(Duration::from_millis(50));
                }
                result => return result,
            }
        }
    }

    pub fn export_backup(&self, id: &str, destination: impl AsRef<Path>) -> Result<(), StoreError> {
        self.open_notebook(id)?.write_archive(destination.as_ref())
    }

    /// Restore as a new, unfiled notebook. The source and existing notebook IDs stay intact.
    pub fn restore_backup(&self, source: impl AsRef<Path>) -> Result<NotebookChange, StoreError> {
        let _lock = self.lock()?;
        let (id, path) = self.new_notebook_path()?;
        let temporary = Builder::new()
            .prefix(CREATE_PREFIX)
            .tempdir_in(&self.directory)?;
        let manifest = crate::archive::stage(source.as_ref(), temporary.path(), id, None)?;
        File::open(temporary.path())?.sync_all()?;
        fs::rename(temporary.path(), &path)?;
        Ok(NotebookChange {
            entry: entry_from_manifest(&manifest),
            durable: sync_directory(&self.directory),
        })
    }

    pub fn rename(&self, id: &str, title: &str) -> Result<NotebookChange, StoreError> {
        let _library_lock = self.lock()?;
        let path = self.active_path(id)?;
        let _writer_lock = lock_notebook(&path)?;
        manifest_for_id(&path, id)?;
        // An older notebook is converted first, which also validates it.
        let mut manifest = open_manifest(&path)?;
        manifest.title = title.into();
        let durable = write_manifest(&path, &manifest, true)?;
        Ok(NotebookChange {
            entry: entry_from_manifest(&manifest),
            durable,
        })
    }

    /// Move a closed notebook out of the active library and retain its files for recovery.
    pub fn delete(&self, id: &str) -> Result<bool, StoreError> {
        let _library_lock = self.lock()?;
        let path = self.path_for_id(id)?;
        let deleted = self.directory.join(format!("{DELETED_PREFIX}{id}"));
        if path_exists(&deleted)? {
            return if path_exists(&path)? {
                Err(StoreError::Incomplete)
            } else {
                Ok(sync_directory(&self.directory))
            };
        }
        let path = self.active_path(id)?;
        let _writer_lock = lock_notebook(&path)?;
        manifest_for_id(&path, id)?;
        fs::rename(path, deleted)?;
        Ok(sync_directory(&self.directory))
    }

    fn deleted_path(&self, id: &str) -> Result<PathBuf, StoreError> {
        validate_id(id)?;
        Ok(self.directory.join(format!("{DELETED_PREFIX}{id}")))
    }

    pub fn recently_deleted(&self) -> Result<Vec<NotebookEntry>, StoreError> {
        let _lock = self.lock()?;
        let mut entries = Vec::new();
        for child in fs::read_dir(&self.directory)? {
            let child = child?;
            let name = child.file_name();
            let Some(id) = name
                .to_str()
                .and_then(|name| name.strip_prefix(DELETED_PREFIX))
            else {
                continue;
            };
            if validate_id(id).is_err() || !child.file_type()?.is_dir() {
                continue;
            }
            match manifest_for_id(&child.path(), id) {
                Ok(manifest) => entries.push(entry_from_manifest(&manifest)),
                Err(error) if unreadable_manifest(&error) => continue,
                Err(error) => return Err(error),
            }
        }
        entries.sort_by(|a, b| (&a.title, &a.id).cmp(&(&b.title, &b.id)));
        Ok(entries)
    }

    pub fn recover_deleted(&self, id: &str) -> Result<bool, StoreError> {
        let _lock = self.lock()?;
        let path = self.checked_deleted_path(id)?;
        let _writer = lock_notebook(&path)?;
        manifest_for_id(&path, id)?;
        check_notebook(&path)?;
        fs::rename(path, self.path_for_id(id)?)?;
        Ok(sync_directory(&self.directory))
    }

    pub fn purge_deleted(&self, id: &str) -> Result<bool, StoreError> {
        let _lock = self.lock()?;
        let path = self.checked_deleted_path(id)?;
        let _writer = lock_notebook(&path)?;
        manifest_for_id(&path, id)?;
        let staged = self.directory.join(format!("{PURGING_PREFIX}{id}"));
        if path_exists(&staged)? {
            return Err(StoreError::Incomplete);
        }
        fs::rename(path, &staged)?;
        File::open(&self.directory)?.sync_all()?;
        fs::remove_dir_all(staged)?;
        Ok(sync_directory(&self.directory))
    }

    fn checked_deleted_path(&self, id: &str) -> Result<PathBuf, StoreError> {
        let deleted = self.deleted_path(id)?;
        if path_exists(&self.path_for_id(id)?)? || !fs::symlink_metadata(&deleted)?.is_dir() {
            return Err(StoreError::Incomplete);
        }
        Ok(deleted)
    }

    fn lock(&self) -> Result<File, StoreError> {
        let lock = lock_directory(&self.directory, LIBRARY_LOCK).map_err(|error| match error {
            StoreError::Busy => StoreError::LibraryBusy,
            other => other,
        })?;
        let path = self.directory.join(FOLDER_DELETION_FILE);
        if path_exists(&path)? {
            let bytes = read_limited(&path, MAX_WORKSPACE_BYTES)?;
            let deletion: FolderDeletion = serde_json::from_slice(&bytes)?;
            if Workspace::read(&self.directory)?
                .folders
                .contains_key(&deletion.folder_id)
            {
                self.rollback_folder_deletion(&deletion)?;
            } else {
                self.clear_folder_deletion()?;
            }
        }
        self.finish_restore()?;
        Ok(lock)
    }

    fn rollback_folder_deletion(&self, deletion: &FolderDeletion) -> Result<(), StoreError> {
        for id in &deletion.notebook_ids {
            let active = self.path_for_id(id)?;
            let deleted = self.deleted_path(id)?;
            match (path_exists(&active)?, path_exists(&deleted)?) {
                (true, false) => {}
                (false, true) => fs::rename(deleted, active)?,
                _ => return Err(StoreError::Incomplete),
            }
        }
        self.clear_folder_deletion()
    }

    fn clear_folder_deletion(&self) -> Result<(), StoreError> {
        let parent = File::open(&self.directory)?;
        parent.sync_all()?;
        fs::remove_file(self.directory.join(FOLDER_DELETION_FILE))?;
        parent.sync_all()?;
        Ok(())
    }

    fn list_locked(&self) -> Result<Vec<NotebookEntry>, StoreError> {
        let mut entries: Vec<_> = self
            .manifests_locked(false)?
            .0
            .iter()
            .map(entry_from_manifest)
            .collect();
        entries.sort_unstable_by(|a, b| {
            (a.id != LEGACY_NOTEBOOK_ID, &a.id).cmp(&(b.id != LEGACY_NOTEBOOK_ID, &b.id))
        });
        Ok(entries)
    }

    fn manifests_locked(&self, skip_unreadable: bool) -> Result<(Vec<Manifest>, u32), StoreError> {
        let mut manifests = Vec::new();
        let mut unreadable = 0;
        for child in fs::read_dir(&self.directory)? {
            let child = child?;
            let name = child.file_name();
            let id = name.to_str().ok_or(StoreError::Incomplete)?;
            if matches!(id, LIBRARY_LOCK | WORKSPACE_FILE)
                || id.starts_with(CREATE_PREFIX)
                || id.starts_with(DELETED_PREFIX)
                || id.starts_with(PENDING_PREFIX)
            {
                continue;
            }
            validate_id(id)?;
            if !child.file_type()?.is_dir() {
                return Err(StoreError::Incomplete);
            }
            match manifest_for_id(&child.path(), id) {
                Ok(manifest) => manifests.push(manifest),
                Err(error) if skip_unreadable && unreadable_manifest(&error) => unreadable += 1,
                Err(error) => return Err(error),
            }
        }
        Ok((manifests, unreadable))
    }

    fn new_notebook_path(&self) -> Result<(String, PathBuf), StoreError> {
        let id = Uuid::new_v4().to_string();
        let path = self.directory.join(&id);
        if path_exists(&path)?
            || path_exists(&self.directory.join(format!("{DELETED_PREFIX}{id}")))?
        {
            return Err(io::Error::from(io::ErrorKind::AlreadyExists).into());
        }
        Ok((id, path))
    }

    fn create_store_locked(
        &self,
        title: &str,
        folder_id: Option<&str>,
        infinite_canvas: bool,
        cover: Option<crate::document::Cover>,
    ) -> Result<(Store, bool), StoreError> {
        let (id, path) = self.new_notebook_path()?;
        let temporary = Builder::new()
            .prefix(CREATE_PREFIX)
            .tempdir_in(&self.directory)?;
        let mut manifest = Manifest::new(id.clone(), title.into());
        manifest.cover = cover;
        let mut workspace = self.live_workspace()?;
        let defaults = workspace.preferences.editor.as_ref();
        let page = &mut manifest.pages[0];
        if infinite_canvas {
            manifest.infinite_canvas = true;
            page.width = crate::document::MAX_PAGE_DIMENSION;
            page.height = crate::document::MAX_PAGE_DIMENSION;
        } else if let Some(d) = defaults {
            (page.width, page.height) = match d.page_size {
                1 => (768., 994.),
                2 => (768., 1086.),
                _ => (768., 1024.),
            };
            if d.landscape {
                std::mem::swap(&mut page.width, &mut page.height);
            }
        }
        if let Some(d) = defaults {
            use crate::edit::Paper;
            if d.paper_rgb != 0xfffefa {
                page.background = crate::document::Background::Tint(d.paper_rgb);
            }
            if d.paper != 0 {
                let paper = [
                    Paper::Blank,
                    Paper::Lined,
                    Paper::Grid,
                    Paper::Dots,
                    Paper::DenseGrid,
                ][d.paper as usize];
                manifest.layout = Some(crate::document::PageLayout {
                    original: 1,
                    last_id: 1,
                    history_floor: 0,
                    undo_floor: 0,
                    retained_template: Some((1, paper)),
                });
            }
        }
        let mut store = Store::create(temporary.path(), &manifest)?;
        let organization_durable = if let Some(folder_id) = folder_id {
            workspace.check_folder(Some(folder_id))?;
            // Publish membership first. Without an active directory an interrupted
            // creation is invisible and its unused metadata can be pruned on retry.
            workspace.notebooks.insert(
                id,
                Organization {
                    folder_id: Some(folder_id.to_owned()),
                    ..Organization::default()
                },
            );
            workspace.write(&self.directory)?
        } else {
            true
        };
        store.relocate(&path)?;
        Ok((
            store,
            sync_directory(&self.directory) && organization_durable,
        ))
    }

    fn open_locked(&self, id: &str) -> Result<Store, StoreError> {
        let path = self.active_path(id)?;
        let store = Store::open(path)?;
        if store.notebook().manifest().notebook_id != id {
            return Err(StoreError::InvalidManifest);
        }
        Ok(store)
    }

    fn active_path(&self, id: &str) -> Result<PathBuf, StoreError> {
        let path = self.path_for_id(id)?;
        match fs::symlink_metadata(&path) {
            Ok(metadata) if metadata.is_dir() => Ok(path),
            Ok(_) => Err(StoreError::Incomplete),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                Err(StoreError::NotebookNotFound)
            }
            Err(error) => Err(error.into()),
        }
    }

    fn path_for_id(&self, id: &str) -> Result<PathBuf, StoreError> {
        validate_id(id)?;
        Ok(self.directory.join(id))
    }

    fn migrate_legacy(&self, support: &Path) -> Result<(), StoreError> {
        let source = support.join(LEGACY_DIRECTORY);
        if !path_exists(&source)? {
            return Ok(());
        }
        if !fs::symlink_metadata(&source)?.is_dir() {
            return Err(StoreError::Incomplete);
        }

        let target = self.directory.join(LEGACY_NOTEBOOK_ID);
        let deleted = self
            .directory
            .join(format!("{DELETED_PREFIX}{LEGACY_NOTEBOOK_ID}"));
        if path_exists(&target)? || path_exists(&deleted)? {
            return Err(StoreError::MigrationConflict);
        }

        let mut store = if path_exists(&source.join(MANIFEST))? {
            Store::open(&source)?
        } else {
            // The first version could leave an empty directory after an interrupted first launch.
            // Store::create refuses to initialize it if any committed stroke is already present.
            Store::create(&source, &Manifest::default())?
        };
        if store.notebook().manifest().notebook_id != LEGACY_NOTEBOOK_ID {
            return Err(StoreError::InvalidManifest);
        }
        store.relocate(&target)
    }
}

pub(crate) fn validate_id(id: &str) -> Result<(), StoreError> {
    if id == LEGACY_NOTEBOOK_ID
        || Uuid::parse_str(id).is_ok_and(|uuid| {
            uuid.get_variant() == Variant::RFC4122
                && uuid.get_version() == Some(Version::Random)
                && uuid.hyphenated().to_string() == id
        })
    {
        Ok(())
    } else {
        Err(StoreError::InvalidNotebookId)
    }
}

fn manifest_for_id(path: &Path, id: &str) -> Result<Manifest, StoreError> {
    let manifest = read_manifest(path)?;
    if manifest.notebook_id != id {
        return Err(StoreError::InvalidManifest);
    }
    Ok(manifest)
}

fn unreadable_manifest(error: &StoreError) -> bool {
    match error {
        StoreError::Io(error) => error.kind() == io::ErrorKind::NotFound,
        StoreError::Json(_)
        | StoreError::Incomplete
        | StoreError::Size
        | StoreError::UnsupportedVersion(_)
        | StoreError::InvalidManifest => true,
        _ => false,
    }
}

fn entry_from_manifest(manifest: &Manifest) -> NotebookEntry {
    NotebookEntry {
        id: manifest.notebook_id.clone(),
        title: manifest.title.clone(),
    }
}

fn path_exists(path: &Path) -> Result<bool, StoreError> {
    match fs::symlink_metadata(path) {
        Ok(_) => Ok(true),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(error.into()),
    }
}

fn sync_directory(directory: &Path) -> bool {
    File::open(directory)
        .and_then(|file| file.sync_all())
        .is_ok()
}
