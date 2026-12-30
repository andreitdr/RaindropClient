//! One open page, kept in models that change row by row, so that a field stays the same field while the page around it
//! changes.

use std::{rc::Rc, sync::Arc};

use raindrop_app::{Listener, Page, Row, Screen, Subscription};
use slint::{Model, ModelRc, VecModel};

use crate::{
    ButtonData, PageData, RowData, RowKind,
    convert::{list, rows},
};

pub struct Shown {
    pub screen: Arc<Screen>,
    page: Page,
    rows: Vec<Row>,
    model: Rc<VecModel<RowData>>,
    data: PageData,
    _subscription: Arc<Subscription>,
}

impl Shown {
    pub fn new(screen: Arc<Screen>, listener: Arc<dyn Listener>) -> Self {
        let subscription = screen.subscribe(listener);
        let model = Rc::new(VecModel::default());
        let mut shown = Self {
            data: PageData {
                id: screen.id().to_string().into(),
                rows: ModelRc::from(model.clone()),
                ..PageData::default()
            },
            // Different from any page there is, so that the first one is taken over.
            page: Page {
                title: "\0".into(),
                ..Page::default()
            },
            rows: Vec::new(),
            model,
            screen,
            _subscription: subscription,
        };
        shown.refresh();
        shown
    }

    pub fn data(&self) -> PageData {
        self.data.clone()
    }

    /// Takes over what changed.
    pub fn refresh(&mut self) {
        let page = self.screen.page();
        if page == self.page {
            return;
        }
        let rows = rows(&page);
        let first = rows.iter().position(|row| matches!(row, Row::Field { .. }));
        for (place, row) in rows.iter().enumerate() {
            if self.rows.get(place) == Some(row) {
                continue;
            }
            let mut data = RowData::from(row.clone());
            data.is_first = first == Some(place);
            if data.kind == RowKind::Heading && page.sections.len() > 1 {
                data.kind = RowKind::Section;
            }
            if place < self.model.row_count() {
                self.model.set_row_data(place, data);
            } else {
                self.model.push(data);
            }
        }
        while self.model.row_count() > rows.len() {
            self.model.remove(rows.len());
        }
        if page.actions != self.page.actions {
            self.data.actions = list(page.actions.iter().cloned().map(ButtonData::from));
        }
        self.data.look = page.look.into();
        self.data.title = page.title.clone().into();
        self.data.error = page.error.clone().unwrap_or_default().into();
        self.data.stays = page.stays;
        self.data.busy = page.busy;
        self.rows = rows;
        self.page = page;
    }
}
