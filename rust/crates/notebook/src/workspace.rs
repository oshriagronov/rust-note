use std::{collections::BTreeMap, io, path::Path};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    ink::LineStyle,
    library::validate_id,
    storage::{StoreError, publish, read_limited},
};

pub(crate) const WORKSPACE_FILE: &str = ".workspace.json";
const WORKSPACE_VERSION: u32 = 1;
pub(crate) const MAX_WORKSPACE_BYTES: u64 = 8 * 1024 * 1024;
const MAX_FOLDERS: usize = 1024;
const MAX_FOLDER_DEPTH: usize = 32;

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Appearance {
    #[default]
    System,
    Light,
    Dark,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum LibraryView {
    #[default]
    Grid,
    List,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum SortBy {
    Name,
    #[default]
    Modified,
    Created,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct ToolPresets {
    pub tool: String,
    pub widths_tenths: Vec<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub opacity_percents: Option<Vec<u8>>,
    pub colors: Vec<u32>,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct ToolSelection {
    pub tool: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub width_slot: Option<u8>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub opacity_percent: Option<u8>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub line: Option<LineStyle>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub alternate_mode: Option<bool>,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct EditorDefaults {
    pub title: String,
    pub date_position: u8,
    pub time_position: u8,
    pub paper: u8,
    pub page_size: u8,
    pub landscape: bool,
    pub paper_rgb: u32,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub paper_colors: Vec<u32>,
    pub font_size: u8,
    pub font_rgb: u32,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub font_colors: Vec<u32>,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub spacing: u8,
    pub shape_hold: bool,
    #[serde(default)]
    pub straight_lines: Option<bool>,
    #[serde(default)]
    pub square_roots: Option<bool>,
    #[serde(default = "enabled")]
    pub scribble_to_erase: bool,
    #[serde(default = "enabled")]
    pub smart_highlighter: bool,
    #[serde(default = "enabled")]
    pub canvas_haptics: bool,
    #[serde(default)]
    pub content_matches_theme: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub toolbar_at_top: bool,
    #[serde(default)]
    pub keep_device_awake: bool,
    #[serde(default)]
    pub hide_status_bar: bool,
    #[serde(default)]
    pub hide_navigation_bar: bool,

    pub history_gesture: u8,
    pub focus_tap: bool,
    pub stylus_action: u8,
    pub tap_anywhere: bool,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Preferences {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub editor: Option<EditorDefaults>,
    pub appearance: Appearance,
    pub view: LibraryView,
    pub sort_by: SortBy,
    pub ascending: bool,
    pub left_handed: bool,
    pub finger_drawing: bool,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub presets: Vec<ToolPresets>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tool_selections: Vec<ToolSelection>,
}

fn enabled() -> bool {
    true
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            editor: None,
            appearance: Appearance::System,
            view: LibraryView::Grid,
            sort_by: SortBy::Modified,
            ascending: false,
            left_handed: false,
            finger_drawing: false,
            presets: vec![],
            tool_selections: vec![],
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Folder {
    pub id: String,
    pub name: String,
    pub parent_id: Option<String>,
    pub color: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub emoji: Option<String>,
}

#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Organization {
    pub folder_id: Option<String>,
    pub favorite: bool,
    pub opened_ms: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_viewed_page: Option<u32>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Workspace {
    version: u32,
    pub folders: BTreeMap<String, Folder>,
    pub notebooks: BTreeMap<String, Organization>,
    pub preferences: Preferences,
}

impl Workspace {
    pub fn read(directory: &Path) -> Result<Self, StoreError> {
        let workspace = match read_limited(&directory.join(WORKSPACE_FILE), MAX_WORKSPACE_BYTES) {
            Ok(bytes) => serde_json::from_slice::<Self>(&bytes)?,
            Err(StoreError::Io(error)) if error.kind() == io::ErrorKind::NotFound => Self {
                version: WORKSPACE_VERSION,
                folders: BTreeMap::new(),
                notebooks: BTreeMap::new(),
                preferences: Preferences::default(),
            },
            Err(error) => return Err(error),
        };
        workspace.validate()?;
        Ok(workspace)
    }

    pub fn write(&self, directory: &Path) -> Result<bool, StoreError> {
        self.validate()?;
        let bytes = serde_json::to_vec(self)?;
        if bytes.len() as u64 > MAX_WORKSPACE_BYTES {
            return Err(StoreError::Size);
        }
        publish(directory, WORKSPACE_FILE, &bytes, true)
    }

    pub fn create_folder(
        &mut self,
        name: String,
        parent_id: Option<String>,
        color: Option<u32>,
        emoji: Option<String>,
    ) -> Result<Folder, StoreError> {
        self.check_folder(parent_id.as_deref())?;
        let id = Uuid::new_v4().to_string();
        let folder = Folder {
            id: id.clone(),
            name: name.trim().to_owned(),
            parent_id,
            color,
            emoji,
        };
        if self.folders.contains_key(&id) {
            return Err(io::Error::from(io::ErrorKind::AlreadyExists).into());
        }
        self.folders.insert(id, folder.clone());
        Ok(folder)
    }

    pub fn check_folder(&self, id: Option<&str>) -> Result<(), StoreError> {
        if id.is_some_and(|id| !self.folders.contains_key(id)) {
            return Err(StoreError::FolderNotFound);
        }
        Ok(())
    }

    pub(crate) fn validate(&self) -> Result<(), StoreError> {
        if let Some(d) = &self.preferences.editor
            && (d.title.chars().count() > 160
                || d.title.chars().any(char::is_control)
                || d.date_position > 2
                || d.time_position > 2
                || d.paper > 4
                || d.page_size > 2
                || d.paper_rgb > 0xffffff
                || d.paper_colors.iter().any(|&rgb| rgb > 0xffffff)
                || (d.font_rgb > 0xffffff && d.font_rgb != crate::ink::AUTO_INK)
                || d.font_colors.iter().any(|&rgb| rgb > 0xffffff)
                || !(8..=72).contains(&d.font_size)
                || !matches!(d.spacing, 10 | 12 | 15 | 20)
                || d.history_gesture > 3
                || d.stylus_action > 4)
        {
            return Err(StoreError::InvalidWorkspace);
        }
        let presets = &self.preferences.presets;
        for (i, p) in presets.iter().enumerate() {
            if !matches!(
                p.tool.as_str(),
                "pen" | "fountain" | "pencil" | "highlighter" | "eraser" | "laser" | "text"
            ) || presets[..i].iter().any(|other| other.tool == p.tool)
                || p.opacity_percents.as_ref().is_some_and(|values| {
                    p.tool != "highlighter"
                        || values.len() != 3
                        || values.iter().any(|v| !(1..=100).contains(v))
                })
                || p.widths_tenths.len() != 3
                || p.widths_tenths.iter().any(|w| !(3..=1280).contains(w))
                || p.colors.is_empty()
                || p.colors.len() > 64
                || p.colors
                    .iter()
                    .enumerate()
                    .any(|(j, c)| *c > 0xff_ffff || p.colors[..j].contains(c))
            {
                return Err(StoreError::InvalidWorkspace);
            }
        }
        let selections = &self.preferences.tool_selections;
        for (i, selection) in selections.iter().enumerate() {
            let tool = selection.tool.as_str();
            let ink = matches!(tool, "pen" | "fountain" | "pencil" | "highlighter");
            let mode = matches!(tool, "eraser" | "laser" | "lasso");
            if !(ink || mode || tool == "text")
                || selections[..i].iter().any(|other| other.tool == tool)
                || selection
                    .width_slot
                    .is_some_and(|slot| slot > 2 || matches!(tool, "lasso" | "text"))
                || selection.opacity_percent.is_some_and(|opacity| {
                    tool != "highlighter" || !matches!(opacity, 30 | 45 | 60)
                })
                || selection.color.is_some_and(|color| {
                    if color == crate::ink::AUTO_INK {
                        !matches!(tool, "pen" | "fountain" | "pencil" | "text")
                    } else {
                        color > 0xff_ffff || !(ink || matches!(tool, "laser" | "text"))
                    }
                })
                || selection
                    .line
                    .is_some_and(|line| !ink || line == LineStyle::Legacy)
                || (selection.alternate_mode.is_some() && !mode)
            {
                return Err(StoreError::InvalidWorkspace);
            }
        }
        if self.version != WORKSPACE_VERSION {
            return Err(StoreError::InvalidWorkspace);
        }
        if self.folders.len() > MAX_FOLDERS {
            return Err(StoreError::Size);
        }
        for (id, folder) in &self.folders {
            if id != &folder.id
                || Uuid::parse_str(id).is_err()
                || folder.name.trim().is_empty()
                || folder.name.len() > 1024
                || (folder.color.is_some() && folder.emoji.is_some())
                || folder.emoji.as_deref().is_some_and(|symbol| {
                    let base = symbol.strip_suffix('\u{fe0f}').unwrap_or(symbol);
                    let mut chars = base.chars();
                    !matches!(
                        chars.next(),
                        Some('\u{2600}'..='\u{27bf}' | '\u{1f300}'..='\u{1faff}' | '⭐')
                    ) || chars.next().is_some()
                })
                || folder.color.is_some_and(|color| color > 0xff_ffff)
            {
                return Err(StoreError::InvalidWorkspace);
            }
            let mut parent_id = folder.parent_id.as_ref();
            for _ in 1..MAX_FOLDER_DEPTH {
                let Some(id) = parent_id else { break };
                parent_id = self
                    .folders
                    .get(id)
                    .ok_or(StoreError::InvalidWorkspace)?
                    .parent_id
                    .as_ref();
            }
            if parent_id.is_some() {
                return Err(StoreError::InvalidWorkspace);
            }
        }
        for (id, notebook) in &self.notebooks {
            validate_id(id)?;
            self.check_folder(notebook.folder_id.as_deref())?;
            if notebook.opened_ms.is_some_and(|opened| opened < 0) {
                return Err(StoreError::InvalidWorkspace);
            }
        }
        Ok(())
    }
}

#[test]
fn auto_ink_is_only_a_selection_for_adaptive_tools() {
    let root = tempfile::tempdir().unwrap();
    let mut workspace = Workspace::read(root.path()).unwrap();
    for tool in [
        "pen",
        "fountain",
        "pencil",
        "text",
        "laser",
        "highlighter",
        "eraser",
        "lasso",
    ] {
        workspace.preferences.tool_selections = vec![
            serde_json::from_value(serde_json::json!({
                "tool":tool, "color": crate::ink::AUTO_INK
            }))
            .unwrap(),
        ];
        assert_eq!(
            workspace.validate().is_ok(),
            matches!(tool, "pen" | "fountain" | "pencil" | "text")
        );
        workspace.preferences.tool_selections[0].color = Some(0x01000000);
        assert!(workspace.validate().is_err());
    }
}
