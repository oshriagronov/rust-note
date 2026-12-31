use super::*;

impl Store {
    /// The manifest prepared for page changes. It carries the notebook-wide
    /// state that would otherwise be lost along with a removed page.
    pub(super) fn editable_layout(&self) -> Result<Manifest, StoreError> {
        let mut m = self.manifest.clone();
        if m.infinite_canvas {
            return Err(StoreError::InvalidEdit);
        }
        let layout = m.layout.get_or_insert(PageLayout {
            original: m.pages[0].id,
            last_id: m.pages.iter().map(|page| page.id).max().unwrap_or(1),
            history_floor: 0,
            undo_floor: 0,
            retained_template: None,
        });
        layout.history_floor = self.redo_floor();
        layout.undo_floor = self.floor;
        layout.retained_template = self.template();
        Ok(m)
    }

    /// Reserve IDs first so abandoned page files stay unreachable after a crash.
    /// Publish the entire batch with one manifest replacement.
    pub fn import_pages(
        &mut self,
        paths: Vec<crate::media::StagedPage>,
    ) -> Result<bool, StoreError> {
        self.stage_pages(paths, false)
    }

    /// Save new page IDs that are never used again, even if adding them fails.
    fn reserve_pages(&mut self, count: usize) -> Result<(Manifest, Vec<u32>), StoreError> {
        let mut m = self.editable_layout()?;
        let ids = (0..count)
            .map(|_| next_page_id(&mut m))
            .collect::<Result<Vec<_>, _>>()?;
        if !write_manifest(&self.directory, &m, true)? {
            return Err(StoreError::Incomplete);
        }
        self.manifest = m.clone();
        Ok((m, ids))
    }

    pub(crate) fn stage_pages(
        &mut self,
        paths: Vec<crate::media::StagedPage>,
        replace_blank: bool,
    ) -> Result<bool, StoreError> {
        let blank = self.slots.len() == 1 && self.slots[0].summary.strokes == 0;
        if self.manifest.infinite_canvas || (replace_blank && !blank) {
            return Err(StoreError::InvalidEdit);
        }
        let start = if replace_blank { 0 } else { self.slots.len() };
        if paths.is_empty() {
            return Err(StoreError::InvalidEdit);
        }
        if paths.len() > MAX_PAGES - start {
            return Err(StoreError::PageLimit);
        }
        let (mut m, ids) = self.reserve_pages(paths.len())?;
        if replace_blank {
            m.pages.clear();
        }
        let directory = self.directory.clone();
        let mut pending = PendingPages::new(&directory);
        let mut slots = Vec::with_capacity(ids.len());
        let mut bytes = 0;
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
            let page = Page {
                background: crate::document::Background::Blank,
                id,
                width: b.width,
                height: b.height,
            };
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
            let mut data = PageData::default();
            data.check_stroke(&page, &stroke, ImageValidation::Full)?;
            data.append(stroke);
            data.history.protect_source(1);
            let log = pending.write(&page, &data)?;
            bytes += log.len;
            self.make_room(slots.len() + 1, 0, bytes)?;
            m.pages.push(page);
            // Imported images are large, so read each page back when it is shown.
            let mut slot = new_slot(log, data);
            slot.data = Mutex::new(None);
            slots.push(slot);
        }
        let durable = write_manifest(&self.directory, &m, true)?;
        pending.keep();
        let blank = replace_blank.then(|| self.manifest.pages[0].id);
        self.manifest = m;
        self.index_current = false;
        if let Some(id) = blank {
            self.slots.clear();
            if durable {
                let _ = fs::remove_file(self.directory.join(page_file::name(id)));
            }
        }
        self.slots.extend(slots);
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
        self.manifest = m;
        reorder(&mut self.slots, &order);
        self.index_current = false;
        Ok(durable)
    }

    pub fn clear_page(&mut self, id: u32) -> Result<bool, StoreError> {
        let view = self.page(id)?;
        let ids: Vec<_> = view
            .visible_strokes()
            .filter(|stroke| !stroke.is_document_page(view.page))
            .map(|stroke| stroke.id)
            .collect();
        drop(view);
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
        for &index in selected.iter().rev() {
            m.pages.remove(index);
        }
        let durable = write_manifest(&self.directory, &m, true)?;
        self.manifest = m;
        self.index_current = false;
        for index in selected.into_iter().rev() {
            self.slots.remove(index);
        }
        if durable {
            for &id in ids {
                let _ = fs::remove_file(self.directory.join(page_file::name(id)));
            }
        }
        Ok(durable)
    }

    pub fn insert_page(&mut self, after: u32, duplicate: bool) -> Result<Commit, StoreError> {
        let index = self.index(after)?;
        if self.manifest.infinite_canvas {
            return Err(StoreError::InvalidEdit);
        }
        if self.slots.len() >= MAX_PAGES {
            return Err(StoreError::PageLimit);
        }
        let (mut m, ids) = self.reserve_pages(1)?;
        let mut page = m.pages[index].clone();
        page.id = ids[0];
        let data = if duplicate {
            self.copy_page(index, &page)?
        } else {
            PageData::default()
        };
        let directory = self.directory.clone();
        let mut pending = PendingPages::new(&directory);
        let log = pending.write(&page, &data)?;
        self.make_room(data.strokes.len(), data.samples, log.len)?;
        let id = page.id;
        m.pages.insert(index + 1, page);
        let durable = write_manifest(&self.directory, &m, true)?;
        pending.keep();
        self.manifest = m;
        self.slots.insert(index + 1, new_slot(log, data));
        self.index_current = false;
        self.settle();
        self.load(index + 1)?;
        self.unload(LOADED_BYTES);
        Ok(Commit { id, durable })
    }

    /// Copy what is visible. Every copied element is its own undo step.
    fn copy_page(&self, index: usize, page: &Page) -> Result<PageData, StoreError> {
        let source = self.load(index)?;
        let mut sequence = self.next_history_sequence()?;
        let mut data = PageData::default();
        for stroke in &source.strokes {
            if !source.history.visible(stroke.id) {
                continue;
            }
            let id = data.next_id()?;
            data.append(Stroke {
                id,
                ..stroke.clone()
            });
            let geometry = source.history.copy_geometry(stroke.id);
            let fixed = stroke.is_document_page(page);
            data.history
                .copy_element(id, &geometry, (!fixed).then_some(sequence));
            if !fixed {
                sequence = sequence.checked_add(1).ok_or(StoreError::Size)?;
            }
        }
        let paper = self.paper(index);
        if paper != self.template().map_or(Paper::Blank, |t| t.1) {
            let revision = self.next_revision()?;
            data.history.action(
                &Command::PageTemplate { revision, paper },
                &data.strokes,
                page,
                sequence,
            )?;
        }
        Ok(data)
    }
}
