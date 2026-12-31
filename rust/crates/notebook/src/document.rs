use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

pub const FORMAT_VERSION: u32 = 3;
/// Versions 1 and 2 kept one JSON file per element. Version 1 had one page.
pub(crate) const PAGED_FORMAT_VERSION: u32 = 2;
pub(crate) const FIRST_FORMAT_VERSION: u32 = 1;
pub const LEGACY_NOTEBOOK_ID: &str = "first-notebook";
pub const DEFAULT_TITLE: &str = "Untitled notebook";
pub const MAX_PAGES: usize = 256;
pub const MAX_STROKES: usize = 250_000;
pub const MAX_NOTEBOOK_SAMPLES: usize = 16_000_000;
pub(crate) const MAX_PAGE_DIMENSION: f64 = 32_768.0;

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Manifest {
    pub format_version: u32,
    pub notebook_id: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cover: Option<Cover>,
    pub created_ms: i64,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub infinite_canvas: bool,
    pub pages: Vec<Page>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub layout: Option<PageLayout>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct PageLayout {
    pub original: u32,
    pub last_id: u32,
    /// The newest edit on a page that was removed. Older redos stay invalid.
    #[serde(default, skip_serializing_if = "crate::edit::is_zero")]
    pub history_floor: u64,
    /// The newest edit that undo could no longer reach when a page was removed.
    #[serde(default, skip_serializing_if = "crate::edit::is_zero")]
    pub undo_floor: u64,
    pub retained_template: Option<(u64, crate::edit::Paper)>,
}

impl Manifest {
    pub(crate) fn file_page(&self, id: u32) -> Option<u32> {
        let original = self
            .layout
            .as_ref()
            .map_or(self.pages[0].id, |l| l.original);
        (id != original).then_some(id)
    }
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Cover {
    pub rgb: u32,
    pub pattern: u8,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub jpeg: Option<String>,
}

impl Cover {
    pub fn from_input(
        rgb: u32,
        pattern: u8,
        photo: Option<Vec<u8>>,
    ) -> Result<Self, crate::ink::InkError> {
        use base64::{Engine, engine::general_purpose::STANDARD};
        let jpeg = photo
            .map(crate::media::cover_jpeg)
            .transpose()?
            .map(|bytes| STANDARD.encode(bytes));
        Ok(Self { rgb, pattern, jpeg })
    }

    pub fn photo(&self) -> Option<Vec<u8>> {
        use base64::{Engine, engine::general_purpose::STANDARD};
        STANDARD.decode(self.jpeg.as_ref()?).ok()
    }

    pub(crate) fn valid(&self) -> bool {
        if self.rgb > 0xffffff || self.pattern > 8 {
            return false;
        }
        if self.jpeg.is_none() {
            return true;
        }
        self.pattern == 0
            && self.photo().is_some_and(|bytes| {
                bytes.len() <= crate::media::MAX_COVER_BYTES
                    && image::ImageReader::with_format(
                        std::io::Cursor::new(bytes),
                        image::ImageFormat::Jpeg,
                    )
                    .into_dimensions()
                    .is_ok_and(|(w, h)| w > 0 && h > 0 && w.max(h) <= 256)
            })
    }
}

impl Default for Manifest {
    fn default() -> Self {
        Self::new(LEGACY_NOTEBOOK_ID.into(), DEFAULT_TITLE.into())
    }
}

impl Manifest {
    pub(crate) fn new(notebook_id: String, title: String) -> Self {
        Self {
            format_version: FORMAT_VERSION,
            notebook_id,
            title,
            cover: None,
            created_ms: now_ms(),
            infinite_canvas: false,
            layout: None,
            pages: vec![Page {
                id: 1,
                width: 768.0,
                height: 1024.0,
                background: Background::Blank,
            }],
        }
    }
}

pub(crate) fn now_ms() -> i64 {
    unix_ms(SystemTime::now())
}

pub(crate) fn unix_ms(time: SystemTime) -> i64 {
    time.duration_since(UNIX_EPOCH)
        .map_or(0, |duration| duration.as_millis() as i64)
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Page {
    pub id: u32,
    pub width: f64,
    pub height: f64,
    pub background: Background,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Background {
    Blank,
    Tint(u32),
}
impl Background {
    pub fn rgb(self) -> Option<u32> {
        match self {
            Self::Blank => None,
            Self::Tint(rgb) => Some(rgb),
        }
    }
}
