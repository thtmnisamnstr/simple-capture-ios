//! `debug_make_store_demo` (debug builds, iOS ADR-086): the App Store screenshots' Library. Six
//! synthetic projects with drawn app screens, an illustrated camera person and a voice-like
//! microphone track. The newest, "Quarterly plan", is edited through the engine's own edit ops:
//! two cuts and a split, a title in a box, captions from a scripted transcript, a blur
//! box over an email address, a styled camera bubble and two markers.

mod avatar;
mod paint;
mod screens;

use std::path::{Path, PathBuf};

use sc_core::captions::{Transcript, Word, apply_transcript};
use sc_core::edit::{EditOp, History, Limits};
use sc_core::folder::{LocalDateTime, ProjectLock};
use sc_core::project::{
    Anim, AudioInfo, AudioMixEntry, CameraBorder, CameraKey, CameraOverlay, CameraShadow,
    EndReason, Marker, ProjectState, ProjectV1, RectNorm, RedactStyle, Redaction, Resolution, Rgba,
    ScreenSegment, SourceDescriptor, StartReason, TextAnim, TextBackground, TextBackgroundKind,
    TextFill, TextItem, Track, TrackKind, Via,
};
use sc_core::time::ClockKind;
use sc_geometry::{PointF, RectPx, SizePx};
use sc_platform::CpuNv12Frame;
use serde_json::{Value, json};

use crate::engine::demo::{Kind, RATE, health, video_info_at, write_frames, write_samples};
use crate::engine::{Engine, opt_arg};
use avatar::{AVATARS, Avatar};
use paint::{Ink, Pix, write_nv12};
use screens::{Screen, Theme};

pub const MAIN_TITLE: &str = "Quarterly plan";
pub const TITLE_ID: &str = "store-title";
pub const BLUR_ID: &str = "store-email";
const SEC: i64 = 1_000_000_000;
const CAM_PX: usize = 540;

struct Spec {
    title: &'static str,
    kind: screens::Kind,
    theme: Theme,
    avatar: Option<Avatar>,
    seconds: i64,
    /// When it was recorded: days before today, and the local clock time in minutes.
    when: (i64, i64),
    size: SizePx,
    fps: u32,
    main: bool,
}

/// The main project's script: `(start s, end s, sentence)` in recording time.
const SCRIPT: [(f32, f32, &str); 8] = [
    (0.5, 3.3, "Hi team, here's our Q3 plan."),
    (4.0, 7.0, "Revenue is up 12% since June."),
    (7.8, 11.2, "Signups grew every single month."),
    (12.6, 15.6, "August was our best month yet."),
    (16.4, 20.0, "We have four goals this quarter."),
    (20.6, 23.8, "First, ship the new onboarding."),
    (24.6, 28.2, "Then cut setup time in half."),
    (29.2, 32.6, "Questions? Send me a note."),
];
const MAIN_SECONDS: i64 = 34;

/// Optional args: `portrait` (the main project's screen is 1080 × 1920 instead of 1920 × 1200),
/// `library` (default true: also the five older projects), `fps` (1..=30, default 30, the main
/// project's rate), `sctrk` (the synthetic track format). Returns the main project's folder.
pub fn make(engine: &Engine, args: &Value) -> Result<PathBuf, String> {
    let portrait = opt_arg::<bool>(args, "portrait")?.unwrap_or(false);
    let library = opt_arg::<bool>(args, "library")?.unwrap_or(true);
    let fps = opt_arg::<u32>(args, "fps")?.unwrap_or(30).clamp(1, 30);
    let sctrk = opt_arg::<bool>(args, "sctrk")?.unwrap_or(false);
    let side = SizePx { w: 1440, h: 900 };
    let lib_fps = fps.min(2);
    let mut specs = Vec::new();
    if library {
        specs.extend([
            Spec {
                title: "Pricing page tour",
                kind: screens::Kind::Pricing,
                theme: screens::PINK,
                avatar: None,
                seconds: 71,
                when: (9, 14 * 60 + 15),
                size: side,
                fps: lib_fps,
                main: false,
            },
            Spec {
                title: "Onboarding tips",
                kind: screens::Kind::Checklist,
                theme: screens::TEAL,
                avatar: Some(AVATARS[2]),
                seconds: 92,
                when: (5, 10 * 60 + 20),
                size: side,
                fps: lib_fps,
                main: false,
            },
            Spec {
                title: "Weekly update",
                kind: screens::Kind::Board,
                theme: screens::AMBER,
                avatar: Some(AVATARS[3]),
                seconds: 185,
                when: (3, 15 * 60 + 47),
                size: side,
                fps: lib_fps,
                main: false,
            },
            Spec {
                title: "Bug report for Sam",
                kind: screens::Kind::Form,
                theme: screens::CORAL,
                avatar: None,
                seconds: 48,
                when: (2, 11 * 60 + 5),
                size: side,
                fps: lib_fps,
                main: false,
            },
            Spec {
                title: "Product walkthrough",
                kind: screens::Kind::Product,
                theme: screens::INDIGO,
                avatar: Some(AVATARS[1]),
                seconds: 134,
                when: (1, 16 * 60 + 30),
                size: side,
                fps: lib_fps,
                main: false,
            },
        ]);
    }
    specs.push(Spec {
        title: MAIN_TITLE,
        kind: screens::Kind::Dashboard,
        theme: screens::GREEN,
        avatar: Some(AVATARS[0]),
        seconds: MAIN_SECONDS,
        when: (0, 9 * 60 + 12),
        size: if portrait {
            SizePx { w: 1080, h: 1920 }
        } else {
            SizePx { w: 1920, h: 1200 }
        },
        fps,
        main: true,
    });
    let mut main = None;
    for s in &specs {
        let dir = one(engine, s, sctrk)?;
        if s.main {
            main = Some(dir);
        }
    }
    main.ok_or_else(|| "no main project".into())
}

fn one(engine: &Engine, s: &Spec, sctrk: bool) -> Result<PathBuf, String> {
    let now = LocalDateTime::now();
    let unix = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|e| e.to_string())?
        .as_secs() as i64;
    let since_midnight = i64::from(now.h) * 3_600 + i64::from(now.mi) * 60 + i64::from(now.s);
    let at = unix - since_midnight - s.when.0 * 86_400 + s.when.1 * 60;
    let when = LocalDateTime::from_unix(at, now.offset_min);
    let dir = sc_core::folder::create_project_dir(&engine.projects_dir, &when, s.title)
        .map_err(|e| e.to_string())?;
    let made = (|| {
        let _lock = ProjectLock::acquire(&dir).map_err(|e| e.to_string())?;
        std::fs::create_dir_all(dir.join("tracks")).map_err(|e| e.to_string())?;
        let mut p = build(&dir, &when, s, sctrk, &engine.app_version)?;
        if s.main {
            edit(&mut p, s)?;
        }
        p.save(&dir).map_err(|e| e.to_string())
    })();
    if let Err(e) = made {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(format!("store demo project {:?}: {e}", s.title));
    }
    Ok(dir)
}

/// Spoken stretches, in recording seconds.
fn phrases(s: &Spec) -> Vec<(f32, f32)> {
    if s.main {
        return SCRIPT.iter().map(|(a, b, _)| (*a, *b)).collect();
    }
    let mut out = Vec::new();
    let mut seed = (s.seconds as u32).wrapping_mul(2_654_435_761) | 1;
    let mut rnd = move || {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        (seed % 1000) as f32 / 1000.0
    };
    let mut t = 0.6;
    while t < s.seconds as f32 - 1.0 {
        let len = 1.8 + 2.6 * rnd();
        let end = (t + len).min(s.seconds as f32 - 0.4);
        out.push((t, end));
        t = end + 0.4 + 0.9 * rnd();
    }
    out
}

/// How open the mouth is at `t`: syllables about four times a second inside a phrase.
fn talk(ph: &[(f32, f32)], t: f32) -> f32 {
    for &(a, b) in ph {
        if t >= a && t < b {
            let edge = ((t - a) / 0.12).min((b - t) / 0.12).min(1.0);
            let syl = 0.5 - 0.5 * (std::f32::consts::TAU * (t - a) * 4.3).cos();
            let vary = 0.75 + 0.25 * (t * 2.9).sin();
            return syl * vary * edge;
        }
    }
    0.0
}

/// A soft voice-like hum that follows `talk`, so the timeline shows a speech waveform.
fn voice(ph: &[(f32, f32)], seconds: i64) -> Vec<f32> {
    let n = seconds as usize * RATE as usize;
    let mut out = vec![0f32; n];
    let mut phase = 0f32;
    let mut noise = 22_222u32;
    for (i, v) in out.iter_mut().enumerate() {
        let t = i as f32 / RATE as f32;
        let env = talk(ph, t);
        let f0 = 150.0 + 22.0 * (t * 0.8).sin() + 10.0 * (t * 5.3).sin();
        phase = (phase + f0 / RATE as f32).fract();
        if env <= 0.0 {
            continue;
        }
        let tau = std::f32::consts::TAU;
        let mut s = 0.0;
        for (k, w) in [1.0, 0.7, 0.45, 0.5, 0.25, 0.15].iter().enumerate() {
            s += w * (tau * phase * (k + 1) as f32).sin();
        }
        noise ^= noise << 13;
        noise ^= noise >> 17;
        noise ^= noise << 5;
        let hiss = (noise % 2000) as f32 / 1000.0 - 1.0;
        *v = (0.16 * s + 0.02 * hiss) * env;
    }
    out
}

fn screen_frames(scr: &Screen, fps: u32) -> Result<impl FnMut(u32) -> CpuNv12Frame, String> {
    let mut ink = Ink::new()?;
    let mut bases = Vec::new();
    for st in 0..4 {
        let pix = scr.base(&mut ink, st)?;
        let nv = pix.nv12();
        bases.push((pix, nv));
    }
    let pad = (60.0 * scr.w.max(scr.h) as f32 / 1920.0) as usize;
    let scr = Screen {
        kind: scr.kind,
        theme: scr.theme,
        w: scr.w,
        h: scr.h,
    };
    Ok(move |i: u32| {
        let t = i as f32 / fps as f32;
        let (pix, nv) = &bases[Screen::state_at(t)];
        let mut f = nv.clone();
        let (x, y) = scr.pointer(t);
        let x0 = ((x as usize).saturating_sub(pad)) & !1;
        let y0 = ((y as usize).saturating_sub(pad)) & !1;
        if x0 < pix.w && y0 < pix.h {
            let mut patch = pix.crop(x0, y0, pad * 2, pad * 2);
            scr.draw_pointer(&mut patch, (x - x0 as f32, y - y0 as f32));
            write_nv12(&patch, &mut f, x0, y0);
        }
        f
    })
}

fn camera_frames(a: Avatar, ph: Vec<(f32, f32)>, fps: u32) -> impl FnMut(u32) -> CpuNv12Frame {
    let back = a.backdrop(CAM_PX);
    move |i: u32| {
        let t = i as f32 / fps as f32;
        let mut p: Pix = back.clone();
        a.draw(&mut p, t, talk(&ph, t));
        p.nv12()
    }
}

type Written = (String, u64);

fn build(
    dir: &Path,
    now: &LocalDateTime,
    s: &Spec,
    sctrk: bool,
    app_version: &str,
) -> Result<ProjectV1, String> {
    let ph = phrases(s);
    let mut last = String::new();
    for &kind in Kind::order(sctrk) {
        let tried = std::thread::scope(|sc| -> Result<ProjectV1, String> {
            let screen = sc.spawn(|| -> Result<Written, String> {
                let scr = Screen {
                    kind: s.kind,
                    theme: s.theme,
                    w: s.size.w as usize,
                    h: s.size.h as usize,
                };
                let mut paint = screen_frames(&scr, s.fps)?;
                write_frames(
                    dir,
                    "screen-000",
                    kind,
                    s.size,
                    s.seconds,
                    s.fps,
                    &mut paint,
                )
            });
            let camera = s.avatar.map(|a| {
                let ph = ph.clone();
                sc.spawn(move || -> Result<Written, String> {
                    let mut paint = camera_frames(a, ph, s.fps);
                    let size = SizePx {
                        w: CAM_PX as u32,
                        h: CAM_PX as u32,
                    };
                    write_frames(dir, "camera", kind, size, s.seconds, s.fps, &mut paint)
                })
            });
            let mic = write_samples(dir, kind, s.seconds, &voice(&ph, s.seconds))?;
            let screen = screen.join().map_err(|_| "screen writer panicked")??;
            let camera = match camera {
                Some(h) => Some(h.join().map_err(|_| "camera writer panicked")??),
                None => None,
            };
            Ok(project(now, s, app_version, kind, screen, mic, camera))
        });
        match tried {
            Ok(p) => return Ok(p),
            Err(e) => {
                tracing::warn!(?kind, "store demo: {e}; trying the next writer");
                if let Ok(rd) = std::fs::read_dir(dir.join("tracks")) {
                    for e in rd.flatten() {
                        let _ = std::fs::remove_file(e.path());
                    }
                }
                last = e;
            }
        }
    }
    Err(last)
}

fn track(id: &str, kind: TrackKind, k: Kind, (file, n): Written, dur: i64) -> Track {
    Track {
        id: id.into(),
        kind,
        segment_id: (kind == TrackKind::Screen).then(|| "s0".into()),
        take: None,
        file,
        container: k.container().into(),
        codec: k.codec(kind == TrackKind::Mic).into(),
        first_sample_offset_ns: 0,
        duration_ns: Some(dur),
        video: None,
        audio: None,
        device: None,
        health: health(n),
        fragment_interval_s: 1.0,
        extra: Default::default(),
    }
}

fn project(
    now: &LocalDateTime,
    s: &Spec,
    app_version: &str,
    k: Kind,
    screen: Written,
    mic: Written,
    camera: Option<Written>,
) -> ProjectV1 {
    let dur = s.seconds * SEC;
    let mut p = ProjectV1::new_recording(
        sc_core::ids::new_id(),
        s.title.to_string(),
        sc_core::folder::rfc3339(now),
        app_version.to_string(),
        ClockKind::MachHost,
    );
    p.state = ProjectState::Finalized;
    p.recording.start_host_ns = SEC;
    p.recording.stop_host_ns = Some(SEC + dur);
    p.recording.screen.fps_requested = s.fps;
    p.recording.screen.resolution = Resolution::Native;
    p.recording.screen.cursor = false;
    p.recording.screen.click_highlight = false;
    p.recording
        .extra
        .insert("ios".into(), json!({"origin": "demo"}));
    let mut t = track("screen-000", TrackKind::Screen, k, screen, dur);
    t.video = Some(video_info_at(s.size, s.fps));
    p.recording.tracks.push(t);
    let mut t = track("mic", TrackKind::Mic, k, mic, dur);
    t.audio = Some(AudioInfo {
        sample_rate: RATE,
        channels: 1,
        extra: Default::default(),
    });
    p.recording.tracks.push(t);
    p.recording.screen.segments.push(ScreenSegment {
        id: "s0".into(),
        track_id: "screen-000".into(),
        start_rec_ns: 0,
        end_rec_ns: Some(dur),
        start_reason: StartReason::RecordStart,
        end_reason: Some(EndReason::RecordStop),
        via: Via::OwnChooser,
        source: SourceDescriptor::Camera {
            device_id: "ios:demo".into(),
            device_name: Some("Demo pattern".into()),
        },
        frame_px: s.size,
        content_px: RectPx {
            x: 0,
            y: 0,
            w: s.size.w,
            h: s.size.h,
        },
        extra: Default::default(),
    });
    if let Some(c) = camera {
        let mut t = track("camera", TrackKind::Camera, k, c, dur);
        t.video = Some(video_info_at(
            SizePx {
                w: CAM_PX as u32,
                h: CAM_PX as u32,
            },
            s.fps,
        ));
        p.recording.tracks.push(t);
        p.camera_layout.overlays.push(CameraOverlay {
            quarter_turns: 0,
            look: Default::default(),
            cutout: None,
            id: "cam0".into(),
            track_id: "camera".into(),
            keyframes: vec![bubble(s)],
            extra: Default::default(),
        });
    }
    p.audio_mix.insert(
        "mic".into(),
        AudioMixEntry {
            gain_db: 0.0,
            muted: false,
            effect: None,
            extra: Default::default(),
        },
    );
    p.edl = sc_core::edit::edl_between_pauses(dur, &[]);
    if s.main {
        p.recording.markers = [(16.4f32, "Goals"), (29.2, "Questions")]
            .iter()
            .enumerate()
            .map(|(i, (at, label))| Marker {
                id: format!("store-marker-{i}"),
                t_rec_ns: ns(*at),
                label: Some((*label).into()),
                source_device_id: None,
                extra: Default::default(),
            })
            .collect();
    }
    p
}

fn white() -> Rgba {
    Rgba([1.0, 1.0, 1.0, 1.0])
}

/// A bordered bubble with a shadow, placed clear of the captions.
fn bubble(s: &Spec) -> CameraKey {
    let mut k = CameraKey::default_placement();
    let portrait = s.size.h > s.size.w;
    k.center_norm = if portrait {
        PointF { x: 0.8, y: 0.7 }
    } else {
        PointF { x: 0.885, y: 0.8 }
    };
    k.size_norm = if portrait { 0.34 } else { 0.28 };
    k.border = Some(CameraBorder {
        width_px_1080: 8.0,
        color: white(),
        extra: Default::default(),
    });
    k.shadow = Some(CameraShadow {
        strength: 0.6,
        extra: Default::default(),
    });
    k
}

fn ns(s: f32) -> i64 {
    (f64::from(s) * 1000.0).round() as i64 * 1_000_000
}

/// Words spread over each sentence by length.
pub fn transcript() -> Transcript {
    let mut words = Vec::new();
    for (a, b, text) in SCRIPT {
        let parts: Vec<&str> = text.split(' ').collect();
        let total: usize = parts.iter().map(|w| w.len() + 2).sum();
        let mut at = a;
        for w in parts {
            let len = (b - a) * (w.len() + 2) as f32 / total as f32;
            words.push(Word {
                start_ns: ns(at),
                end_ns: ns(at + len * 0.92),
                text: w.to_string(),
            });
            at += len;
        }
    }
    Transcript {
        v: 1,
        locale: "en-US".into(),
        words,
        extra: Default::default(),
    }
}

fn edit(p: &mut ProjectV1, s: &Spec) -> Result<(), String> {
    let doc = sc_player::timeline_doc(p);
    let lim = Limits::for_project(p, &doc);
    let mut h = History::new(doc);
    let apply = |h: &mut History, op: EditOp| -> Result<(), String> {
        h.apply(&op, &lim, None)
            .map(|_| ())
            .map_err(|e| e.to_string())
    };
    // Two pauses cut out and a split: four clips. Timeline times shift after each cut.
    apply(
        &mut h,
        EditOp::DeleteRange {
            a_tl_ns: ns(11.5),
            b_tl_ns: ns(12.3),
        },
    )?;
    apply(
        &mut h,
        EditOp::Split {
            at_tl_ns: ns(24.2 - 0.8),
            track: None,
        },
    )?;
    apply(
        &mut h,
        EditOp::DeleteRange {
            a_tl_ns: ns(28.5 - 0.8),
            b_tl_ns: ns(28.8 - 0.8),
        },
    )?;

    let portrait = s.size.h > s.size.w;
    let mut title = TextItem::new(ns(0.2), ns(6.0), "Our plan for Q3");
    title.id = TITLE_ID.into();
    title.layer = 1;
    title.style.weight = 800;
    title.style.size_1080 = if portrait { 70.0 } else { 64.0 };
    title.style.fill = TextFill::Solid(white());
    title.style.background = Some(TextBackground {
        kind: TextBackgroundKind::Merged,
        color: Rgba([0.090, 0.420, 0.294, 1.0]),
        radius_1080: 16.0,
        padding_1080: PointF { x: 22.0, y: 6.0 },
        extra: Default::default(),
    });
    title.transform.center_norm = if portrait {
        PointF { x: 0.5, y: 0.052 }
    } else {
        PointF { x: 0.585, y: 0.077 }
    };
    title.anim = TextAnim {
        in_: Some(Anim {
            kind: "pop".into(),
            duration_s: 0.35,
            easing: "ease_out".into(),
            extra: Default::default(),
        }),
        out: Some(Anim {
            kind: "fade".into(),
            duration_s: 0.25,
            easing: "ease_out".into(),
            extra: Default::default(),
        }),
        ..TextAnim::default()
    };
    apply(&mut h, EditOp::UpsertText { item: title })?;

    let scr = Screen {
        kind: s.kind,
        theme: s.theme,
        w: s.size.w as usize,
        h: s.size.h as usize,
    };
    if let Some((x, y, w, hh)) = scr.email_rect() {
        apply(
            &mut h,
            EditOp::UpsertRedaction {
                item: Redaction {
                    id: BLUR_ID.into(),
                    start_rec_ns: 0,
                    end_rec_ns: s.seconds * SEC,
                    rect_norm: RectNorm { x, y, w, h: hh },
                    style: RedactStyle::Pixelate,
                    extra: Default::default(),
                },
            },
        )?;
    }
    apply_transcript(&mut h, &lim, TrackKind::Mic, &transcript())?;
    h.doc().apply_to(p);
    Ok(())
}
