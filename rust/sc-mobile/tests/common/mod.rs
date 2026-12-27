#![allow(dead_code)]

pub mod full;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use sc_core::project::{
    AudioMixEntry, CameraOverlay, EndReason, ProjectState, ProjectV1, ScreenSegment,
    SourceDescriptor, StartReason, Track, TrackHealth, TrackKind, Via,
};
use sc_core::time::{ClockKind, HostTime};
use sc_geometry::{RectPx, SizePx};
use sc_mobile::{Engine, EngineConfig, EngineEvents};
use sc_platform::synthetic::{FrameCode, SctrkWriterFactory, coded_frame};
use sc_platform::{
    AudioBuffer, AudioData, AudioWriterSpec, FrameBuffer, StreamTag, VideoCodec, VideoFrame,
    VideoWriterSpec, WriterFactory,
};
use serde_json::Value;

pub const MS: i64 = 1_000_000;

pub struct TempDir(pub PathBuf);

impl TempDir {
    pub fn new(name: &str) -> TempDir {
        static N: AtomicU32 = AtomicU32::new(0);
        let d = std::env::temp_dir().join(format!(
            "sc-mobile-{name}-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).expect("temp dir");
        TempDir(d)
    }

    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

#[derive(Default)]
pub struct Events {
    pub seen: Mutex<Vec<(String, String)>>,
}

impl EngineEvents for Events {
    fn on_event(&self, name: String, json: String) {
        self.seen.lock().expect("events").push((name, json));
    }
}

impl Events {
    pub fn named(&self, name: &str) -> Vec<Value> {
        self.seen
            .lock()
            .expect("events")
            .iter()
            .filter(|(n, _)| n == name)
            .map(|(_, j)| serde_json::from_str(j).expect("event json"))
            .collect()
    }

    pub fn clear(&self) {
        self.seen.lock().expect("events").clear();
    }

    /// The first `name` event `pick` accepts, waiting up to `timeout`.
    pub fn wait_for(
        &self,
        name: &str,
        timeout: Duration,
        pick: impl Fn(&Value) -> bool,
    ) -> Option<Value> {
        let t0 = Instant::now();
        loop {
            if let Some(v) = self.named(name).into_iter().find(|v| pick(v)) {
                return Some(v);
            }
            if t0.elapsed() > timeout {
                return None;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}

pub struct Rig {
    pub tmp: TempDir,
    pub events: Arc<Events>,
    pub engine: Arc<Engine>,
}

impl Rig {
    pub fn new(name: &str) -> Rig {
        let tmp = TempDir::new(name);
        Rig::in_dir(tmp)
    }

    /// An engine over an existing folder (projects in `<tmp>/Projects`).
    pub fn in_dir(tmp: TempDir) -> Rig {
        let events = Arc::new(Events::default());
        let engine = Engine::new(config(tmp.path()), events.clone()).expect("engine");
        Rig {
            tmp,
            events,
            engine,
        }
    }

    pub fn projects(&self) -> PathBuf {
        projects_dir(self.tmp.path())
    }

    pub fn app(&self, action: &str, args: Value) -> Result<Value, String> {
        self.engine
            .app(action.into(), args.to_string())
            .map(|s| serde_json::from_str(&s).expect("reply json"))
            .map_err(|e| e.to_string())
    }
}

pub fn projects_dir(root: &Path) -> PathBuf {
    root.join("Projects")
}

pub fn config(root: &Path) -> EngineConfig {
    let fonts = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../engine/assets/fonts");
    EngineConfig {
        projects_dir: projects_dir(root).to_string_lossy().into(),
        data_dir: root.join("Data").to_string_lossy().into(),
        fonts_dir: fonts.to_string_lossy().into(),
        voice_dir: String::new(),
        tmp_dir: root.join("Tmp").to_string_lossy().into(),
        app_version: "0.1.0-test".into(),
    }
}

pub fn call(s: &sc_mobile::EditorSession, action: &str, args: Value) -> Result<Value, String> {
    s.call(action.into(), args.to_string())
        .map(|r| serde_json::from_str(&r).expect("reply json"))
        .map_err(|e| e.to_string())
}

fn health(frames: u64) -> TrackHealth {
    TrackHealth {
        frames,
        dropped: 0,
        writer_not_ready: 0,
        gaps: Vec::new(),
        extra: Default::default(),
    }
}

pub struct Spec {
    pub title: &'static str,
    pub folder: &'static str,
    pub seconds: i64,
    pub size: SizePx,
    pub camera: bool,
    /// Mic samples (mono, 48 kHz); `None` for no mic track.
    pub mic: Option<Vec<f32>>,
}

impl Default for Spec {
    fn default() -> Spec {
        Spec {
            title: "Synthetic",
            folder: "2026-12-01 10.00.00 Synthetic.sc",
            seconds: 3,
            size: SizePx { w: 320, h: 180 },
            camera: true,
            mic: Some(quiet_speech(3, &[(500, 1200), (2000, 2600)])),
        }
    }
}

/// Mono 48 kHz: a faint tone, louder inside each `(from_ms, to_ms)` span.
pub fn quiet_speech(seconds: i64, loud_ms: &[(i64, i64)]) -> Vec<f32> {
    let n = (seconds * 48_000) as usize;
    (0..n)
        .map(|i| {
            let ms = i as i64 / 48;
            let loud = loud_ms.iter().any(|(a, b)| ms >= *a && ms < *b);
            let amp = if loud { 0.02 } else { 0.0005 };
            amp * (2.0 * std::f32::consts::PI * 220.0 * i as f32 / 48_000.0).sin()
        })
        .collect()
}

/// A finalized `.sctrk` project: screen, optional camera with an overlay, optional mic.
pub fn make_project(projects: &Path, spec: &Spec) -> PathBuf {
    let dir = projects.join(spec.folder);
    std::fs::create_dir_all(dir.join("tracks")).expect("project dir");
    let dur = spec.seconds * 1000 * MS;
    let mut p = ProjectV1::new_recording(
        "00000000-0000-4000-8000-000000000001".into(),
        spec.title.into(),
        "2026-12-01T10:00:00+00:00".into(),
        "0.1.0-test".into(),
        ClockKind::MachHost,
    );
    p.state = ProjectState::Finalized;
    p.recording.start_host_ns = 1_000 * MS;
    p.recording.stop_host_ns = Some(1_000 * MS + dur);
    let frames = write_video(&dir, "tracks/screen-000.sctrk", spec.size, spec.seconds, 1);
    p.recording.tracks.push(Track {
        id: "screen-000".into(),
        kind: TrackKind::Screen,
        segment_id: Some("s0".into()),
        take: None,
        file: "tracks/screen-000.sctrk".into(),
        container: "sctrk".into(),
        codec: "sctrk".into(),
        first_sample_offset_ns: 0,
        duration_ns: Some(dur),
        video: None,
        audio: None,
        device: None,
        health: health(frames),
        fragment_interval_s: 1.0,
        extra: Default::default(),
    });
    p.recording.screen.segments.push(ScreenSegment {
        id: "s0".into(),
        track_id: "screen-000".into(),
        start_rec_ns: 0,
        end_rec_ns: Some(dur),
        start_reason: StartReason::RecordStart,
        end_reason: Some(EndReason::RecordStop),
        via: Via::OwnChooser,
        source: SourceDescriptor::Display {
            display_id: "1".into(),
            display_name: None,
            scale: 1.0,
            frame_pt: None,
        },
        frame_px: spec.size,
        content_px: RectPx {
            x: 0,
            y: 0,
            w: spec.size.w,
            h: spec.size.h,
        },
        extra: Default::default(),
    });
    if spec.camera {
        let cam = SizePx { w: 160, h: 160 };
        let frames = write_video(&dir, "tracks/camera.sctrk", cam, spec.seconds, 2);
        p.recording.tracks.push(Track {
            id: "camera".into(),
            kind: TrackKind::Camera,
            segment_id: None,
            take: None,
            file: "tracks/camera.sctrk".into(),
            container: "sctrk".into(),
            codec: "sctrk".into(),
            first_sample_offset_ns: 0,
            duration_ns: Some(dur),
            video: None,
            audio: None,
            device: None,
            health: health(frames),
            fragment_interval_s: 1.0,
            extra: Default::default(),
        });
        p.camera_layout.overlays.push(CameraOverlay {
            quarter_turns: 0,
            look: Default::default(),
            cutout: None,
            id: "cam0".into(),
            track_id: "camera".into(),
            keyframes: vec![sc_mobile::engine::default_camera_key()],
            extra: Default::default(),
        });
    }
    if let Some(samples) = &spec.mic {
        write_audio(&dir, "tracks/mic.sctrk", samples);
        p.recording.tracks.push(Track {
            id: "mic".into(),
            kind: TrackKind::Mic,
            segment_id: None,
            take: None,
            file: "tracks/mic.sctrk".into(),
            container: "sctrk".into(),
            codec: "sctrk".into(),
            first_sample_offset_ns: 0,
            duration_ns: Some(dur),
            video: None,
            audio: None,
            device: None,
            health: health(samples.len() as u64),
            fragment_interval_s: 1.0,
            extra: Default::default(),
        });
        p.audio_mix.insert(
            "mic".into(),
            AudioMixEntry {
                gain_db: 0.0,
                muted: false,
                effect: None,
                extra: Default::default(),
            },
        );
    }
    p.edl = sc_core::edit::edl_between_pauses(dur, &[]);
    p.save(&dir).expect("save project");
    dir
}

pub fn write_video(dir: &Path, file: &str, size: SizePx, seconds: i64, source: u32) -> u64 {
    let spec = VideoWriterSpec {
        size,
        fps: 30,
        codec: VideoCodec::Hevc,
        keyframe_interval_s: 1.0,
        fragment_interval_s: 1.0,
        bits_per_pixel: 0.1,
    };
    let mut w = SctrkWriterFactory
        .video(&dir.join(file), &spec)
        .expect("video writer");
    let mut n = 0u32;
    let mut ms = 0i64;
    while ms < seconds * 1000 {
        let f = coded_frame(
            size,
            FrameCode {
                source_hash: source,
                index: n,
                pts_ms: ms as u32,
            },
            false,
        );
        let vf = VideoFrame {
            stream: StreamTag(u64::from(source)),
            pts: HostTime(0),
            size,
            content_rect_pt: None,
            content_scale: None,
            buffer: FrameBuffer(Arc::new(f)),
        };
        w.append_video(&vf, ms * MS).expect("append video");
        n += 1;
        ms = i64::from(n) * 1000 / 30;
    }
    w.finish(Some(seconds * 1000 * MS)).expect("finish video");
    u64::from(n)
}

pub fn write_audio(dir: &Path, file: &str, samples: &[f32]) {
    let mut w = SctrkWriterFactory
        .audio(
            &dir.join(file),
            &AudioWriterSpec {
                sample_rate: 48_000,
                channels: 1,
                bitrate: 96_000,
                fragment_interval_s: 1.0,
            },
        )
        .expect("audio writer");
    w.append_audio(
        &AudioBuffer {
            pts: HostTime(0),
            sample_rate: 48_000,
            channels: 1,
            frames: samples.len() as u32,
            data: AudioData::F32Interleaved(samples.to_vec().into()),
        },
        0,
        0,
    )
    .expect("append audio");
    w.finish(None).expect("finish audio");
}

/// Polls `f` until it is true or `timeout` passes.
pub fn eventually(timeout: Duration, mut f: impl FnMut() -> bool) -> bool {
    let t0 = Instant::now();
    loop {
        if f() {
            return true;
        }
        if t0.elapsed() > timeout {
            return false;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}
