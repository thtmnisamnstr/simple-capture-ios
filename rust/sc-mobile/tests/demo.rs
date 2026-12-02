mod common;

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use common::{Rig, call};
use sc_core::project::{ProjectState, ProjectV1};
use sc_mobile::engine::ProjectDecoder;
use sc_mobile::engine::demo::RATE;
use sc_platform::Decoder;
use serde_json::{Value, json};

fn made(rig: &Rig, args: Value) -> (PathBuf, ProjectV1) {
    let item = rig.app("debug_make_demo", args).expect("demo");
    let dir = PathBuf::from(item["dir"].as_str().expect("dir"));
    assert_eq!(item["state"], "finalized");
    let p = ProjectV1::load(&dir).expect("load");
    (dir, p)
}

/// Sample positions where the mono mix first rises above half scale after silence.
fn onsets(samples: &[f32], rate: u32) -> Vec<i64> {
    let mut out = Vec::new();
    let mut quiet = rate as usize;
    for (i, s) in samples.iter().enumerate() {
        if s.abs() > 0.4 {
            if quiet >= (rate / 10) as usize {
                out.push(i as i64 * 1000 / i64::from(rate));
            }
            quiet = 0;
        } else {
            quiet += 1;
        }
    }
    out
}

#[test]
fn demo_project_has_real_tracks_and_a_click_every_second() {
    let rig = Rig::new("demo");
    let t0 = std::time::Instant::now();
    let (dir, p) = made(&rig, json!({ "seconds": 4, "camera": true }));
    eprintln!(
        "demo: {} in {:?}",
        p.recording.tracks[0].codec,
        t0.elapsed()
    );
    assert_eq!(p.state, ProjectState::Finalized);
    assert_eq!(p.duration_ns(), Some(4_000_000_000));
    let ids: Vec<&str> = p.recording.tracks.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(ids, ["screen-000", "mic", "camera"]);
    let screen = &p.recording.tracks[0];
    if cfg!(any(target_os = "macos", target_os = "ios")) {
        assert!(screen.file.ends_with(".mov"), "{}", screen.file);
        assert_eq!(screen.container, "mov_fragmented");
        assert!(matches!(screen.codec.as_str(), "hevc" | "h264"));
        assert_eq!(p.recording.tracks[1].codec, "aac");
    }
    let decoder = ProjectDecoder::new();
    for t in &p.recording.tracks {
        let probe = decoder.probe(&dir.join(&t.file)).expect("probe");
        assert!(probe.readable, "{}: {:?}", t.id, probe.error);
    }

    let doc = sc_player::timeline_doc(&p);
    let mut audio = sc_player::audio::TimelineAudio::new(
        Arc::new(p.clone()),
        &dir,
        Arc::new(ProjectDecoder::new()),
        doc,
        RATE,
    );
    let mut stereo = vec![0f32; RATE as usize * 4 * 2];
    audio.read(&mut stereo).expect("mix");
    let mono: Vec<f32> = stereo.chunks(2).map(|c| c[0]).collect();
    let clicks = onsets(&mono, RATE);
    assert_eq!(clicks.len(), 4, "{clicks:?}");
    for (k, at) in clicks.iter().enumerate() {
        let want = k as i64 * 1000;
        assert!(
            (at - want).abs() <= 25,
            "click {k} at {at} ms, want {want} ms"
        );
    }

    let mut frames = sc_decode::SegmentFrameSource::open(&p, &dir, Arc::new(ProjectDecoder::new()))
        .expect("frames");
    let band = |t: i64, frames: &mut sc_decode::SegmentFrameSource| -> u8 {
        let f = frames.frame_at(t).expect("frame").expect("a frame");
        let mut y = 0u8;
        f.frame
            .0
            .with_nv12(&mut |v| y = v.y[(v.size.h as usize / 20) * v.y_stride + 10])
            .expect("nv12");
        y
    };
    assert!(
        band(1_000_000_000, &mut frames) > 180,
        "the band flashes on the click"
    );
    assert!(
        band(1_500_000_000, &mut frames) < 100,
        "and is dark between clicks"
    );

    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let st = call(&s, "state", json!({})).expect("state");
    assert_eq!(st["rec_len_ns"], 4_000_000_000i64);
    assert!(
        common::eventually(Duration::from_secs(5), || rig.engine.preview_opens() >= 1),
        "the preview opens the demo's tracks"
    );
    call(&s, "play", json!({})).expect("play");
    assert!(
        rig.events
            .wait_for("editor-playhead", Duration::from_secs(5), |v| v["playing"]
                == true
                && v["tl_ns"].as_i64().is_some_and(|t| t > 1_000_000_000))
            .is_some(),
        "the demo plays"
    );
    call(&s, "pause", json!({})).expect("pause");
    let lib = rig.app("library", json!({})).expect("library");
    assert_eq!(lib["items"][0]["dir"], json!(dir));
}

#[test]
fn demo_project_in_the_synthetic_format() {
    let rig = Rig::new("demo-sctrk");
    let (dir, p) = made(
        &rig,
        json!({ "seconds": 2, "sctrk": true, "title": "Sctrk demo" }),
    );
    assert_eq!(p.title, "Sctrk demo");
    assert!(p.recording.tracks.iter().all(|t| t.container == "sctrk"));
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(&s, "silences", json!({ "min_ms": 300 })).expect("silences");
    assert!(!r["ranges"].as_array().expect("ranges").is_empty());
}
