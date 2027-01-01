//! The small picture of a theme: the main view in its colours, with the rail, the channels and a conversation.

use std::fmt::Write;

use slint::{Color, Image};

use crate::PaintData;

/// Two themes when it is one or the other: the second is on the right, past a slanted line.
pub fn draw(paints: impl IntoIterator<Item = PaintData>, ratio: f32) -> Image {
    // On a grid a hundred high.
    let width = 100.0 * ratio;
    let (top, bottom) = (width * 0.62, width * 0.38);
    let mut svg = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} 100"><clipPath id="far"><path
        d="M{top} 0H{width}V100H{bottom}Z"/></clipPath>"#
    );
    for (place, paint) in paints.into_iter().enumerate() {
        svg.push_str(if place == 0 {
            "<g>"
        } else {
            r##"<g clip-path="url(#far)">"##
        });
        view(&mut svg, &paint, width);
        svg.push_str("</g>");
    }
    svg.push_str("</svg>");
    Image::load_from_svg_data(svg.as_bytes()).unwrap_or_default()
}

fn view(svg: &mut String, paint: &PaintData, width: f32) {
    let mut part = |x: f32, y: f32, width: f32, height: f32, color: Color, radius: f32| {
        let (red, green, blue, alpha) = (
            color.red(),
            color.green(),
            color.blue(),
            f32::from(color.alpha()) / 255.0,
        );
        let written = write!(
            svg,
            r#"<rect x="{x}" y="{y}" width="{width}" height="{height}" rx="{radius}"
            fill="rgb({red},{green},{blue})" fill-opacity="{alpha}"/>"#
        );
        written.expect("a string takes it");
    };
    let muted = paint.muted.with_alpha(0.7);
    let sheet = width - 68.0;
    part(0.0, 0.0, width, 100.0, paint.sidebar, 0.0);
    part(0.0, 0.0, 22.0, 100.0, paint.rail, 0.0);
    part(26.0, 10.0, 22.0, 5.0, paint.ink, 2.5);
    part(24.0, 24.0, 36.0, 12.0, paint.chat, 4.0);
    part(28.0, 28.5, 18.0, 3.0, paint.ink, 1.5);
    part(28.0, 43.5, 22.0, 3.0, muted, 1.5);
    part(28.0, 57.5, 15.0, 3.0, muted, 1.5);
    part(64.0, 4.0, sheet, 92.0, paint.chat, 7.0);
    for (y, name, words) in [(16.0, 0.22, 0.6), (40.0, 0.16, 0.42)] {
        part(84.0, y, sheet * name, 3.4, paint.ink, 1.7);
        part(84.0, y + 7.0, sheet * words, 3.0, muted, 1.5);
        part(70.0, y - 1.0, 10.0, 10.0, muted, 5.0);
    }
    part(84.0, 53.0, sheet * 0.3, 3.0, paint.accent, 1.5);
    part(69.0, 76.0, sheet - 10.0, 14.0, paint.raised, 5.0);
    part(width - 20.0, 79.0, 8.0, 8.0, paint.accent, 3.0);
    for (x, y, radius, color) in [
        (11.0, 14.0, 6.0, paint.accent),
        (11.0, 31.0, 6.0, paint.raised),
        (11.0, 48.0, 6.0, paint.raised),
        (55.0, 45.0, 2.2, paint.lamp),
        (30.0, 88.0, 4.5, paint.raised),
        (33.0, 91.0, 2.0, paint.online),
    ] {
        part(x - radius, y - radius, radius * 2.0, radius * 2.0, color, radius);
    }
}
