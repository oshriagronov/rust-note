use std::sync::{Arc, Mutex, MutexGuard};

use anyhow::{Result, anyhow};
use flutter_rust_bridge::frb;
use notebook::{
    edit::{EditChange, Eraser, Paper, Transform},
    ink::{Brush, LineStyle, MAX_STROKE_SAMPLES, Sample, Shape, StrokeGeometry, Style},
    library::{Library, NotebookChange, NotebookEntry},
    media::{self, Media},
    storage::{Commit, SelectionClipboard, Store, StoreError},
    workspace::{Appearance, Folder, LibraryView, Preferences, SortBy},
};

#[frb(opaque)]
pub struct NotebookLibrary {
    library: Library,
    clipboard: Arc<Mutex<Option<SelectionClipboard>>>,
}

#[frb(opaque)]
pub struct NotebookSession {
    store: Mutex<Store>,
    clipboard: Arc<Mutex<Option<SelectionClipboard>>>,
}

pub struct LibraryEntry {
    pub id: String,
    pub title: String,
}

#[frb(non_opaque)]
pub struct ImportedDocument {
    pub id: String,
    pub durable: bool,
    pub session: NotebookSession,
}

pub struct LibraryChange {
    pub entry: LibraryEntry,
    pub durable: bool,
}

pub struct WorkspaceState {
    pub notebooks: Vec<WorkspaceBook>,
    pub unreadable_notebooks: u32,
    pub folders: Vec<LibraryFolder>,
    pub preferences: LocalPreferences,
}

pub struct NotebookCover {
    pub rgb: u32,
    pub pattern: u8,
    pub photo: Option<Vec<u8>>,
}

pub struct WorkspaceBook {
    pub cover: Option<NotebookCover>,
    pub id: String,
    pub title: String,
    pub folder_id: Option<String>,
    pub favorite: bool,
    pub opened_ms: Option<f64>,
    pub last_viewed_page: Option<u32>,
    pub created_ms: f64,
    pub modified_ms: f64,
    pub infinite_canvas: bool,
    pub page_count: u32,
}

pub struct LibraryFolder {
    pub id: String,
    pub name: String,
    pub parent_id: Option<String>,
    pub color: Option<u32>,
    pub emoji: Option<String>,
}

#[derive(Clone, Copy)]
pub enum FolderDeletionMode {
    MoveContentsUp,
    DeleteContents,
}

#[derive(Clone, Copy)]
pub enum AppearanceMode {
    System,
    Light,
    Dark,
}

#[derive(Clone, Copy)]
pub enum NotebookView {
    Grid,
    List,
}

#[derive(Clone, Copy)]
pub enum NotebookSort {
    Name,
    Modified,
    Created,
}

pub struct TextFrame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[frb]
pub struct FontFormat {
    pub frame: Option<TextFrame>,
    #[frb(default = 0)]
    pub alignment: u8,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub spacing: u8,
}

pub struct ToolPresets {
    pub tool: String,
    pub widths_tenths: Vec<u32>,
    pub opacity_percents: Option<Vec<u8>>,
    pub colors: Vec<u32>,
}

pub struct ToolSelection {
    pub tool: String,
    pub width_slot: Option<u8>,
    pub opacity_percent: Option<u8>,
    pub color: Option<u32>,
    pub line: Option<StrokeLine>,
    pub alternate_mode: Option<bool>,
}

pub struct EditorDefaults {
    pub title: String,
    pub date_position: u8,
    pub time_position: u8,
    pub paper: u8,
    pub page_size: u8,
    pub landscape: bool,
    pub paper_rgb: u32,
    pub paper_colors: Vec<u32>,
    pub font_size: u8,
    pub font_rgb: u32,
    pub font_colors: Vec<u32>,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub spacing: u8,
    pub shape_hold: bool,
    pub straight_lines: Option<bool>,
    pub square_roots: Option<bool>,
    pub scribble_to_erase: bool,
    pub smart_highlighter: bool,
    pub canvas_haptics: bool,
    pub content_matches_theme: bool,
    pub toolbar_at_top: bool,
    pub keep_device_awake: bool,
    pub hide_status_bar: bool,
    pub hide_navigation_bar: bool,

    pub history_gesture: u8,
    pub focus_tap: bool,
    pub stylus_action: u8,
    pub tap_anywhere: bool,
}

pub struct LocalPreferences {
    pub editor: Option<EditorDefaults>,
    pub appearance: AppearanceMode,
    pub view: NotebookView,
    pub sort_by: NotebookSort,
    pub ascending: bool,
    pub left_handed: bool,
    pub finger_drawing: bool,
    pub presets: Vec<ToolPresets>,
    pub tool_selections: Vec<ToolSelection>,
}

pub struct DocumentPageInput {
    pub path: String,
    pub points: Option<PageDimensions>,
}

pub struct PageDimensions {
    pub width: f64,
    pub height: f64,
}

pub fn render_slide_metafile(bytes: Vec<u8>) -> Option<Vec<u8>> {
    notebook::metafile::render(bytes)
}

pub fn read_pdf_page_sizes(path: String, limit: u32) -> Option<Vec<Option<PageDimensions>>> {
    notebook::pdf_import::page_sizes(std::path::Path::new(&path), limit as usize).map(|pages| {
        pages
            .into_iter()
            .map(|size| size.map(|[width, height]| PageDimensions { width, height }))
            .collect()
    })
}

impl From<DocumentPageInput> for media::StagedPage {
    fn from(page: DocumentPageInput) -> Self {
        Self {
            path: page.path,
            points: page.points.map(|p| [p.width, p.height]),
        }
    }
}

pub struct NotebookThumbnail {
    pub paper: PagePaper,
    pub paper_rgb: Option<u32>,
    pub width: f64,
    pub height: f64,
    pub strokes: Vec<RenderedStroke>,
}

pub struct PagePreview {
    pub paper_rgb: Option<u32>,
    pub width: f64,
    pub height: f64,
    pub paper: PagePaper,
    pub strokes: Vec<RenderedStroke>,
}

/// A small opaque picture of a page.
pub struct PageDraft {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

pub struct AddedPage {
    pub page: PageSnapshot,
    pub durable: bool,
}

#[derive(Clone, Copy)]
pub enum PagePaper {
    Blank,
    Lined,
    Grid,
    Dots,
    DenseGrid,
}

pub enum PageEdit {
    Undo,
    Redo,
}

pub struct EraserPoint {
    pub x: f64,
    pub y: f64,
}

pub enum ShapeKind {
    Line,
    Rectangle,
    Ellipse,
    Triangle,
}

#[derive(Clone, Copy)]
pub enum InkBrush {
    Pen,
    Highlighter,
    Fountain,
    Pencil,
}
impl From<InkBrush> for Brush {
    fn from(value: InkBrush) -> Self {
        match value {
            InkBrush::Pen => Self::Pen,
            InkBrush::Highlighter => Self::Highlighter,
            InkBrush::Fountain => Self::Fountain,
            InkBrush::Pencil => Self::Pencil,
        }
    }
}
impl From<Brush> for InkBrush {
    fn from(value: Brush) -> Self {
        match value {
            Brush::Pen => Self::Pen,
            Brush::Highlighter => Self::Highlighter,
            Brush::Fountain => Self::Fountain,
            Brush::Pencil => Self::Pencil,
        }
    }
}
pub struct ShapeInput {
    pub kind: ShapeKind,
    pub start: EraserPoint,
    pub end: EraserPoint,
    pub third: Option<EraserPoint>,
    pub opacity: f64,
    pub brush: InkBrush,
    pub width: f64,
    pub rgb: u32,
}

pub struct SelectionTransform {
    pub a: f64,
    pub b: f64,
    pub tx: f64,
    pub ty: f64,
}

pub struct PageArtworkUpdate {
    pub page_id: u32,
    pub removed: Vec<u32>,
    pub restored: Vec<RenderedStroke>,
    pub paper: PagePaper,
}

pub struct EditorUpdate {
    pub other_page: Option<PageArtworkUpdate>,
    pub page_id: u32,
    pub page_papers: Option<Vec<PagePaper>>,
    pub removed: Vec<u32>,
    pub restored: Vec<RenderedStroke>,
    pub paper: PagePaper,
    pub can_undo: bool,
    pub can_redo: bool,
    pub durable: bool,
}

pub struct PageSize {
    pub id: u32,
    pub width: f64,
    pub height: f64,
}

pub struct PageSnapshot {
    pub paper_rgb: Option<u32>,
    pub infinite_canvas: bool,
    pub notebook_id: String,
    pub title: String,
    pub page_id: u32,
    pub width: f64,
    pub height: f64,
    pub max_stroke_samples: u32,
    pub paper: PagePaper,
    pub can_undo: bool,
    pub can_redo: bool,
    pub strokes: Vec<RenderedStroke>,
}

pub enum StrokeLine {
    Variable,
    Fixed,
    Dashed,
    Dotted,
}

pub struct StrokeInput {
    pub width: f64,
    pub rgb: u32,
    pub opacity: f64,
    pub brush: InkBrush,
    pub line: StrokeLine,
    pub samples: Vec<PointerSample>,
}

pub struct PointerSample {
    pub x: f64,
    pub y: f64,
    pub pressure: f64,
    pub time_ms: u32,
    pub tilt: Option<f64>,
    pub orientation: Option<f64>,
}

pub struct EditableOutline {
    pub points: Vec<RenderPoint>,
    pub pattern: Option<StrokeLine>,
}

pub struct RenderPoint {
    pub x: f64,
    pub y: f64,
    pub radius: f64,
    pub break_before: bool,
}

pub struct RenderedStroke {
    pub brush: InkBrush,
    pub id: u32,
    pub rgb: u32,
    pub opacity: f64,
    pub points: Vec<RenderPoint>,
    pub media: Option<RenderedMedia>,
}

#[frb]
pub struct RenderedMedia {
    pub font_size: Option<f64>,
    pub format: Option<FontFormat>,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub transform: SelectionTransform,
    pub label: Option<String>,
    pub outline: Option<Vec<f32>>,
    pub png: Option<Vec<u8>>,
    #[frb(default = false)]
    pub fixed: bool,
}

pub struct StrokeUpdate {
    pub stroke: RenderedStroke,
    pub durable: bool,
}

pub fn open_library(application_support: String) -> Result<NotebookLibrary> {
    let library = Library::open(application_support)?;
    // A failure here must not keep the library closed.
    #[cfg(feature = "filled-notebooks")]
    library.add_filled_notebooks().ok();
    Ok(NotebookLibrary {
        library,
        clipboard: Arc::default(),
    })
}

impl NotebookLibrary {
    pub fn list(&self) -> Result<Vec<LibraryEntry>> {
        Ok(self
            .library
            .list()?
            .into_iter()
            .map(library_entry)
            .collect())
    }

    pub fn workspace(&self) -> Result<WorkspaceState> {
        let state = self.library.workspace()?;
        Ok(WorkspaceState {
            notebooks: state
                .notebooks
                .into_iter()
                .map(|book| WorkspaceBook {
                    cover: book.cover.map(|c| NotebookCover {
                        rgb: c.rgb,
                        pattern: c.pattern,
                        photo: c.photo(),
                    }),
                    id: book.entry.id,
                    title: book.entry.title,
                    folder_id: book.organization.folder_id,
                    favorite: book.organization.favorite,
                    opened_ms: book.organization.opened_ms.map(|ms| ms as f64),
                    last_viewed_page: book.organization.last_viewed_page,
                    created_ms: book.created_ms as f64,
                    modified_ms: book.modified_ms as f64,
                    infinite_canvas: book.infinite_canvas,
                    page_count: book.page_count,
                })
                .collect(),
            unreadable_notebooks: state.unreadable_notebooks,
            folders: state.folders.into_iter().map(library_folder).collect(),
            preferences: state.preferences.into(),
        })
    }

    pub fn thumbnail(&self, id: String) -> Result<NotebookThumbnail> {
        let (page, strokes, paper) = self.library.thumbnail(&id)?;
        let strokes = strokes.into_iter().map(render).collect();
        Ok(NotebookThumbnail {
            paper: page_paper(paper),
            paper_rgb: page.background.rgb(),
            width: page.width,
            height: page.height,
            strokes,
        })
    }

    pub fn create_folder(
        &self,
        name: String,
        parent_id: Option<String>,
        color: Option<u32>,
        emoji: Option<String>,
    ) -> Result<bool> {
        Ok(self.library.create_folder(name, parent_id, color, emoji)?)
    }

    pub fn edit_folder(
        &self,
        id: String,
        name: String,
        color: Option<u32>,
        emoji: Option<String>,
    ) -> Result<bool> {
        Ok(self.library.edit_folder(&id, &name, color, emoji)?)
    }

    pub fn move_folder(&self, id: String, parent_id: Option<String>) -> Result<bool> {
        Ok(self.library.move_folder(&id, parent_id)?)
    }

    pub fn delete_folder(&self, id: String, mode: FolderDeletionMode) -> Result<bool> {
        use notebook::library::FolderContents;
        let contents = match mode {
            FolderDeletionMode::MoveContentsUp => FolderContents::MoveUp,
            FolderDeletionMode::DeleteContents => FolderContents::Delete,
        };
        Ok(self.library.delete_folder(&id, contents)?)
    }

    pub fn move_notebook(&self, id: String, folder_id: Option<String>) -> Result<bool> {
        Ok(self.library.move_notebook(&id, folder_id)?)
    }

    pub fn set_favorite(&self, id: String, favorite: bool) -> Result<bool> {
        Ok(self.library.set_favorite(&id, favorite)?)
    }

    pub fn mark_opened(&self, id: String) -> Result<bool> {
        Ok(self.library.mark_opened(&id)?)
    }

    pub fn remember_page(&self, id: String, page_id: u32) -> Result<bool> {
        Ok(self.library.remember_page(&id, page_id)?)
    }

    pub fn set_preferences(&self, preferences: LocalPreferences) -> Result<bool> {
        Ok(self.library.set_preferences(preferences.into())?)
    }

    pub fn open_default(&self) -> Result<NotebookSession> {
        Ok(self.session(self.library.open_default()?))
    }

    pub fn open_notebook(&self, id: String) -> Result<NotebookSession> {
        match self
            .library
            .wait_for_notebook(&id, std::time::Duration::from_secs(10))
        {
            Ok(store) => Ok(self.session(store)),
            Err(StoreError::Busy) => Err(anyhow!(
                "The notebook is still in use after 10 seconds. Please try again."
            )),
            Err(error) => Err(error.into()),
        }
    }

    pub fn export_library(&self, destination: String, pdf: bool) -> Result<()> {
        Ok(self.library.export_library(destination, pdf)?)
    }

    pub fn restore_library(&self, source: String) -> Result<bool> {
        Ok(self.library.restore_library(source)?)
    }

    pub fn export_backup(&self, id: String, destination: String) -> Result<()> {
        Ok(self.library.export_backup(&id, destination)?)
    }

    pub fn import_document(
        &self,
        title: String,
        paths: Vec<DocumentPageInput>,
    ) -> Result<ImportedDocument> {
        let (store, durable) = self
            .library
            .import_document(&title, paths.into_iter().map(Into::into).collect())?;
        Ok(ImportedDocument {
            id: store.notebook().manifest().notebook_id.clone(),
            durable,
            session: self.session(store),
        })
    }

    pub fn restore_backup(&self, source: String) -> Result<LibraryChange> {
        Ok(library_change(self.library.restore_backup(source)?))
    }

    pub fn create(&self, title: String) -> Result<LibraryChange> {
        Ok(library_change(self.library.create(&title)?))
    }

    pub fn create_styled(
        &self,
        title: String,
        folder_id: Option<String>,
        infinite_canvas: bool,
        cover: NotebookCover,
    ) -> Result<LibraryChange> {
        let cover = notebook::document::Cover::from_input(cover.rgb, cover.pattern, cover.photo)?;
        Ok(library_change(self.library.create_with_cover(
            &title,
            folder_id.as_deref(),
            infinite_canvas,
            Some(cover),
        )?))
    }

    pub fn create_canvas(&self, title: String, folder_id: Option<String>) -> Result<LibraryChange> {
        Ok(library_change(self.library.create_with_layout(
            &title,
            folder_id.as_deref(),
            true,
        )?))
    }

    pub fn create_in_folder(&self, title: String, folder_id: String) -> Result<LibraryChange> {
        Ok(library_change(
            self.library.create_in_folder(&title, Some(&folder_id))?,
        ))
    }

    pub fn rename(&self, id: String, title: String) -> Result<LibraryChange> {
        Ok(library_change(self.library.rename(&id, &title)?))
    }

    pub fn delete(&self, id: String) -> Result<bool> {
        Ok(self.library.delete(&id)?)
    }
    pub fn recently_deleted(&self) -> Result<Vec<LibraryEntry>> {
        Ok(self
            .library
            .recently_deleted()?
            .into_iter()
            .map(library_entry)
            .collect())
    }

    pub fn recover_deleted(&self, id: String) -> Result<bool> {
        Ok(self.library.recover_deleted(&id)?)
    }

    pub fn purge_deleted(&self, id: String) -> Result<bool> {
        Ok(self.library.purge_deleted(&id)?)
    }

    fn session(&self, store: Store) -> NotebookSession {
        NotebookSession {
            store: Mutex::new(store),
            clipboard: Arc::clone(&self.clipboard),
        }
    }
}

fn library_entry(entry: NotebookEntry) -> LibraryEntry {
    LibraryEntry {
        id: entry.id,
        title: entry.title,
    }
}

fn library_change(change: NotebookChange) -> LibraryChange {
    LibraryChange {
        entry: library_entry(change.entry),
        durable: change.durable,
    }
}

pub enum PageAction {
    Add,
    Duplicate,
    Clear,
    Delete,
    Move,
    SetTemplate,
}

impl NotebookSession {
    pub fn manage_page(
        &self,
        page_id: u32,
        action: PageAction,
        destination: Option<u32>,
        paper: Option<PagePaper>,
    ) -> Result<bool> {
        let mut store = self.lock()?;
        Ok(match action {
            PageAction::Add => store.insert_page(page_id, false)?.durable,
            PageAction::Duplicate => store.insert_page(page_id, true)?.durable,
            PageAction::Clear => store.clear_page(page_id)?,
            PageAction::Delete => store.delete_page(page_id)?,
            PageAction::Move => store.move_page(
                page_id,
                destination.ok_or(StoreError::InvalidEdit)? as usize,
            )?,
            PageAction::SetTemplate => {
                store
                    .apply_template(
                        page_id,
                        core_paper(paper.ok_or(StoreError::InvalidEdit)?),
                        true,
                    )?
                    .durable
            }
        })
    }

    pub fn move_pages(&self, page_ids: Vec<u32>, destination: u32) -> Result<bool> {
        Ok(self.lock()?.move_pages(&page_ids, destination as usize)?)
    }

    pub fn delete_pages(&self, page_ids: Vec<u32>) -> Result<bool> {
        Ok(self.lock()?.delete_pages(&page_ids)?)
    }

    pub fn page_ids(&self) -> Result<Vec<u32>> {
        Ok(self
            .lock()?
            .notebook()
            .manifest()
            .pages
            .iter()
            .map(|page| page.id)
            .collect())
    }

    pub fn page_sizes(&self) -> Result<Vec<PageSize>> {
        Ok(self
            .lock()?
            .notebook()
            .manifest()
            .pages
            .iter()
            .map(|page| PageSize {
                id: page.id,
                width: page.width,
                height: page.height,
            })
            .collect())
    }

    pub fn load_snapshot(&self) -> Result<PageSnapshot> {
        let store = self.lock()?;
        snapshot(&store, first_page_id(&store))
    }

    pub fn load_page(&self, page_id: u32) -> Result<PageSnapshot> {
        snapshot(&*self.lock()?, page_id)
    }

    pub fn preview_page(&self, page_id: u32) -> Result<PagePreview> {
        let (paper_rgb, width, height, paper, geometry) = {
            let store = self.lock()?;
            let page = store
                .notebook()
                .manifest()
                .pages
                .iter()
                .find(|page| page.id == page_id)
                .ok_or(StoreError::PageNotFound)?;
            let view = store.page(page_id)?;
            let geometry: Vec<_> = view
                .visible_strokes()
                .map(|stroke| view.render(stroke))
                .collect();
            (
                page.background.rgb(),
                page.width,
                page.height,
                page_paper(view.paper),
                geometry,
            )
        };
        Ok(PagePreview {
            paper_rgb,
            width,
            height,
            paper,
            strokes: geometry.into_iter().map(render).collect(),
        })
    }

    /// Paint a page with its longest side at `edge` pixels. Only reading the
    /// page holds the notebook, so writing and other drafts can go on.
    pub fn draft_page(&self, page_id: u32, edge: u32) -> Result<PageDraft> {
        let copy = self.lock()?.peek_page(page_id)?;
        let draft = notebook::draft::paint(&copy, edge.clamp(1, 1024))
            .ok_or_else(|| anyhow!("The page could not be painted."))?;
        Ok(PageDraft {
            width: draft.width,
            height: draft.height,
            rgba: draft.rgba,
        })
    }

    pub fn import_pages(&self, paths: Vec<DocumentPageInput>) -> Result<bool> {
        Ok(self
            .lock()?
            .import_pages(paths.into_iter().map(Into::into).collect())?)
    }

    pub fn share_note(&self, destination: String, ids: Vec<u32>) -> Result<()> {
        Ok(self.lock()?.write_pages(destination.as_ref(), &ids)?)
    }

    pub fn share_pdf(&self, ids: Vec<u32>) -> Result<Vec<u8>> {
        Ok(notebook::pdf::export_pages(&*self.lock()?, &ids)?)
    }

    pub fn export_note(&self, destination: String) -> Result<()> {
        Ok(self.lock()?.write_archive(destination.as_ref())?)
    }

    pub fn export_pdf(&self, page_id: Option<u32>) -> Result<Vec<u8>> {
        Ok(notebook::pdf::export(&*self.lock()?, page_id)?)
    }

    pub fn add_page(&self) -> Result<AddedPage> {
        let mut store = self.lock()?;
        let result = store.add_page()?;
        Ok(AddedPage {
            page: snapshot(&store, result.id)?,
            durable: result.durable,
        })
    }

    pub fn commit_stroke(&self, input: StrokeInput) -> Result<StrokeUpdate> {
        let mut store = self.lock()?;
        let page_id = first_page_id(&store);
        commit(&mut store, page_id, input)
    }

    pub fn commit_page_stroke(&self, page_id: u32, input: StrokeInput) -> Result<StrokeUpdate> {
        commit(&mut *self.lock()?, page_id, input)
    }

    pub fn commit_shape(&self, page_id: u32, input: ShapeInput) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let kind = match input.kind {
            ShapeKind::Line => Shape::Line,
            ShapeKind::Rectangle => Shape::Rectangle,
            ShapeKind::Ellipse => Shape::Ellipse,
            ShapeKind::Triangle => Shape::Triangle,
        };
        let result = store.commit_shape(
            page_id,
            Style {
                width: input.width,
                rgb: input.rgb,
                opacity: input.opacity,
                brush: input.brush.into(),
                line_style: LineStyle::Fixed,
            },
            kind,
            [[input.start.x, input.start.y], [input.end.x, input.end.y]]
                .into_iter()
                .chain(input.third.map(|p| [p.x, p.y])),
        )?;
        inserted(&store, page_id, result)
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "typed text properties shared by insertion and editing"
    )]
    pub fn commit_text(
        &self,
        format: Option<FontFormat>,
        replace_id: Option<u32>,
        page_id: u32,
        position: EraserPoint,
        text: String,
        size: f64,
        rgb: u32,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let frame = format
            .as_ref()
            .and_then(|f| f.frame.as_ref())
            .map(|r| media::Bounds {
                x: r.x,
                y: r.y,
                width: r.width,
                height: r.height,
            });
        let format = format
            .map(|f| media::TextFormat {
                alignment: f.alignment,
                bold: f.bold,
                italic: f.italic,
                underline: f.underline,
                spacing: f.spacing,
            })
            .unwrap_or_default();
        let format = media::TextOptions { format, frame };
        if let Some(id) = replace_id {
            let change = store.edit_text(page_id, id, text, size, rgb, format)?;
            return editor_update(&store, page_id, change);
        }
        let result = store.commit_formatted_text(
            page_id,
            [position.x, position.y],
            text,
            size,
            rgb,
            format,
        )?;
        inserted(&store, page_id, result)
    }

    pub fn commit_image(
        &self,
        page_id: u32,
        position: EraserPoint,
        bytes: Vec<u8>,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let result = store.commit_image(page_id, [position.x, position.y], bytes)?;
        inserted(&store, page_id, result)
    }

    pub fn erase(
        &self,
        page_id: u32,
        points: Vec<EraserPoint>,
        width: f64,
        partial: bool,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.erase_with(
            page_id,
            points.into_iter().map(|p| [p.x, p.y]).collect(),
            Eraser { width, partial },
        )?;
        editor_update(&store, page_id, change)
    }

    pub fn erase_scribble(&self, page_id: u32, points: Vec<EraserPoint>) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let points = points.into_iter().map(|p| [p.x, p.y]).collect();
        let change = store.erase_scribble(page_id, points)?;
        editor_update(&store, page_id, change)
    }

    pub fn select_ink(&self, page_id: u32, polygon: Vec<EraserPoint>) -> Result<Vec<u32>> {
        let points: Vec<_> = polygon.into_iter().map(|p| [p.x, p.y]).collect();
        Ok(self.lock()?.select_ink(page_id, &points)?)
    }

    pub fn move_selection(
        &self,
        page_id: u32,
        ids: Vec<u32>,
        dx: f64,
        dy: f64,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.move_selection(page_id, ids, [dx, dy])?;
        editor_update(&store, page_id, change)
    }

    pub fn editable_outline(&self, page_id: u32, id: u32) -> Result<Option<EditableOutline>> {
        Ok(self
            .lock()?
            .editable_outline(page_id, id)?
            .map(|(points, style)| EditableOutline {
                pattern: match style {
                    LineStyle::Dashed => Some(StrokeLine::Dashed),
                    LineStyle::Dotted => Some(StrokeLine::Dotted),
                    _ => None,
                },
                points: points
                    .into_iter()
                    .map(|p| RenderPoint {
                        x: p.x,
                        y: p.y,
                        radius: p.radius,
                        break_before: false,
                    })
                    .collect(),
            }))
    }

    pub fn reshape(&self, page_id: u32, id: u32, points: Vec<EraserPoint>) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.reshape(
            page_id,
            id,
            points.into_iter().map(|p| [p.x, p.y]).collect(),
        )?;
        editor_update(&store, page_id, change)
    }

    pub fn transform_selection(
        &self,
        page_id: u32,
        ids: Vec<u32>,
        transform: SelectionTransform,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.transform_selection(
            page_id,
            ids,
            Transform {
                a: transform.a,
                b: transform.b,
                tx: transform.tx,
                ty: transform.ty,
            },
        )?;
        editor_update(&store, page_id, change)
    }

    pub fn transfer_selection(
        &self,
        source_id: u32,
        destination_id: u32,
        ids: Vec<u32>,
        position: EraserPoint,
    ) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change =
            store.transfer_selection(source_id, destination_id, ids, [position.x, position.y])?;
        editor_update(&store, destination_id, change)
    }

    pub fn delete_selection(&self, page_id: u32, ids: Vec<u32>) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.delete_selection(page_id, ids)?;
        editor_update(&store, page_id, change)
    }

    pub fn has_selection_clipboard(&self) -> Result<bool> {
        Ok(self.selection_clipboard()?.is_some())
    }

    pub fn copy_selection(
        &self,
        page_id: u32,
        ids: Vec<u32>,
        cut: bool,
    ) -> Result<Option<EditorUpdate>> {
        let mut store = self.lock()?;
        let copy = store.copy_selection(page_id, &ids)?;
        let mut clipboard = self.selection_clipboard()?;
        let change = if cut {
            Some(store.delete_selection(page_id, ids)?)
        } else {
            None
        };
        *clipboard = Some(copy);
        change
            .map(|change| editor_update(&store, page_id, change))
            .transpose()
    }

    pub fn paste_selection(&self, page_id: u32, position: EraserPoint) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let clipboard = self.selection_clipboard()?;
        let copy = clipboard.as_ref().ok_or(StoreError::InvalidEdit)?;
        let change = store.paste_selection(page_id, copy, [position.x, position.y])?;
        editor_update(&store, page_id, change)
    }

    fn selection_clipboard(&self) -> Result<MutexGuard<'_, Option<SelectionClipboard>>> {
        self.clipboard
            .lock()
            .map_err(|_| anyhow!("The selection clipboard could not be accessed."))
    }

    pub fn set_paper(&self, page_id: u32, paper: PagePaper) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let paper = core_paper(paper);
        let change = store.set_template(page_id, paper)?;
        editor_update(&store, page_id, change)
    }

    pub fn edit_history(&self, page_id: u32, command: PageEdit) -> Result<EditorUpdate> {
        let mut store = self.lock()?;
        let change = store.step_history(page_id, matches!(command, PageEdit::Redo))?;
        editor_update(&store, change.page_id.unwrap_or(page_id), change)
    }

    pub fn reopen(&self) -> Result<PageSnapshot> {
        let mut store = self.lock()?;
        store.reopen()?;
        snapshot(&store, first_page_id(&store))
    }

    pub fn reopen_page(&self, page_id: u32) -> Result<PageSnapshot> {
        let mut store = self.lock()?;
        store.reopen()?;
        snapshot(&store, page_id)
    }

    #[frb(ignore)]
    fn lock(&self) -> Result<MutexGuard<'_, Store>> {
        self.store
            .lock()
            .map_err(|_| anyhow!("The notebook session became unavailable."))
    }
}

fn commit(store: &mut Store, page_id: u32, input: StrokeInput) -> Result<StrokeUpdate> {
    let result = store.commit_on_page(
        page_id,
        Style {
            width: input.width,
            rgb: input.rgb,
            opacity: input.opacity,
            line_style: match (input.line, input.brush) {
                (StrokeLine::Variable, InkBrush::Pen)
                | (StrokeLine::Fixed, InkBrush::Highlighter) => LineStyle::Legacy,
                (StrokeLine::Variable, _) => LineStyle::Variable,
                (StrokeLine::Fixed, _) => LineStyle::Fixed,
                (StrokeLine::Dashed, _) => LineStyle::Dashed,
                (StrokeLine::Dotted, _) => LineStyle::Dotted,
            },
            brush: input.brush.into(),
        },
        input
            .samples
            .into_iter()
            .map(|sample| Sample {
                x: sample.x,
                y: sample.y,
                pressure: sample.pressure,
                time_ms: sample.time_ms,
                tilt: sample.tilt,
                orientation: sample.orientation,
            })
            .collect(),
    )?;
    Ok(StrokeUpdate {
        stroke: render(store.render_stroke(page_id, result.id)?),
        durable: result.durable,
    })
}

fn first_page_id(store: &Store) -> u32 {
    store.notebook().manifest().pages[0].id
}

fn inserted(store: &Store, page_id: u32, result: Commit) -> Result<EditorUpdate> {
    editor_update(
        store,
        page_id,
        EditChange {
            restored: vec![result.id],
            durable: result.durable,
            ..Default::default()
        },
    )
}

fn editor_update(store: &Store, page_id: u32, change: EditChange) -> Result<EditorUpdate> {
    let (paper, can_undo, can_redo) = store.edit_state(page_id)?;
    let other_page = change
        .other_page
        .map(|other| {
            let id = other.page_id.ok_or(StoreError::Incomplete)?;
            Ok::<_, StoreError>(PageArtworkUpdate {
                page_id: id,
                removed: other.removed,
                restored: render_ids(store, id, other.restored)?,
                paper: page_paper(store.edit_state(id)?.0),
            })
        })
        .transpose()?;
    Ok(EditorUpdate {
        page_id,
        page_papers: change
            .template_changed
            .then(|| store.page_papers().into_iter().map(page_paper).collect()),
        removed: change.removed,
        restored: render_ids(store, page_id, change.restored)?,
        other_page,
        paper: page_paper(paper),
        can_undo,
        can_redo,
        durable: change.durable,
    })
}

fn render_ids(
    store: &Store,
    page_id: u32,
    ids: Vec<u32>,
) -> Result<Vec<RenderedStroke>, StoreError> {
    ids.into_iter()
        .map(|id| Ok(render(store.render_stroke(page_id, id)?)))
        .collect()
}

fn page_paper(paper: Paper) -> PagePaper {
    match paper {
        Paper::Blank => PagePaper::Blank,
        Paper::Lined => PagePaper::Lined,
        Paper::Grid => PagePaper::Grid,
        Paper::Dots => PagePaper::Dots,
        Paper::DenseGrid => PagePaper::DenseGrid,
    }
}

fn snapshot(store: &Store, page_id: u32) -> Result<PageSnapshot> {
    let notebook = store.notebook();
    let manifest = notebook.manifest();
    let page = manifest
        .pages
        .iter()
        .find(|page| page.id == page_id)
        .ok_or(StoreError::PageNotFound)?;
    let view = store.page(page_id)?;
    let (_, can_undo, can_redo) = store.edit_state(page_id)?;
    Ok(PageSnapshot {
        paper_rgb: page.background.rgb(),
        infinite_canvas: manifest.infinite_canvas,
        notebook_id: manifest.notebook_id.clone(),
        title: manifest.title.clone(),
        page_id,
        width: page.width,
        height: page.height,
        max_stroke_samples: MAX_STROKE_SAMPLES as u32,
        strokes: view
            .visible_strokes()
            .map(|stroke| render(view.render(stroke)))
            .collect(),
        paper: page_paper(view.paper),
        can_undo,
        can_redo,
    })
}

fn library_folder(folder: Folder) -> LibraryFolder {
    LibraryFolder {
        id: folder.id,
        name: folder.name,
        parent_id: folder.parent_id,
        color: folder.color,
        emoji: folder.emoji,
    }
}

impl From<Preferences> for LocalPreferences {
    fn from(value: Preferences) -> Self {
        Self {
            editor: value.editor.map(|d| EditorDefaults {
                title: d.title,
                date_position: d.date_position,
                time_position: d.time_position,
                paper: d.paper,
                page_size: d.page_size,
                landscape: d.landscape,
                paper_rgb: d.paper_rgb,
                paper_colors: d.paper_colors,
                font_size: d.font_size,
                font_rgb: d.font_rgb,
                font_colors: d.font_colors,
                bold: d.bold,
                italic: d.italic,
                underline: d.underline,
                spacing: d.spacing,
                shape_hold: d.shape_hold,
                straight_lines: d.straight_lines,
                square_roots: d.square_roots,
                scribble_to_erase: d.scribble_to_erase,
                smart_highlighter: d.smart_highlighter,
                canvas_haptics: d.canvas_haptics,
                content_matches_theme: d.content_matches_theme,
                toolbar_at_top: d.toolbar_at_top,
                keep_device_awake: d.keep_device_awake,
                hide_status_bar: d.hide_status_bar,
                hide_navigation_bar: d.hide_navigation_bar,

                history_gesture: d.history_gesture,
                focus_tap: d.focus_tap,
                stylus_action: d.stylus_action,
                tap_anywhere: d.tap_anywhere,
            }),
            appearance: match value.appearance {
                Appearance::System => AppearanceMode::System,
                Appearance::Light => AppearanceMode::Light,
                Appearance::Dark => AppearanceMode::Dark,
            },
            view: match value.view {
                LibraryView::Grid => NotebookView::Grid,
                LibraryView::List => NotebookView::List,
            },
            sort_by: match value.sort_by {
                SortBy::Name => NotebookSort::Name,
                SortBy::Modified => NotebookSort::Modified,
                SortBy::Created => NotebookSort::Created,
            },
            ascending: value.ascending,
            left_handed: value.left_handed,
            presets: value
                .presets
                .into_iter()
                .map(|p| ToolPresets {
                    tool: p.tool,
                    widths_tenths: p.widths_tenths,
                    opacity_percents: p.opacity_percents,
                    colors: p.colors,
                })
                .collect(),
            tool_selections: value
                .tool_selections
                .into_iter()
                .map(|s| ToolSelection {
                    tool: s.tool,
                    width_slot: s.width_slot,
                    opacity_percent: s.opacity_percent,
                    color: s.color,
                    line: s.line.and_then(|line| match line {
                        LineStyle::Variable => Some(StrokeLine::Variable),
                        LineStyle::Fixed => Some(StrokeLine::Fixed),
                        LineStyle::Dashed => Some(StrokeLine::Dashed),
                        LineStyle::Dotted => Some(StrokeLine::Dotted),
                        LineStyle::Legacy => None,
                    }),
                    alternate_mode: s.alternate_mode,
                })
                .collect(),
            finger_drawing: value.finger_drawing,
        }
    }
}

impl From<LocalPreferences> for Preferences {
    fn from(value: LocalPreferences) -> Self {
        Self {
            editor: value.editor.map(|d| notebook::workspace::EditorDefaults {
                title: d.title,
                date_position: d.date_position,
                time_position: d.time_position,
                paper: d.paper,
                page_size: d.page_size,
                landscape: d.landscape,
                paper_rgb: d.paper_rgb,
                paper_colors: d.paper_colors,
                font_size: d.font_size,
                font_rgb: d.font_rgb,
                font_colors: d.font_colors,
                bold: d.bold,
                italic: d.italic,
                underline: d.underline,
                spacing: d.spacing,
                shape_hold: d.shape_hold,
                straight_lines: d.straight_lines,
                square_roots: d.square_roots,
                scribble_to_erase: d.scribble_to_erase,
                smart_highlighter: d.smart_highlighter,
                canvas_haptics: d.canvas_haptics,
                content_matches_theme: d.content_matches_theme,
                toolbar_at_top: d.toolbar_at_top,
                keep_device_awake: d.keep_device_awake,
                hide_status_bar: d.hide_status_bar,
                hide_navigation_bar: d.hide_navigation_bar,

                history_gesture: d.history_gesture,
                focus_tap: d.focus_tap,
                stylus_action: d.stylus_action,
                tap_anywhere: d.tap_anywhere,
            }),
            appearance: match value.appearance {
                AppearanceMode::System => Appearance::System,
                AppearanceMode::Light => Appearance::Light,
                AppearanceMode::Dark => Appearance::Dark,
            },
            view: match value.view {
                NotebookView::Grid => LibraryView::Grid,
                NotebookView::List => LibraryView::List,
            },
            sort_by: match value.sort_by {
                NotebookSort::Name => SortBy::Name,
                NotebookSort::Modified => SortBy::Modified,
                NotebookSort::Created => SortBy::Created,
            },
            ascending: value.ascending,
            left_handed: value.left_handed,
            presets: value
                .presets
                .into_iter()
                .map(|p| notebook::workspace::ToolPresets {
                    tool: p.tool,
                    widths_tenths: p.widths_tenths,
                    opacity_percents: p.opacity_percents,
                    colors: p.colors,
                })
                .collect(),
            tool_selections: value
                .tool_selections
                .into_iter()
                .map(|s| notebook::workspace::ToolSelection {
                    tool: s.tool,
                    width_slot: s.width_slot,
                    opacity_percent: s.opacity_percent,
                    color: s.color,
                    line: s.line.map(|line| match line {
                        StrokeLine::Variable => LineStyle::Variable,
                        StrokeLine::Fixed => LineStyle::Fixed,
                        StrokeLine::Dashed => LineStyle::Dashed,
                        StrokeLine::Dotted => LineStyle::Dotted,
                    }),
                    alternate_mode: s.alternate_mode,
                })
                .collect(),
            finger_drawing: value.finger_drawing,
        }
    }
}

fn render(stroke: StrokeGeometry) -> RenderedStroke {
    RenderedStroke {
        id: stroke.id,
        brush: stroke.style.brush.into(),
        rgb: stroke.style.rgb,
        opacity: stroke.style.opacity,
        media: stroke.media.map(|(media, transform)| {
            let bounds = media.bounds();
            let (label, outline, png, font_size, format) = match media {
                Media::Text {
                    text,
                    size,
                    format,
                    manual_box,
                    ..
                } => {
                    let outline = media::text_outline(&text, size, bounds.width, format);
                    (
                        Some(text),
                        Some(outline),
                        None,
                        Some(size),
                        Some(FontFormat {
                            frame: manual_box.then_some(TextFrame {
                                x: bounds.x,
                                y: bounds.y,
                                width: bounds.width,
                                height: bounds.height,
                            }),
                            alignment: format.alignment,
                            bold: format.bold,
                            italic: format.italic,
                            underline: format.underline,
                            spacing: format.spacing,
                        }),
                    )
                }
                Media::Image { png, .. } => (None, None, Some(png), None, None),
            };
            RenderedMedia {
                font_size,
                format,
                x: bounds.x,
                y: bounds.y,
                width: bounds.width,
                height: bounds.height,
                transform: SelectionTransform {
                    a: transform.a,
                    b: transform.b,
                    tx: transform.tx,
                    ty: transform.ty,
                },
                label,
                outline,
                png,
                fixed: stroke.fixed_media,
            }
        }),
        points: stroke
            .paths
            .into_iter()
            .flat_map(|path| {
                path.into_iter()
                    .enumerate()
                    .map(|(index, point)| RenderPoint {
                        x: point.x,
                        y: point.y,
                        radius: point.radius,
                        break_before: index == 0,
                    })
            })
            .collect(),
    }
}

pub fn encode_page_jpeg(width: u32, height: u32, rgba: Vec<u8>) -> Result<Vec<u8>> {
    Ok(media::encode_page_jpeg(width, height, rgba)?)
}

fn core_paper(paper: PagePaper) -> Paper {
    match paper {
        PagePaper::Blank => Paper::Blank,
        PagePaper::Lined => Paper::Lined,
        PagePaper::Grid => Paper::Grid,
        PagePaper::Dots => Paper::Dots,
        PagePaper::DenseGrid => Paper::DenseGrid,
    }
}
