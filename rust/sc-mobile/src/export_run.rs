//! In-process export (docs/PLAN.md G.2 "Export runner"): Rust plans the export and renders
//! frames; Swift pulls them into AVAssetWriter or ImageIO.
//!
//! From `sc_export` only `plan`, `settings`, `recipe` and `audio::mix_samples` are used: the
//! rest spawns processes, which iOS cannot do (trap 19). Video and audio sit behind separate
//! mutexes because Swift pulls them from different queues.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, mpsc};
use std::time::{Duration, Instant};

use sc_core::folder::LocalDateTime;
use sc_core::project::ProjectV1;
use sc_export::audio::mix_samples;
use sc_export::plan::{ExportRequest, Plan, plan};
use sc_export::recipe::{FrameRenderer, MIX_CHANNELS, MIX_RATE};
use sc_export::settings::{AudioCodec, ExportSettings, Format, Quality, VideoCodec};
use sc_platform::Decoder;
use sc_player::audio::TimelineAudio;
use sc_render::{Backend, OutputFormat};
use serde_json::{Value, json};

use crate::error::{ScError, ScResult};
use crate::events::EngineEvents;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ExportKind {
    Video,
    Gif,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ExportInfo {
    pub kind: ExportKind,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub frames: u64,
    pub has_audio: bool,
    pub sample_rate: u32,
    pub channels: u32,
    /// `"h264"` or `"hevc"` for video exports, `""` for GIF.
    pub video_codec: String,
    pub bitrate: u64,
    /// `"mp4"`, `"mov"` or `"gif"`.
    pub container: String,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct VideoFrame {
    pub index: u64,
    /// NV12: the Y plane (width × height bytes) then the interleaved CbCr plane
    /// (width × height / 2 bytes), BT.709 limited range, rows tightly packed.
    pub nv12: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AudioBlock {
    pub first_frame: u64,
    /// Interleaved little-endian f32, `channels` per frame.
    pub pcm_f32le: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct GifFrame {
    pub index: u64,
    pub delay_ms: u32,
    /// RGBA8, rows tightly packed.
    pub rgba: Vec<u8>,
}

/// What `EditorSession::start_export` hands over. The project is read from `project_dir`, which
/// the session has just saved.
pub struct ExportStart {
    pub project_dir: PathBuf,
    pub settings: ExportSettings,
    pub out_path: PathBuf,
    /// The id used in `export-state` / `export-progress` events (the project dir as a string, as
    /// on the desktop).
    pub export_id: String,
    pub decoder: Arc<dyn Decoder>,
    pub events: Arc<dyn EngineEvents>,
}

/// The most audio frames one `next_audio` returns, as in the desktop's WAV mix.
pub const AUDIO_BLOCK_FRAMES: u32 = 4800;

const PROGRESS_EVERY: Duration = Duration::from_millis(100);

/// G.2: MP4 or MOV with H.264 or HEVC and AAC (or no sound, ADR-063), or GIF. Checked before `plan()`, which would
/// quietly normalize an unsupported pair into the format's defaults.
pub fn check_format(st: &ExportSettings) -> ScResult<()> {
    let ok = match st.format {
        Format::Mp4 | Format::Mov => {
            matches!(st.video, VideoCodec::H264 | VideoCodec::Hevc)
                && matches!(st.audio, AudioCodec::Aac | AudioCodec::None)
        }
        Format::Gif => st.video == VideoCodec::Gif && st.audio == AudioCodec::None,
        Format::Webm | Format::Webp => false,
    };
    if ok {
        Ok(())
    } else {
        Err(ScError::msg(format!(
            "this device cannot export {:?} with {:?} video and {:?} audio; \
             choose MP4 or MOV (H.264 or HEVC with AAC or no sound) or GIF",
            st.format, st.video, st.audio
        )))
    }
}

/// The desktop's `dto::export_state` shape.
fn state_json(id: &str, state: &str, extra: Option<(&str, String)>) -> String {
    let mut v = json!({"id": id, "state": state});
    if let (Some((k, val)), Some(o)) = (extra, v.as_object_mut()) {
        o.insert(k.to_string(), Value::String(val));
    }
    v.to_string()
}

/// The desktop's `dto::export_progress` shape.
fn progress_json(id: &str, done: u64, total: u64, fps: f64, eta_s: Option<f64>) -> String {
    json!({"id": id, "frames_done": done, "frames_total": total, "fps": fps, "eta_s": eta_s})
        .to_string()
}

const SOFTWARE_BPP: [f64; 3] = [0.034, 0.056, 0.1];
const HEVC_GAIN: f64 = 0.7;

/// The average bitrate for AVAssetWriter, which takes no constant-quality setting: a size limit
/// or custom bitrate as given, otherwise the desktop's VideoToolbox bits per pixel for the
/// quality tier (HEVC needs 0.7 of H.264's).
pub fn video_bitrate(st: &ExportSettings, width: u32, height: u32, fps: u32) -> u64 {
    if st.format == Format::Gif {
        return 0;
    }
    if let Quality::Custom { kbps: Some(k), .. } = st.quality {
        return u64::from(k) * 1000;
    }
    let tier = match st.quality {
        Quality::Small => 0,
        Quality::High => 2,
        _ => 1,
    };
    let gain = if st.video == VideoCodec::Hevc {
        HEVC_GAIN
    } else {
        1.0
    };
    let px_per_s = f64::from(width) * f64::from(height) * f64::from(fps.max(1));
    (px_per_s * SOFTWARE_BPP[tier] * gain).round().max(1000.0) as u64
}

/// Centiseconds are the GIF's own unit; each delay is the difference of rounded cumulative
/// times, so the whole GIF lasts exactly `frames / fps`.
pub fn gif_delay_ms(index: u64, fps: u32) -> u32 {
    let fps = u64::from(fps.max(1));
    let cs = |n: u64| (n * 200 + fps) / (2 * fps);
    ((cs(index + 1) - cs(index)) * 10) as u32
}

/// I420 (Y, U, V planes) to NV12 (Y, then interleaved U and V).
pub fn i420_to_nv12(data: &[u8], width: u32, height: u32) -> ScResult<Vec<u8>> {
    let (w, h) = (width as usize, height as usize);
    let (cw, chh) = (w.div_ceil(2), h.div_ceil(2));
    let y_len = w * h;
    let c_len = cw * chh;
    if data.len() < y_len + 2 * c_len {
        return Err(ScError::msg(format!(
            "rendered frame has {} bytes, {} needed for {width}x{height} I420",
            data.len(),
            y_len + 2 * c_len
        )));
    }
    let mut out = Vec::with_capacity(y_len + 2 * c_len);
    out.extend_from_slice(&data[..y_len]);
    let (u, v) = data[y_len..y_len + 2 * c_len].split_at(c_len);
    for (a, b) in u.iter().zip(v) {
        out.push(*a);
        out.push(*b);
    }
    Ok(out)
}

fn frame_time_ns(n: u64, fps: u32) -> i64 {
    let fps = i128::from(fps.max(1));
    i64::try_from((2 * i128::from(n) * 1_000_000_000 + fps) / (2 * fps)).unwrap_or(i64::MAX)
}

/// `FrameRenderer` holds Skia objects that may not change threads, so it lives on its own
/// thread for the whole export; `next_video` sends it a time and waits for the frame.
struct Renderer {
    tx: mpsc::Sender<i64>,
    rx: mpsc::Receiver<Result<Vec<u8>, String>>,
}

impl Renderer {
    fn spawn(
        project: ProjectV1,
        dir: PathBuf,
        decoder: Arc<dyn Decoder>,
        canvas: sc_geometry::SizePx,
        format: OutputFormat,
    ) -> ScResult<Renderer> {
        let (tx, jobs) = mpsc::channel::<i64>();
        let (done, rx) = mpsc::channel::<Result<Vec<u8>, String>>();
        let (ready_tx, ready) = mpsc::channel::<Result<(), String>>();
        std::thread::Builder::new()
            .name("sc-export-render".into())
            .spawn(move || {
                let mut r = match FrameRenderer::new(
                    &project,
                    &dir,
                    decoder,
                    canvas,
                    Backend::Auto,
                    format,
                ) {
                    Ok(r) => {
                        let _ = ready_tx.send(Ok(()));
                        r
                    }
                    Err(e) => {
                        let _ = ready_tx.send(Err(e.to_string()));
                        return;
                    }
                };
                while let Ok(t) = jobs.recv() {
                    let out = r.render(t).map(|(f, _)| f.data).map_err(|e| e.to_string());
                    if done.send(out).is_err() {
                        break;
                    }
                }
            })
            .map_err(|e| ScError::msg(format!("export: start the render thread: {e}")))?;
        match ready.recv() {
            Ok(Ok(())) => Ok(Renderer { tx, rx }),
            Ok(Err(e)) => Err(ScError::msg(format!("export: prepare rendering: {e}"))),
            Err(_) => Err(ScError::msg("export: the render thread stopped")),
        }
    }

    fn render(&self, t_ns: i64) -> Result<Vec<u8>, String> {
        self.tx
            .send(t_ns)
            .map_err(|_| "the render thread stopped".to_string())?;
        self.rx
            .recv()
            .map_err(|_| "the render thread stopped".to_string())?
    }
}

struct VideoPull {
    renderer: Renderer,
    next: u64,
    finalizing_sent: bool,
}

struct AudioPull {
    mix: TimelineAudio,
    pos: u64,
    buf: Vec<f32>,
}

struct Progress {
    t0: Instant,
    last: Option<Instant>,
}

#[derive(uniffi::Object)]
pub struct ExportRun {
    id: String,
    out_path: PathBuf,
    info: ExportInfo,
    audio_total: u64,
    events: Arc<dyn EngineEvents>,
    canceled: AtomicBool,
    ended: AtomicBool,
    video: Mutex<VideoPull>,
    audio: Option<Mutex<AudioPull>>,
    progress: Mutex<Progress>,
    project: Arc<ProjectV1>,
    project_dir: PathBuf,
    decoder: Arc<dyn Decoder>,
}

fn locked<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

fn new_mix(
    project: &Arc<ProjectV1>,
    dir: &std::path::Path,
    decoder: &Arc<dyn Decoder>,
) -> TimelineAudio {
    TimelineAudio::new(
        project.clone(),
        dir,
        decoder.clone(),
        sc_player::timeline_doc(project),
        MIX_RATE,
    )
}

impl ExportRun {
    /// Validates the format whitelist (G.2), plans and prepares rendering.
    pub fn start(start: ExportStart) -> ScResult<Arc<ExportRun>> {
        check_format(&start.settings)?;
        let project = ProjectV1::load(&start.project_dir)
            .map_err(|e| ScError::msg(format!("export: read the project: {e}")))?;
        let req = ExportRequest {
            project_dir: start.project_dir.clone(),
            settings: start.settings.clone(),
            out_path: Some(start.out_path.clone()),
            canvas: None,
        };
        let p: Plan = plan(&project, &req, LocalDateTime::now())
            .map_err(|e| ScError::msg(format!("export: {e}")))?;
        let id = start.export_id.clone();
        let events = start.events.clone();
        events.on_event("export-state".into(), state_json(&id, "preparing", None));
        match Self::prepare(start, project, &p) {
            Ok(run) => {
                run.events.on_event(
                    "export-state".into(),
                    state_json(&run.id, "rendering", None),
                );
                Ok(run)
            }
            Err(e) => {
                events.on_event(
                    "export-state".into(),
                    state_json(&id, "failed", Some(("error", e.to_string()))),
                );
                Err(e)
            }
        }
    }

    fn prepare(start: ExportStart, project: ProjectV1, p: &Plan) -> ScResult<Arc<ExportRun>> {
        let gif = p.settings.format == Format::Gif;
        let format = if gif {
            OutputFormat::Rgba8
        } else {
            OutputFormat::I420Bt709Limited
        };
        let renderer = Renderer::spawn(
            project.clone(),
            start.project_dir.clone(),
            start.decoder.clone(),
            p.canvas,
            format,
        )?;
        let project = Arc::new(project);
        let has_audio = p.audio && !gif;
        let audio = has_audio.then(|| {
            Mutex::new(AudioPull {
                mix: new_mix(&project, &start.project_dir, &start.decoder),
                pos: 0,
                buf: Vec::new(),
            })
        });
        let info = ExportInfo {
            kind: if gif {
                ExportKind::Gif
            } else {
                ExportKind::Video
            },
            width: p.canvas.w,
            height: p.canvas.h,
            fps: p.fps,
            frames: p.frames,
            has_audio,
            sample_rate: MIX_RATE,
            channels: u32::from(MIX_CHANNELS),
            video_codec: match (gif, p.settings.video) {
                (true, _) => String::new(),
                (false, VideoCodec::Hevc) => "hevc".into(),
                (false, _) => "h264".into(),
            },
            bitrate: video_bitrate(&p.settings, p.canvas.w, p.canvas.h, p.fps),
            container: p.settings.extension().to_string(),
        };
        Ok(Arc::new(ExportRun {
            id: start.export_id,
            out_path: start.out_path,
            audio_total: if has_audio {
                mix_samples(p.fps, p.frames)
            } else {
                0
            },
            info,
            events: start.events,
            canceled: AtomicBool::new(false),
            ended: AtomicBool::new(false),
            video: Mutex::new(VideoPull {
                renderer,
                next: 0,
                finalizing_sent: false,
            }),
            audio,
            progress: Mutex::new(Progress {
                t0: Instant::now(),
                last: None,
            }),
            project,
            project_dir: start.project_dir,
            decoder: start.decoder,
        }))
    }

    fn emit_state(&self, state: &str, extra: Option<(&str, String)>) {
        self.events
            .on_event("export-state".into(), state_json(&self.id, state, extra));
    }

    /// The first terminal state wins; later ones are ignored.
    fn end(&self, state: &str, extra: Option<(&str, String)>) {
        if !self.ended.swap(true, Ordering::AcqRel) {
            self.emit_state(state, extra);
        }
    }

    fn progress(&self, done: u64) {
        let total = self.info.frames;
        let mut p = locked(&self.progress);
        if done == total || p.last.is_none_or(|l| l.elapsed() >= PROGRESS_EVERY) {
            p.last = Some(Instant::now());
            let secs = p.t0.elapsed().as_secs_f64().max(1e-9);
            let fps = done as f64 / secs;
            let eta = (fps > 0.0).then(|| (total - done) as f64 / fps);
            self.events.on_event(
                "export-progress".into(),
                progress_json(&self.id, done, total, fps, eta),
            );
        }
    }

    /// The next frame's index and rendered bytes, or `None` at the end or once canceled.
    fn render_next(&self, want: ExportKind) -> ScResult<Option<(u64, Vec<u8>)>> {
        if self.info.kind != want {
            return Err(ScError::msg(format!(
                "export: this is a {:?} export, not {:?}",
                self.info.kind, want
            )));
        }
        if self.canceled.load(Ordering::Acquire) {
            return Ok(None);
        }
        let mut v = locked(&self.video);
        if v.next >= self.info.frames {
            if !v.finalizing_sent {
                v.finalizing_sent = true;
                if !self.ended.load(Ordering::Acquire) {
                    self.emit_state("finalizing", None);
                }
            }
            return Ok(None);
        }
        let index = v.next;
        let t = frame_time_ns(index, self.info.fps);
        let data = v
            .renderer
            .render(t)
            .map_err(|e| ScError::msg(format!("export: render frame {index}: {e}")))?;
        v.next += 1;
        drop(v);
        self.progress(index + 1);
        Ok(Some((index, data)))
    }
}

#[uniffi::export]
impl ExportRun {
    pub fn info(&self) -> ExportInfo {
        self.info.clone()
    }

    pub fn next_video(&self) -> ScResult<Option<VideoFrame>> {
        let Some((index, i420)) = self.render_next(ExportKind::Video)? else {
            return Ok(None);
        };
        Ok(Some(VideoFrame {
            index,
            nv12: i420_to_nv12(&i420, self.info.width, self.info.height)?,
        }))
    }

    pub fn next_audio(&self, max_frames: u32) -> ScResult<Option<AudioBlock>> {
        let Some(audio) = &self.audio else {
            return Ok(None);
        };
        if self.canceled.load(Ordering::Acquire) {
            return Ok(None);
        }
        let mut a = locked(audio);
        let left = self.audio_total.saturating_sub(a.pos);
        if left == 0 {
            return Ok(None);
        }
        let n = left.min(u64::from(max_frames.clamp(1, AUDIO_BLOCK_FRAMES))) as usize;
        let ch = usize::from(MIX_CHANNELS);
        let AudioPull { mix, pos, buf } = &mut *a;
        buf.resize(n * ch, 0.0);
        mix.read(buf)
            .map_err(|e| ScError::msg(format!("export: mix audio: {e}")))?;
        let first_frame = *pos;
        *pos += n as u64;
        let mut pcm = Vec::with_capacity(n * ch * 4);
        for s in buf.iter() {
            pcm.extend_from_slice(&s.to_le_bytes());
        }
        Ok(Some(AudioBlock {
            first_frame,
            pcm_f32le: pcm,
        }))
    }

    pub fn next_gif(&self) -> ScResult<Option<GifFrame>> {
        let Some((index, rgba)) = self.render_next(ExportKind::Gif)? else {
            return Ok(None);
        };
        Ok(Some(GifFrame {
            index,
            delay_ms: gif_delay_ms(index, self.info.fps),
            rgba,
        }))
    }

    /// Back to frame 0 and sample 0 (the writer failed while the app was away).
    pub fn restart(&self) {
        {
            let mut v = locked(&self.video);
            v.next = 0;
            v.finalizing_sent = false;
        }
        if let Some(audio) = &self.audio {
            let mut a = locked(audio);
            a.mix = new_mix(&self.project, &self.project_dir, &self.decoder);
            a.pos = 0;
        }
        let mut p = locked(&self.progress);
        p.t0 = Instant::now();
        p.last = None;
    }

    pub fn cancel(&self) {
        self.canceled.store(true, Ordering::Release);
        self.end("canceled", None);
    }

    /// Swift's writer has finished: `None` is success, `Some(error)` a failure.
    pub fn finish(&self, error: Option<String>) {
        match error {
            None => self.end(
                "done",
                Some(("path", self.out_path.to_string_lossy().into_owned())),
            ),
            Some(e) => self.end("failed", Some(("error", e))),
        }
    }
}
