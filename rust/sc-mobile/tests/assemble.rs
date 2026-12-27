//! docs/PLAN.md M2.1: `assemble` on `.sctrk` tracks (SyntheticPlatform) and on real `.mov`
//! tracks written by `sc_av_apple::writers()`, the sync test and the recovery test.

mod assemble_common;

use std::path::Path;
use std::sync::Arc;

use assemble_common::*;
use sc_core::project::{
    EndReason, ProjectState, ProjectV1, SourceDescriptor, StartReason, TrackKind, Via,
};
use sc_geometry::SizePx;
use sc_platform::synthetic::{Scenario, SyntheticPlatform, read_code, source_hash};
use sc_platform::{Decoder, FrameBuffer, Platform, WriterFactory};
use sc_player::audio::TimelineAudio;
use sc_player::video::TimelineVideo;
use sc_record::recovery::{Outcome, scan};
use serde_json::Value;

const SCREEN: (u32, u32, u32) = (320, 180, 30);
const SECOND: i64 = 1_000_000_000;

fn synthetic() -> (Arc<dyn WriterFactory>, Arc<dyn Decoder>) {
    let p = SyntheticPlatform::new(Scenario::new());
    (p.writers(), p.decoder())
}

fn apple() -> (Arc<dyn WriterFactory>, Arc<dyn Decoder>) {
    (sc_av_apple::writers(), sc_av_apple::decoder())
}

fn size(s: (u32, u32, u32)) -> SizePx {
    SizePx { w: s.0, h: s.1 }
}

fn load(dir: &Path) -> ProjectV1 {
    ProjectV1::load(dir).expect("ProjectV1::load")
}

fn track<'a>(p: &'a ProjectV1, id: &str) -> &'a sc_core::project::Track {
    p.recording
        .tracks
        .iter()
        .find(|t| t.id == id)
        .unwrap_or_else(|| panic!("track {id}"))
}

fn code_of(f: &FrameBuffer) -> Option<u32> {
    let mut code = None;
    f.0.with_nv12(&mut |v| code = read_code(&v)).expect("nv12");
    code.map(|c| c.index)
}

#[test]
fn begin_declares_every_track_in_state_recording() {
    let tmp = TempDir::new("begin");
    let b = begin(
        tmp.path(),
        &spec("two_cameras", SCREEN, Some((1280, 720, 30)), true, false),
    );
    assert!(b.dir.join("tracks").is_dir());
    assert!(b.dir.join(".lock").is_file(), "begin holds the lock");
    let p = load(&b.dir);
    assert_eq!(p.state, ProjectState::Recording);
    assert_eq!(p.title, "Recording");
    assert_eq!(p.recording.clock, sc_core::ClockKind::MachHost);
    assert_eq!(p.recording.screen.fps_requested, 30);
    assert_eq!(
        p.recording.screen.resolution,
        sc_core::project::Resolution::Native
    );
    assert!(!p.recording.screen.cursor && !p.recording.screen.click_highlight);
    assert_eq!(
        p.recording.system_audio,
        sc_core::project::SystemAudioMode::Off
    );
    let seg = &p.recording.screen.segments[0];
    assert_eq!(p.recording.screen.segments.len(), 1);
    assert_eq!(
        (seg.id.as_str(), seg.track_id.as_str()),
        ("s0", "screen-000")
    );
    assert_eq!((seg.start_rec_ns, seg.end_rec_ns), (0, None));
    assert_eq!(seg.start_reason, StartReason::RecordStart);
    assert_eq!(seg.via, Via::OwnChooser);
    assert_eq!(
        seg.source,
        SourceDescriptor::Camera {
            device_id: "back-cam-uid".into(),
            device_name: Some("Back Camera".into())
        }
    );
    assert_eq!(seg.frame_px, size(SCREEN));
    let ids: Vec<&str> = p.recording.tracks.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(ids, ["screen-000", "camera", "mic"]);
    for t in &p.recording.tracks {
        assert_eq!(t.container, "mov_fragmented");
        assert_eq!(t.fragment_interval_s, 1.0);
        assert_eq!(t.file, format!("tracks/{}.mov", t.id));
        assert_eq!(b.file(&t.id), b.dir.join(&t.file));
        if let Some(v) = &t.video {
            assert_eq!(t.codec, "hevc");
            assert!(v.vfr);
            assert_eq!(v.keyframe_interval_s, 1.0);
            assert_eq!(
                (
                    v.color.primaries.as_str(),
                    v.color.transfer.as_str(),
                    v.color.matrix.as_str(),
                    v.color.range.as_str()
                ),
                ("bt709", "bt709", "bt709", "limited")
            );
        } else {
            assert_eq!(t.codec, "aac");
            assert!(t.audio.is_some());
        }
    }
    assert_eq!(
        track(&p, "camera")
            .device
            .as_ref()
            .map(|d| d.unique_id.as_str()),
        Some("front-cam-uid")
    );
    assert_eq!(
        track(&p, "screen-000")
            .device
            .as_ref()
            .map(|d| d.name.as_str()),
        Some("Back Camera")
    );
    let o = &p.camera_layout.overlays;
    assert_eq!(o.len(), 1);
    assert_eq!(
        (o[0].id.as_str(), o[0].track_id.as_str()),
        ("cam0", "camera")
    );
    assert_eq!(o[0].keyframes.len(), 1);
    assert!(o[0].keyframes[0].mirror);
    assert_eq!(p.audio_mix.keys().collect::<Vec<_>>(), ["mic"]);
    assert_eq!(p.audio_mix["mic"].gain_db, 0.0);
    assert_eq!(p.output.canvas.ratio, sc_geometry::Ratio::new(16, 9));
    sc_mobile::assemble::discard(&b.dir).expect("discard");
}

#[test]
fn begin_fills_the_import_rows() {
    let tmp = TempDir::new("begin-import");
    for (case, kind) in [
        ("import_screen_recording", "screen_recording"),
        ("import_video", "video"),
    ] {
        let b = begin(tmp.path(), &spec(case, (886, 1920, 60), None, false, true));
        let p = load(&b.dir);
        let seg = &p.recording.screen.segments[0];
        assert_eq!(seg.via, Via::SystemPicker);
        match case {
            "import_screen_recording" => assert_eq!(
                seg.source,
                SourceDescriptor::Display {
                    display_id: "ios:screen-recording".into(),
                    display_name: Some("iPhone screen recording".into()),
                    scale: 1.0,
                    frame_pt: None
                }
            ),
            _ => assert_eq!(
                seg.source,
                SourceDescriptor::Camera {
                    device_id: "ios:import".into(),
                    device_name: Some("Imported video".into())
                }
            ),
        }
        assert_eq!(
            p.recording.extra["ios"],
            serde_json::json!({"origin": "import", "kind": kind})
        );
        assert!(p.camera_layout.overlays.is_empty());
        assert_eq!(p.audio_mix.keys().collect::<Vec<_>>(), ["device_audio"]);
        assert_eq!(track(&p, "device_audio").kind, TrackKind::DeviceAudio);
        assert!(track(&p, "screen-000").device.is_none());
        assert_eq!(p.output.canvas.ratio, sc_geometry::Ratio::new(886, 1920));
        sc_mobile::assemble::discard(&b.dir).expect("discard");
    }
}

#[test]
fn begin_rejects_specs_outside_the_table() {
    let tmp = TempDir::new("begin-bad");
    let bad = [
        spec("two_cameras", SCREEN, None, true, false),
        spec("one_camera", SCREEN, Some(SCREEN), true, false),
        spec("import_video", SCREEN, Some(SCREEN), false, false),
        spec("import_video", SCREEN, None, true, false),
        spec("one_camera", SCREEN, None, true, true),
        r#"{"case":"one_camera","tracks":[{"id":"main","kind":"screen","video":{"width":2,"height":2,"fps":30}}],"device":{"id":"a","name":"b"}}"#.into(),
        r#"{"case":"one_camera","tracks":[{"id":"screen-000","kind":"screen","video":{"width":2,"height":2,"fps":30}}]}"#.into(),
        r#"{"case":"one_camera","tracks":[{"id":"mic","kind":"mic","audio":{"sample_rate":48000,"channels":1}}],"device":{"id":"a","name":"b"}}"#.into(),
        r#"{"case":"one_camera","tracks":[{"id":"screen-000","kind":"screen"}],"device":{"id":"a","name":"b"}}"#.into(),
        r#"{"case":"three_cameras","tracks":[]}"#.into(),
        r#"{"case":"one_camera","tracks":[{"id":"screen-000","kind":"screen","video":{"width":2,"height":2,"fps":30},"audio":{"sample_rate":48000,"channels":2}}],"device":{"id":"a","name":"b"}}"#.into(),
        r#"{"case":"one_camera","tracks":[{"id":"screen-000","kind":"screen","video":{"width":2,"height":2,"fps":30}},{"id":"mic","kind":"mic","audio":{"sample_rate":48000,"channels":1},"video":{"width":2,"height":2,"fps":30}}],"device":{"id":"a","name":"b"}}"#.into(),
    ];
    for s in &bad {
        assert!(
            sc_mobile::assemble::begin(tmp.path(), s, "0").is_err(),
            "accepted {s}"
        );
    }
    let left = std::fs::read_dir(tmp.path()).expect("read").count();
    assert_eq!(left, 0, "a rejected spec leaves no folder");
}

fn screen_spec(region: Option<Value>, camera: bool) -> String {
    let mut v: Value = serde_json::from_str(&spec(
        "screen",
        (886, 1920, 60),
        camera.then_some((1280, 720, 30)),
        true,
        true,
    ))
    .expect("spec");
    let mut screen = serde_json::json!({"display_name": "iPhone screen", "scale": 3.0,
        "frame_pt": {"x": 0.0, "y": 0.0, "w": 393.0, "h": 852.0}});
    if let Some(r) = region {
        screen["region_pt"] = r;
    }
    v["screen"] = screen;
    v.as_object_mut().expect("object").remove("device");
    v.to_string()
}

#[test]
fn begin_fills_the_screen_row() {
    let tmp = TempDir::new("begin-screen");
    let b = begin(tmp.path(), &screen_spec(None, false));
    let p = load(&b.dir);
    let seg = &p.recording.screen.segments[0];
    assert_eq!(seg.via, Via::SystemPicker);
    assert_eq!(
        seg.source,
        SourceDescriptor::Display {
            display_id: "ios:screen".into(),
            display_name: Some("iPhone screen".into()),
            scale: 3.0,
            frame_pt: Some(sc_geometry::RectPt {
                x: 0.0,
                y: 0.0,
                w: 393.0,
                h: 852.0
            }),
        }
    );
    assert_eq!(
        p.recording.extra["ios"],
        serde_json::json!({"origin": "broadcast"})
    );
    let mut mix: Vec<&String> = p.audio_mix.keys().collect();
    mix.sort();
    assert_eq!(mix, ["device_audio", "mic"]);
    assert!(track(&p, "screen-000").device.is_none());
    assert!(p.camera_layout.overlays.is_empty());
    sc_mobile::assemble::discard(&b.dir).expect("discard");

    let mut v: Value = serde_json::from_str(&screen_spec(None, false)).expect("spec");
    v["screen"]["capture"] = serde_json::json!({"orientation": 6,
        "natural_px": {"w": 2388, "h": 1668},
        "orientation_changes": [{"rec_ns": 1_500_000_000, "orientation": 1}]});
    let b = begin(tmp.path(), &v.to_string());
    let p = load(&b.dir);
    assert_eq!(
        p.recording.extra["ios"],
        serde_json::json!({"origin": "broadcast", "orientation": 6,
            "natural_px": {"w": 2388, "h": 1668},
            "orientation_changes": [{"rec_ns": 1_500_000_000, "orientation": 1}]})
    );
    sc_mobile::assemble::discard(&b.dir).expect("discard");

    let region = serde_json::json!({"x": 20.0, "y": 100.0, "w": 300.0, "h": 400.0});
    let b = begin(tmp.path(), &screen_spec(Some(region), true));
    let p = load(&b.dir);
    assert_eq!(
        p.recording.screen.segments[0].source,
        SourceDescriptor::Region {
            display_id: "ios:screen".into(),
            scale: 3.0,
            region_pt: sc_geometry::RectPt {
                x: 20.0,
                y: 100.0,
                w: 300.0,
                h: 400.0
            },
            method: sc_core::project::RegionMethod::Crop,
        }
    );
    assert_eq!(p.camera_layout.overlays.len(), 1, "live camera bubble");
    assert_eq!(
        track(&p, "camera")
            .device
            .as_ref()
            .map(|d| d.unique_id.as_str()),
        Some("front-cam-uid")
    );
    sc_mobile::assemble::discard(&b.dir).expect("discard");
}

#[test]
fn begin_rejects_bad_screen_specs() {
    let tmp = TempDir::new("begin-screen-bad");
    let mut no_screen: Value = serde_json::from_str(&screen_spec(None, false)).expect("spec");
    no_screen.as_object_mut().expect("object").remove("screen");
    let mut on_camera: Value =
        serde_json::from_str(&spec("one_camera", SCREEN, None, true, false)).expect("spec");
    on_camera["screen"] =
        serde_json::from_str::<Value>(&screen_spec(None, false)).expect("spec")["screen"].clone();
    let outside = screen_spec(
        Some(serde_json::json!({"x": 300.0, "y": 0.0, "w": 200.0, "h": 100.0})),
        false,
    );
    let empty = screen_spec(
        Some(serde_json::json!({"x": 0.0, "y": 0.0, "w": 0.0, "h": 100.0})),
        false,
    );
    let mut zero_scale: Value = serde_json::from_str(&screen_spec(None, false)).expect("spec");
    zero_scale["screen"]["scale"] = serde_json::json!(0.0);
    for s in [
        no_screen.to_string(),
        on_camera.to_string(),
        outside,
        empty,
        zero_scale.to_string(),
    ] {
        assert!(
            sc_mobile::assemble::begin(tmp.path(), &s, "0").is_err(),
            "accepted {s}"
        );
    }
    assert_eq!(std::fs::read_dir(tmp.path()).expect("read").count(), 0);
}

/// Swift may hand back `dir` spelled differently from the reply (`/var/…` against
/// `/private/var/…` on iOS); `finish` and `discard` still find the lock `begin` holds.
#[cfg(unix)]
#[test]
fn finish_and_discard_accept_another_spelling_of_dir() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("spelling");
    let real = tmp.path().join("real");
    std::fs::create_dir_all(&real).expect("real");
    let link = tmp.path().join("link");
    std::os::unix::fs::symlink(&real, &link).expect("symlink");
    let other = |dir: &Path| real.join(dir.file_name().expect("name"));

    let b = begin(&link, &spec("one_camera", SCREEN, None, false, false));
    assert!(b.dir.starts_with(&link), "{}", b.dir.display());
    write_video(
        w.as_ref(),
        &b.file("screen-000"),
        size(SCREEN),
        30,
        1,
        30,
        0,
    );
    sc_mobile::assemble::finish(
        &other(&b.dir),
        &result(1, &[("screen-000", 0, 30)]),
        d.as_ref(),
    )
    .expect("finish through the other spelling");
    assert_eq!(load(&b.dir).state, ProjectState::Finalized);
    assert!(!b.dir.join(".lock").exists(), "lock released");

    let b = begin(&real, &spec("one_camera", SCREEN, None, false, false));
    let via_link = link.join(b.dir.file_name().expect("name"));
    sc_mobile::assemble::discard(&via_link).expect("discard through the other spelling");
    assert!(!b.dir.exists());
}

#[test]
fn titles_name_the_folder() {
    let tmp = TempDir::new("title");
    let s = spec("one_camera", SCREEN, None, false, false)
        .replace(r#""title":null"#, r#""title":"  Beach: day 1  ""#);
    let b = begin(tmp.path(), &s);
    let name = b.dir.file_name().and_then(|n| n.to_str()).expect("name");
    assert!(name.ends_with(" Beach- day 1.sc"), "{name}");
    assert_eq!(load(&b.dir).title, "Beach: day 1");
    sc_mobile::assemble::discard(&b.dir).expect("discard");
}

/// Two cameras and a microphone written as G.3 says (file time is recording time, every writer
/// starts at zero): the main video from 0, the camera from `cam_rec`, the microphone from
/// `mic_rec` with clicks at `clicks`.
struct Take {
    main_frames: u32,
    cam_rec: i64,
    cam_frames: u32,
    mic_rec: i64,
    mic_end: i64,
    clicks: Vec<(i64, f32)>,
}

impl Take {
    fn standard() -> Take {
        Take {
            main_frames: 60,
            cam_rec: 500_000_000,
            cam_frames: 45,
            mic_rec: 300_000_000,
            mic_end: 2 * SECOND,
            clicks: vec![(SECOND, 0.9)],
        }
    }

    fn write(&self, b: &Begun, writers: &dyn WriterFactory) {
        write_video(
            writers,
            &b.file("screen-000"),
            size(SCREEN),
            30,
            source_hash("screen"),
            self.main_frames,
            0,
        );
        write_video(
            writers,
            &b.file("camera"),
            size(SCREEN),
            30,
            source_hash("camera"),
            self.cam_frames,
            self.cam_rec,
        );
        let frames = ((self.mic_end - self.mic_rec) as f64 * f64::from(RATE) / 1e9) as u64;
        let samples = click_samples(frames, 1, self.mic_rec, &self.clicks);
        write_audio(writers, &b.file("mic"), 1, &samples, self.mic_rec);
    }

    fn result(&self) -> String {
        result(
            7_000_000_000,
            &[
                ("screen-000", 0, u64::from(self.main_frames)),
                ("camera", self.cam_rec, u64::from(self.cam_frames)),
                ("mic", self.mic_rec, 0),
            ],
        )
    }
}

/// `mic_offset`: where the decoder's audio reader starts (`.sctrk`: the first sample;
/// AVFoundation: the session start, 0).
fn finish_two_cameras(
    writers: &dyn WriterFactory,
    decoder: &dyn Decoder,
    name: &str,
    mic_offset: i64,
) {
    let tmp = TempDir::new(name);
    let b = begin(
        tmp.path(),
        &spec("two_cameras", SCREEN, Some(SCREEN), true, false),
    );
    let take = Take::standard();
    take.write(&b, writers);
    let reply = sc_mobile::assemble::finish(&b.dir, &take.result(), decoder).expect("finish");
    let v: Value = serde_json::from_str(&reply).expect("summary");
    assert_eq!(v["dir"].as_str(), Some(b.dir.to_string_lossy().as_ref()));
    assert_eq!(v["warnings"], serde_json::json!([]));
    let p = load(&b.dir);
    assert_eq!(v["id"].as_str(), Some(p.id.as_str()));
    assert_eq!(p.state, ProjectState::Finalized);
    assert!(!b.dir.join(".lock").exists(), "finish releases the lock");
    let main = track(&p, "screen-000");
    let duration = v["duration_ns"].as_i64().expect("duration");
    assert!(
        (duration - 2 * SECOND).abs() <= frame_ns(30),
        "duration {duration}"
    );
    let seg = &p.recording.screen.segments[0];
    assert_eq!(seg.start_rec_ns, 0);
    assert_eq!(seg.end_rec_ns, Some(duration));
    assert_eq!(seg.end_reason, Some(EndReason::RecordStop));
    assert_eq!(p.recording.start_host_ns, 7_000_000_000);
    assert_eq!(p.recording.stop_host_ns, Some(7_000_000_000 + duration));
    assert!(p.recording.pauses.is_empty());
    assert_eq!(p.edl, sc_core::edit::edl_between_pauses(duration, &[]));
    assert_eq!(main.first_sample_offset_ns, 0);
    assert_eq!(main.health.frames, 60);
    let cam = track(&p, "camera");
    assert_eq!(
        cam.first_sample_offset_ns, 0,
        "video readers report file time"
    );
    assert_eq!(cam.health.frames, 45);
    let mic = track(&p, "mic");
    assert_eq!(
        mic.first_sample_offset_ns, mic_offset,
        "audio: the reader's origin"
    );
    for t in [cam, mic] {
        let end = t.first_sample_offset_ns + t.duration_ns.expect("length");
        assert!(
            (end - 2 * SECOND).abs() <= frame_ns(30),
            "{} ends at {end}",
            t.id
        );
    }
    assert_eq!(p.camera_layout.overlays.len(), 1);
}

#[test]
fn finish_finalizes_sctrk_tracks() {
    let (w, d) = synthetic();
    finish_two_cameras(w.as_ref(), d.as_ref(), "finish-sctrk", 300_000_000);
}

#[test]
fn finish_finalizes_mov_tracks() {
    let (w, d) = apple();
    finish_two_cameras(w.as_ref(), d.as_ref(), "finish-mov", 0);
}

#[test]
fn a_take_recorded_in_clips_keeps_the_chosen_ones_at_their_speeds() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("clips");
    let finish = |name: &str, clips: serde_json::Value| {
        let dir = tmp.path().join(name);
        std::fs::create_dir_all(&dir).expect("folder");
        let b = begin(
            &dir,
            &spec("two_cameras", SCREEN, Some(SCREEN), true, false),
        );
        let take = Take::standard();
        take.write(&b, w.as_ref());
        let mut r: Value = serde_json::from_str(&take.result()).expect("result");
        r["clips"] = clips;
        let reply = sc_mobile::assemble::finish(&b.dir, &r.to_string(), d.as_ref());
        (reply, b)
    };
    let clip = |a: i64, b: i64, num: u32, den: u32| {
        serde_json::json!({"start_rec_ns": a, "end_rec_ns": b,
                           "speed": {"num": num, "den": den}})
    };

    let (reply, b) = finish(
        "several",
        serde_json::json!([
            clip(0, 500_000_000, 1, 1),
            clip(1_000_000_000, 1_200_000_000, 1, 2),
            clip(1_200_000_000, 1_205_000_000, 1, 1),
            clip(1_300_000_000, 9 * SECOND, 3, 1),
        ]),
    );
    reply.expect("finish");
    let p = load(&b.dir);
    let duration = p.duration_ns().expect("length");
    let got: Vec<_> = p
        .edl
        .clips
        .iter()
        .map(|c| {
            (
                c.id.as_str(),
                c.src_in_rec_ns,
                c.src_out_rec_ns,
                c.speed.num,
                c.speed.den,
            )
        })
        .collect();
    assert_eq!(
        got,
        [
            ("c0", 0, 500_000_000, 1, 1),
            ("c1", 1_000_000_000, 1_200_000_000, 1, 2),
            ("c2", 1_300_000_000, duration, 3, 1),
        ],
        "the last clip ends with the file, and one of 5 ms is left out"
    );
    assert!(
        p.recording.pauses.is_empty(),
        "the files hold every clip, so nothing is a pause"
    );

    let (reply, b) = finish("none", serde_json::json!([clip(5, 9, 1, 1)]));
    reply.expect("finish");
    let p = load(&b.dir);
    let whole = p.duration_ns().expect("length");
    assert_eq!(p.edl, sc_core::edit::edl_between_pauses(whole, &[]));

    let (reply, b) = finish("still", serde_json::json!([clip(0, SECOND, 0, 1)]));
    assert!(reply.is_err(), "a clip that never moves");
    assert_eq!(
        load(&b.dir).state,
        ProjectState::Recording,
        "the take is left for the recovery scan"
    );
}

#[test]
fn an_unreadable_optional_track_is_dropped_with_a_warning() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("drop");
    let b = begin(
        tmp.path(),
        &spec("two_cameras", SCREEN, Some(SCREEN), true, false),
    );
    let take = Take::standard();
    take.write(&b, w.as_ref());
    std::fs::write(b.file("camera"), b"").expect("truncate camera");
    std::fs::remove_file(b.file("mic")).expect("remove mic");
    let reply = sc_mobile::assemble::finish(&b.dir, &take.result(), d.as_ref()).expect("finish");
    let v: Value = serde_json::from_str(&reply).expect("summary");
    let warnings: Vec<&str> = v["warnings"]
        .as_array()
        .expect("warnings")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    assert_eq!(warnings.len(), 2, "{warnings:?}");
    assert!(warnings[0].starts_with("camera track unreadable: "));
    assert!(warnings[1].starts_with("mic track unreadable: "));
    let p = load(&b.dir);
    assert_eq!(p.state, ProjectState::Finalized);
    assert_eq!(p.recording.tracks.len(), 1);
    assert!(p.camera_layout.overlays.is_empty());
    assert!(p.audio_mix.is_empty());
}

#[test]
fn a_track_missing_from_the_result_is_dropped() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("missing");
    let b = begin(tmp.path(), &spec("one_camera", SCREEN, None, true, false));
    write_video(
        w.as_ref(),
        &b.file("screen-000"),
        size(SCREEN),
        30,
        1,
        30,
        0,
    );
    let reply =
        sc_mobile::assemble::finish(&b.dir, &result(1, &[("screen-000", 0, 30)]), d.as_ref())
            .expect("finish");
    assert!(reply.contains("mic track unreadable: missing from the recording result"));
    let p = load(&b.dir);
    assert_eq!(p.recording.tracks.len(), 1);
    assert!(p.audio_mix.is_empty());
}

#[test]
fn an_unreadable_main_track_leaves_the_take_recording() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("main-bad");
    let b = begin(tmp.path(), &spec("one_camera", SCREEN, None, true, false));
    let samples = click_samples(48_000, 1, 0, &[]);
    write_audio(w.as_ref(), &b.file("mic"), 1, &samples, 0);
    let r = result(1, &[("screen-000", 0, 30), ("mic", 0, 48_000)]);
    let e = sc_mobile::assemble::finish(&b.dir, &r, d.as_ref()).expect_err("no main track");
    assert!(e.to_string().contains("main track screen-000"), "{e}");
    assert_eq!(load(&b.dir).state, ProjectState::Recording);
    let reports = scan(tmp.path(), d.as_ref()).expect("scan");
    assert_eq!(reports.len(), 1);
    assert_eq!(reports[0].outcome, Outcome::Damaged);
}

#[test]
fn finish_refuses_a_finalized_project() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("twice");
    let b = begin(tmp.path(), &spec("one_camera", SCREEN, None, false, false));
    write_video(
        w.as_ref(),
        &b.file("screen-000"),
        size(SCREEN),
        30,
        1,
        30,
        0,
    );
    let r = result(1, &[("screen-000", 0, 30)]);
    sc_mobile::assemble::finish(&b.dir, &r, d.as_ref()).expect("finish");
    assert!(sc_mobile::assemble::finish(&b.dir, &r, d.as_ref()).is_err());
    assert_eq!(load(&b.dir).state, ProjectState::Finalized);
}

#[test]
fn discard_deletes_the_take_and_nothing_else() {
    let tmp = TempDir::new("discard");
    let b = begin(tmp.path(), &spec("one_camera", SCREEN, None, true, false));
    sc_mobile::assemble::discard(&b.dir).expect("discard");
    assert!(!b.dir.exists());
    sc_mobile::assemble::discard(&b.dir).expect("discarding twice is fine");
    let other = tmp.path().join("not-a-project");
    std::fs::create_dir_all(&other).expect("mkdir");
    assert!(sc_mobile::assemble::discard(&other).is_err());
    assert!(other.exists());
}

#[test]
fn every_case_loads_after_finish() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("cases");
    let cases = [
        ("two_cameras", true, true, false),
        ("one_camera", false, true, false),
        ("one_camera", false, false, false),
        ("import_screen_recording", false, false, true),
        ("import_screen_recording", false, false, false),
        ("import_video", false, false, true),
        ("screen", true, true, true),
        ("screen", false, false, false),
    ];
    for (case, camera, mic, dev) in cases {
        let mut s: Value =
            serde_json::from_str(&spec(case, SCREEN, camera.then_some(SCREEN), mic, dev))
                .expect("spec");
        if case == "screen" {
            s["screen"] = serde_json::json!({"display_name": "iPad screen", "scale": 2.0,
                "frame_pt": {"x": 0.0, "y": 0.0, "w": 160.0, "h": 90.0}});
        }
        let b = begin(tmp.path(), &s.to_string());
        write_video(
            w.as_ref(),
            &b.file("screen-000"),
            size(SCREEN),
            30,
            1,
            30,
            0,
        );
        let mut r = vec![("screen-000", 0, 30)];
        if camera {
            write_video(w.as_ref(), &b.file("camera"), size(SCREEN), 30, 2, 30, 0);
            r.push(("camera", 0, 30));
        }
        for (id, ch, on) in [("mic", 1u16, mic), ("device_audio", 2, dev)] {
            if on {
                let s = click_samples(48_000, ch, 0, &[]);
                write_audio(w.as_ref(), &b.file(id), ch, &s, 0);
                r.push((id, 0, 48_000));
            }
        }
        sc_mobile::assemble::finish(&b.dir, &result(5, &r), d.as_ref()).expect("finish");
        let p = load(&b.dir);
        assert_eq!(p.state, ProjectState::Finalized, "{case}");
        assert_eq!(p.recording.tracks.len(), r.len(), "{case}");
        let doc = sc_player::timeline_doc(&p);
        assert!((doc.duration() - SECOND).abs() < frame_ns(30), "{case}");
    }
}

/// M2.1 sync test: the main video's frame N and the camera's frame M both show at the click's
/// recording time; through the player the click lands within one frame of them.
fn sync(writers: &dyn WriterFactory, decoder: Arc<dyn Decoder>, name: &str) {
    let tmp = TempDir::new(name);
    let b = begin(
        tmp.path(),
        &spec("two_cameras", SCREEN, Some(SCREEN), true, false),
    );
    let take = Take::standard();
    take.write(&b, writers);
    sc_mobile::assemble::finish(&b.dir, &take.result(), decoder.as_ref()).expect("finish");
    let p = load(&b.dir);

    let doc = sc_player::timeline_doc(&p);
    let mut audio = TimelineAudio::new(
        Arc::new(p.clone()),
        &b.dir,
        decoder.clone(),
        doc.clone(),
        RATE,
    );
    let total = audio.len_frames() as usize;
    let mut mix = vec![0f32; total * 2];
    audio.read(&mut mix).expect("mix");
    let k = first_loud(&mix, 2, 0, 0.3).expect("the click is in the mix");
    let click_tl = (k as i64 * SECOND) / i64::from(RATE);
    let frame = frame_ns(30);
    assert!(
        (click_tl - SECOND).abs() < frame,
        "click heard at {click_tl} ns, recorded at 1 s"
    );

    let mut video = TimelineVideo::open(&p, &b.dir, decoder, doc).expect("open video");
    let c = video.compose(click_tl, size(SCREEN)).expect("compose");
    let main = c.screen.as_ref().map(|s| &s.frame).and_then(code_of);
    let cam = c.camera.as_ref().map(|(f, _)| f).and_then(code_of);
    let main = main.expect("main frame code") as i64;
    let cam = cam.expect("camera frame code") as i64;
    assert!((main - 30).abs() <= 1, "main frame {main} at the click");
    assert!((cam - 15).abs() <= 1, "camera frame {cam} at the click");
}

#[test]
fn sync_sctrk() {
    let (w, d) = synthetic();
    sync(w.as_ref(), d, "sync-sctrk");
}

#[test]
fn sync_mov() {
    let (w, d) = apple();
    sync(w.as_ref(), d, "sync-mov");
}

/// M2.1 recovery test: `begin`, partial track files, the process "dies" (its lock is left with
/// a dead pid), then the launch scan recovers the take and it opens.
fn recovery(writers: &dyn WriterFactory, decoder: Arc<dyn Decoder>, name: &str, mov: bool) {
    let tmp = TempDir::new(name);
    let b = begin(
        tmp.path(),
        &spec("two_cameras", SCREEN, Some(SCREEN), true, false),
    );
    let frames = if mov { 75 } else { 45 };
    let mut screen = writers
        .video(&b.file("screen-000"), &video_spec(320, 180, 30))
        .expect("writer");
    append_video(screen.as_mut(), size(SCREEN), 30, 1, frames, 0);
    let mut cam = writers
        .video(&b.file("camera"), &video_spec(320, 180, 30))
        .expect("writer");
    append_video(cam.as_mut(), size(SCREEN), 30, 2, frames, 0);
    let mut mic = writers
        .audio(&b.file("mic"), &audio_spec(1))
        .expect("writer");
    let n = u64::from(frames) * u64::from(RATE) / 30;
    append_audio(mic.as_mut(), &click_samples(n, 1, 0, &[]), 1, 0);
    std::mem::forget(screen);
    std::mem::forget(cam);
    std::mem::forget(mic);
    if mov {
        std::thread::sleep(std::time::Duration::from_millis(1500));
    }
    std::fs::write(b.dir.join(".lock"), format!("{} crashed\n", dead_pid())).expect("lock");

    let reports = scan(tmp.path(), decoder.as_ref()).expect("scan");
    assert_eq!(reports.len(), 1, "{reports:?}");
    assert_eq!(reports[0].outcome, Outcome::Recovered, "{reports:?}");
    let p = load(&b.dir);
    assert_eq!(p.state, ProjectState::Recovered);
    assert_eq!(p.recording.tracks.len(), 3, "{:?}", reports[0].notes);
    let end = p.recording.screen.segments[0]
        .end_rec_ns
        .expect("segment end");
    assert!(end >= SECOND, "recovered {end} ns");
    let doc = sc_player::timeline_doc(&p);
    assert!(doc.duration() >= SECOND);
    let mut video = TimelineVideo::open(&p, &b.dir, decoder.clone(), doc.clone()).expect("open");
    let c = video.compose(500_000_000, size(SCREEN)).expect("compose");
    let code = c.screen.as_ref().map(|s| &s.frame).and_then(code_of);
    assert_eq!(
        code.map(|i| (i64::from(i) - 15).abs() <= 1),
        Some(true),
        "{code:?}"
    );
    assert!(c.camera.is_some());
    let mut audio = TimelineAudio::new(Arc::new(p.clone()), &b.dir, decoder, doc, RATE);
    let mut buf = vec![0f32; 9600];
    audio.read(&mut buf).expect("audio opens");
}

#[test]
fn recovery_sctrk() {
    let (w, d) = synthetic();
    recovery(w.as_ref(), d, "recovery-sctrk", false);
}

#[test]
fn recovery_mov() {
    let (w, d) = apple();
    recovery(w.as_ref(), d, "recovery-mov", true);
}
