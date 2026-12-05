//! A small anti-aliased painter for the store demo's synthetic pictures: shapes by signed
//! distance, text through `sc_text`, and BT.709 limited-range NV12 out.

use std::sync::Arc;

use sc_core::image::RgbaImage;
use sc_core::project::{Rgba, TextAlign, TextFill, TextItem};
use sc_geometry::{PointF, SizePx};
use sc_platform::CpuNv12Frame;
use sc_text::TextEngine;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rgb(pub f32, pub f32, pub f32);

pub const fn hex(v: u32) -> Rgb {
    Rgb(
        ((v >> 16) & 0xff) as f32 / 255.0,
        ((v >> 8) & 0xff) as f32 / 255.0,
        (v & 0xff) as f32 / 255.0,
    )
}

impl Rgb {
    pub fn mix(self, o: Rgb, t: f32) -> Rgb {
        Rgb(
            self.0 + (o.0 - self.0) * t,
            self.1 + (o.1 - self.1) * t,
            self.2 + (o.2 - self.2) * t,
        )
    }
}

fn smoothstep(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// An opaque sRGB picture.
#[derive(Clone)]
pub struct Pix {
    pub w: usize,
    pub h: usize,
    pub px: Vec<Rgb>,
}

impl Pix {
    pub fn new(w: usize, h: usize, c: Rgb) -> Pix {
        Pix {
            w,
            h,
            px: vec![c; w * h],
        }
    }

    pub fn size(&self) -> SizePx {
        SizePx {
            w: self.w as u32,
            h: self.h as u32,
        }
    }

    fn blend(&mut self, x: usize, y: usize, c: Rgb, a: f32) {
        if a <= 0.0 {
            return;
        }
        let p = &mut self.px[y * self.w + x];
        *p = p.mix(c, a.min(1.0));
    }

    /// Calls `cov(x, y)` (pixel centre) for every pixel of the box and blends `c` by it.
    fn shape(
        &mut self,
        (x0, y0, x1, y1): (f32, f32, f32, f32),
        c: Rgb,
        alpha: f32,
        cov: impl Fn(f32, f32) -> f32,
    ) {
        let xa = x0.floor().max(0.0) as usize;
        let ya = y0.floor().max(0.0) as usize;
        let xb = (x1.ceil().max(0.0) as usize).min(self.w);
        let yb = (y1.ceil().max(0.0) as usize).min(self.h);
        for y in ya..yb {
            for x in xa..xb {
                let k = cov(x as f32 + 0.5, y as f32 + 0.5);
                self.blend(x, y, c, k * alpha);
            }
        }
    }

    pub fn linear(&mut self, c0: Rgb, c1: Rgb, angle_deg: f32) {
        let (s, co) = angle_deg.to_radians().sin_cos();
        let (w, h) = (self.w as f32, self.h as f32);
        let span = (w * co).abs() + (h * s).abs();
        for y in 0..self.h {
            for x in 0..self.w {
                let (dx, dy) = (x as f32 - w / 2.0, y as f32 - h / 2.0);
                let t = ((dx * co + dy * s) / span + 0.5).clamp(0.0, 1.0);
                self.px[y * self.w + x] = c0.mix(c1, t);
            }
        }
    }

    pub fn rect(&mut self, x: f32, y: f32, w: f32, h: f32, c: Rgb) {
        self.rrect(x, y, w, h, 0.0, c, 1.0);
    }

    #[allow(clippy::too_many_arguments)]
    pub fn rrect(&mut self, x: f32, y: f32, w: f32, h: f32, r: f32, c: Rgb, alpha: f32) {
        let (cx, cy, hw, hh) = (x + w / 2.0, y + h / 2.0, w / 2.0, h / 2.0);
        let r = r.min(hw).min(hh);
        self.shape(
            (x - 1.0, y - 1.0, x + w + 1.0, y + h + 1.0),
            c,
            alpha,
            |px, py| (0.5 - rrect_sdf(px - cx, py - cy, hw, hh, r)).clamp(0.0, 1.0),
        );
    }

    /// A soft drop shadow under a rounded box.
    #[allow(clippy::too_many_arguments)]
    pub fn shadow(&mut self, x: f32, y: f32, w: f32, h: f32, r: f32, blur: f32, alpha: f32) {
        let (cx, cy, hw, hh) = (x + w / 2.0, y + h / 2.0 + blur * 0.35, w / 2.0, h / 2.0);
        let r = r.min(hw).min(hh);
        let b = (x - blur, y - blur, x + w + blur, y + h + blur * 1.4);
        self.shape(b, hex(0x0b1f17), alpha, |px, py| {
            1.0 - smoothstep(-blur, blur, rrect_sdf(px - cx, py - cy, hw, hh, r))
        });
    }

    /// A white card with a soft shadow.
    pub fn card(&mut self, x: f32, y: f32, w: f32, h: f32, r: f32, u: f32) {
        self.shadow(x, y, w, h, r, 18.0 * u, 0.10);
        self.rrect(x, y, w, h, r, hex(0xffffff), 1.0);
    }

    pub fn circle(&mut self, cx: f32, cy: f32, r: f32, c: Rgb, alpha: f32) {
        self.shape(
            (cx - r - 1.0, cy - r - 1.0, cx + r + 1.0, cy + r + 1.0),
            c,
            alpha,
            |px, py| (0.5 - ((px - cx).hypot(py - cy) - r)).clamp(0.0, 1.0),
        );
    }

    /// A blurred disc (cheeks, glows).
    pub fn soft_circle(&mut self, cx: f32, cy: f32, r: f32, blur: f32, c: Rgb, alpha: f32) {
        let e = r + blur;
        self.shape((cx - e, cy - e, cx + e, cy + e), c, alpha, |px, py| {
            1.0 - smoothstep(-blur, blur, (px - cx).hypot(py - cy) - r)
        });
    }

    #[allow(clippy::too_many_arguments)]
    pub fn ellipse(&mut self, cx: f32, cy: f32, rx: f32, ry: f32, c: Rgb, alpha: f32) {
        let m = rx.min(ry).max(0.01);
        self.shape(
            (cx - rx - 1.0, cy - ry - 1.0, cx + rx + 1.0, cy + ry + 1.0),
            c,
            alpha,
            |px, py| {
                let d = (((px - cx) / rx).hypot((py - cy) / ry) - 1.0) * m;
                (0.5 - d).clamp(0.0, 1.0)
            },
        );
    }

    /// A line with round ends.
    #[allow(clippy::too_many_arguments)]
    pub fn line(&mut self, x0: f32, y0: f32, x1: f32, y1: f32, width: f32, c: Rgb, alpha: f32) {
        let r = width / 2.0;
        let b = (
            x0.min(x1) - r - 1.0,
            y0.min(y1) - r - 1.0,
            x0.max(x1) + r + 1.0,
            y0.max(y1) + r + 1.0,
        );
        let (dx, dy) = (x1 - x0, y1 - y0);
        let len2 = (dx * dx + dy * dy).max(1e-6);
        self.shape(b, c, alpha, |px, py| {
            let t = (((px - x0) * dx + (py - y0) * dy) / len2).clamp(0.0, 1.0);
            let d = (px - (x0 + t * dx)).hypot(py - (y0 + t * dy)) - r;
            (0.5 - d).clamp(0.0, 1.0)
        });
    }

    /// An arc from `a0` to `a1` (radians, clockwise from three o'clock), round ends.
    #[allow(clippy::too_many_arguments)]
    pub fn arc(&mut self, cx: f32, cy: f32, r: f32, a0: f32, a1: f32, width: f32, c: Rgb) {
        let steps = (((a1 - a0).abs() * r) / 3.0).ceil().max(2.0) as usize;
        let at = |k: usize| {
            let a = a0 + (a1 - a0) * k as f32 / steps as f32;
            (cx + r * a.cos(), cy + r * a.sin())
        };
        for k in 0..steps {
            let (p, q) = (at(k), at(k + 1));
            self.line(p.0, p.1, q.0, q.1, width, c, 1.0);
        }
    }

    /// A premultiplied image with its top-left at `(x, y)`.
    pub fn blit(&mut self, img: &RgbaImage, x: i64, y: i64, opacity: f32) {
        for iy in 0..img.size.h as i64 {
            let py = y + iy;
            if py < 0 || py >= self.h as i64 {
                continue;
            }
            for ix in 0..img.size.w as i64 {
                let px = x + ix;
                if px < 0 || px >= self.w as i64 {
                    continue;
                }
                let o = iy as usize * img.stride + ix as usize * 4;
                let s = &img.data[o..o + 4];
                let a = f32::from(s[3]) / 255.0 * opacity;
                if a <= 0.0 {
                    continue;
                }
                let d = &mut self.px[py as usize * self.w + px as usize];
                let k = 1.0 - a;
                *d = Rgb(
                    f32::from(s[0]) / 255.0 * opacity + d.0 * k,
                    f32::from(s[1]) / 255.0 * opacity + d.1 * k,
                    f32::from(s[2]) / 255.0 * opacity + d.2 * k,
                );
            }
        }
    }

    /// The pixels inside `(x, y, w, h)`, clamped to the picture.
    pub fn crop(&self, x: usize, y: usize, w: usize, h: usize) -> Pix {
        let (w, h) = (w.min(self.w - x), h.min(self.h - y));
        let mut out = Pix::new(w, h, Rgb(0.0, 0.0, 0.0));
        for row in 0..h {
            let s = (y + row) * self.w + x;
            out.px[row * w..(row + 1) * w].copy_from_slice(&self.px[s..s + w]);
        }
        out
    }

    pub fn nv12(&self) -> CpuNv12Frame {
        let mut f = CpuNv12Frame::filled(self.size(), 16, 128, 128, false);
        write_nv12(self, &mut f, 0, 0);
        f
    }
}

fn rrect_sdf(px: f32, py: f32, hw: f32, hh: f32, r: f32) -> f32 {
    let qx = px.abs() - (hw - r);
    let qy = py.abs() - (hh - r);
    qx.max(0.0).hypot(qy.max(0.0)) + qx.max(qy).min(0.0) - r
}

fn luma(c: Rgb) -> f32 {
    0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2
}

/// Writes `p` into `f` with its top-left at `(x, y)` (both even), BT.709 limited range.
pub fn write_nv12(p: &Pix, f: &mut CpuNv12Frame, x: usize, y: usize) {
    let fw = f.size.w as usize;
    let uv_stride = f.uv_stride();
    for row in 0..p.h {
        for col in 0..p.w {
            let c = p.px[row * p.w + col];
            f.y[(y + row) * fw + x + col] =
                (16.0 + 219.0 * luma(c)).round().clamp(16.0, 235.0) as u8;
        }
    }
    for row in (0..p.h.saturating_sub(1)).step_by(2) {
        for col in (0..p.w.saturating_sub(1)).step_by(2) {
            let mut s = Rgb(0.0, 0.0, 0.0);
            for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                let c = p.px[(row + dy) * p.w + col + dx];
                s = Rgb(s.0 + c.0 / 4.0, s.1 + c.1 / 4.0, s.2 + c.2 / 4.0);
            }
            let l = luma(s);
            let cb = 128.0 + 224.0 * (s.2 - l) / 1.8556;
            let cr = 128.0 + 224.0 * (s.0 - l) / 1.5748;
            let o = ((y + row) / 2) * uv_stride + x + col;
            f.uv[o] = cb.round().clamp(16.0, 240.0) as u8;
            f.uv[o + 1] = cr.round().clamp(16.0, 240.0) as u8;
        }
    }
}

/// A text item's image, its image-to-picture transform and its block's corners.
type Layer = (Arc<RgbaImage>, [f32; 6], [(f32, f32); 4]);

/// Text drawn with the bundled fonts, sized in pixels of the picture.
pub struct Ink {
    engine: TextEngine,
}

pub struct Font {
    pub px: f32,
    pub weight: u32,
    pub color: Rgb,
    pub family: &'static str,
}

impl Font {
    pub fn new(px: f32, weight: u32, color: Rgb) -> Font {
        Font {
            px,
            weight,
            color,
            family: "Inter",
        }
    }
}

impl Ink {
    pub fn new() -> Result<Ink, String> {
        Ok(Ink {
            engine: TextEngine::new().map_err(|e| e.to_string())?,
        })
    }

    fn layer(&mut self, p: &Pix, s: &str, f: &Font) -> Result<Layer, String> {
        let canvas = p.size();
        let unit = canvas.w.min(canvas.h) as f32 / 1080.0;
        let mut item = TextItem::new(0, 1_000_000_000, s);
        item.style.font_family = f.family.into();
        item.style.size_1080 = f64::from(f.px / unit);
        item.style.weight = f.weight;
        item.style.align = TextAlign::Left;
        item.style.line_height = 1.25;
        item.style.fill = TextFill::Solid(Rgba([
            f64::from(f.color.0),
            f64::from(f.color.1),
            f64::from(f.color.2),
            1.0,
        ]));
        item.transform.center_norm = PointF { x: 0.5, y: 0.5 };
        let fr = self
            .engine
            .frame(&item, 0, canvas)
            .map_err(|e| e.to_string())?
            .ok_or("text did not draw")?;
        Ok((fr.image, fr.to_canvas, fr.quad))
    }

    /// The text block's width and height.
    pub fn measure(&mut self, p: &Pix, s: &str, f: &Font) -> Result<(f32, f32), String> {
        let (_, _, q) = self.layer(p, s, f)?;
        Ok((q[1].0 - q[0].0, q[2].1 - q[0].1))
    }

    /// Draws `s` with its block's top-left at `(x, y)`; returns the block's width and height.
    pub fn draw(
        &mut self,
        p: &mut Pix,
        s: &str,
        x: f32,
        y: f32,
        f: &Font,
    ) -> Result<(f32, f32), String> {
        let (img, m, q) = self.layer(p, s, f)?;
        let ox = m[4] + x - q[0].0;
        let oy = m[5] + y - q[0].1;
        p.blit(&img, ox.round() as i64, oy.round() as i64, 1.0);
        Ok((q[1].0 - q[0].0, q[2].1 - q[0].1))
    }

    /// Draws `s` centred on `(cx, cy)`.
    pub fn center(
        &mut self,
        p: &mut Pix,
        s: &str,
        cx: f32,
        cy: f32,
        f: &Font,
    ) -> Result<(), String> {
        let (w, h) = self.measure(p, s, f)?;
        self.draw(p, s, cx - w / 2.0, cy - h / 2.0, f)?;
        Ok(())
    }
}
