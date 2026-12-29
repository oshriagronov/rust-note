use std::fs;

use notebook::{
    library::{FolderContents, Library},
    storage::{Store, StoreError},
};

const MANIFEST: &[u8] = include_bytes!("fixtures/v1-notebook/manifest.json");
const STROKE: &[u8] = include_bytes!("fixtures/v1-notebook/stroke-00000001.json");

fn seed_legacy(support: &std::path::Path) -> std::path::PathBuf {
    let source = support.join("notebook-v1");
    fs::create_dir(&source).unwrap();
    fs::write(source.join("manifest.json"), MANIFEST).unwrap();
    fs::write(source.join("stroke-00000001.json"), STROKE).unwrap();
    source
}

#[test]
fn migrates_existing_v1_ink_and_metadata_without_rewriting_them() {
    let support = tempfile::tempdir().unwrap();
    let source = seed_legacy(support.path());
    fs::write(source.join(".pending-interrupted-stroke"), b"{").unwrap();

    let library = Library::open(support.path()).unwrap();
    let listed = library.list().unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].id, "first-notebook");
    assert_eq!(listed[0].title, "מחברת פיזיקה");

    let target = support.path().join("notebooks-v1/first-notebook");
    assert!(!source.exists());
    assert_eq!(fs::read(target.join("manifest.json")).unwrap(), MANIFEST);
    assert_eq!(
        fs::read(target.join("stroke-00000001.json")).unwrap(),
        STROKE
    );
    let mut store = library.open_default().unwrap();
    let stroke = &store.notebook().strokes()[0];
    assert_eq!(stroke.samples[0].orientation, Some(-0.5));
    assert_eq!(stroke.geometry().len(), 2);
    let committed = store.commit(stroke.style, stroke.samples.clone()).unwrap();
    assert_eq!(committed.id, 2);
    assert!(committed.durable);
    assert_eq!(
        fs::read(target.join("stroke-00000001.json")).unwrap(),
        STROKE
    );
    drop(store);

    let reopened = Library::open(support.path()).unwrap();
    assert_eq!(reopened.list().unwrap(), listed);
    assert_eq!(
        reopened.open_default().unwrap().notebook().strokes().len(),
        2
    );
}

#[test]
fn stable_ids_support_create_open_rename_and_delete() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    assert!(library.list().unwrap().is_empty());
    let first = library.create("Mechanics").unwrap();
    let second = library.create("Mechanics").unwrap();
    assert!(first.durable && second.durable);
    assert_ne!(first.entry.id, second.entry.id);
    let id = &first.entry.id;

    let store = library.open_notebook(id).unwrap();
    assert_eq!(&store.notebook().manifest().notebook_id, id);
    assert!(matches!(
        library.rename(id, "Dynamics"),
        Err(StoreError::Busy)
    ));
    assert!(matches!(library.delete(id), Err(StoreError::Busy)));
    drop(store);
    assert!(matches!(
        library.rename(id, " "),
        Err(StoreError::InvalidManifest)
    ));
    assert_eq!(
        library
            .open_notebook(id)
            .unwrap()
            .notebook()
            .manifest()
            .title,
        "Mechanics"
    );

    let renamed = library.rename(id, "Dynamics").unwrap();
    assert!(renamed.durable);
    assert_eq!(&renamed.entry.id, id);
    assert_eq!(
        library
            .open_notebook(id)
            .unwrap()
            .notebook()
            .manifest()
            .title,
        "Dynamics"
    );
    assert!(library.delete(id).unwrap());
    assert!(library.delete(id).unwrap());
    assert!(matches!(
        library.open_notebook(id),
        Err(StoreError::NotebookNotFound)
    ));
    assert_eq!(
        Library::open(support.path()).unwrap().list().unwrap(),
        vec![second.entry]
    );
}

#[test]
fn move_folder_preserves_subtree_and_rejects_invalid_parents_atomically() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let create = |name: &str, parent_id| {
        library
            .create_folder(name.into(), parent_id, None, None)
            .unwrap();
        library
            .workspace()
            .unwrap()
            .folders
            .into_iter()
            .find(|f| f.name == name)
            .unwrap()
    };
    let source = create("Source", None);
    let child = create("Child", Some(source.id.clone()));
    let target = create("Target", None);
    library
        .edit_folder(&source.id, "Source", None, Some("⭐".into()))
        .unwrap();
    let source = library
        .workspace()
        .unwrap()
        .folders
        .into_iter()
        .find(|f| f.id == source.id)
        .unwrap();
    let direct = library
        .create_in_folder("Direct", Some(&source.id))
        .unwrap()
        .entry;
    let nested = library
        .create_in_folder("Nested", Some(&child.id))
        .unwrap()
        .entry;
    library.set_favorite(&nested.id, true).unwrap();

    assert!(
        library
            .move_folder(&source.id, Some(target.id.clone()))
            .unwrap()
    );
    let reopened = Library::open(support.path()).unwrap();
    let snapshot = reopened.workspace().unwrap();
    assert!(snapshot.folders.contains(&child));
    let moved = snapshot.folders.iter().find(|f| f.id == source.id).unwrap();
    assert_eq!(moved.parent_id.as_ref(), Some(&target.id));
    assert_eq!(moved.emoji.as_deref(), Some("⭐"));
    for (entry, folder) in [(&direct, &source), (&nested, &child)] {
        let book = snapshot
            .notebooks
            .iter()
            .find(|book| book.entry.id == entry.id)
            .unwrap();
        assert_eq!(book.organization.folder_id.as_ref(), Some(&folder.id));
        assert_eq!(book.organization.favorite, entry.id == nested.id);
    }

    let path = support.path().join("notebooks-v1/.workspace.json");
    let prior = fs::read(&path).unwrap();
    for parent in [&source.id, &child.id] {
        assert!(matches!(
            reopened.move_folder(&source.id, Some(parent.clone())),
            Err(StoreError::InvalidWorkspace)
        ));
    }
    assert!(matches!(
        reopened.move_folder(&source.id, Some("missing".into())),
        Err(StoreError::FolderNotFound)
    ));
    assert!(matches!(
        reopened.move_folder("missing", None),
        Err(StoreError::FolderNotFound)
    ));
    assert_eq!(fs::read(path).unwrap(), prior);
    assert!(reopened.move_folder(&source.id, None).unwrap());
    assert!(reopened.workspace().unwrap().folders.contains(&source));
}

#[test]
fn move_folder_checks_the_depth_of_the_deepest_child() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let mut parent = None;
    for level in 1..=31 {
        let name = level.to_string();
        library
            .create_folder(name.clone(), parent, None, None)
            .unwrap();
        parent = Some(
            library
                .workspace()
                .unwrap()
                .folders
                .into_iter()
                .find(|f| f.name == name)
                .unwrap()
                .id,
        );
    }
    library
        .create_folder("Source".into(), None, None, None)
        .unwrap();
    let source = library
        .workspace()
        .unwrap()
        .folders
        .into_iter()
        .find(|f| f.name == "Source")
        .unwrap();
    library
        .create_folder("Child".into(), Some(source.id.clone()), None, None)
        .unwrap();
    assert!(matches!(
        library.move_folder(&source.id, parent.clone()),
        Err(StoreError::InvalidWorkspace)
    ));
    assert!(library.workspace().unwrap().folders.contains(&source));

    // An empty folder fits exactly at level 32.
    let child = library
        .workspace()
        .unwrap()
        .folders
        .into_iter()
        .find(|folder| folder.parent_id.as_ref() == Some(&source.id))
        .unwrap();
    assert!(library.move_folder(&child.id, parent.clone()).unwrap());
    let reopened = Library::open(support.path()).unwrap().workspace().unwrap();
    assert!(
        reopened
            .folders
            .iter()
            .any(|folder| folder.id == child.id && folder.parent_id == parent)
    );
}

#[test]
fn folder_deletion_moves_contents_and_recovers_deleted_notebooks_without_the_folder() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let folder = |name: &str, parent_id| {
        library
            .create_folder(name.into(), parent_id, None, None)
            .unwrap();
        library
            .workspace()
            .unwrap()
            .folders
            .into_iter()
            .find(|folder| folder.name == name)
            .unwrap()
            .id
    };
    let root = folder("Root", None);
    let middle = folder("Middle", Some(root.clone()));
    let leaf = folder("Leaf", Some(middle.clone()));
    let keep = library
        .create_in_folder("Keep", Some(&middle))
        .unwrap()
        .entry;
    let trash = library
        .create_in_folder("Trash", Some(&leaf))
        .unwrap()
        .entry;
    let retained = library
        .create_in_folder("Already deleted", Some(&leaf))
        .unwrap()
        .entry;
    library.delete(&retained.id).unwrap();
    library.set_favorite(&trash.id, true).unwrap();
    library.mark_opened(&trash.id).unwrap();

    assert!(
        library
            .delete_folder(&middle, FolderContents::MoveUp)
            .unwrap()
    );
    let workspace = library.workspace().unwrap();
    assert_eq!(
        workspace
            .folders
            .iter()
            .find(|folder| folder.id == leaf)
            .unwrap()
            .parent_id,
        Some(root.clone())
    );
    assert_eq!(
        workspace
            .notebooks
            .iter()
            .find(|book| book.entry == keep)
            .unwrap()
            .organization
            .folder_id,
        Some(root.clone())
    );

    let open = library.open_notebook(&trash.id).unwrap();
    assert!(matches!(
        library.delete_folder(&leaf, FolderContents::Delete),
        Err(StoreError::Busy)
    ));
    assert_eq!(library.workspace().unwrap().notebooks.len(), 2);
    drop(open);
    assert!(
        library
            .delete_folder(&leaf, FolderContents::Delete)
            .unwrap()
    );
    let reopened = Library::open(support.path()).unwrap();
    assert_eq!(reopened.list().unwrap(), vec![keep.clone()]);
    assert_eq!(
        reopened.recently_deleted().unwrap(),
        vec![retained.clone(), trash.clone()]
    );
    assert!(
        reopened
            .delete_folder(&leaf, FolderContents::Delete)
            .unwrap()
    );
    assert!(
        reopened
            .delete_folder(&root, FolderContents::MoveUp)
            .unwrap()
    );
    assert!(
        reopened.workspace().unwrap().notebooks[0]
            .organization
            .folder_id
            .is_none()
    );
    assert!(reopened.recover_deleted(&trash.id).unwrap());
    assert!(reopened.recover_deleted(&retained.id).unwrap());
    let workspace = reopened.workspace().unwrap();
    assert!(workspace.folders.is_empty());
    let recovered = workspace
        .notebooks
        .iter()
        .find(|book| book.entry == trash)
        .unwrap();
    assert!(recovered.organization.folder_id.is_none());
    assert!(recovered.organization.favorite);
    assert!(recovered.organization.opened_ms.is_some());
}

#[test]
fn interrupted_folder_deletion_rolls_back_until_the_workspace_commits() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    library
        .create_folder("Parent".into(), None, None, None)
        .unwrap();
    let folder = library.workspace().unwrap().folders.remove(0).id;
    let first = library
        .create_in_folder("First", Some(&folder))
        .unwrap()
        .entry;
    let second = library
        .create_in_folder("Second", Some(&folder))
        .unwrap()
        .entry;
    let directory = support.path().join("notebooks-v1");
    let record = directory.join(".folder-deletion.json");
    let journal = serde_json::json!({"folder_id": folder, "notebook_ids": [first.id, second.id]});
    fs::write(&record, journal.to_string()).unwrap();
    let active = directory.join(&first.id);
    let deleted = directory.join(format!(".deleted-{}", first.id));
    fs::rename(&active, &deleted).unwrap();

    // Restart after only one notebook moved.
    let reopened = Library::open(support.path()).unwrap();
    assert!(active.is_dir());
    assert!(!deleted.exists());
    assert!(!record.exists());
    let workspace = reopened.workspace().unwrap();
    assert_eq!(workspace.folders[0].id, folder);
    assert_eq!(workspace.notebooks.len(), 2);
    assert!(reopened.recently_deleted().unwrap().is_empty());

    // Restart after the workspace committed but before the journal was removed.
    assert!(
        reopened
            .delete_folder(&folder, FolderContents::Delete)
            .unwrap()
    );
    fs::write(&record, journal.to_string()).unwrap();
    let reopened = Library::open(support.path()).unwrap();
    assert!(reopened.workspace().unwrap().folders.is_empty());
    assert!(reopened.list().unwrap().is_empty());
    assert_eq!(reopened.recently_deleted().unwrap(), vec![first, second]);
    assert!(!record.exists());
}

#[test]
fn a_collision_leaves_legacy_data_available_for_a_retry() {
    let support = tempfile::tempdir().unwrap();
    let source = seed_legacy(support.path());
    let target = support.path().join("notebooks-v1/first-notebook");
    fs::create_dir_all(&target).unwrap();

    assert!(matches!(
        Library::open(support.path()),
        Err(StoreError::MigrationConflict)
    ));
    assert_eq!(
        fs::read(source.join("stroke-00000001.json")).unwrap(),
        STROKE
    );
    assert!(target.read_dir().unwrap().next().is_none());

    fs::remove_dir(target).unwrap();
    let library = Library::open(support.path()).unwrap();
    assert_eq!(library.list().unwrap().len(), 1);
}

#[test]
fn incomplete_migration_never_hides_a_damaged_legacy_notebook() {
    let support = tempfile::tempdir().unwrap();
    let source = seed_legacy(support.path());
    fs::remove_file(source.join("manifest.json")).unwrap();

    assert!(matches!(
        Library::open(support.path()),
        Err(StoreError::Incomplete)
    ));
    assert_eq!(
        fs::read(source.join("stroke-00000001.json")).unwrap(),
        STROKE
    );
    assert!(!support.path().join("notebooks-v1/first-notebook").exists());

    fs::write(source.join("manifest.json"), MANIFEST).unwrap();
    assert_eq!(
        Library::open(support.path()).unwrap().list().unwrap().len(),
        1
    );
}

#[test]
fn recovers_an_empty_legacy_directory_and_never_reimports_deleted_notes() {
    let support = tempfile::tempdir().unwrap();
    fs::create_dir(support.path().join("notebook-v1")).unwrap();

    let library = Library::open(support.path()).unwrap();
    let store = library.open_default().unwrap();
    assert!(store.notebook().strokes().is_empty());
    drop(store);
    assert!(library.delete("first-notebook").unwrap());

    let reopened = Library::open(support.path()).unwrap();
    assert!(reopened.list().unwrap().is_empty());
    let default = reopened.open_default().unwrap();
    assert_ne!(default.notebook().manifest().notebook_id, "first-notebook");
    assert!(matches!(
        reopened.open_notebook("../notebook-v1"),
        Err(StoreError::InvalidNotebookId)
    ));
}

#[test]
fn waits_for_an_open_legacy_writer_before_moving_its_directory() {
    let support = tempfile::tempdir().unwrap();
    let source = seed_legacy(support.path());
    let writer = Store::open(&source).unwrap();

    assert!(matches!(
        Library::open(support.path()),
        Err(StoreError::Busy)
    ));
    assert_eq!(fs::read(source.join("manifest.json")).unwrap(), MANIFEST);
    drop(writer);
    assert_eq!(
        Library::open(support.path()).unwrap().list().unwrap().len(),
        1
    );
}

#[test]
fn v1_pages_upgrade_in_place_and_keep_ink_and_page_order() {
    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let mut store = library.open_notebook("first-notebook").unwrap();
    let original = store.notebook().strokes()[0].clone();
    let directory = support.path().join("notebooks-v1/first-notebook");

    let backup = directory.join(".pending-manifest-backup");
    let manifest = directory.join("manifest.json");
    fs::rename(&manifest, &backup).unwrap();
    fs::create_dir(&manifest).unwrap();
    assert!(store.add_page().is_err());
    assert_eq!(store.notebook().manifest().pages.len(), 1);
    assert_eq!(fs::read(&backup).unwrap(), MANIFEST);
    fs::remove_dir(&manifest).unwrap();
    fs::rename(backup, &manifest).unwrap();

    assert_eq!(store.add_page().unwrap().id, 2);
    assert_eq!(store.add_page().unwrap().id, 3);
    assert!(matches!(
        store.commit_on_page(99, original.style, original.samples.clone()),
        Err(StoreError::PageNotFound)
    ));
    let update = store
        .commit_on_page(2, original.style, original.samples.clone())
        .unwrap();
    assert_eq!(update.id, 1);
    drop(store);

    let reopened = Library::open(support.path()).unwrap();
    let store = reopened.open_notebook("first-notebook").unwrap();
    assert_eq!(store.notebook().manifest().format_version, 2);
    assert_eq!(
        store
            .notebook()
            .manifest()
            .pages
            .iter()
            .map(|page| page.id)
            .collect::<Vec<_>>(),
        [1, 2, 3]
    );
    assert_eq!(
        store.notebook().strokes_on(1).unwrap(),
        std::slice::from_ref(&original)
    );
    assert_eq!(
        store.notebook().strokes_on(2).unwrap(),
        [notebook::ink::Stroke {
            history_sequence: 1,
            ..original
        }]
    );
    assert!(store.notebook().strokes_on(3).unwrap().is_empty());
    assert_eq!(
        fs::read(directory.join("stroke-00000001.json")).unwrap(),
        STROKE
    );
    assert!(
        directory
            .join("page-0000000002-stroke-00000001.json")
            .exists()
    );
}

#[test]
fn workspace_mutations_are_atomic_and_persist_with_notebook_metadata() {
    use notebook::{
        ink::LineStyle,
        workspace::{Appearance, LibraryView, Preferences, SortBy, ToolPresets, ToolSelection},
    };

    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let initial = library.workspace().unwrap();
    assert_eq!(initial.notebooks[0].organization.folder_id, None);
    assert!(
        library
            .create_folder("School".into(), None, Some(0x7155a6), None)
            .unwrap()
    );
    let parent = library.workspace().unwrap().folders.pop().unwrap();
    assert!(
        library
            .create_folder("Physics".into(), Some(parent.id.clone()), None, None)
            .unwrap()
    );
    let child = library
        .workspace()
        .unwrap()
        .folders
        .into_iter()
        .find(|folder| folder.parent_id.as_ref() == Some(&parent.id))
        .unwrap();
    assert!(
        library
            .edit_folder(&child.id, "Mechanics", Some(0x276a96), None)
            .unwrap()
    );

    let added = library
        .create_in_folder("Reference", Some(&child.id))
        .unwrap();
    assert!(matches!(
        library.create_in_folder("Invalid", Some("missing")),
        Err(StoreError::FolderNotFound)
    ));
    assert!(
        library
            .move_notebook("first-notebook", Some(child.id.clone()))
            .unwrap()
    );
    assert!(library.set_favorite("first-notebook", true).unwrap());
    assert!(library.mark_opened("first-notebook").unwrap());
    let mut preferences = Preferences {
        editor: None,
        appearance: Appearance::Dark,
        view: LibraryView::List,
        sort_by: SortBy::Created,
        ascending: true,
        left_handed: true,
        finger_drawing: true,
        presets: vec![ToolPresets {
            tool: "pen".into(),
            widths_tenths: vec![16, 32, 61],
            opacity_percents: None,
            colors: vec![0x292842, 0xabcdef],
        }],
        tool_selections: vec![],
    };
    assert!(library.set_preferences(preferences.clone()).unwrap());

    let path = support.path().join("notebooks-v1/.workspace.json");
    assert_eq!(library.workspace().unwrap().preferences, preferences);
    assert!(
        !fs::read_to_string(&path)
            .unwrap()
            .contains("tool_selections")
    );
    let mut wrong_tool = preferences.clone();
    wrong_tool.presets[0].opacity_percents = Some(vec![30, 45, 60]);
    assert!(matches!(
        library.set_preferences(wrong_tool),
        Err(StoreError::InvalidWorkspace)
    ));
    preferences.presets.push(ToolPresets {
        tool: "highlighter".into(),
        widths_tenths: vec![100, 180, 280],
        colors: vec![0xf1be49],
        opacity_percents: Some(vec![1, 100, 100]),
    });
    for values in [vec![30, 45], vec![0, 45, 60], vec![30, 45, 101]] {
        let mut invalid = preferences.clone();
        invalid.presets[1].opacity_percents = Some(values);
        assert!(matches!(
            library.set_preferences(invalid),
            Err(StoreError::InvalidWorkspace)
        ));
    }
    preferences.tool_selections = vec![
        ToolSelection {
            tool: "pen".into(),
            width_slot: Some(2),
            opacity_percent: None,
            color: Some(0xabcdef),
            line: Some(LineStyle::Dashed),
            alternate_mode: None,
        },
        ToolSelection {
            tool: "eraser".into(),
            width_slot: Some(0),
            opacity_percent: None,
            color: None,
            line: None,
            alternate_mode: Some(true),
        },
        ToolSelection {
            tool: "highlighter".into(),
            width_slot: Some(1),
            opacity_percent: Some(60),
            color: None,
            line: None,
            alternate_mode: None,
        },
    ];
    assert!(library.set_preferences(preferences.clone()).unwrap());
    let good = fs::read(path).unwrap();
    let mut invalid = preferences.clone();
    invalid.tool_selections[2].opacity_percent = Some(50);
    assert!(matches!(
        library.set_preferences(invalid),
        Err(StoreError::InvalidWorkspace)
    ));
    let pen = preferences.tool_selections[0].clone();
    for selection in [
        ToolSelection {
            opacity_percent: Some(30),
            ..pen.clone()
        },
        ToolSelection {
            width_slot: Some(3),
            ..pen.clone()
        },
        ToolSelection {
            color: Some(0x1000000),
            ..pen.clone()
        },
        ToolSelection {
            line: Some(LineStyle::Legacy),
            ..pen.clone()
        },
        ToolSelection {
            alternate_mode: Some(true),
            ..pen.clone()
        },
        ToolSelection {
            tool: "eraser".into(),
            ..pen
        },
    ] {
        let mut invalid = preferences.clone();
        invalid.tool_selections[0] = selection;
        assert!(matches!(
            library.set_preferences(invalid),
            Err(StoreError::InvalidWorkspace)
        ));
    }
    for (widths, colors) in [
        (vec![3, 4], vec![0]),
        (vec![3, 4, 1281], vec![0]),
        (vec![3, 4, 5], vec![]),
        (vec![3, 4, 5], vec![1, 1]),
        (vec![3, 4, 5], vec![0x1000000]),
    ] {
        let mut invalid = preferences.clone();
        invalid.presets[0].widths_tenths = widths;
        invalid.presets[0].colors = colors;
        assert!(matches!(
            library.set_preferences(invalid),
            Err(StoreError::InvalidWorkspace)
        ));
    }
    assert!(matches!(
        library.edit_folder(&child.id, "", None, None),
        Err(StoreError::InvalidWorkspace)
    ));
    assert_eq!(
        fs::read(support.path().join("notebooks-v1/.workspace.json")).unwrap(),
        good
    );

    let reopened = Library::open(support.path()).unwrap();
    let workspace = reopened.workspace().unwrap();
    assert_eq!(workspace.preferences, preferences);
    assert_eq!(workspace.notebooks.len(), 2);
    let legacy = workspace
        .notebooks
        .iter()
        .find(|book| book.entry.id == "first-notebook")
        .unwrap();
    assert_eq!(legacy.organization.folder_id.as_ref(), Some(&child.id));
    assert!(legacy.organization.favorite && legacy.organization.opened_ms.is_some());
    assert_eq!(legacy.modified_ms, initial.notebooks[0].modified_ms);
    assert_eq!(reopened.thumbnail("first-notebook").unwrap().1.len(), 1);
    let created = workspace
        .notebooks
        .iter()
        .find(|book| book.entry.id == added.entry.id)
        .unwrap();
    assert_eq!(created.organization.folder_id.as_ref(), Some(&child.id));
    assert!(reopened.move_notebook("first-notebook", None).unwrap());
    assert!(
        reopened
            .workspace()
            .unwrap()
            .notebooks
            .iter()
            .any(|book| book.entry.id == "first-notebook" && book.organization.folder_id.is_none())
    );
}

#[test]
fn deleted_ink_and_organization_survive_workspace_writes_until_purged() {
    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let id = "first-notebook";
    library.set_favorite(id, true).unwrap();
    library.delete(id).unwrap();
    library.set_preferences(Default::default()).unwrap();
    let library = Library::open(support.path()).unwrap();
    assert_eq!(library.recently_deleted().unwrap()[0].id, id);
    assert!(library.recover_deleted("../first-notebook").is_err());
    library.recover_deleted(id).unwrap();
    assert!(
        library.workspace().unwrap().notebooks[0]
            .organization
            .favorite
    );
    assert_eq!(
        library
            .open_notebook(id)
            .unwrap()
            .notebook()
            .strokes()
            .len(),
        1
    );
    assert!(library.purge_deleted(id).is_err());
    library.delete(id).unwrap();
    library.purge_deleted(id).unwrap();
    assert!(library.recover_deleted(id).is_err());
    assert!(library.recently_deleted().unwrap().is_empty());
    assert!(
        !support
            .path()
            .join("notebooks-v1/.deleted-first-notebook")
            .exists()
    );
}

#[test]
fn interrupted_purge_finishes_without_removing_recoverable_notebooks() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let book = library.create("Keep").unwrap().entry;
    library.delete(&book.id).unwrap();
    let staged = support
        .path()
        .join("notebooks-v1/.deleted-purging-first-notebook");
    fs::create_dir(&staged).unwrap();
    fs::write(staged.join("leftover"), b"unfinished").unwrap();
    let library = Library::open(support.path()).unwrap();
    assert!(!staged.exists());
    assert_eq!(library.recently_deleted().unwrap(), vec![book]);
}

#[test]
fn recovery_never_overwrites_a_collision_or_publishes_a_broken_journal() {
    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let id = "first-notebook";
    library.delete(id).unwrap();
    let root = support.path().join("notebooks-v1");
    let active = root.join(id);
    fs::create_dir(&active).unwrap();
    assert!(library.recover_deleted(id).is_err());
    assert!(library.purge_deleted(id).is_err());
    fs::remove_dir(&active).unwrap();
    let stroke = root.join(".deleted-first-notebook/stroke-00000001.json");
    fs::write(&stroke, b"{").unwrap();
    assert!(library.recover_deleted(id).is_err());
    assert!(!active.exists());
    assert_eq!(fs::read(stroke).unwrap(), b"{");
    assert_eq!(library.recently_deleted().unwrap().len(), 1);
}

#[test]
fn defaults_apply_to_new_notes_and_canvases_and_preserve_exported_text_style() {
    use notebook::{edit::Paper, media::TextFormat, pdf, workspace::EditorDefaults};
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    let original = library.create("Existing").unwrap().entry;
    let mut preferences = library.workspace().unwrap().preferences;
    preferences.editor = Some(EditorDefaults {
        title: "Notes".into(),
        date_position: 1,
        time_position: 2,
        paper: 2,
        page_size: 2,
        landscape: true,
        paper_rgb: 0xfff7c9,
        paper_colors: vec![0x12ab34, 0xe1f5fb],
        font_size: 18,
        font_rgb: 0x205fb8,
        font_colors: vec![0x0044cc, 0x12ab34],
        bold: true,
        italic: true,
        underline: true,
        spacing: 15,
        shape_hold: false,
        straight_lines: None,
        square_roots: Some(false),
        scribble_to_erase: false,
        smart_highlighter: true,
        canvas_haptics: true,
        content_matches_theme: false,
        toolbar_at_top: true,
        keep_device_awake: false,
        hide_status_bar: false,
        hide_navigation_bar: false,

        history_gesture: 1,
        focus_tap: true,
        stylus_action: 0,
        tap_anywhere: true,
    });
    let mut legacy = serde_json::to_value(preferences.editor.as_ref().unwrap()).unwrap();
    legacy.as_object_mut().unwrap().remove("square_roots");
    let previous: EditorDefaults = serde_json::from_value(legacy.clone()).unwrap();
    assert_eq!(previous.square_roots, None);
    legacy.as_object_mut().unwrap().remove("scribble_to_erase");
    assert!(
        serde_json::from_value::<EditorDefaults>(legacy)
            .unwrap()
            .scribble_to_erase
    );
    library.set_preferences(preferences.clone()).unwrap();
    let mut invalid = preferences.clone();
    invalid
        .editor
        .as_mut()
        .unwrap()
        .paper_colors
        .push(0x1000000);
    assert!(library.set_preferences(invalid).is_err());
    let mut invalid = preferences.clone();
    invalid.editor.as_mut().unwrap().font_colors.push(0x1000000);
    assert!(library.set_preferences(invalid).is_err());
    let mut invalid = preferences.clone();
    invalid.editor.as_mut().unwrap().paper = 255;
    assert!(library.set_preferences(invalid).is_err());
    let library = Library::open(support.path()).unwrap();
    assert_eq!(library.workspace().unwrap().preferences, preferences);
    let old = library.open_notebook(&original.id).unwrap();
    assert_eq!(old.edit_state(1).unwrap().0, Paper::Blank);
    assert_eq!(old.notebook().manifest().pages[0].width, 768.);
    let book = library.create("New").unwrap().entry;
    let mut store = library.open_notebook(&book.id).unwrap();
    assert_eq!(store.edit_state(1).unwrap(), (Paper::Grid, false, false));
    store.add_page().unwrap();
    assert_eq!(store.page_papers(), [Paper::Grid, Paper::Grid]);
    let format = TextFormat {
        alignment: 0,
        bold: true,
        italic: true,
        underline: true,
        spacing: 15,
    };
    store
        .commit_formatted_text(1, [100., 100.], "Hello\nשלום".into(), 18., 0x205fb8, format)
        .unwrap();
    let pdf = pdf::export(&store, None).unwrap();
    drop(store);
    let backup = support.path().join("note.rustnote");
    library.export_backup(&book.id, &backup).unwrap();
    let copy = library.restore_backup(backup).unwrap();
    let reopened = library.open_notebook(&copy.entry.id).unwrap();
    for page in &reopened.notebook().manifest().pages {
        assert_eq!((page.width, page.height), (1086., 768.));
        assert_eq!(page.background.rgb(), Some(0xfff7c9));
    }
    assert_eq!(pdf::export(&reopened, None).unwrap(), pdf);
    let canvas = library.create_with_layout("Canvas", None, true).unwrap();
    let canvas = library.open_notebook(&canvas.entry.id).unwrap();
    assert!(canvas.notebook().manifest().infinite_canvas);
    let page = &canvas.notebook().manifest().pages[0];
    assert_eq!((page.width, page.height), (32768., 32768.));
    assert_eq!(page.background.rgb(), Some(0xfff7c9));
    assert_eq!(canvas.edit_state(1).unwrap(), (Paper::Grid, false, false));
    assert_eq!(canvas.page_papers(), [Paper::Grid]);
    let backup = support.path().join("canvas.rustnote");
    canvas.write_archive(&backup).unwrap();
    let restored = library.restore_backup(backup).unwrap();
    let mut copy = library.open_notebook(&restored.entry.id).unwrap();
    assert_eq!(copy.page_papers(), [Paper::Grid]);
    assert!(copy.add_page().is_err());
    copy.set_template(1, Paper::Dots).unwrap();
    assert_eq!(copy.page_papers(), [Paper::Dots]);
    copy.step_history(1, false).unwrap();
    assert_eq!(copy.page_papers(), [Paper::Grid]);
}

#[test]
fn folder_markers_replace_each_other_and_reopen_without_changing_names() {
    let support = tempfile::tempdir().unwrap();
    let library = Library::open(support.path()).unwrap();
    library
        .create_folder("Lab ⭐".into(), None, Some(0x7155a6), None)
        .unwrap();
    let path = support.path().join("notebooks-v1/.workspace.json");
    assert!(!fs::read_to_string(&path).unwrap().contains("emoji"));
    let prior = Library::open(support.path())
        .unwrap()
        .workspace()
        .unwrap()
        .folders
        .pop()
        .unwrap();
    assert_eq!(prior.emoji, None);
    library
        .edit_folder(&prior.id, &prior.name, None, Some("❤️".into()))
        .unwrap();
    let saved = fs::read(&path).unwrap();
    for (color, symbol) in [(Some(123), "⭐"), (None, "bad"), (None, "⭐⭐")] {
        assert!(
            library
                .edit_folder(&prior.id, "Wrong", color, Some(symbol.into()))
                .is_err()
        );
        assert_eq!(saved, fs::read(&path).unwrap());
    }
    let reopened = Library::open(support.path()).unwrap();
    let folder = reopened.workspace().unwrap().folders.pop().unwrap();
    assert_eq!(folder.name, "Lab ⭐");
    assert_eq!(folder.emoji.as_deref(), Some("❤️"));
    assert_eq!(folder.color, None);
    reopened
        .edit_folder(&folder.id, &folder.name, prior.color, None)
        .unwrap();
    assert_eq!(reopened.workspace().unwrap().folders, vec![prior]);
    reopened
        .create_folder("New".into(), None, None, Some("⭐".into()))
        .unwrap();
}

#[test]
fn reopen_after_lock_contention() {
    use std::{thread, time::Duration};

    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let id = "first-notebook";
    let lock = fs::File::open(support.path().join("notebooks-v1/.library.lock")).unwrap();
    lock.lock().unwrap();
    let release = thread::spawn(move || {
        thread::sleep(Duration::from_millis(650));
        drop(lock);
    });
    let session = library
        .wait_for_notebook(id, Duration::from_secs(2))
        .unwrap();
    release.join().unwrap();

    let release = thread::spawn(move || {
        thread::sleep(Duration::from_millis(40));
        drop(session);
    });
    let reopened = library
        .wait_for_notebook(id, Duration::from_secs(2))
        .unwrap();
    release.join().unwrap();
    assert_eq!(reopened.notebook().strokes().len(), 1);
    let start = std::time::Instant::now();
    let timeout = Duration::from_millis(100);
    assert!(matches!(
        library.wait_for_notebook(id, timeout),
        Err(StoreError::Busy)
    ));
    assert!(start.elapsed() >= timeout);
    drop(reopened);
    library.open_notebook(id).unwrap();
}

#[test]
fn library_contention_is_distinct_from_an_open_editor() {
    let support = tempfile::tempdir().unwrap();
    seed_legacy(support.path());
    let library = Library::open(support.path()).unwrap();
    let lock = fs::File::open(support.path().join("notebooks-v1/.library.lock")).unwrap();
    lock.lock().unwrap();
    assert!(matches!(
        library.open_notebook("first-notebook"),
        Err(StoreError::LibraryBusy)
    ));
}
