//! Raindrop for Windows and Linux. For now, what step 1 of the rewrite tries out.

use std::rc::Rc;

use raindrop_ffi::{TrialMessage, trial_page};
use slint::{ComponentHandle, Model, ModelRc, VecModel};

slint::include_modules!();

impl From<TrialMessage> for TrialRow {
    fn from(message: TrialMessage) -> Self {
        Self {
            id: i32::try_from(message.id).unwrap_or_default(),
            author: message.author.into(),
            text: message.text.into(),
            starts_group: message.starts_group,
        }
    }
}

/// The newest messages, and older ones above them as they are wanted.
fn timeline() -> Result<TrialTimeline, slint::PlatformError> {
    let window = TrialTimeline::new()?;
    let rows: Rc<VecModel<TrialRow>> = Rc::default();
    rows.extend(trial_page(10_000, 50).into_iter().map(TrialRow::from));
    window.set_rows(ModelRc::from(rows.clone()));
    window.on_older_wanted(move || {
        let first = rows.row_data(0).map_or(0, |row| row.id);
        for message in trial_page(first.unsigned_abs(), 50).into_iter().rev() {
            rows.insert(0, message.into());
        }
    });
    Ok(window)
}

fn main() -> Result<(), slint::PlatformError> {
    timeline()?.run()
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use i_slint_backend_testing::{ElementHandle, init_no_event_loop, mock_elapsed_time};

    use slint::{LogicalPosition, platform::WindowEvent};

    use super::*;

    /// The messages on screen, with where each is.
    fn visible(window: &TrialTimeline) -> Vec<(i32, f32)> {
        // One frame, in which the window reacts to what changed.
        mock_elapsed_time(Duration::from_millis(16));
        ElementHandle::find_by_element_id(window, "TrialTimeline::body")
            .map(|row| {
                let id = row.accessible_label().and_then(|label| label.parse().ok());
                (id.expect("its id"), row.absolute_position().y)
            })
            .collect()
    }

    #[test]
    fn older_messages_arrive_without_moving_anything() {
        init_no_event_loop();
        let window = timeline().unwrap();
        window.show().unwrap();
        let rows = window.get_rows();
        assert!(
            visible(&window).iter().any(|(id, _)| *id == 9_999),
            "it starts at the newest"
        );

        for _ in 0..3 {
            visible(&window);
        }
        let mut loads = 0;
        while rows.row_count() < 10_000 {
            // Some way up, whether or not that asks for older messages.
            let step = f32::min(500.0, -window.get_content_y());
            assert!(step > 0.0, "older messages are there before the top is reached");
            let before = visible(&window);
            let count = rows.row_count();
            window.window().dispatch_event(WindowEvent::PointerScrolled {
                position: LogicalPosition::new(300.0, 300.0),
                delta_x: 0.0,
                delta_y: step,
            });
            let after = visible(&window);
            for (id, y) in &before {
                if let Some((_, moved)) = after.iter().find(|(other, _)| other == id) {
                    assert!(
                        (moved - y - step).abs() < 1.0,
                        "message {id} went from {y} to {moved}, not by {step}"
                    );
                }
            }
            loads += usize::from(rows.row_count() > count);
            assert!(!after.is_empty());
        }
        assert_eq!(loads, 199);
    }
}
