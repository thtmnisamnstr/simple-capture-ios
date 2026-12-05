//! docs/PLAN.md M7.3: `add_tracks` ("add yourself afterward"): its preconditions, the `mic-2`
//! case, and the timeline mixing two microphone tracks.

mod assemble_common;

use std::path::{Path, PathBuf};
use std::sync::Arc;

use assemble_common::*;
use sc_core::folder::ProjectLock;
use sc_core::project::{ProjectState, ProjectV1, TrackKind};
use sc_geometry::SizePx;
use sc_platform::synthetic::{Scenario, SyntheticPlatform};
use sc_platform::{Decoder, Platform, WriterFactory};
use sc_player::audio::TimelineAudio;
use serde_json::{Value, json};

const SECOND: i64 = 1_000_000_000;
const SIZE: SizePx = SizePx { w: 320, h: 180 };

fn synthetic() -> (Arc<dyn WriterFactory>, Arc<dyn Decoder>) {
    let p = SyntheticPlatform::new(Scenario::new());
    (p.writers(), p.decoder())
}

fn apple() -> (Arc<dyn WriterFactory>, Arc<dyn Decoder>) {
    (sc_av_apple::writers(), sc_av_apple::decoder())
}

/// A finalized one-camera take, 2 s, whose microphone clicks at `mic_clicks`.
fn take(
    projects: &Path,
    w: &dyn WriterFactory,
    d: &dyn Decoder,
    mic_clicks: &[(i64, f32)],
) -> PathBuf {
    let b = begin(
        projects,
        &spec("one_camera", (320, 180, 30), None, true, false),
    );
    write_video(w, &b.file("screen-000"), SIZE, 30, 1, 60, 0);
    write_audio(
        w,
        &b.file("mic"),
        1,
        &click_samples(96_000, 1, 0, mic_clicks),
        0,
    );
    sc_mobile::assemble::finish(
        &b.dir,
        &result(1, &[("screen-000", 0, 60), ("mic", 0, 96_000)]),
        d,
    )
    .expect("finish");
    b.dir
}

/// Front camera and microphone recorded into a scratch folder, as Swift does before
/// `add_tracks`: file time is the clip's recording time, starting at `from`.
fn recorded(
    scratch: &Path,
    w: &dyn WriterFactory,
    from: i64,
    clicks: &[(i64, f32)],
) -> (PathBuf, PathBuf) {
    std::fs::create_dir_all(scratch).expect("scratch");
    let cam = scratch.join("camera.mov");
    let mic = scratch.join("mic.mov");
    let frames = ((2 * SECOND - from) / frame_ns(30)) as u32;
    write_video(w, &cam, SIZE, 30, 7, frames, from);
    let n = ((2 * SECOND - from) as f64 * f64::from(RATE) / 1e9) as u64;
    write_audio(w, &mic, 1, &click_samples(n, 1, from, clicks), from);
    (cam, mic)
}

fn add_spec(cam: Option<&Path>, mic: Option<&Path>, from: i64) -> String {
    let mut tracks = Vec::new();
    if let Some(c) = cam {
        tracks.push(
            json!({"kind": "camera", "file": c, "first_sample_rec_ns": from,
            "frames": 0, "dropped": 0}),
        );
    }
    if let Some(m) = mic {
        tracks.push(
            json!({"kind": "mic", "file": m, "first_sample_rec_ns": from,
            "frames": 0, "dropped": 0}),
        );
    }
    json!({"t0_host_ns": 42, "device": {"id": "front-uid", "name": "Front Camera"},
        "tracks": tracks})
    .to_string()
}

fn load(dir: &Path) -> ProjectV1 {
    ProjectV1::load(dir).expect("load")
}

fn adds_camera_and_a_second_mic(
    w: &dyn WriterFactory,
    d: &dyn Decoder,
    name: &str,
    mic_offset: i64,
) {
    let tmp = TempDir::new(name);
    let dir = take(tmp.path(), w, d, &[]);
    let from = 200_000_000;
    let (cam, mic) = recorded(&tmp.path().join("scratch"), w, from, &[]);
    let reply = sc_mobile::assemble::add_tracks(&dir, &add_spec(Some(&cam), Some(&mic), from), d)
        .expect("add_tracks");
    let v: Value = serde_json::from_str(&reply).expect("summary");
    assert_eq!(v["warnings"], json!([]));
    assert_eq!(v["dir"].as_str(), Some(dir.to_string_lossy().as_ref()));
    assert!((v["duration_ns"].as_i64().expect("duration") - 2 * SECOND).abs() < frame_ns(30));
    assert!(
        !cam.exists() && !mic.exists(),
        "the files moved into the project"
    );
    assert!(dir.join("tracks/camera.mov").is_file());
    assert!(dir.join("tracks/mic-2.mov").is_file());
    assert!(!dir.join(".lock").exists());

    let p = load(&dir);
    assert_eq!(p.state, ProjectState::Finalized);
    let ids: Vec<&str> = p.recording.tracks.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(ids, ["screen-000", "mic", "camera", "mic-2"]);
    let camera = &p.recording.tracks[2];
    assert_eq!(camera.kind, TrackKind::Camera);
    assert_eq!(camera.file, "tracks/camera.mov");
    assert_eq!(
        (camera.container.as_str(), camera.codec.as_str()),
        ("mov_fragmented", "hevc")
    );
    assert_eq!(camera.first_sample_offset_ns, 0);
    assert_eq!(
        camera.device.as_ref().map(|x| x.unique_id.as_str()),
        Some("front-uid")
    );
    assert_eq!(camera.video.as_ref().map(|x| x.size_px), Some(SIZE));
    assert_eq!(camera.extra["ios"]["origin"], json!("add_tracks"));
    let mic2 = &p.recording.tracks[3];
    assert_eq!(mic2.kind, TrackKind::Mic);
    assert_eq!(mic2.codec, "aac");
    assert_eq!(mic2.first_sample_offset_ns, mic_offset);
    assert_eq!(p.camera_layout.overlays.len(), 1);
    assert_eq!(p.camera_layout.overlays[0].id, "cam0");
    assert_eq!(p.camera_layout.overlays[0].track_id, "camera");
    assert!(p.camera_layout.overlays[0].keyframes[0].mirror);
    assert_eq!(p.audio_mix.keys().collect::<Vec<_>>(), ["mic", "mic-2"]);
    assert_eq!(p.recording.screen.segments.len(), 1);
}

#[test]
fn adds_camera_and_mic_2_sctrk() {
    let (w, d) = synthetic();
    adds_camera_and_a_second_mic(w.as_ref(), d.as_ref(), "add-sctrk", 200_000_000);
}

#[test]
fn adds_camera_and_mic_2_mov() {
    let (w, d) = apple();
    adds_camera_and_a_second_mic(w.as_ref(), d.as_ref(), "add-mov", 0);
}

#[test]
fn a_project_without_a_mic_gets_mic() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-first-mic");
    let b = begin(
        tmp.path(),
        &spec("import_video", (320, 180, 30), None, false, false),
    );
    write_video(w.as_ref(), &b.file("screen-000"), SIZE, 30, 1, 60, 0);
    sc_mobile::assemble::finish(&b.dir, &result(1, &[("screen-000", 0, 60)]), d.as_ref())
        .expect("finish");
    let (_, mic) = recorded(&tmp.path().join("scratch"), w.as_ref(), 0, &[]);
    sc_mobile::assemble::add_tracks(&b.dir, &add_spec(None, Some(&mic), 0), d.as_ref())
        .expect("add");
    let p = load(&b.dir);
    assert!(p.recording.tracks.iter().any(|t| t.id == "mic"));
    assert!(p.camera_layout.overlays.is_empty());
}

/// The back camera, chosen for a screen take's "right after" camera, is not mirrored.
#[test]
fn the_back_camera_bubble_is_not_mirrored() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-back-camera");
    let dir = take(tmp.path(), w.as_ref(), d.as_ref(), &[]);
    let (cam, _) = recorded(&tmp.path().join("scratch"), w.as_ref(), 0, &[]);
    let mut spec: serde_json::Value =
        serde_json::from_str(&add_spec(Some(&cam), None, 0)).expect("spec");
    spec["mirror"] = json!(false);
    sc_mobile::assemble::add_tracks(&dir, &spec.to_string(), d.as_ref()).expect("add");
    let p = load(&dir);
    assert!(!p.camera_layout.overlays[0].keyframes[0].mirror);
}

/// iOS ADR-084: the bubble starts where the user placed it before recording; without a
/// placement (an older app) it starts at the default.
#[test]
fn the_bubble_starts_where_it_was_placed() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-placed");
    let added = |placement: Option<Value>| {
        let dir = take(tmp.path(), w.as_ref(), d.as_ref(), &[]);
        let scratch = tmp.path().join("scratch");
        let (cam, _) = recorded(&scratch, w.as_ref(), 0, &[]);
        let mut spec: Value = serde_json::from_str(&add_spec(Some(&cam), None, 0)).expect("spec");
        if let Some(p) = placement {
            spec["placement"] = p;
        }
        sc_mobile::assemble::add_tracks(&dir, &spec.to_string(), d.as_ref()).expect("add");
        let p = load(&dir);
        std::fs::remove_dir_all(&dir).expect("clean");
        std::fs::remove_dir_all(&scratch).ok();
        p.camera_layout.overlays[0].keyframes[0].clone()
    };
    let default = sc_core::project::CameraKey::default_placement();

    let k = added(None);
    assert_eq!(k.center_norm, default.center_norm);
    assert_eq!(k.size_norm, default.size_norm);

    let k = added(Some(
        json!({"center_norm": {"x": 0.2, "y": 0.3}, "size_norm": 0.2}),
    ));
    assert!((k.center_norm.x - 0.2).abs() < 1e-9 && (k.center_norm.y - 0.3).abs() < 1e-9);
    assert!((k.size_norm - 0.2).abs() < 1e-9);
    assert_eq!(k.shape, default.shape, "only the place and size change");
    assert!(k.mirror, "the front camera is still mirrored");

    let k = added(Some(
        json!({"center_norm": {"x": -1.0, "y": 2.0}, "size_norm": 5.0}),
    ));
    assert!((k.size_norm - sc_geometry::CAMERA_SIZE_MAX).abs() < 1e-9);
    let half_w = sc_geometry::CAMERA_SIZE_MAX * 180.0 / 320.0 / 2.0;
    assert!(
        (k.center_norm.x - half_w).abs() < 1e-6,
        "x {}",
        k.center_norm.x
    );
    assert!((k.center_norm.y - (1.0 - sc_geometry::CAMERA_SIZE_MAX / 2.0)).abs() < 1e-6);
    let k = added(Some(
        json!({"center_norm": {"x": 0.5, "y": 0.5}, "size_norm": 0.0}),
    ));
    assert!((k.size_norm - sc_geometry::CAMERA_SIZE_MIN).abs() < 1e-9);
}

fn unchanged(dir: &Path, before: &str, files: &[&Path]) {
    let after = std::fs::read_to_string(dir.join("project.json")).expect("read");
    assert_eq!(before, after, "project.json changed");
    for f in files {
        assert!(f.exists(), "{} was moved", f.display());
    }
}

#[test]
fn preconditions_are_checked_and_nothing_changes_on_refusal() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-pre");
    let dir = take(tmp.path(), w.as_ref(), d.as_ref(), &[]);
    let (cam, mic) = recorded(&tmp.path().join("scratch"), w.as_ref(), 0, &[]);
    let good = add_spec(Some(&cam), Some(&mic), 0);
    let before = std::fs::read_to_string(dir.join("project.json")).expect("read");
    let refuse = |dir: &Path, spec: &str, why: &str| {
        let e = sc_mobile::assemble::add_tracks(dir, spec, d.as_ref()).expect_err(why);
        assert!(e.to_string().contains(why), "{e} (wanted {why})");
    };

    for state in [ProjectState::Recording, ProjectState::Damaged] {
        let mut p = load(&dir);
        p.state = state;
        p.save(&dir).expect("save");
        refuse(&dir, &good, "not finalized or recovered");
    }
    let mut p = load(&dir);
    p.state = ProjectState::Finalized;
    let mut two = p.clone();
    let mut s1 = two.recording.screen.segments[0].clone();
    s1.id = "s1".into();
    s1.start_rec_ns = SECOND;
    two.recording.screen.segments.push(s1);
    two.save(&dir).expect("save");
    refuse(&dir, &good, "2 segments");
    std::fs::write(dir.join("project.json"), &before).expect("restore");

    {
        let _held = ProjectLock::acquire(&dir).expect("lock");
        refuse(&dir, &good, "lock");
    }
    refuse(&dir, r#"{"t0_host_ns":0,"tracks":[]}"#, "no tracks");
    refuse(
        &dir,
        &add_spec(None, Some(&mic), 0).replace(r#""kind":"mic""#, r#""kind":"screen""#),
        "cannot be added",
    );
    let two_mics = json!({"t0_host_ns": 0, "tracks": [
        {"kind": "mic", "file": mic, "first_sample_rec_ns": 0},
        {"kind": "mic", "file": mic, "first_sample_rec_ns": 0}]})
    .to_string();
    refuse(&dir, &two_mics, "two Mic tracks");
    let noisy_camera = json!({"t0_host_ns": 0, "tracks": [
        {"kind": "camera", "file": cam, "first_sample_rec_ns": 0,
         "audio": {"sample_rate": 48000, "channels": 1}}]})
    .to_string();
    refuse(&dir, &noisy_camera, "takes no audio");
    let mic_with_video = json!({"t0_host_ns": 0, "tracks": [
        {"kind": "mic", "file": mic, "first_sample_rec_ns": 0,
         "video": {"width": 2, "height": 2, "fps": 30}}]})
    .to_string();
    refuse(&dir, &mic_with_video, "takes no video");
    let nowhere = add_spec(Some(Path::new("/nonexistent/c.mov")), None, 0);
    refuse(&dir, &nowhere, "no readable track");
    unchanged(&dir, &before, &[&cam, &mic]);

    let tmp2 = TempDir::new("add-has-camera");
    let b = begin(
        tmp2.path(),
        &spec(
            "two_cameras",
            (320, 180, 30),
            Some((320, 180, 30)),
            false,
            false,
        ),
    );
    write_video(w.as_ref(), &b.file("screen-000"), SIZE, 30, 1, 30, 0);
    write_video(w.as_ref(), &b.file("camera"), SIZE, 30, 2, 30, 0);
    sc_mobile::assemble::finish(
        &b.dir,
        &result(1, &[("screen-000", 0, 30), ("camera", 0, 30)]),
        d.as_ref(),
    )
    .expect("finish");
    refuse(
        &b.dir,
        &add_spec(None, Some(&mic), 0),
        "already has a camera",
    );
    unchanged(&dir, &before, &[&cam, &mic]);
}

#[test]
fn an_unreadable_added_track_is_skipped_with_a_warning() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-partial");
    let dir = take(tmp.path(), w.as_ref(), d.as_ref(), &[]);
    let (cam, mic) = recorded(&tmp.path().join("scratch"), w.as_ref(), 0, &[]);
    std::fs::write(&mic, b"").expect("truncate");
    let reply =
        sc_mobile::assemble::add_tracks(&dir, &add_spec(Some(&cam), Some(&mic), 0), d.as_ref())
            .expect("add");
    assert!(reply.contains("mic track unreadable"), "{reply}");
    let p = load(&dir);
    assert!(p.recording.tracks.iter().any(|t| t.id == "camera"));
    assert!(!p.recording.tracks.iter().any(|t| t.id == "mic-2"));
}

#[test]
fn a_recovered_project_takes_tracks() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("add-recovered");
    let b = begin(
        tmp.path(),
        &spec("one_camera", (320, 180, 30), None, false, false),
    );
    let mut v = w
        .video(&b.file("screen-000"), &video_spec(320, 180, 30))
        .expect("writer");
    append_video(v.as_mut(), SIZE, 30, 1, 45, 0);
    std::mem::forget(v);
    std::fs::write(b.dir.join(".lock"), format!("{} gone\n", dead_pid())).expect("lock");
    sc_record::recovery::scan(tmp.path(), d.as_ref()).expect("scan");
    assert_eq!(load(&b.dir).state, ProjectState::Recovered);
    let (cam, mic) = recorded(&tmp.path().join("scratch"), w.as_ref(), 0, &[]);
    sc_mobile::assemble::add_tracks(&b.dir, &add_spec(Some(&cam), Some(&mic), 0), d.as_ref())
        .expect("add");
    let p = load(&b.dir);
    assert_eq!(p.state, ProjectState::Recovered);
    assert_eq!(p.recording.tracks.len(), 3);
}

/// M7.3: the timeline plays both microphones, each at its own gain, in the linked and the
/// unlinked camera layout.
fn two_mics_mix(w: &dyn WriterFactory, d: Arc<dyn Decoder>, name: &str) {
    let tmp = TempDir::new(name);
    let dir = take(tmp.path(), w, d.as_ref(), &[(500_000_000, 0.8)]);
    let from = 100_000_000;
    let (cam, mic) = recorded(
        &tmp.path().join("scratch"),
        w,
        from,
        &[(1_500_000_000, 0.6)],
    );
    sc_mobile::assemble::add_tracks(&dir, &add_spec(Some(&cam), Some(&mic), from), d.as_ref())
        .expect("add");
    let p = load(&dir);
    for unlinked in [false, true] {
        let mut p = p.clone();
        if unlinked {
            p.camera_edl = Some(p.edl.clone());
        }
        let doc = sc_player::timeline_doc(&p);
        let mut tl = TimelineAudio::new(Arc::new(p.clone()), &dir, d.clone(), doc, RATE);
        let n = tl.len_frames() as usize;
        let mut mix = vec![0f32; n * 2];
        tl.read(&mut mix).expect("mix");
        let first = first_loud(&mix, 2, 0, 0.3).expect("mic click");
        let second = first_loud(&mix, 2, first + RATE as usize / 2, 0.3).expect("mic-2 click");
        let at = |k: usize| k as i64 * SECOND / i64::from(RATE);
        assert!(
            (at(first) - 500_000_000).abs() < frame_ns(30),
            "mic at {}",
            at(first)
        );
        assert!(
            (at(second) - 1_500_000_000).abs() < frame_ns(30),
            "mic-2 at {}",
            at(second)
        );

        let mut muted = p.clone();
        if let Some(m) = muted.audio_mix.get_mut("mic-2") {
            m.muted = true;
        }
        let doc = sc_player::timeline_doc(&muted);
        let mut tl = TimelineAudio::new(Arc::new(muted), &dir, d.clone(), doc, RATE);
        tl.read(&mut mix).expect("mix");
        let first = first_loud(&mix, 2, 0, 0.3).expect("mic click");
        assert!(
            first_loud(&mix, 2, first + RATE as usize / 2, 0.3).is_none(),
            "muting mic-2 removes its click (unlinked: {unlinked})"
        );
    }
}

#[test]
fn two_mics_mix_sctrk() {
    let (w, d) = synthetic();
    two_mics_mix(w.as_ref(), d, "mix-sctrk");
}

#[test]
fn two_mics_mix_mov() {
    let (w, d) = apple();
    two_mics_mix(w.as_ref(), d, "mix-mov");
}

/// Overlapping sound from both microphones adds up (exact on `.sctrk`, which is lossless).
#[test]
fn two_mics_sum_where_they_overlap() {
    let (w, d) = synthetic();
    let tmp = TempDir::new("mix-sum");
    let dir = take(tmp.path(), w.as_ref(), d.as_ref(), &[]);
    let p0 = load(&dir);
    let mic1 = dir.join(&p0.recording.tracks[1].file);
    let mut a = vec![0f32; 96_000];
    a[48_000..52_800].fill(0.2);
    write_audio(w.as_ref(), &mic1, 1, &a, 0);
    let scratch = tmp.path().join("scratch");
    std::fs::create_dir_all(&scratch).expect("scratch");
    let mic2 = scratch.join("mic.mov");
    let mut b = vec![0f32; 96_000];
    b[48_000..52_800].fill(0.3);
    write_audio(w.as_ref(), &mic2, 1, &b, 0);
    sc_mobile::assemble::add_tracks(&dir, &add_spec(None, Some(&mic2), 0), d.as_ref())
        .expect("add");
    let p = load(&dir);
    let doc = sc_player::timeline_doc(&p);
    let mut tl = TimelineAudio::new(Arc::new(p), &dir, d, doc, RATE);
    let mut mix = vec![0f32; 96_000 * 2];
    tl.read(&mut mix).expect("mix");
    for k in [49_000usize, 50_000, 52_000] {
        assert!((mix[k * 2] - 0.5).abs() < 1e-4, "frame {k}: {}", mix[k * 2]);
        assert!((mix[k * 2 + 1] - 0.5).abs() < 1e-4);
    }
    assert!(mix[40_000 * 2].abs() < 1e-6);
}
