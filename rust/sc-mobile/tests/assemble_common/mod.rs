#![allow(dead_code)]

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use sc_core::time::HostTime;
use sc_geometry::SizePx;
use sc_platform::synthetic::{FrameCode, write_code};
use sc_platform::{
    Append, AudioBuffer, AudioData, AudioWriterSpec, CpuNv12Frame, FrameBuffer, StreamTag,
    TrackWriter, VideoCodec, VideoFrame, VideoWriterSpec, WriterFactory,
};
use serde_json::{Value, json};

pub const RATE: u32 = 48_000;

pub struct TempDir(pub PathBuf);

impl TempDir {
    pub fn new(name: &str) -> TempDir {
        static N: AtomicU64 = AtomicU64::new(0);
        let dir = std::env::temp_dir().join(format!(
            "sc-mobile-{name}-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("create temp dir");
        TempDir(dir)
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

pub fn frame_ns(fps: u32) -> i64 {
    1_000_000_000 / i64::from(fps)
}

pub fn video_spec(w: u32, h: u32, fps: u32) -> VideoWriterSpec {
    VideoWriterSpec {
        size: SizePx { w, h },
        fps,
        codec: VideoCodec::Hevc,
        keyframe_interval_s: 1.0,
        fragment_interval_s: 1.0,
        bits_per_pixel: 0.05,
    }
}

pub fn audio_spec(channels: u16) -> AudioWriterSpec {
    AudioWriterSpec {
        sample_rate: RATE,
        channels,
        bitrate: AudioWriterSpec::aac_bitrate(RATE, channels),
        fragment_interval_s: 1.0,
    }
}

/// A frame whose colour follows its index, with the index drawn as a readable code.
pub fn index_frame(size: SizePx, source_hash: u32, index: u32) -> CpuNv12Frame {
    let u = 64 + ((index * 37) % 128) as u8;
    let v = 64 + ((index * 91 + 40) % 128) as u8;
    let mut f = CpuNv12Frame::filled(size, 110, u, v, false);
    write_code(
        &mut f,
        FrameCode {
            source_hash,
            index,
            pts_ms: index,
        },
    );
    f
}

fn retry(mut f: impl FnMut() -> sc_platform::Result<Append>) {
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        match f().expect("append") {
            Append::Written => return,
            Append::NotReady if Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(2));
            }
            Append::NotReady => panic!("writer not ready for 10 s"),
        }
    }
}

/// Appends `frames` index-coded frames at file times `first_file_ns + i / fps`.
pub fn append_video(
    w: &mut dyn TrackWriter,
    size: SizePx,
    fps: u32,
    source_hash: u32,
    frames: u32,
    first_file_ns: i64,
) -> i64 {
    for i in 0..frames {
        let file_ns = first_file_ns + i64::from(i) * frame_ns(fps);
        let f = VideoFrame {
            stream: StreamTag(1),
            pts: HostTime(file_ns),
            size,
            content_rect_pt: None,
            content_scale: None,
            buffer: FrameBuffer(Arc::new(index_frame(size, source_hash, i))),
        };
        retry(|| w.append_video(&f, file_ns));
    }
    first_file_ns + i64::from(frames) * frame_ns(fps)
}

/// A finished video track (see [`append_video`]).
pub fn write_video(
    writers: &dyn WriterFactory,
    path: &Path,
    size: SizePx,
    fps: u32,
    source_hash: u32,
    frames: u32,
    first_file_ns: i64,
) {
    let mut w = writers
        .video(path, &video_spec(size.w, size.h, fps))
        .expect("video writer");
    let end = append_video(w.as_mut(), size, fps, source_hash, frames, first_file_ns);
    w.finish(Some(end)).expect("finish video");
}

/// Silence with clicks: `(at_file_ns, amplitude)`, each a 5 ms burst of 1 kHz (AAC keeps it).
pub fn click_samples(
    total_frames: u64,
    channels: u16,
    first_file_ns: i64,
    clicks: &[(i64, f32)],
) -> Vec<f32> {
    let ch = usize::from(channels);
    let mut s = vec![0f32; total_frames as usize * ch];
    for (at, amp) in clicks {
        let start = ((at - first_file_ns) as f64 * f64::from(RATE) / 1e9).round() as usize;
        for k in start..(start + 240).min(total_frames as usize) {
            let phase = (k - start) as f32 * std::f32::consts::TAU * 1000.0 / RATE as f32;
            for c in 0..ch {
                s[k * ch + c] = amp * phase.sin();
            }
        }
    }
    s
}

pub fn append_audio(w: &mut dyn TrackWriter, samples: &[f32], channels: u16, first_file_ns: i64) {
    const BLOCK: usize = 1024;
    let ch = usize::from(channels);
    let frames = samples.len() / ch;
    let mut at = 0;
    while at < frames {
        let n = BLOCK.min(frames - at);
        let file_ns = first_file_ns + (at as i64 * 1_000_000_000) / i64::from(RATE);
        let a = AudioBuffer {
            pts: HostTime(file_ns),
            sample_rate: RATE,
            channels,
            frames: n as u32,
            data: AudioData::F32Interleaved(Arc::from(&samples[at * ch..(at + n) * ch])),
        };
        retry(|| w.append_audio(&a, file_ns, 0));
        at += n;
    }
}

pub fn write_audio(
    writers: &dyn WriterFactory,
    path: &Path,
    channels: u16,
    samples: &[f32],
    first_file_ns: i64,
) {
    let mut w = writers
        .audio(path, &audio_spec(channels))
        .expect("audio writer");
    append_audio(w.as_mut(), samples, channels, first_file_ns);
    let frames = (samples.len() / usize::from(channels)) as i64;
    w.finish(Some(
        first_file_ns + frames * 1_000_000_000 / i64::from(RATE),
    ))
    .expect("finish audio");
}

pub fn device() -> Value {
    json!({"id": "back-cam-uid", "name": "Back Camera"})
}

/// A `recording_begin` spec.
pub fn spec(
    case: &str,
    screen: (u32, u32, u32),
    camera: Option<(u32, u32, u32)>,
    mic: bool,
    device_audio: bool,
) -> String {
    let mut tracks = vec![json!({"id": "screen-000", "kind": "screen",
        "video": {"width": screen.0, "height": screen.1, "fps": screen.2}})];
    if let Some(c) = camera {
        tracks.push(json!({"id": "camera", "kind": "camera",
            "video": {"width": c.0, "height": c.1, "fps": c.2},
            "device": {"id": "front-cam-uid", "name": "Front Camera"}}));
    }
    if mic {
        tracks.push(
            json!({"id": "mic", "kind": "mic", "audio": {"sample_rate": RATE, "channels": 1}}),
        );
    }
    if device_audio {
        tracks.push(json!({"id": "device_audio", "kind": "device_audio",
            "audio": {"sample_rate": RATE, "channels": 2}}));
    }
    json!({"title": null, "case": case, "tracks": tracks, "device": device()}).to_string()
}

pub struct Begun {
    pub dir: PathBuf,
    pub files: serde_json::Map<String, Value>,
}

pub fn begin(projects: &Path, spec: &str) -> Begun {
    let reply = sc_mobile::assemble::begin(projects, spec, "0.1.0-test").expect("begin");
    let v: Value = serde_json::from_str(&reply).expect("reply json");
    Begun {
        dir: PathBuf::from(v["dir"].as_str().expect("dir")),
        files: v["files"].as_object().expect("files").clone(),
    }
}

impl Begun {
    pub fn file(&self, id: &str) -> PathBuf {
        PathBuf::from(self.files[id].as_str().expect("file path"))
    }
}

/// `(track id, first_sample_rec_ns, frames)` as Swift reports it.
pub fn result(t0: i64, tracks: &[(&str, i64, u64)]) -> String {
    let mut m = serde_json::Map::new();
    for (id, first, frames) in tracks {
        m.insert(
            (*id).to_string(),
            json!({"first_sample_rec_ns": first, "frames": frames, "dropped": 0}),
        );
    }
    json!({"t0_host_ns": t0, "tracks": m}).to_string()
}

/// The index of the first sample louder than `threshold`, from interleaved stereo.
pub fn first_loud(
    samples: &[f32],
    channels: usize,
    from_frame: usize,
    threshold: f32,
) -> Option<usize> {
    samples
        .chunks(channels)
        .enumerate()
        .skip(from_frame)
        .find(|(_, f)| f.iter().any(|s| s.abs() > threshold))
        .map(|(i, _)| i)
}

/// A pid that belonged to a process which has exited, as after a crash.
pub fn dead_pid() -> u32 {
    let mut c = std::process::Command::new("/usr/bin/true")
        .spawn()
        .expect("spawn true");
    let pid = c.id();
    c.wait().expect("wait");
    pid
}
