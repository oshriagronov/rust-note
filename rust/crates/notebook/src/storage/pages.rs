use std::collections::BTreeSet;

use super::*;

// Only files for a newly reserved ID are tracked. A failed duplicate must
// never remove source records or files already published in the manifest.
#[derive(Default)]
struct PendingCopy(Vec<PathBuf>);

impl Drop for PendingCopy {
    fn drop(&mut self) {
        for path in &self.0 {
            let _ = fs::remove_file(path);
        }
    }
}

impl Store {
    pub(super) fn editable_layout(&self) -> Result<Manifest, StoreError> {
        let mut m = self.notebook.manifest.clone();
        if m.infinite_canvas {
            return Err(StoreError::InvalidEdit);
        }
        m.format_version = FORMAT_VERSION;
        m.layout.get_or_insert(PageLayout {
            original: m.pages[0].id,
            last_id: m.pages.last().unwrap().id,
            history_floor: 0,
            retained_template: None,
        });
        Ok(m)
    }

    /// Reserve IDs first so abandoned journals stay unreachable after a crash.
    /// Publish the entire batch with one manifest replacement.
    pub fn import_pages(
        &mut self,
        paths: Vec<crate::media::StagedPage>,
    ) -> Result<bool, StoreError> {
        self.stage_pages(paths, false)
    }

    pub(crate) fn stage_pages(
        &mut self,
        paths: Vec<crate::media::StagedPage>,
        replace_blank: bool,
    ) -> Result<bool, StoreError> {
        let mut m = self.editable_layout()?;
        if replace_blank && (m.pages.len() != 1 || self.notebook.stroke_count != 0) {
            return Err(StoreError::InvalidEdit);
        }
        let start = if replace_blank { 0 } else { m.pages.len() };
        if paths.is_empty() || paths.len() > MAX_PAGES - start {
            return Err(StoreError::Size);
        }
        let ids = (0..paths.len())
            .map(|_| next_page_id(&mut m))
            .collect::<Result<Vec<_>, _>>()?;
        if !write_manifest(&self.directory, &m, true)? {
            return Err(StoreError::Incomplete);
        }
        self.notebook.manifest = m.clone();
        if replace_blank {
            m.pages.clear();
        }
        let mut staged = empty_notebook(m);
        staged.stroke_count = self.notebook.stroke_count;
        staged.sample_count = self.notebook.sample_count;
        let mut pending = PendingCopy::default();
        let mut total = self.journal_bytes;
        for (id, staged_page) in ids.into_iter().zip(paths) {
            let path = staged_page.path;
            if fs::metadata(&path)?.len() > crate::media::MAX_IMAGE_INPUT as u64 {
                return Err(StoreError::Size);
            }
            let media = crate::media::Media::document_page(fs::read(path)?, staged_page.points)?;
            let b = media.bounds();
            if b.width.min(b.height) < 1. {
                return Err(StoreError::InvalidEdit);
            }
            let index = staged.manifest.pages.len();
            staged.manifest.pages.push(Page {
                background: crate::document::Background::Blank,
                id,
                width: b.width,
                height: b.height,
            });
            staged.page_strokes.push(Vec::new());
            staged.page_pastes.push(Default::default());
            let stroke = Stroke {
                history_sequence: 0,
                id: 1,
                style: Style {
                    width: 1.,
                    rgb: 0,
                    opacity: 1.,
                    brush: crate::ink::Brush::Pen,
                    line_style: crate::ink::LineStyle::Fixed,
                },
                samples: vec![],
                shape: None,
                media: Some(media),
            };
            validate_next_stroke(&staged, index, &stroke, ImageValidation::Full)?;
            let data = serde_json::to_vec(&stroke)?;
            total += data.len() as u64;
            if data.len() as u64 > MAX_STROKE_BYTES || total > MAX_JOURNAL_BYTES {
                return Err(StoreError::Size);
            }
            let name = stroke_name(Some(id), 1);
            let durable = publish(&self.directory, &name, &data, false)?;
            pending.0.push(self.directory.join(name));
            if !durable {
                return Err(StoreError::Incomplete);
            }
            staged.append(index, stroke);
        }
        let durable = write_manifest(&self.directory, &staged.manifest, true)?;
        pending.0.clear();
        self.notebook.manifest = staged.manifest;
        self.journal_bytes = total;
        if replace_blank {
            self.histories.clear();
            self.notebook.page_strokes.clear();
            self.notebook.page_pastes.clear();
        }
        for strokes in staged.page_strokes.into_iter().skip(start) {
            let index = self.histories.len();
            self.notebook.page_strokes.push(Vec::new());
            self.notebook.page_pastes.push(Default::default());
            let mut history = History::default();
            history.protect_source(1);
            self.histories.push(history);
            for stroke in strokes {
                self.notebook.append(index, stroke);
            }
        }
        Ok(durable)
    }

    fn selected_page_indices(&self, ids: &[u32]) -> Result<BTreeSet<usize>, StoreError> {
        let selected = ids
            .iter()
            .map(|&id| self.index(id))
            .collect::<Result<BTreeSet<_>, _>>()?;
        if selected.is_empty() || selected.len() != ids.len() {
            return Err(StoreError::InvalidEdit);
        }
        Ok(selected)
    }

    pub fn move_page(&mut self, id: u32, to: usize) -> Result<bool, StoreError> {
        self.move_pages(&[id], to)
    }

    /// Insert the selection in document order at an index in the remaining pages.
    pub fn move_pages(&mut self, ids: &[u32], to: usize) -> Result<bool, StoreError> {
        let selected = self.selected_page_indices(ids)?;
        let mut m = self.editable_layout()?;
        let mut order: Vec<_> = (0..m.pages.len())
            .filter(|index| !selected.contains(index))
            .collect();
        if to > order.len() {
            return Err(StoreError::PageNotFound);
        }
        order.splice(to..to, selected);

        fn reorder<T>(items: &mut Vec<T>, order: &[usize]) {
            let mut previous: Vec<_> = items.drain(..).map(Some).collect();
            items.extend(order.iter().map(|&index| previous[index].take().unwrap()));
        }

        reorder(&mut m.pages, &order);
        let durable = write_manifest(&self.directory, &m, true)?;
        self.notebook.manifest = m;
        reorder(&mut self.notebook.page_strokes, &order);
        reorder(&mut self.notebook.page_pastes, &order);
        reorder(&mut self.histories, &order);
        Ok(durable)
    }

    pub fn clear_page(&mut self, id: u32) -> Result<bool, StoreError> {
        let page = &self.notebook.manifest.pages[self.index(id)?];
        let ids: Vec<_> = self
            .visible_strokes(id)?
            .filter(|stroke| !stroke.is_document_page(page))
            .map(|stroke| stroke.id)
            .collect();
        if ids.is_empty() {
            return Ok(true);
        }
        Ok(self.delete_selection(id, ids)?.durable)
    }

    pub fn delete_page(&mut self, id: u32) -> Result<bool, StoreError> {
        self.delete_pages(&[id])
    }

    pub fn delete_pages(&mut self, ids: &[u32]) -> Result<bool, StoreError> {
        let selected = self.selected_page_indices(ids)?;
        let mut m = self.editable_layout()?;
        if selected.len() == m.pages.len() {
            return Err(StoreError::InvalidEdit);
        }
        let file_pages: BTreeSet<_> = ids.iter().map(|&id| m.file_page(id)).collect();
        let mut files: Vec<_> = ids
            .iter()
            .map(|&id| self.directory.join(edit::file_name(id)))
            .collect();
        let mut bytes = 0;
        for (page, stroke, paste) in journal_entries(&self.directory, &m)? {
            if file_pages.contains(&page) {
                let file = self.directory.join(journal_name(page, stroke, paste));
                bytes += fs::metadata(&file)?.len();
                files.push(file);
            }
        }
        // A removed journal may own the notebook's current paper.
        let layout = m.layout.as_mut().unwrap();
        layout.history_floor = self.redo_floor();
        for &index in selected.iter().rev() {
            if let Some(active) = self.histories[index].template
                && layout.retained_template.is_none_or(|t| t.0 < active.0)
            {
                layout.retained_template = Some(active);
            }
            m.pages.remove(index);
        }
        let durable = write_manifest(&self.directory, &m, true)?;
        self.notebook.manifest = m;
        for index in selected.into_iter().rev() {
            let strokes = self.notebook.page_strokes.remove(index);
            self.notebook.stroke_count -= strokes.len();
            self.notebook.sample_count -= strokes.iter().map(Stroke::point_budget).sum::<usize>();
            self.notebook.page_pastes.remove(index);
            self.histories.remove(index);
        }
        self.journal_bytes = self.journal_bytes.saturating_sub(bytes);
        if durable {
            for file in files {
                let _ = fs::remove_file(file);
            }
        }
        Ok(durable)
    }

    pub fn insert_page(&mut self, after: u32, duplicate: bool) -> Result<Commit, StoreError> {
        let index = self.index(after)?;
        let mut m = self.editable_layout()?;
        if m.pages.len() >= MAX_PAGES {
            return Err(StoreError::Size);
        }
        let id = next_page_id(&mut m)?;
        let mut page = m.pages[index].clone();
        page.id = id;
        let mut pending = PendingCopy::default();
        let mut history = History::default();
        let mut bytes = 0;
        let mut staged = empty_notebook(m.clone());
        staged.stroke_count = self.notebook.stroke_count;
        staged.sample_count = self.notebook.sample_count;
        if duplicate {
            // Reserve a never-reused ID before writing any records. Until the
            // final manifest publication a partial copy is unreachable.
            if !write_manifest(&self.directory, &m, true)? {
                return Err(StoreError::Incomplete);
            }
            self.notebook.manifest = m.clone();
            let mut sequence = self.next_history_sequence()?;
            let mut visible = self.visible_strokes(after)?.peekable();
            while let Some(source) = visible.peek() {
                let first = staged.next_stroke_id(index);
                let fixed = source.is_document_page(&page);
                let mut record = PasteRecord { paste: Vec::new() };
                // Encode once and bound the working buffer. One last element can
                // add up to 4 MiB, still well within the paste record limit.
                let mut data = br#"{"paste":["#.to_vec();
                while let Some(stroke) = visible
                    .next_if(|s| record.paste.is_empty() || (!fixed && !s.is_document_page(&page)))
                {
                    let mut copy = stroke.clone();
                    copy.id = first + record.paste.len() as u32;
                    copy.history_sequence = if fixed { 0 } else { sequence };
                    if !fixed {
                        sequence = sequence.checked_add(1).ok_or(StoreError::Size)?;
                    }
                    let item = PastedStroke {
                        stroke: copy,
                        geometry: self.histories[index].copy_geometry(stroke.id),
                    };
                    if !record.paste.is_empty() {
                        data.push(b',');
                    }
                    let start = data.len();
                    serde_json::to_writer(&mut data, &item)?;
                    if (data.len() - start) as u64 > MAX_STROKE_BYTES {
                        return Err(StoreError::Size);
                    }
                    record.paste.push(item);
                    if data.len() as u64 >= MAX_STROKE_BYTES || record.paste.len() == 256 {
                        break;
                    }
                }
                data.extend_from_slice(b"]}");
                validate_paste(&staged, index, &record, ImageValidation::Full)?;
                bytes += data.len() as u64;
                if data.len() as u64 > MAX_PASTE_BYTES
                    || bytes + self.journal_bytes > MAX_JOURNAL_BYTES
                {
                    return Err(StoreError::Size);
                }
                let name = paste_name(Some(id), first);
                let durable = publish(&self.directory, &name, &data, false)?;
                pending.0.push(self.directory.join(name));
                if !durable {
                    return Err(StoreError::Incomplete);
                }
                append_paste(&mut staged, index, record);
            }
            history = History::replay(
                edit::Journal::default(),
                &page,
                &staged.page_strokes[index],
                &staged.page_pastes[index],
            )?;
            let paper = self.edit_state(after)?.0;
            if paper != self.template().map_or(Paper::Blank, |t| t.1) {
                let revision = self.next_revision()?;
                pending.0.push(self.directory.join(edit::file_name(id)));
                if !history
                    .set_template(
                        EditWrite {
                            directory: &self.directory,
                            sequence,
                        },
                        &page,
                        staged.next_stroke_id(index) - 1,
                        revision,
                        paper,
                        true,
                    )?
                    .durable
                {
                    return Err(StoreError::Incomplete);
                }
            }
        }
        m.pages.insert(index + 1, page);
        let durable = write_manifest(&self.directory, &m, true)?;
        pending.0.clear();
        self.notebook.manifest = m;
        self.notebook.stroke_count = staged.stroke_count;
        self.notebook.sample_count = staged.sample_count;
        self.notebook
            .page_strokes
            .insert(index + 1, staged.page_strokes.remove(index));
        self.notebook
            .page_pastes
            .insert(index + 1, staged.page_pastes.remove(index));
        self.histories.insert(index + 1, history);
        self.journal_bytes += bytes;
        Ok(Commit { id, durable })
    }
}
