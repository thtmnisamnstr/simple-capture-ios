//! The editor preview's renderer (desktop engine/app/src/editor_render.rs): the compositor's
//! output for the playhead, drawn into the `CAMetalLayer` Swift attached. While playing, the
//! playback clock picks the frame; otherwise the playhead does, and a frame is drawn only when
//! something it shows changed. While the app is inactive the thread is parked (D.6).

use std::sync::atomic::Ordering;
use std::sync::{Arc, Weak};
use std::time::{Duration, Instant};

use sc_geometry::SizePx;
use sc_player::video::TimelineVideo;
use sc_render::{Backend, Compositor};
use serde_json::json;

use crate::editor::LayerReq;
use crate::engine::{Engine, lock};
use crate::sink::Sink;

const CLEAR: [u8; 3] = [0, 0, 0];
const PLAYHEAD_EVERY: Duration = Duration::from_millis(33);

#[derive(PartialEq, Clone, Copy)]
struct Shown {
    session: u64,
    revision: u64,
    at_ns: i64,
    canvas: SizePx,
    drawable: SizePx,
    at: (u32, u32),
}

struct Snap {
    id: u64,
    dir: std::path::PathBuf,
    project: Arc<sc_core::project::ProjectV1>,
    revision: u64,
    doc: Option<sc_core::edit::Doc>,
    playhead: i64,
    playing: bool,
    fps: u32,
    duration: i64,
}

fn snapshot(core: &Engine, seen: Option<(u64, u64)>) -> Option<Snap> {
    let g = lock(&core.editor.session);
    let s = g.as_ref()?;
    let fresh = seen != Some((s.id, s.history.revision()));
    Some(Snap {
        id: s.id,
        dir: s.dir.clone(),
        project: s.project.clone(),
        revision: s.history.revision(),
        doc: fresh.then(|| s.history.doc().clone()),
        playhead: s.playhead,
        playing: s.playing,
        fps: s.fps,
        duration: s.duration(),
    })
}

/// Returns at once when a request arrived since `epoch` was read, so none is missed.
fn wait(core: &Engine, epoch: u64, d: Duration) {
    let g = lock(&core.editor.session);
    if core.editor.epoch.load(Ordering::SeqCst) != epoch {
        return;
    }
    let _ = core.editor.wake.wait_timeout(g, d);
}

fn ack(core: &Engine, f: impl FnOnce(&mut crate::editor::LayerState)) {
    let mut l = lock(&core.editor.layer);
    f(&mut l);
    core.editor.ack.notify_all();
}

struct Alive(Weak<Engine>);

impl Drop for Alive {
    fn drop(&mut self) {
        if let Some(core) = self.0.upgrade() {
            ack(&core, |l| {
                l.alive = false;
                l.parked = false;
            });
        }
    }
}

pub fn render_loop(core: Weak<Engine>) {
    let _alive = Alive(core.clone());
    let mut compositor: Option<Compositor> = None;
    let mut video: Option<(u64, TimelineVideo)> = None;
    let mut sink: Option<Sink> = None;
    let mut sink_gen = 0u64;
    let mut seen: Option<(u64, u64)> = None;
    let mut shown: Option<Shown> = None;
    let mut told: Option<serde_json::Value> = None;
    let mut last_emit = Instant::now();
    loop {
        let Some(core) = core.upgrade() else { return };
        let epoch = core.editor.epoch.load(Ordering::SeqCst);
        let (serial, want) = {
            let mut l = lock(&core.editor.layer);
            if l.serial != sink_gen {
                l.taking = l.serial;
            }
            (l.serial, l.want)
        };
        if serial != sink_gen {
            sink = None;
            shown = None;
            let opened = want.map(|w| open_sink(&mut compositor, w));
            let error = match opened {
                Some(Ok(s)) => {
                    sink = Some(s);
                    None
                }
                Some(Err(e)) => {
                    tracing::warn!("editor preview layer: {e}");
                    Some(e)
                }
                None => None,
            };
            sink_gen = serial;
            ack(&core, |l| {
                l.applied = l.applied.max(serial);
                l.error = error;
            });
        }
        if !core.is_active() {
            ack(&core, |l| {
                l.parked = true;
                l.park_ack = l.park_req;
            });
            core.editor_autosave_tick();
            shown = None;
            wait(&core, epoch, Duration::from_millis(250));
            continue;
        }
        if lock(&core.editor.layer).parked {
            ack(&core, |l| l.parked = false);
        }
        core.editor_autosave_tick();
        let Some(snap) = snapshot(&core, seen) else {
            video = None;
            seen = None;
            shown = None;
            told = None;
            wait(&core, epoch, Duration::from_millis(500));
            continue;
        };
        if !snap.playing && core.editor.trim.swap(false, Ordering::SeqCst) {
            video = None;
            seen = None;
            continue;
        }
        if let Some(doc) = snap.doc.clone() {
            match video.as_mut() {
                Some((id, v)) if *id == snap.id => {
                    // A camera take added in the editor brings new tracks (desktop ADR-080).
                    if let Err(e) = v.set_project(&snap.project) {
                        tracing::warn!("editor preview: {e}");
                    }
                    v.set_doc(doc);
                }
                _ => {
                    video = match TimelineVideo::open(
                        &snap.project,
                        &snap.dir,
                        core.decoder.clone(),
                        doc,
                    ) {
                        Ok(v) => {
                            core.editor.preview_opens.fetch_add(1, Ordering::SeqCst);
                            Some((snap.id, v))
                        }
                        Err(e) => {
                            tracing::warn!("editor preview: {e}");
                            None
                        }
                    };
                }
            }
            seen = video.as_ref().map(|_| (snap.id, snap.revision));
        }
        let Some((_, v)) = video.as_mut() else {
            wait(&core, epoch, Duration::from_millis(250));
            continue;
        };
        let mut tl = snap.playhead;
        if snap.playing {
            let now = lock(&core.editor.playback)
                .as_ref()
                .map_or(snap.playhead, |p| p.now_tl());
            if now >= snap.duration {
                let _ = core.editor_pause();
                tl = snap.duration;
            } else {
                tl = now;
                if let Some(s) = lock(&core.editor.session).as_mut()
                    && s.id == snap.id
                    && s.playing
                {
                    s.playhead = now;
                }
                if last_emit.elapsed() >= PLAYHEAD_EVERY {
                    last_emit = Instant::now();
                    core.emit_playhead(now, true);
                }
            }
        }
        let (Some(sink), Some(want), Some(compositor)) = (sink.as_mut(), want, compositor.as_mut())
        else {
            wait(&core, epoch, Duration::from_millis(100));
            continue;
        };
        let drawable = lock(&core.editor.layer)
            .want
            .filter(|w| w.ptr == want.ptr)
            .map_or(want.size, |w| w.size);
        let canvas = sc_geometry::even_fit(v.canvas_ratio(), drawable);
        let at = (
            drawable.w.saturating_sub(canvas.w) / 2,
            drawable.h.saturating_sub(canvas.h) / 2,
        );
        let fps = i64::from(snap.fps.max(1));
        let at_ns = if snap.playing {
            tl * fps / 1_000_000_000
        } else {
            tl
        };
        let now_showing = Shown {
            session: snap.id,
            revision: snap.revision,
            at_ns,
            canvas,
            drawable,
            at,
        };
        if shown == Some(now_showing) {
            if snap.playing {
                let next = ((at_ns + 1) * 1_000_000_000 / fps - tl).clamp(1_000_000, 16_000_000);
                drop(core);
                std::thread::sleep(Duration::from_nanos(next as u64));
            } else {
                wait(&core, epoch, Duration::from_millis(250));
            }
            continue;
        }
        let composed = match v.compose(tl, canvas) {
            Ok(c) => c,
            Err(e) => {
                tracing::warn!("editor preview frame: {e}");
                wait(&core, epoch, Duration::from_millis(250));
                continue;
            }
        };
        let bg = match v.background(canvas) {
            Ok(b) => b,
            Err(e) => {
                tracing::warn!("editor preview background: {e}");
                wait(&core, epoch, Duration::from_millis(250));
                continue;
            }
        };
        if !core.is_active() {
            continue;
        }
        let layers = composed.layers();
        let job = composed.job(&bg, Some(Arc::as_ptr(&bg) as u64), &layers);
        match sink.show(compositor, &job, drawable, at, CLEAR) {
            Ok(true) => {
                shown = Some(now_showing);
                core.editor.frames.fetch_add(1, Ordering::Relaxed);
                if let Some(s) = lock(&core.editor.session).as_mut()
                    && s.id == snap.id
                    && s.first_frame_ms.is_none()
                {
                    let ms = s.opened_at.elapsed().as_millis() as u64;
                    s.first_frame_ms = Some(ms);
                    tracing::info!(ms, "editor: first frame after opening");
                }
                let cam = composed
                    .camera_dst(canvas)
                    .map(|r| json!({ "x": r.x, "y": r.y, "w": r.w, "h": r.h }));
                let screen = composed
                    .screen_dst()
                    .map(|r| json!({ "x": r.x, "y": r.y, "w": r.w, "h": r.h }));
                let placed = |all: &[sc_text::TextFrame]| -> Vec<serde_json::Value> {
                    all.iter()
                        .map(|t| {
                            json!({
                                "id": t.id,
                                "quad": t.quad.iter().map(|(x, y)| [f64::from(*x), f64::from(*y)]).collect::<Vec<_>>(),
                                "unresolved": t.unresolved,
                            })
                        })
                        .collect()
                };
                let frame = json!({
                    "text": placed(&composed.text),
                    "pictures": placed(&composed.pictures),
                    "native": true,
                    "canvas_px": { "w": canvas.w, "h": canvas.h },
                    "rect": {
                        "x": f64::from(at.0), "y": f64::from(at.1),
                        "w": f64::from(canvas.w), "h": f64::from(canvas.h),
                    },
                    "camera": cam,
                    "screen": screen,
                    "rec_ns": composed.rec_ns,
                    "camera_rec_ns": composed.camera_rec_ns,
                    "camera_overlay": composed.camera_overlay,
                    "segment": composed.screen.as_ref().map(|f| f.segment_id.clone()),
                });
                if told.as_ref() != Some(&frame) {
                    core.emit("editor-frame", frame.clone());
                    told = Some(frame);
                }
            }
            Ok(false) => wait(&core, epoch, Duration::from_millis(100)),
            Err(e) => {
                tracing::warn!("editor preview render: {e}");
                wait(&core, epoch, Duration::from_millis(250));
            }
        }
    }
}

fn open_sink(compositor: &mut Option<Compositor>, want: LayerReq) -> Result<Sink, String> {
    let c = match compositor {
        Some(c) => c,
        None => compositor.insert(Compositor::new(Backend::Auto).map_err(|e| e.to_string())?),
    };
    Sink::open(c, want.ptr)
}

pub fn spawn(core: &Arc<Engine>) {
    let weak = Arc::downgrade(core);
    lock(&core.editor.layer).alive = true;
    if let Err(e) = std::thread::Builder::new()
        .name("sc-editor".into())
        .spawn(move || render_loop(weak))
    {
        lock(&core.editor.layer).alive = false;
        tracing::warn!("editor renderer thread: {e}");
    }
}
