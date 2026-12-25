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
                row.as_chunks::<4>().0.to_vec()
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

/// What the Lab "Decode" item measured (docs/PLAN.md M0.11).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct LabDecode {
    pub frames: u64,
    pub width: u32,
    pub height: u32,
    /// Wall-clock time from opening the file to the end of the last frame.
    pub elapsed_ns: u64,
    /// File time of the first and last frame.
    pub first_file_ns: i64,
    pub last_file_ns: i64,
}

impl LabDecode {
    /// Decoded frames per second of wall-clock time.
    pub fn fps(&self) -> f64 {
        if self.elapsed_ns == 0 {
            return 0.0;
        }
        self.frames as f64 * 1e9 / self.elapsed_ns as f64
    }
}

/// Spike S6: opens `path` with the engine's AVFoundation decoder (`sc_av_apple::decoder()`, the
/// one the preview and export use) and reads every frame as fast as it can.
#[uniffi::export]
pub fn lab_decode(path: String) -> ScResult<LabDecode> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    {
        decode_with(sc_av_apple::decoder().as_ref(), std::path::Path::new(&path))
    }
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    {
        let _ = path;
        Err(crate::error::ScError::msg("decoding needs AVFoundation"))
    }
}

fn decode_with(decoder: &dyn sc_platform::Decoder, path: &std::path::Path) -> ScResult<LabDecode> {
    let t0 = std::time::Instant::now();
    let mut reader = decoder.open_video(path)?;
    let size = reader.size();
    let mut frames = 0u64;
    let mut first = None;
    let mut last = 0i64;
    while let Some(f) = reader.next_frame()? {
        let shown = f.frame.0.size();
        if shown.w == 0 || shown.h == 0 {
            return Err(crate::error::ScError::msg(format!(
                "frame {frames} is empty"
            )));
        }
        first.get_or_insert(f.file_ns);
        last = f.file_ns;
        frames += 1;
    }
    Ok(LabDecode {
        frames,
        width: size.w,
        height: size.h,
        elapsed_ns: t0.elapsed().as_nanos() as u64,
        first_file_ns: first.unwrap_or(0),
        last_file_ns: last,
    })
}

/// Spike S5 (docs/PLAN.md M0.8): an animated test pattern composited by the engine's
/// `Compositor` (an NV12 screen layer uploaded every frame, plus an RGBA layer moved by an affine
/// map) and presented on a `CAMetalLayer`, paced to at most 60 frames a second. It has its own
/// render thread and GPU device, separate from the editor's.
///
/// Lifecycle as the editor's preview (D.6): `set_active(false)` returns once the thread is
/// parked (no GPU work while the app is in the background); `detach` returns once the surface is
/// gone, so Swift may then release the layer.
#[derive(uniffi::Object)]
pub struct LabRender {
    shared: std::sync::Arc<RenderShared>,
    thread: std::sync::Mutex<Option<std::thread::JoinHandle<()>>>,
}

#[derive(Default)]
struct RenderShared {
    state: std::sync::Mutex<RenderState>,
    cv: std::sync::Condvar,
    frames: std::sync::atomic::AtomicU64,
}

#[derive(Default)]
struct RenderState {
    active: bool,
    parked: bool,
    stop: bool,
    started: bool,
    error: Option<String>,
    drawable: SizePx,
}

/// The pattern's frame rate (the display's on most phones).
pub const LAB_RENDER_FPS: u32 = 60;
const PATTERN: SizePx = SizePx { w: 1280, h: 720 };

impl RenderShared {
    fn lock(&self) -> std::sync::MutexGuard<'_, RenderState> {
        self.state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

/// The test pattern's NV12 screen picture for frame `n`: a grey field, a bar sweeping across it
/// once a second, and a white band flashing at the top every second.
pub fn lab_pattern_frame(n: u64) -> sc_platform::CpuNv12Frame {
    let size = PATTERN;
    let fps = u64::from(LAB_RENDER_FPS);
    let mut f = sc_platform::CpuNv12Frame::filled(size, 70, 120, 140, false);
    let (w, h) = (size.w as usize, size.h as usize);
    let bar_w = w / 16;
    let bar_x = ((n % fps) as usize * (w - bar_w)) / (fps as usize - 1);
    let band = h / 10;
    let flash = n % fps < 3;
    for y in 0..h {
        let row = &mut f.y[y * w..(y + 1) * w];
        if y < band {
            row.fill(if flash { 235 } else { 40 });
        } else {
            row[bar_x..bar_x + bar_w].fill(220);
        }
    }
    f
}

/// A premultiplied RGBA square (orange with a white edge) moved around the canvas.
fn lab_square() -> sc_core::image::RgbaImage {
    let side = 96u32;
    let mut data = vec![0u8; (side * side * 4) as usize];
    for y in 0..side {
        for x in 0..side {
            let edge = x < 6 || y < 6 || x >= side - 6 || y >= side - 6;
            let px: [u8; 4] = if edge {
                [255, 255, 255, 255]
            } else {
                [255, 140, 0, 255]
            };
            let i = ((y * side + x) * 4) as usize;
            data[i..i + 4].copy_from_slice(&px);
        }
    }
    sc_core::image::RgbaImage {
        size: SizePx { w: side, h: side },
        stride: (side * 4) as usize,
        data,
    }
}

/// The square's affine map for frame `n` on `canvas`: once around a circle every two seconds,
/// turning as it goes.
pub fn lab_square_transform(n: u64, canvas: SizePx) -> [f32; 6] {
    let t = n as f32 / LAB_RENDER_FPS as f32;
    let angle = t * std::f32::consts::PI;
    let scale = canvas.h as f32 / 720.0;
    let (cx, cy) = (canvas.w as f32 / 2.0, canvas.h as f32 / 2.0);
    let radius = canvas.h as f32 * 0.3;
    let (px, py) = (cx + radius * angle.cos(), cy + radius * angle.sin());
    let (s, c) = (angle.sin() * scale, angle.cos() * scale);
    let half = 48.0;
    // x' = c·x − s·y + tx, y' = s·x + c·y + ty, centred on (px, py).
    [
        c,
        s,
        -s,
        c,
        px - (c * half - s * half),
        py - (s * half + c * half),
    ]
}

fn render_thread(shared: std::sync::Arc<RenderShared>, layer: usize) {
    use sc_render::{Backend, Compositor, FrameJob, ScreenLayer, TextLayer};
    use std::sync::atomic::Ordering;
    use std::time::{Duration, Instant};

    let opened = Compositor::new(Backend::Auto)
        .map_err(|e| e.to_string())
        .and_then(|c| crate::sink::Sink::open(&c, layer).map(|s| (c, s)));
    let (mut compositor, mut sink) = match opened {
        Ok(v) => {
            let mut st = shared.lock();
            st.started = true;
            shared.cv.notify_all();
            drop(st);
            v
        }
        Err(e) => {
            let mut st = shared.lock();
            st.started = true;
            st.error = Some(e);
            st.stop = true;
            shared.cv.notify_all();
            return;
        }
    };
    let square = lab_square();
    let mut background: Option<sc_core::image::RgbaImage> = None;
    let frame_time = Duration::from_nanos(1_000_000_000 / u64::from(LAB_RENDER_FPS));
    let mut next = Instant::now();
    loop {
        let drawable = {
            let mut st = shared.lock();
            loop {
                if st.stop {
                    return;
                }
                if st.active {
                    break;
                }
                if !st.parked {
                    st.parked = true;
                    shared.cv.notify_all();
                }
                st = shared
                    .cv
                    .wait(st)
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                next = Instant::now();
            }
            st.parked = false;
            st.drawable
        };
        if drawable.w < 2 || drawable.h < 2 {
            std::thread::sleep(Duration::from_millis(50));
            continue;
        }
        let canvas = sc_geometry::even_fit(sc_geometry::Ratio::new(16, 9), drawable);
        if background.as_ref().is_none_or(|b| b.size != canvas) {
            background = Some(sc_core::image::RgbaImage {
                size: canvas,
                stride: canvas.w as usize * 4,
                data: [20u8, 20, 28, 255].repeat(canvas.w as usize * canvas.h as usize),
            });
        }
        let Some(bg) = background.as_ref() else {
            continue;
        };
        let n = shared.frames.load(Ordering::Relaxed);
        let screen = sc_platform::FrameBuffer(std::sync::Arc::new(lab_pattern_frame(n)));
        let text = [TextLayer {
            image: &square,
            key: 1,
            to_canvas: lab_square_transform(n, canvas),
            opacity: 1.0,
            clip: None,
        }];
        let job = FrameJob {
            pointer: None,
            canvas,
            background: bg,
            background_key: Some(u64::from(canvas.w) << 32 | u64::from(canvas.h)),
            screen: Some(ScreenLayer {
                frame: &screen,
                src: sc_geometry::RectPx {
                    x: 0,
                    y: 0,
                    w: PATTERN.w,
                    h: PATTERN.h,
                },
                dst: sc_geometry::RectPx {
                    x: 0,
                    y: 0,
                    w: canvas.w,
                    h: canvas.h,
                },
                redact: &[],
                style: Default::default(),
            }),
            camera: None,
            text: &text,
        };
        let at = (
            drawable.w.saturating_sub(canvas.w) / 2,
            drawable.h.saturating_sub(canvas.h) / 2,
        );
        match sink.show(&mut compositor, &job, drawable, at, [0, 0, 0]) {
            Ok(true) => {
                shared.frames.fetch_add(1, Ordering::Relaxed);
            }
            Ok(false) => std::thread::sleep(Duration::from_millis(16)),
            Err(e) => {
                shared.lock().error = Some(e.to_string());
                std::thread::sleep(Duration::from_millis(100));
            }
        }
        next += frame_time;
        let now = Instant::now();
        if next > now {
            std::thread::sleep(next - now);
        } else if now - next > frame_time * 4 {
            next = now;
        }
    }
}

impl Default for LabRender {
    fn default() -> Self {
        LabRender {
            shared: std::sync::Arc::new(RenderShared::default()),
            thread: std::sync::Mutex::new(None),
        }
    }
}

#[uniffi::export]
impl LabRender {
    #[uniffi::constructor]
    pub fn new() -> std::sync::Arc<LabRender> {
        std::sync::Arc::new(LabRender::default())
    }

    /// Starts drawing into the `CAMetalLayer` at `layer` (as `EditorSession::attach_layer`
    /// takes it), `width_px` × `height_px` drawable pixels. Returns once the surface exists, or
    /// fails; a second attach first detaches.
    pub fn attach(&self, layer: u64, width_px: u32, height_px: u32) -> ScResult<()> {
        self.detach();
        {
            let mut st = self.shared.lock();
            *st = RenderState {
                active: true,
                drawable: SizePx {
                    w: width_px,
                    h: height_px,
                },
                ..RenderState::default()
            };
        }
        let shared = self.shared.clone();
        let handle = std::thread::Builder::new()
            .name("sc-lab-render".into())
            .spawn(move || render_thread(shared, layer as usize))?;
        let mut st = self.shared.lock();
        while !st.started {
            st = self
                .shared
                .cv
                .wait(st)
                .unwrap_or_else(std::sync::PoisonError::into_inner);
        }
        let error = st.error.clone();
        drop(st);
        if let Some(e) = error {
            let _ = handle.join();
            return Err(crate::error::ScError::msg(format!("render test: {e}")));
        }
        *self
            .thread
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(handle);
        Ok(())
    }

    pub fn resize(&self, width_px: u32, height_px: u32) {
        self.shared.lock().drawable = SizePx {
            w: width_px,
            h: height_px,
        };
    }

    /// `false` returns once the render thread is parked; `true` resumes drawing.
    pub fn set_active(&self, active: bool) {
        let running = self
            .thread
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .is_some();
        let mut st = self.shared.lock();
        st.active = active;
        self.shared.cv.notify_all();
        if active || !running {
            return;
        }
        while !st.parked && !st.stop {
            st = self
                .shared
                .cv
                .wait(st)
                .unwrap_or_else(std::sync::PoisonError::into_inner);
        }
    }

    /// Frames presented since `attach`.
    pub fn frames(&self) -> u64 {
        self.shared
            .frames
            .load(std::sync::atomic::Ordering::Relaxed)
    }

    /// The last render error, if any.
    pub fn error(&self) -> Option<String> {
        self.shared.lock().error.clone()
    }

    /// Stops the render thread; returns after it dropped the surface.
    pub fn detach(&self) {
        let handle = self
            .thread
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .take();
        if let Some(h) = handle {
            {
                let mut st = self.shared.lock();
                st.stop = true;
                self.shared.cv.notify_all();
            }
            let _ = h.join();
        }
    }
}

impl Drop for LabRender {
    fn drop(&mut self) {
        self.detach();
    }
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

    #[test]
    fn decode_reads_every_frame_of_a_synthetic_track() {
        use sc_platform::{
            Append, FrameBuffer, StreamTag, VideoCodec, VideoFrame, VideoWriterSpec, WriterFactory,
        };
        let dir = std::env::temp_dir().join(format!("sc-lab-decode-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        let path = dir.join("clip.sctrk");
        let size = sc_geometry::SizePx { w: 64, h: 36 };
        let spec = VideoWriterSpec {
            size,
            fps: 30,
            codec: VideoCodec::Hevc,
            keyframe_interval_s: 1.0,
            fragment_interval_s: 1.0,
            bits_per_pixel: 0.1,
        };
        let mut w = sc_platform::synthetic::SctrkWriterFactory
            .video(&path, &spec)
            .expect("writer");
        for i in 0..45u32 {
            let f = VideoFrame {
                stream: StreamTag(1),
                pts: sc_core::time::HostTime(0),
                size,
                content_rect_pt: None,
                content_scale: None,
                buffer: FrameBuffer(std::sync::Arc::new(sc_platform::CpuNv12Frame::filled(
                    size,
                    (i * 5) as u8,
                    128,
                    128,
                    false,
                ))),
            };
            assert_eq!(
                w.append_video(&f, i64::from(i) * 33_333_333)
                    .expect("append"),
                Append::Written
            );
        }
        w.finish(Some(1_500_000_000)).expect("finish");
        let d = super::decode_with(&sc_platform::synthetic::SctrkDecoder, &path).expect("decode");
        let _ = std::fs::remove_dir_all(&dir);
        assert_eq!(d.frames, 45);
        assert_eq!((d.width, d.height), (64, 36));
        assert_eq!(d.first_file_ns, 0);
        assert_eq!(d.last_file_ns, 44 * 33_333_333);
        assert!(d.fps() > 0.0);
    }

    #[test]
    fn pattern_moves_every_frame() {
        let a = super::lab_pattern_frame(0);
        let b = super::lab_pattern_frame(1);
        assert_eq!(a.size, b.size);
        assert_ne!(a.y, b.y, "the bar moves between frames");
        let canvas = sc_geometry::SizePx { w: 1280, h: 720 };
        assert_ne!(
            super::lab_square_transform(0, canvas),
            super::lab_square_transform(1, canvas)
        );
    }

    #[test]
    fn render_without_a_layer_reports_why() {
        let r = super::LabRender::new();
        let e = r.attach(0, 100, 100).expect_err("no layer");
        assert!(e.to_string().starts_with("render test: "), "{e}");
        assert_eq!(r.frames(), 0);
        r.set_active(false);
        r.detach();
    }
}
