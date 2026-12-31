//! One open page, kept in models that change row by row, so that a field stays the same field while the page around it
//! changes.

use std::{rc::Rc, sync::Arc};

use raindrop_app::{FieldKind, Listener, Page, Row, Screen, Subscription};
use slint::{Model, ModelRc, VecModel};

use crate::{
    ButtonData, PageData, RowData,
    convert::{Line, lines, list, nav},
    layout,
};

pub struct Shown {
    pub screen: Arc<Screen>,
    page: Page,
    lines: Vec<Line>,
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
            lines: Vec::new(),
            model,
            screen,
            _subscription: subscription,
        };
        shown.refresh();
        shown
    }

    pub fn page(&self) -> &Page {
        &self.page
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
        let lines = lines(&page);
        let is_field = |line: &Line| {
            matches!(
                line,
                Line::Row {
                    row: Row::Field { .. } | Row::Color { .. },
                    ..
                }
            )
        };
        // Of a theme it is the colors that there are to choose, and its name is a good one already.
        let is_theme = lines.iter().any(|line| {
            matches!(
                line,
                Line::Row {
                    row: Row::Theme { .. },
                    ..
                }
            )
        });
        let first = lines.iter().position(is_field).filter(|_| !is_theme);
        for (place, line) in lines.iter().enumerate() {
            if self.lines.get(place) == Some(line) {
                continue;
            }
            let mut data = RowData::from(line.clone());
            data.is_first = first == Some(place);
            if place < self.model.row_count() {
                self.model.set_row_data(place, data);
            } else {
                self.model.push(data);
            }
        }
        while self.model.row_count() > lines.len() {
            self.model.remove(lines.len());
        }
        if page.nav != self.page.nav {
            let heading = page.nav.as_ref().map(|nav| nav.heading.as_str());
            self.data.nav_heading = heading.unwrap_or_default().into();
            self.data.nav = list(page.nav.clone().map(nav).unwrap_or_default());
        }
        if page.actions != self.page.actions {
            self.data.actions = list(page.actions.iter().cloned().map(ButtonData::from));
        }
        self.data.look = page.look.into();
        self.data.title = page.title.clone().into();
        self.data.error = page.error.clone().unwrap_or_default().into();
        self.data.searches = lines
            .iter()
            .any(|line| matches!(line, Line::Row { row: Row::Field { field }, .. } if field.kind == FieldKind::Search));
        self.data.stays = page.stays;
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        if let Some(Row::Layout { draft, rules }) = rows.next() {
            self.data.draft = layout::draft(draft.clone(), rules);
        }
        self.data.busy = page.busy;
        self.lines = lines;
        self.page = page;
    }
}
