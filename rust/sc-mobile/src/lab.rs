//! Self-tests behind the debug Lab screen and the M0 spikes (docs/PLAN.md M0.6). Debug builds only.

use std::path::PathBuf;

use sc_core::project::{Rgba, TextFill, TextStyle};
use sc_geometry::SizePx;
use sc_text::fonts::FontLibrary;
use sc_text::item::prepare;

use crate::error::ScResult;

/// The result of rendering Latin text and a colour emoji through the engine's text engine.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TextSmoke {
    pub freetype: bool,
    pub skia_milestone: u32,
    /// Pixels with alpha > 16 in the Latin render.
    pub latin_ink: u64,
    /// Opaque, clearly coloured pixels in the emoji render.
    pub emoji_colorful: u64,
    /// Characters no bundled font could draw (both renders).
    pub unresolved: u64,
    pub latin_width: u32,
    pub latin_height: u32,
    /// RGBA8 of the Latin render, rows tightly packed.
    pub latin_rgba: Vec<u8>,
}

/// Spike S2: renders "simple-capture" and "🎉🚀" with the bundled fonts in `fonts_dir`.
#[uniffi::export]
pub fn text_smoke(fonts_dir: String) -> ScResult<TextSmoke> {
    let info = sc_text::build_info();
    let mut fonts = FontLibrary::with_dir(&PathBuf::from(fonts_dir))?;
    let canvas = SizePx { w: 1280, h: 720 };
    let white = TextStyle {
        font_family: "Inter".into(),
        fill: TextFill::Solid(Rgba([1.0, 1.0, 1.0, 1.0])),
        ..TextStyle::default()
    };
    let latin = prepare(&mut fonts, "simple-capture", &white, canvas, 1.0)?;
    let emoji = prepare(&mut fonts, "🎉🚀", &white, canvas, 1.0)?;
    let px = |img: &sc_core::image::RgbaImage| -> Vec<[u8; 4]> {
        let w = img.size.w as usize;
        (0..img.size.h as usize)
            .flat_map(|y| {
                let row = &img.data[y * img.stride..y * img.stride + w * 4];
                row.chunks_exact(4)
                    .map(|p| [p[0], p[1], p[2], p[3]])
                    .collect::<Vec<_>>()
            })
            .collect()
    };
    let lp = px(&latin.text);
    let ep = px(&emoji.text);
    let latin_ink = lp.iter().filter(|p| p[3] > 16).count() as u64;
    let emoji_colorful = ep
        .iter()
        .filter(|p| {
            let (r, g, b) = (i32::from(p[0]), i32::from(p[1]), i32::from(p[2]));
            p[3] > 200 && ((r - g).abs() > 40 || (g - b).abs() > 40 || (r - b).abs() > 40)
        })
        .count() as u64;
    Ok(TextSmoke {
        freetype: info.freetype,
        skia_milestone: info.skia_milestone,
        latin_ink,
        emoji_colorful,
        unresolved: (latin.unresolved + emoji.unresolved) as u64,
        latin_width: latin.text.size.w,
        latin_height: latin.text.size.h,
        latin_rgba: lp.into_iter().flatten().collect(),
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn text_smoke_renders_on_the_host() {
        let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/../../engine/assets/fonts");
        let s = super::text_smoke(dir.into()).expect("smoke");
        assert!(s.freetype);
        assert_eq!(s.unresolved, 0);
        assert!(s.latin_ink > 500, "latin ink {}", s.latin_ink);
        assert!(s.emoji_colorful > 300, "emoji {}", s.emoji_colorful);
        assert_eq!(
            s.latin_rgba.len(),
            (s.latin_width * s.latin_height * 4) as usize
        );
    }
}
