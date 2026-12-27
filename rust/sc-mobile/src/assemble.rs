//! A project made on the phone (docs/PLAN.md G.1). Swift writes the track files; this module
//! creates the project before the first frame and finalizes it afterwards. JSON shapes are in
//! docs/FFI_RECORDING.md.
//!
//! A phone project is an ordinary version-1 project: existing enum variants only, fixed container
//! and codec strings, provenance in `extra`. Only public `sc_core`, `sc_platform` and `sc_record`
//! API is used, and files are read through `&dyn Decoder`, so host tests run on `.sctrk` tracks.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use sc_core::ClockKind;
use sc_core::folder::{self, LocalDateTime, ProjectLock};
use sc_core::project::{
    AudioInfo, AudioMixEntry, CameraKey, CameraOverlay, ColorInfo, DeviceInfo, EndReason, Extra,
    ProjectState, ProjectV1, RegionMethod, ScreenSegment, SourceDescriptor, Speed, StartReason,
    Track, TrackHealth, TrackKind, Via, VideoInfo,
};
use sc_geometry::{PointF, Ratio, RectPt, RectPx, SizePx};
use sc_platform::{Decoder, TrackProbe};
use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::error::{ScError, ScResult};

/// The main video track: the back camera, or the imported clip.
pub const MAIN_TRACK_ID: &str = "screen-000";
pub const CAMERA_TRACK_ID: &str = "camera";
pub const MIC_TRACK_ID: &str = "mic";
pub const DEVICE_AUDIO_TRACK_ID: &str = "device_audio";
pub const SEGMENT_ID: &str = "s0";
pub const OVERLAY_ID: &str = "cam0";
pub const CONTAINER: &str = "mov_fragmented";
pub const VIDEO_CODEC: &str = "hevc";
pub const AUDIO_CODEC: &str = "aac";
pub const FRAGMENT_INTERVAL_S: f64 = 1.0;
pub const KEYFRAME_INTERVAL_S: f64 = 1.0;
/// The title of a take whose spec has none, as on the desktop.
pub const DEFAULT_TITLE: &str = "Recording";

const IMPORT_SCREEN_DISPLAY_ID: &str = "ios:screen-recording";
const IMPORT_SCREEN_DISPLAY_NAME: &str = "iPhone screen recording";
const IMPORT_VIDEO_DEVICE_ID: &str = "ios:import";
/// The display id of a screen recorded on the device itself (the broadcast extension).
pub const SCREEN_DISPLAY_ID: &str = "ios:screen";
const IMPORT_VIDEO_DEVICE_NAME: &str = "Imported video";

/// A row of the G.1 table.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RecordingCase {
    TwoCameras,
    OneCamera,
    ImportScreenRecording,
    ImportVideo,
    /// The device's own screen, recorded by the broadcast extension (ADR-058).
    Screen,
}

impl RecordingCase {
    fn is_import(self) -> bool {
        matches!(
            self,
            RecordingCase::ImportScreenRecording | RecordingCase::ImportVideo
        )
    }

    fn is_camera(self) -> bool {
        matches!(self, RecordingCase::TwoCameras | RecordingCase::OneCamera)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PhoneTrackKind {
    Screen,
    Camera,
    Mic,
    DeviceAudio,
}

impl PhoneTrackKind {
    fn track_kind(self) -> TrackKind {
        match self {
            PhoneTrackKind::Screen => TrackKind::Screen,
            PhoneTrackKind::Camera => TrackKind::Camera,
            PhoneTrackKind::Mic => TrackKind::Mic,
            PhoneTrackKind::DeviceAudio => TrackKind::DeviceAudio,
        }
    }

    fn fixed_id(self) -> &'static str {
        match self {
            PhoneTrackKind::Screen => MAIN_TRACK_ID,
            PhoneTrackKind::Camera => CAMERA_TRACK_ID,
            PhoneTrackKind::Mic => MIC_TRACK_ID,
            PhoneTrackKind::DeviceAudio => DEVICE_AUDIO_TRACK_ID,
        }
    }

    fn is_video(self) -> bool {
        matches!(self, PhoneTrackKind::Screen | PhoneTrackKind::Camera)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoSpec {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct AudioSpec {
    pub sample_rate: u32,
    pub channels: u16,
}

/// A capture device: `id` is `AVCaptureDevice.uniqueID`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceSpec {
    pub id: String,
    pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BeginTrack {
    pub id: String,
    pub kind: PhoneTrackKind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub video: Option<VideoSpec>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio: Option<AudioSpec>,
    /// The device this track records from, when it is not the spec's main `device` (the front
    /// camera, the microphone). Stored as the track's `device`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<DeviceSpec>,
    /// Camera tracks only: whether the bubble is mirrored (default true, the front camera).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mirror: Option<bool>,
}

/// The screen a `screen` take recorded: the whole screen (`frame_pt`, upright, in points) or,
/// with `region_pt`, the selection the picture was cropped to (top-left origin, inside
/// `frame_pt`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ScreenSpec {
    pub display_name: String,
    pub scale: f64,
    pub frame_pt: RectPt,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub region_pt: Option<RectPt>,
    /// What the broadcast extension saw of the picture, copied into `recording.extra["ios"]`
    /// so a wrongly turned recording can be diagnosed from its `project.json` (iOS ADR-076).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub capture: Option<ScreenCapture>,
}

/// The raw facts behind a screen recording's turn (iOS ADR-076).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScreenCapture {
    /// The first frame's `RPVideoSampleOrientationKey` (a `CGImagePropertyOrientation` raw
    /// value); the picture is turned by this one.
    pub orientation: u32,
    /// ReplayKit's buffer size, before turning.
    pub natural_px: SizePx,
    /// Later values of the key while recording (the picture keeps the first).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub orientation_changes: Vec<OrientationChange>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct OrientationChange {
    pub rec_ns: i64,
    pub orientation: u32,
}

/// `recording_begin(spec_json)`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BeginSpec {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    pub case: RecordingCase,
    pub tracks: Vec<BeginTrack>,
    /// The main camera; required for the camera cases, ignored for imports and `screen`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<DeviceSpec>,
    /// Required for `screen`, refused for the other cases.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub screen: Option<ScreenSpec>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BeginReply {
    pub id: String,
    pub dir: String,
    /// Track id to the absolute path its writer must write.
    pub files: BTreeMap<String, String>,
}

/// What Swift measured for one track.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrackResult {
    /// Recording time of the track's first sample (G.3).
    pub first_sample_rec_ns: i64,
    /// Video frames or audio sample frames written.
    #[serde(default)]
    pub frames: u64,
    #[serde(default)]
    pub dropped: u64,
}

/// `recording_finish(dir, result_json)`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FinishResult {
    pub t0_host_ns: i64,
    #[serde(default)]
    pub tracks: BTreeMap<String, TrackResult>,
    /// The parts of the take to keep, in order; empty keeps all of it as one clip.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub clips: Vec<TakeClip>,
}

/// One clip of a take recorded in several goes (iOS ADR-113): a span of recording time and how
/// fast it plays.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TakeClip {
    pub start_rec_ns: i64,
    pub end_rec_ns: i64,
    pub speed: Speed,
}

/// The reply of `recording_finish` and `add_tracks`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Summary {
    pub id: String,
    pub dir: String,
    pub duration_ns: i64,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AddTrack {
    /// `camera` or `mic`.
    pub kind: PhoneTrackKind,
    /// Absolute path of the file Swift recorded; it is moved into `tracks/`.
    pub file: String,
    pub first_sample_rec_ns: i64,
    #[serde(default)]
    pub frames: u64,
    #[serde(default)]
    pub dropped: u64,
    /// Optional; read from the file when absent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub video: Option<VideoSpec>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub audio: Option<AudioSpec>,
}

/// Where the user put the bubble before recording Add Yourself (iOS ADR-084): the camera
/// overlay's first keyframe, normalized to the canvas like `CameraKey`. Kept inside the
/// canvas and the size limits as the editor's bubble is.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct CameraPlacement {
    pub center_norm: PointF,
    pub size_norm: f64,
}

/// `add_tracks(dir, spec_json)` ("add yourself afterward").
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AddTracksSpec {
    /// The host time the clip started playing (`AVPlayer.setRate(_:time:atHostTime:)`).
    pub t0_host_ns: i64,
    /// The camera (the front camera unless the user chose the back one).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<DeviceSpec>,
    /// Whether the new bubble is mirrored (default true, the front camera).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mirror: Option<bool>,
    /// Where the bubble starts (iOS ADR-084); absent: the default placement.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub placement: Option<CameraPlacement>,
    pub tracks: Vec<AddTrack>,
}

fn core_err(what: &str, e: impl std::fmt::Display) -> ScError {
    ScError::msg(format!("{what}: {e}"))
}

/// Locks of takes between `begin` and `finish` (or `discard`). A crash leaves the lock file
/// with a dead pid, which the recovery scan treats as stale.
static HELD: Mutex<Vec<(PathBuf, ProjectLock)>> = Mutex::new(Vec::new());

/// `/var/…` and `/private/var/…` name the same take.
fn held_key(dir: &Path) -> PathBuf {
    fs::canonicalize(dir).unwrap_or_else(|_| dir.to_path_buf())
}

fn hold(dir: &Path, lock: ProjectLock) {
    HELD.lock()
        .unwrap_or_else(PoisonError::into_inner)
        .push((held_key(dir), lock));
}

fn release(dir: &Path) -> Option<ProjectLock> {
    let key = held_key(dir);
    let mut held = HELD.lock().unwrap_or_else(PoisonError::into_inner);
    let i = held.iter().position(|(d, _)| *d == key || d == dir)?;
    Some(held.swap_remove(i).1)
}

/// The lock this process holds on `dir`, or a new one.
fn take_lock(dir: &Path) -> ScResult<ProjectLock> {
    match release(dir) {
        Some(l) => Ok(l),
        None => ProjectLock::acquire(dir).map_err(|e| core_err("lock the project", e)),
    }
}

fn empty_health() -> TrackHealth {
    TrackHealth {
        frames: 0,
        dropped: 0,
        writer_not_ready: 0,
        gaps: Vec::new(),
        extra: Extra::new(),
    }
}

fn video_info(size: SizePx, fps: u32) -> VideoInfo {
    VideoInfo {
        size_px: size,
        nominal_fps: fps,
        vfr: true,
        keyframe_interval_s: KEYFRAME_INTERVAL_S,
        color: ColorInfo {
            primaries: "bt709".to_string(),
            transfer: "bt709".to_string(),
            matrix: "bt709".to_string(),
            range: "limited".to_string(),
            extra: Extra::new(),
        },
        extra: Extra::new(),
    }
}

fn device_info(d: &DeviceSpec) -> DeviceInfo {
    DeviceInfo {
        name: d.name.clone(),
        unique_id: d.id.clone(),
        model_id: None,
        format: None,
        extra: Extra::new(),
    }
}

/// A phone track with the fixed G.1 values.
fn phone_track(
    id: &str,
    kind: PhoneTrackKind,
    file: String,
    video: Option<VideoSpec>,
    audio: Option<AudioSpec>,
) -> Track {
    let is_video = kind.is_video();
    Track {
        id: id.to_string(),
        kind: kind.track_kind(),
        segment_id: (kind == PhoneTrackKind::Screen).then(|| SEGMENT_ID.to_string()),
        take: None,
        file,
        container: CONTAINER.to_string(),
        codec: if is_video { VIDEO_CODEC } else { AUDIO_CODEC }.to_string(),
        first_sample_offset_ns: 0,
        duration_ns: None,
        video: video.filter(|_| is_video).map(|v| {
            video_info(
                SizePx {
                    w: v.width,
                    h: v.height,
                },
                v.fps,
            )
        }),
        audio: audio.filter(|_| !is_video).map(|a| AudioInfo {
            sample_rate: a.sample_rate,
            channels: a.channels,
            extra: Extra::new(),
        }),
        device: None,
        health: empty_health(),
        fragment_interval_s: FRAGMENT_INTERVAL_S,
        extra: Extra::new(),
    }
}

fn mix_entry() -> AudioMixEntry {
    AudioMixEntry {
        gain_db: 0.0,
        muted: false,
        effect: None,
        extra: Extra::new(),
    }
}

/// The front camera's bubble: the default placement, mirrored (a selfie view).
/// The bubble for `track_id`: the default placement, mirrored unless the caller says otherwise
/// (a selfie camera is shown mirrored; the back camera is not).
/// Puts `key` where `placement` says, inside `canvas` and the size limits; a placement with a
/// value that is not a number leaves the key alone.
fn place(key: &mut CameraKey, placement: CameraPlacement, canvas: SizePx) {
    let c = placement.center_norm;
    if !(c.x.is_finite() && c.y.is_finite() && placement.size_norm.is_finite()) {
        return;
    }
    let size = placement
        .size_norm
        .clamp(sc_geometry::CAMERA_SIZE_MIN, sc_geometry::CAMERA_SIZE_MAX);
    key.size_norm = size;
    key.center_norm = sc_geometry::clamp_center(canvas, key.shape.aspect(), size, c);
}

fn camera_overlay(track_id: &str, mirror: Option<bool>) -> CameraOverlay {
    let mut key = CameraKey::default_placement();
    key.mirror = mirror.unwrap_or(true);
    CameraOverlay {
        quarter_turns: 0,
        look: Default::default(),
        cutout: None,
        id: OVERLAY_ID.to_string(),
        track_id: track_id.to_string(),
        keyframes: vec![key],
        extra: Extra::new(),
    }
}

/// The camera files carry no sound (the microphone is its own track), so a spec that says
/// otherwise is refused rather than half-applied.
fn stray_media(kind: PhoneTrackKind, video: bool, audio: bool) -> Option<&'static str> {
    if kind.is_video() && audio {
        Some("is video and takes no audio")
    } else if !kind.is_video() && video {
        Some("is audio and takes no video")
    } else {
        None
    }
}

fn check_spec(spec: &BeginSpec) -> ScResult<()> {
    let bad = |m: String| Err(ScError::msg(format!("recording spec: {m}")));
    let mut seen: Vec<PhoneTrackKind> = Vec::new();
    for t in &spec.tracks {
        if t.id != t.kind.fixed_id() {
            return bad(format!(
                "track {:?} of kind {:?} must have the id {:?}",
                t.id,
                t.kind,
                t.kind.fixed_id()
            ));
        }
        if seen.contains(&t.kind) {
            return bad(format!("track {:?} appears twice", t.id));
        }
        seen.push(t.kind);
        if let Some(m) = stray_media(t.kind, t.video.is_some(), t.audio.is_some()) {
            return bad(format!("track {:?} {m}", t.id));
        }
        if t.mirror.is_some() && t.kind != PhoneTrackKind::Camera {
            return bad(format!(
                "track {:?}: only the camera track is mirrored",
                t.id
            ));
        }
        if t.kind.is_video() {
            match t.video {
                Some(v) if v.width > 0 && v.height > 0 && v.fps > 0 => {}
                _ => {
                    return bad(format!(
                        "video track {:?} needs width, height and fps",
                        t.id
                    ));
                }
            }
        } else {
            match t.audio {
                Some(a) if a.sample_rate > 0 && a.channels > 0 => {}
                _ => {
                    return bad(format!(
                        "audio track {:?} needs sample_rate and channels",
                        t.id
                    ));
                }
            }
        }
    }
    if !seen.contains(&PhoneTrackKind::Screen) {
        return bad(format!("no main track {MAIN_TRACK_ID:?}"));
    }
    let has = |k| seen.contains(&k);
    match spec.case {
        RecordingCase::TwoCameras if !has(PhoneTrackKind::Camera) => {
            return bad("two_cameras needs a camera track".into());
        }
        RecordingCase::OneCamera if has(PhoneTrackKind::Camera) => {
            return bad("one_camera has no camera track".into());
        }
        c if c.is_import() && (has(PhoneTrackKind::Camera) || has(PhoneTrackKind::Mic)) => {
            return bad("an import has only screen-000 and device_audio".into());
        }
        RecordingCase::TwoCameras | RecordingCase::OneCamera
            if has(PhoneTrackKind::DeviceAudio) =>
        {
            return bad("device_audio belongs to imports and screen takes only".into());
        }
        _ => {}
    }
    if spec.case.is_camera() && spec.device.is_none() {
        return bad("the camera cases need the main camera's device".into());
    }
    match (&spec.screen, spec.case) {
        (None, RecordingCase::Screen) => return bad("a screen take needs `screen`".into()),
        (Some(_), c) if c != RecordingCase::Screen => {
            return bad("`screen` belongs to the screen case only".into());
        }
        (Some(s), _) => check_screen(s).or_else(bad)?,
        _ => {}
    }
    Ok(())
}

fn check_screen(s: &ScreenSpec) -> Result<(), String> {
    let f = s.frame_pt;
    if !(s.scale.is_finite() && s.scale > 0.0) {
        return Err("screen.scale must be positive".into());
    }
    if !(f.w.is_finite() && f.h.is_finite() && f.w > 0.0 && f.h > 0.0) {
        return Err("screen.frame_pt needs a positive size".into());
    }
    if let Some(r) = s.region_pt {
        let inside = r.w > 0.0
            && r.h > 0.0
            && r.x >= f.x
            && r.y >= f.y
            && r.x + r.w <= f.x + f.w + 0.5
            && r.y + r.h <= f.y + f.h + 0.5;
        if !inside {
            return Err("screen.region_pt must be a non-empty rectangle inside frame_pt".into());
        }
    }
    Ok(())
}

fn segment_source(spec: &BeginSpec) -> (SourceDescriptor, Via) {
    match spec.case {
        RecordingCase::TwoCameras | RecordingCase::OneCamera => {
            let d = spec.device.clone().unwrap_or(DeviceSpec {
                id: String::new(),
                name: String::new(),
            });
            (
                SourceDescriptor::Camera {
                    device_id: d.id,
                    device_name: Some(d.name),
                },
                Via::OwnChooser,
            )
        }
        RecordingCase::ImportScreenRecording => (
            SourceDescriptor::Display {
                display_id: IMPORT_SCREEN_DISPLAY_ID.to_string(),
                display_name: Some(IMPORT_SCREEN_DISPLAY_NAME.to_string()),
                scale: 1.0,
                frame_pt: None,
            },
            Via::SystemPicker,
        ),
        RecordingCase::ImportVideo => (
            SourceDescriptor::Camera {
                device_id: IMPORT_VIDEO_DEVICE_ID.to_string(),
                device_name: Some(IMPORT_VIDEO_DEVICE_NAME.to_string()),
            },
            Via::SystemPicker,
        ),
        RecordingCase::Screen => {
            let s = spec.screen.clone().unwrap_or(ScreenSpec {
                display_name: String::new(),
                scale: 1.0,
                frame_pt: RectPt::default(),
                region_pt: None,
                capture: None,
            });
            let source = match s.region_pt {
                Some(region_pt) => SourceDescriptor::Region {
                    display_id: SCREEN_DISPLAY_ID.to_string(),
                    scale: s.scale,
                    region_pt,
                    method: RegionMethod::Crop,
                },
                None => SourceDescriptor::Display {
                    display_id: SCREEN_DISPLAY_ID.to_string(),
                    display_name: Some(s.display_name),
                    scale: s.scale,
                    frame_pt: Some(s.frame_pt),
                },
            };
            (source, Via::SystemPicker)
        }
    }
}

/// The project for `spec` in state `recording`: every track declared, one open segment `s0`.
fn new_project(spec: &BeginSpec, app_version: &str, created_at: String) -> ProjectV1 {
    let title = spec
        .title
        .as_deref()
        .map(str::trim)
        .filter(|t| !t.is_empty())
        .unwrap_or(DEFAULT_TITLE)
        .to_string();
    let mut p = ProjectV1::new_recording(
        sc_core::ids::new_id(),
        title,
        created_at,
        app_version.to_string(),
        ClockKind::MachHost,
    );
    let main = spec
        .tracks
        .iter()
        .find(|t| t.kind == PhoneTrackKind::Screen)
        .and_then(|t| t.video)
        .unwrap_or(VideoSpec {
            width: 2,
            height: 2,
            fps: 30,
        });
    let size = SizePx {
        w: main.width,
        h: main.height,
    };
    let (source, via) = segment_source(spec);
    let r = &mut p.recording;
    r.screen.fps_requested = main.fps;
    r.screen.resolution = sc_core::project::Resolution::Native;
    r.screen.cursor = false;
    r.screen.click_highlight = false;
    r.system_audio = sc_core::project::SystemAudioMode::Off;
    r.screen.segments.push(ScreenSegment {
        id: SEGMENT_ID.to_string(),
        track_id: MAIN_TRACK_ID.to_string(),
        start_rec_ns: 0,
        end_rec_ns: None,
        start_reason: StartReason::RecordStart,
        end_reason: None,
        via,
        source,
        frame_px: size,
        content_px: RectPx {
            x: 0,
            y: 0,
            w: size.w,
            h: size.h,
        },
        extra: Extra::new(),
    });
    for t in &spec.tracks {
        let mut track = phone_track(
            &t.id,
            t.kind,
            format!("tracks/{}.mov", t.id),
            t.video,
            t.audio,
        );
        let device = match (t.kind, &t.device) {
            (_, Some(d)) => Some(d),
            (PhoneTrackKind::Screen, None) if spec.case.is_camera() => spec.device.as_ref(),
            _ => None,
        };
        track.device = device.map(device_info);
        r.tracks.push(track);
        if !t.kind.is_video() {
            p.audio_mix.insert(t.id.clone(), mix_entry());
        }
    }
    if let Some(cam) = spec
        .tracks
        .iter()
        .find(|t| t.kind == PhoneTrackKind::Camera)
    {
        p.camera_layout.overlays = vec![camera_overlay(CAMERA_TRACK_ID, cam.mirror)];
    }
    let kind = match spec.case {
        RecordingCase::ImportScreenRecording => Some("screen_recording"),
        RecordingCase::ImportVideo => Some("video"),
        _ => None,
    };
    if let Some(kind) = kind {
        p.recording
            .extra
            .insert("ios".into(), json!({"origin": "import", "kind": kind}));
    }
    if spec.case == RecordingCase::Screen {
        let mut ios = json!({"origin": "broadcast"});
        if let Some(c) = spec.screen.as_ref().and_then(|s| s.capture.as_ref()) {
            ios["orientation"] = json!(c.orientation);
            ios["natural_px"] = json!(c.natural_px);
            if !c.orientation_changes.is_empty() {
                ios["orientation_changes"] = json!(c.orientation_changes);
            }
        }
        p.recording.extra.insert("ios".into(), ios);
    }
    if p.output.canvas.aspect == sc_geometry::Aspect::Original {
        p.output.canvas.ratio = Ratio::of(size);
    }
    p
}

/// G.1 `begin`: creates the project folder, `tracks/`, takes the lock and writes `project.json`
/// in state `recording`. Returns `{"id","dir","files":{"<track id>":"<absolute path>"}}`.
pub fn begin(projects_dir: &Path, spec_json: &str, app_version: &str) -> ScResult<String> {
    let spec: BeginSpec = serde_json::from_str(spec_json)?;
    check_spec(&spec)?;
    let now = LocalDateTime::now();
    let created_at = folder::rfc3339(&now);
    let project = new_project(&spec, app_version, created_at);
    let dir = folder::create_project_dir(projects_dir, &now, &project.title)
        .map_err(|e| core_err("create the project folder", e))?;
    let made = (|| -> ScResult<(ProjectLock, BeginReply)> {
        let lock = ProjectLock::acquire(&dir).map_err(|e| core_err("lock the project", e))?;
        let tracks = dir.join("tracks");
        fs::create_dir_all(&tracks).map_err(|e| core_err("create tracks/", e))?;
        project
            .save(&dir)
            .map_err(|e| core_err("write project.json", e))?;
        let files = project
            .recording
            .tracks
            .iter()
            .map(|t| {
                let path = t
                    .path_in(&dir)
                    .map_err(|e| core_err("track path", e))?
                    .to_string_lossy()
                    .into_owned();
                Ok((t.id.clone(), path))
            })
            .collect::<ScResult<BTreeMap<_, _>>>()?;
        Ok((
            lock,
            BeginReply {
                id: project.id.clone(),
                dir: dir.to_string_lossy().into_owned(),
                files,
            },
        ))
    })();
    match made {
        Ok((lock, reply)) => {
            hold(&dir, lock);
            Ok(serde_json::to_string(&reply)?)
        }
        Err(e) => {
            let _ = fs::remove_dir_all(&dir);
            Err(e)
        }
    }
}

/// The timeline of a take of `duration_ns`: its clips in the order they were recorded, or the
/// whole of it when none is given or none is long enough to keep.
fn edl_of_clips(duration_ns: i64, clips: &[TakeClip]) -> ScResult<sc_core::project::Edl> {
    let mut edl = sc_core::edit::edl_between_pauses(duration_ns, &[]);
    let whole = edl.clips.first().cloned();
    let mut kept = Vec::new();
    let mut at = 0;
    for c in clips {
        if c.speed.num == 0 || c.speed.den == 0 {
            return Err(ScError::msg("finish: a clip has no speed"));
        }
        let start = c.start_rec_ns.clamp(at, duration_ns);
        let end = c.end_rec_ns.clamp(start, duration_ns);
        at = end;
        if let Some(whole) = &whole
            && end - start >= sc_core::edit::MIN_CLIP_NS
        {
            let mut clip = whole.clone();
            clip.id = format!("c{}", kept.len());
            clip.src_in_rec_ns = start;
            clip.src_out_rec_ns = end;
            clip.speed = c.speed;
            kept.push(clip);
        }
    }
    if !kept.is_empty() {
        edl.clips = kept;
    }
    Ok(edl)
}

/// What a readable track file holds.
struct Probed {
    probe: TrackProbe,
    /// The file time a reader's output starts from: the video reader reports absolute file
    /// times (0); the audio reader starts at `first_sample_file_ns`, which AVFoundation puts at
    /// the session start and `.sctrk` at the first sample.
    reader_origin_ns: i64,
}

/// `Err(reason)` when the file is missing, empty, unreadable, has no samples or does not decode.
fn probe_track(
    decoder: &dyn Decoder,
    path: &Path,
    video: bool,
    audio: Option<(u32, u16)>,
) -> Result<Probed, String> {
    match fs::metadata(path) {
        Ok(m) if m.len() == 0 => return Err("the file is empty".into()),
        Ok(_) => {}
        Err(e) => return Err(format!("{}: {e}", path.display())),
    }
    let probe = match decoder.probe(path) {
        Ok(p) if p.readable => p,
        Ok(p) => return Err(p.error.unwrap_or_else(|| "unreadable".into())),
        Err(e) => return Err(e.to_string()),
    };
    if probe.samples == 0 {
        return Err("no samples".into());
    }
    let reader_origin_ns = if video {
        let mut r = decoder.open_video(path).map_err(|e| e.to_string())?;
        if r.next_frame().map_err(|e| e.to_string())?.is_none() {
            return Err("no frames".into());
        }
        0
    } else {
        let (rate, ch) = audio.unwrap_or((48_000, 1));
        decoder
            .open_audio(path, rate.max(1), ch.max(1))
            .map_err(|e| e.to_string())?
            .first_sample_file_ns()
    };
    Ok(Probed {
        probe,
        reader_origin_ns,
    })
}

/// G.1's offset formulas, written so both hold for every reader (ADR draft
/// assemble-offsets): `first_sample_rec_ns − first in-file PTS + reader origin`. The first
/// in-file PTS is `first_sample_rec_ns` by the G.3 contract (file time is recording time), and
/// cannot be read back through `Decoder`: AVFoundation yields a blank frame at file time 0 for
/// the empty edit before a late first sample. Video therefore gets `0`; audio gets the reader's
/// origin, which is `first_sample_rec_ns` for `.sctrk` (G.1's audio formula) and `0` for
/// AVFoundation, whose audio reader starts at the session start (trap 12: they differ).
fn first_sample_offset_ns(first_sample_rec_ns: i64, reader_origin_ns: i64) -> i64 {
    let first_file_pts = first_sample_rec_ns;
    first_sample_rec_ns - first_file_pts + reader_origin_ns
}

/// Fills a probed track's offset, length and health. The track then ends at recording time
/// `first_sample_offset_ns + duration_ns`, its file's end.
fn apply_probe(t: &mut Track, r: &TrackResult, p: &Probed) {
    t.first_sample_offset_ns = first_sample_offset_ns(r.first_sample_rec_ns, p.reader_origin_ns);
    t.duration_ns = p
        .probe
        .duration_ns
        .map(|end| (end - p.reader_origin_ns).max(0));
    t.health.frames = if r.frames > 0 {
        r.frames
    } else {
        p.probe.samples
    };
    t.health.dropped = r.dropped;
    if let (Some(v), Some(size)) = (t.video.as_mut(), p.probe.size)
        && size.w > 0
        && size.h > 0
    {
        v.size_px = size;
    }
}

fn audio_format(t: &Track) -> Option<(u32, u16)> {
    t.audio.as_ref().map(|a| (a.sample_rate, a.channels))
}

fn drop_tracks(p: &mut ProjectV1, ids: &[String]) {
    p.recording.tracks.retain(|t| !ids.contains(&t.id));
    for id in ids {
        p.audio_mix.remove(id);
    }
    p.camera_layout
        .overlays
        .retain(|o| !ids.contains(&o.track_id));
}

fn summary(p: &ProjectV1, dir: &Path, warnings: Vec<String>) -> ScResult<String> {
    Ok(serde_json::to_string(&Summary {
        id: p.id.clone(),
        dir: dir.to_string_lossy().into_owned(),
        duration_ns: p.duration_ns().unwrap_or(0),
        warnings,
    })?)
}

fn finalize(dir: &Path, result: &FinishResult, decoder: &dyn Decoder) -> ScResult<String> {
    let mut p = ProjectV1::load(dir).map_err(|e| core_err("read project.json", e))?;
    if p.state != ProjectState::Recording {
        return Err(ScError::msg(format!(
            "{} is not recording (state {:?})",
            dir.display(),
            p.state
        )));
    }
    let main_id = p
        .recording
        .screen
        .segments
        .first()
        .map_or_else(|| MAIN_TRACK_ID.to_string(), |s| s.track_id.clone());
    let mut warnings = Vec::new();
    let mut dropped = Vec::new();
    let mut duration = None;
    for t in &mut p.recording.tracks {
        let main = t.id == main_id;
        let probed = match result.tracks.get(&t.id) {
            None => Err("missing from the recording result".to_string()),
            Some(r) => {
                let path = t.path_in(dir).map_err(|e| core_err("track path", e))?;
                probe_track(decoder, &path, !t.kind.is_audio(), audio_format(t)).map(|pr| (*r, pr))
            }
        };
        match probed {
            Ok((r, pr)) => {
                apply_probe(t, &r, &pr);
                if main {
                    duration = pr.probe.duration_ns;
                }
            }
            Err(e) if main => {
                return Err(ScError::msg(format!(
                    "the main track {} is unreadable: {e}",
                    t.id
                )));
            }
            Err(e) => {
                warnings.push(format!("{} track unreadable: {e}", t.id));
                dropped.push(t.id.clone());
            }
        }
    }
    let duration = duration
        .filter(|d| *d > 0)
        .ok_or_else(|| ScError::msg(format!("the main track {main_id} has no length")))?;
    drop_tracks(&mut p, &dropped);
    if let Some(s) = p.recording.screen.segments.first_mut() {
        s.start_rec_ns = 0;
        s.end_rec_ns = Some(duration);
        s.start_reason = StartReason::RecordStart;
        s.end_reason = Some(EndReason::RecordStop);
    }
    p.recording.start_host_ns = result.t0_host_ns;
    p.recording.stop_host_ns = Some(result.t0_host_ns + duration);
    p.recording.pauses = Vec::new();
    p.edl = edl_of_clips(duration, &result.clips)?;
    p.state = ProjectState::Finalized;
    p.save(dir)
        .map_err(|e| core_err("write the final project.json", e))?;
    summary(&p, dir, warnings)
}

/// G.1 `finish`: probes the files and finalizes. Returns
/// `{"id","dir","duration_ns","warnings":[...]}`. On an error the project stays in state
/// `recording` for the recovery scan.
pub fn finish(dir: &Path, result_json: &str, decoder: &dyn Decoder) -> ScResult<String> {
    let result: FinishResult = serde_json::from_str(result_json)?;
    let _lock = take_lock(dir)?;
    finalize(dir, &result, decoder)
}

/// G.1 `discard`: deletes a take the user threw away. A folder that is already gone is fine.
pub fn discard(dir: &Path) -> ScResult<()> {
    let ours = release(dir);
    if !dir.exists() {
        return Ok(());
    }
    let named = dir
        .file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|n| n.ends_with(folder::PROJECT_SUFFIX));
    if !named || !dir.join(ProjectV1::FILE_NAME).is_file() {
        return Err(ScError::msg(format!(
            "{} is not a project folder; nothing deleted",
            dir.display()
        )));
    }
    let _lock = match ours {
        Some(l) => l,
        None => ProjectLock::acquire(dir).map_err(|e| core_err("lock the project", e))?,
    };
    fs::remove_dir_all(dir).map_err(|e| core_err("delete the take", e))
}

/// The id a new track of `kind` gets: `camera`; `mic`, then `mic-2`, `mic-3`, ….
fn added_id(p: &ProjectV1, kind: PhoneTrackKind) -> String {
    let base = kind.fixed_id();
    let taken = |id: &str| p.recording.tracks.iter().any(|t| t.id == id);
    if !taken(base) {
        return base.to_string();
    }
    (2u32..)
        .map(|n| format!("{base}-{n}"))
        .find(|id| !taken(id))
        .unwrap_or_else(|| base.to_string())
}

fn nominal_fps(probe: &TrackProbe, first_file_ns: i64) -> u32 {
    let len = probe.duration_ns.map_or(0, |e| e - first_file_ns);
    if len <= 0 || probe.samples < 2 {
        return 30;
    }
    let fps = (probe.samples as f64 * 1e9 / len as f64).round();
    if fps.is_finite() && fps >= 1.0 {
        fps.min(240.0) as u32
    } else {
        30
    }
}

fn append_tracks(dir: &Path, spec: &AddTracksSpec, decoder: &dyn Decoder) -> ScResult<String> {
    let mut p = ProjectV1::load(dir).map_err(|e| core_err("read project.json", e))?;
    if !matches!(p.state, ProjectState::Finalized | ProjectState::Recovered) {
        return Err(ScError::msg(format!(
            "add tracks: the project is {:?}, not finalized or recovered",
            p.state
        )));
    }
    if p.recording.screen.segments.len() != 1 {
        return Err(ScError::msg(format!(
            "add tracks: the project has {} segments, not one",
            p.recording.screen.segments.len()
        )));
    }
    if p.recording
        .tracks
        .iter()
        .any(|t| t.kind == TrackKind::Camera || t.id == CAMERA_TRACK_ID)
    {
        return Err(ScError::msg("add tracks: the project already has a camera"));
    }
    if spec.tracks.is_empty() {
        return Err(ScError::msg("add tracks: no tracks"));
    }
    for (i, t) in spec.tracks.iter().enumerate() {
        if !matches!(t.kind, PhoneTrackKind::Camera | PhoneTrackKind::Mic) {
            return Err(ScError::msg(format!(
                "add tracks: a {:?} track cannot be added",
                t.kind
            )));
        }
        if let Some(m) = stray_media(t.kind, t.video.is_some(), t.audio.is_some()) {
            return Err(ScError::msg(format!(
                "add tracks: the {:?} track {m}",
                t.kind
            )));
        }
        if spec.tracks[..i].iter().any(|u| u.kind == t.kind) {
            return Err(ScError::msg(format!("add tracks: two {:?} tracks", t.kind)));
        }
    }
    let mut warnings = Vec::new();
    let mut new_tracks: Vec<(Track, PathBuf, PathBuf)> = Vec::new();
    for t in &spec.tracks {
        let src = PathBuf::from(&t.file);
        let video = t.kind.is_video();
        let audio = t.audio.map(|a| (a.sample_rate, a.channels));
        let probed = match probe_track(decoder, &src, video, audio.or(Some((48_000, 1)))) {
            Ok(pr) => pr,
            Err(e) => {
                warnings.push(format!("{} track unreadable: {e}", t.kind.fixed_id()));
                continue;
            }
        };
        let id = added_id(&p, t.kind);
        let ext = src
            .extension()
            .and_then(|e| e.to_str())
            .map_or_else(|| "mov".to_string(), str::to_ascii_lowercase);
        let rel = format!("tracks/{id}.{ext}");
        let dest = dir.join(&rel);
        if dest.exists() {
            return Err(ScError::msg(format!(
                "add tracks: {} already exists",
                dest.display()
            )));
        }
        let vspec = t.video.or_else(|| {
            probed.probe.size.map(|s| VideoSpec {
                width: s.w,
                height: s.h,
                fps: nominal_fps(&probed.probe, t.first_sample_rec_ns),
            })
        });
        let aspec = t.audio.or(Some(AudioSpec {
            sample_rate: 48_000,
            channels: 1,
        }));
        let mut track = phone_track(&id, t.kind, rel, vspec, aspec);
        if video && let Some(d) = &spec.device {
            track.device = Some(device_info(d));
        }
        track.extra.insert(
            "ios".into(),
            json!({"origin": "add_tracks", "t0_host_ns": spec.t0_host_ns}),
        );
        let r = TrackResult {
            first_sample_rec_ns: t.first_sample_rec_ns,
            frames: t.frames,
            dropped: t.dropped,
        };
        apply_probe(&mut track, &r, &probed);
        new_tracks.push((track, src, dest));
    }
    if new_tracks.is_empty() {
        return Err(ScError::msg(format!(
            "add tracks: no readable track ({})",
            warnings.join("; ")
        )));
    }
    let tracks_dir = dir.join("tracks");
    fs::create_dir_all(&tracks_dir).map_err(|e| core_err("create tracks/", e))?;
    let mut moved: Vec<(PathBuf, PathBuf)> = Vec::new();
    let undo = |moved: &[(PathBuf, PathBuf)]| {
        for (src, dest) in moved.iter().rev() {
            let _ = sc_core::fsio::move_file(dest, src);
        }
    };
    for (_, src, dest) in &new_tracks {
        if let Err(e) = sc_core::fsio::move_file(src, dest) {
            undo(&moved);
            return Err(core_err(&format!("move {}", src.display()), e));
        }
        moved.push((src.clone(), dest.clone()));
    }
    for (track, _, _) in new_tracks {
        if track.kind == TrackKind::Camera {
            let mut overlay = camera_overlay(&track.id, spec.mirror);
            if let Some(pl) = spec.placement {
                let canvas = sc_export::plan::reference(&p).0;
                place(&mut overlay.keyframes[0], pl, canvas);
            }
            p.camera_layout.overlays.push(overlay);
        } else {
            p.audio_mix.insert(track.id.clone(), mix_entry());
        }
        p.recording.tracks.push(track);
    }
    if let Err(e) = p.save(dir) {
        undo(&moved);
        return Err(core_err("write project.json", e));
    }
    summary(&p, dir, warnings)
}

/// G.1 `add_tracks` ("add yourself afterward"). Returns the same summary as `finish`.
/// Preconditions: state `finalized` or `recovered`, exactly one segment, no camera track, the
/// project not locked by a recording. The caller (the engine) checks that no editor session is
/// open on `dir`.
pub fn add_tracks(dir: &Path, spec_json: &str, decoder: &dyn Decoder) -> ScResult<String> {
    let spec: AddTracksSpec = serde_json::from_str(spec_json)?;
    let _lock = ProjectLock::acquire(dir).map_err(|e| core_err("lock the project", e))?;
    append_tracks(dir, &spec, decoder)
}

/// A camera take recorded in the editor (desktop ADR-080, iOS ADR-065): the camera file and the
/// microphone recorded with it, in the take's own time (file time 0 is the moment the timeline
/// started playing at `at_tl_ns`), and where it stopped.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TakeSpec {
    pub camera: AddTrack,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mic: Option<AddTrack>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<DeviceSpec>,
    /// Take time at which the timeline started being heard (usually 0).
    pub t0_rec_ns: i64,
    /// Take time at which it stopped.
    pub end_rec_ns: i64,
    /// Timeline time the take was recorded from (the playhead).
    pub at_tl_ns: i64,
}

/// `add_voice`: a voice-over recorded in the editor (desktop ADR-106). Its file's time 0 is the
/// moment the timeline started playing at `at_tl_ns`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VoiceSpec {
    pub mic: AddTrack,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<DeviceSpec>,
    pub at_tl_ns: i64,
}

pub fn new_voice(
    spec: &VoiceSpec,
    decoder: &dyn Decoder,
) -> ScResult<(sc_core::sounds::VoiceFile, PathBuf)> {
    if spec.mic.kind != PhoneTrackKind::Mic {
        return Err(ScError::msg("a voice-over must be a microphone track"));
    }
    let from = PathBuf::from(&spec.mic.file);
    let (sample_rate, channels) = spec
        .mic
        .audio
        .map_or((48_000, 1), |a| (a.sample_rate, a.channels));
    let probed = probe_track(decoder, &from, false, Some((sample_rate, channels)))
        .map_err(|e| ScError::msg(format!("the voice-over is unreadable: {e}")))?;
    let file = from
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default()
        .to_string();
    Ok((
        sc_core::sounds::VoiceFile {
            file,
            first_host_ns: 0,
            sample_rate,
            channels,
            duration_ns: probed.probe.duration_ns,
            device: spec.device.as_ref().map(device_info),
        },
        from,
    ))
}

/// The engine's `NewTake` for `spec`: each file probed like `add_tracks`'s (offset, length,
/// health); an unreadable microphone is left out with a warning, an unreadable camera refuses.
pub fn new_take(
    spec: &TakeSpec,
    decoder: &dyn Decoder,
) -> ScResult<(sc_core::takes::NewTake, Vec<String>)> {
    let build = |t: &AddTrack, id: &str| -> Result<(Track, PathBuf), String> {
        let src = PathBuf::from(&t.file);
        let video = t.kind.is_video();
        let audio = t.audio.map(|a| (a.sample_rate, a.channels));
        let probed = probe_track(decoder, &src, video, audio.or(Some((48_000, 1))))?;
        let vspec = t.video.or_else(|| {
            probed.probe.size.map(|s| VideoSpec {
                width: s.w,
                height: s.h,
                fps: nominal_fps(&probed.probe, t.first_sample_rec_ns),
            })
        });
        let aspec = t.audio.or(Some(AudioSpec {
            sample_rate: 48_000,
            channels: 1,
        }));
        let ext = src
            .extension()
            .and_then(|e| e.to_str())
            .map_or_else(|| "mov".to_string(), str::to_ascii_lowercase);
        let mut track = phone_track(id, t.kind, format!("tracks/{id}.{ext}"), vspec, aspec);
        if video && let Some(d) = &spec.device {
            track.device = Some(device_info(d));
        }
        let r = TrackResult {
            first_sample_rec_ns: t.first_sample_rec_ns,
            frames: t.frames,
            dropped: t.dropped,
        };
        apply_probe(&mut track, &r, &probed);
        Ok((track, src))
    };
    if spec.camera.kind != PhoneTrackKind::Camera {
        return Err(ScError::msg("a take's picture must be a camera track"));
    }
    let (camera, camera_from) = build(&spec.camera, CAMERA_TRACK_ID)
        .map_err(|e| ScError::msg(format!("the camera is unreadable: {e}")))?;
    let mut warnings = Vec::new();
    let mic = match &spec.mic {
        Some(m) if m.kind == PhoneTrackKind::Mic => match build(m, MIC_TRACK_ID) {
            Ok(x) => Some(x),
            Err(e) => {
                warnings.push(format!("mic track unreadable: {e}"));
                None
            }
        },
        Some(_) => return Err(ScError::msg("a take's sound must be a microphone track")),
        None => None,
    };
    Ok((
        sc_core::takes::NewTake {
            camera,
            camera_from,
            mic,
            t0_rec_ns: spec.t0_rec_ns.max(0),
            end_rec_ns: spec.end_rec_ns,
        },
        warnings,
    ))
}
