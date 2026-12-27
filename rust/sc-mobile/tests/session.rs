mod common;

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use common::{
    Rig, Spec, call, eventually, full, make_project, quiet_speech, write_audio, write_video,
};
use sc_core::edit::{Clipboard, Doc, Edge, EditOp, Track};
use sc_core::project::ProjectV1;
use sc_export::settings::{ExportSettings, Format};
use sc_geometry::SizePx;
use serde_json::{Value, json};

fn doc_of(v: &Value) -> Doc {
    serde_json::from_value(v["doc"].clone()).expect("doc")
}

fn state(s: &sc_mobile::EditorSession) -> Value {
    call(s, "state", json!({})).expect("state")
}

/// Applies `op`; returns the reply and asserts the revision moved.
fn edit(s: &sc_mobile::EditorSession, op: &EditOp) -> Value {
    let before = state(s)["revision"].as_u64().expect("revision");
    let r = call(s, "edit", json!({ "op": op })).unwrap_or_else(|e| panic!("{op:?}: {e}"));
    assert!(
        r["revision"].as_u64().expect("revision") > before,
        "{op:?} did not change the document: {r}"
    );
    r
}

fn clip_ids(d: &Doc, camera: bool) -> Vec<String> {
    let edl = if camera { d.camera_clips() } else { &d.edl };
    edl.clips.iter().map(|c| c.id.clone()).collect()
}

#[test]
fn every_edit_op_undo_redo_autosave_and_reopen() {
    let rig = Rig::new("ops");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let st = state(&s);
    assert_eq!(st["rec_len_ns"], 3_000_000_000i64);
    assert_eq!(st["tracks"].as_array().map(Vec::len), Some(3));
    assert_eq!(st["can_undo"], false);
    let d = doc_of(&st);
    assert_eq!(d.edl.clips.len(), 1);

    edit(
        &s,
        &EditOp::Split {
            at_tl_ns: 1_000_000_000,
            track: None,
        },
    );
    edit(
        &s,
        &EditOp::Split {
            at_tl_ns: 2_000_000_000,
            track: None,
        },
    );
    let d = doc_of(&state(&s));
    let ids = clip_ids(&d, false);
    assert_eq!(ids.len(), 3);
    edit(
        &s,
        &EditOp::Trim {
            clip_id: ids[0].clone(),
            edge: Edge::Start,
            rec_ns: 100_000_000,
        },
    );
    edit(
        &s,
        &EditOp::SetSpeed {
            ids: vec![ids[1].clone()],
            speed: full::speed(),
        },
    );
    edit(
        &s,
        &EditOp::SetMuted {
            ids: vec![ids[2].clone()],
            muted: true,
        },
    );
    edit(
        &s,
        &EditOp::Duplicate {
            ids: vec![ids[0].clone()],
        },
    );
    edit(
        &s,
        &EditOp::MoveClip {
            id: ids[0].clone(),
            to_index: 2,
        },
    );
    let d = doc_of(&state(&s));
    let ids = clip_ids(&d, false);
    let dur = d.duration();
    edit(
        &s,
        &EditOp::DeleteClips {
            ids: vec![ids[ids.len() - 1].clone()],
        },
    );
    edit(
        &s,
        &EditOp::DeleteRange {
            a_tl_ns: 100_000_000,
            b_tl_ns: 200_000_000,
        },
    );
    edit(
        &s,
        &EditOp::DeleteRanges {
            ranges: vec![(300_000_000, 350_000_000), (500_000_000, 550_000_000)],
        },
    );
    let d = doc_of(&state(&s));
    assert!(d.duration() < dur);
    edit(
        &s,
        &EditOp::Paste {
            at_tl_ns: 0,
            clipboard: Clipboard {
                clips: vec![d.edl.clips[0].clone()],
                text: vec![],
                pictures: vec![],
                track: None,
            },
        },
    );
    let mut key = full::camera_key();
    key.t_rec_ns = 500_000_000;
    edit(
        &s,
        &EditOp::SetCameraKey {
            overlay_id: "cam0".into(),
            key: key.clone(),
        },
    );
    edit(
        &s,
        &EditOp::DeleteCameraKey {
            overlay_id: "cam0".into(),
            t_rec_ns: 500_000_000,
        },
    );
    edit(
        &s,
        &EditOp::SetCameraStatic {
            overlay_id: "cam0".into(),
            key,
        },
    );
    edit(
        &s,
        &EditOp::SetTrackMix {
            track_id: "mic".into(),
            gain_db: -6.0,
            muted: false,
        },
    );
    for (_, bg) in full::backgrounds() {
        edit(
            &s,
            &EditOp::SetCanvas {
                canvas: full::canvas(bg),
            },
        );
    }
    edit(
        &s,
        &EditOp::UpsertText {
            item: full::text_item(full::linear_fill()),
        },
    );
    edit(
        &s,
        &EditOp::DeleteText {
            ids: vec!["text-1".into()],
        },
    );
    edit(
        &s,
        &EditOp::UpsertRedaction {
            item: full::redaction(),
        },
    );
    edit(
        &s,
        &EditOp::DeleteRedactions {
            ids: vec!["blur-1".into()],
        },
    );
    let op = EditOp::UpsertPicture {
        item: full::picture(),
    };
    call(&s, "edit", json!({ "op": op })).expect_err("its file is in another project");
    full::put_picture_file(&dir);
    for op in [
        EditOp::UpsertPicture {
            item: full::picture(),
        },
        EditOp::DeletePictures {
            ids: vec!["picture-1".into()],
        },
        EditOp::SetFades {
            in_ns: 500_000_000,
            out_ns: 1_000_000_000,
        },
        EditOp::SetTransition {
            ids: vec![d.edl.clips[1].id.clone()],
            transition: Some(full::transition()),
        },
    ] {
        edit(&s, &op);
    }
    edit(&s, &EditOp::UpsertZoom { item: full::zoom() });
    edit(
        &s,
        &EditOp::UpsertAnnotation {
            item: full::annotation(),
        },
    );
    edit(&s, &EditOp::SetLinked { linked: false });
    let d = doc_of(&state(&s));
    let cams = clip_ids(&d, true);
    let st = sc_core::edit::starts(d.camera_clips());
    let mid = st[0] + (st[1] - st[0]) / 2;
    edit(
        &s,
        &EditOp::Split {
            at_tl_ns: mid,
            track: Some(Track::Camera),
        },
    );
    let d = doc_of(&state(&s));
    let cams_after = clip_ids(&d, true);
    assert_eq!(cams_after.len(), cams.len() + 1);
    edit(
        &s,
        &EditOp::DeleteClips {
            ids: vec![cams_after[0].clone()],
        },
    );
    let d = doc_of(&state(&s));
    let cam_ids = clip_ids(&d, true);
    let cam_clips = d.camera_clips().clips.clone();
    assert!(cam_clips[0].hidden, "a deleted camera clip leaves a gap");
    let r = call(
        &s,
        "edit",
        json!({ "op": EditOp::SlideClip { id: cam_ids[1].clone(), by_tl_ns: -200_000_000 } }),
    )
    .expect("slide");
    assert!(r.get("doc").is_some(), "the clip slid into the gap: {r}");
    edit(
        &s,
        &EditOp::SetSegmentFraming {
            segment_id: "s0".into(),
            framing: Some(full::segment_framing()),
        },
    );
    edit(&s, &EditOp::SetLinked { linked: true });

    let last = doc_of(&state(&s));
    let undone = call(&s, "undo", json!({})).expect("undo");
    assert_ne!(doc_of(&undone), last);
    assert_eq!(undone["can_redo"], true);
    let redone = call(&s, "redo", json!({})).expect("redo");
    assert_eq!(doc_of(&redone), last);
    assert_eq!(redone["can_redo"], false);

    assert!(
        eventually(Duration::from_secs(5), || ProjectV1::load(&dir)
            .is_ok_and(|p| Doc::of(&p) == last)),
        "autosave wrote project.json within the debounce"
    );
    s.close().expect("close");
    assert!(
        call(&s, "state", json!({})).is_err(),
        "a closed session refuses calls"
    );
    let again = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("reopen");
    assert_eq!(
        doc_of(&state(&again)),
        last,
        "reopening gives the same document"
    );
    assert!(!rig.events.named("editor-doc").is_empty());
}

#[test]
fn clipboard_copy_cut_paste_and_seal() {
    let rig = Rig::new("clipboard");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(
        &s,
        "copy",
        json!({ "range": { "a_tl_ns": 500_000_000, "b_tl_ns": 1_000_000_000 } }),
    )
    .expect("copy");
    assert_eq!(r["clipboard_ns"], 500_000_000);
    let r = call(&s, "paste", json!({ "at_tl_ns": 0 })).expect("paste");
    assert_eq!(doc_of(&r).duration(), 3_500_000_000);
    let r = call(
        &s,
        "cut",
        json!({ "range": { "a_tl_ns": 0, "b_tl_ns": 500_000_000 } }),
    )
    .expect("cut");
    assert_eq!(doc_of(&r).duration(), 3_000_000_000);
    assert_eq!(r["clipboard_ns"], 500_000_000);
    let r = call(&s, "seal", json!({})).expect("seal");
    assert!(r["revision"].is_u64());
    assert!(call(&s, "copy", json!({ "range": {} })).is_err());
}

#[test]
fn silences_find_the_quiet_parts() {
    let rig = Rig::new("silences");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(&s, "silences", json!({ "min_ms": 300, "pad_ms": 0 })).expect("silences");
    let ranges = r["ranges"].as_array().expect("ranges");
    assert!(!ranges.is_empty(), "{r}");
    assert!(
        r["removed_ns"].as_i64().expect("removed") > 1_000_000_000,
        "{r}"
    );
    assert_eq!(r["duration_ns"], 3_000_000_000i64);
    let spec = Spec {
        folder: "2026-12-01 11.00.00 Silent.sc",
        mic: None,
        ..Spec::default()
    };
    let quiet = make_project(&rig.projects(), &spec);
    let s = rig
        .engine
        .clone()
        .open_editor(quiet.to_string_lossy().into())
        .expect("open");
    assert!(call(&s, "silences", json!({})).is_err());
}

#[test]
fn rename_in_the_editor_moves_the_folder_on_close() {
    let rig = Rig::new("rename");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(&s, "rename", json!({ "title": "  Team demo  " })).expect("rename");
    assert_eq!(r, json!(dir));
    assert_eq!(state(&s)["title"], "Team demo");
    assert!(
        dir.is_dir(),
        "the folder stays while the editor has it open"
    );
    assert!(call(&s, "rename", json!({ "title": " " })).is_err());
    let renamed = rig.events.named("project-renamed");
    assert_eq!(renamed.last().expect("event")["title"], "Team demo");
    s.close().expect("close");
    let moved = rig.projects().join("2026-12-01 10.00.00 Team demo.sc");
    assert!(moved.is_dir(), "the folder follows the title after closing");
    assert_eq!(ProjectV1::load(&moved).expect("load").title, "Team demo");
}

#[test]
fn set_active_parks_pauses_and_flushes() {
    let rig = Rig::new("active");
    let spec = Spec {
        mic: None,
        ..Spec::default()
    };
    let dir = make_project(&rig.projects(), &spec);
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    call(&s, "play", json!({})).expect("play");
    assert_eq!(state(&s)["playing"], true);
    call(
        &s,
        "edit",
        json!({ "op": EditOp::Split { at_tl_ns: 1_500_000_000, track: None } }),
    )
    .expect("split");
    rig.engine.set_active(false);
    assert!(
        rig.engine.render_parked(),
        "the render thread is parked on return"
    );
    assert_eq!(state(&s)["playing"], false, "playback paused");
    let saved = ProjectV1::load(&dir).expect("load");
    assert_eq!(
        saved.edl.clips.len(),
        2,
        "autosave flushed without the debounce"
    );
    let poster = rig.app("poster", json!({ "name": name }));
    assert!(poster.is_err(), "no GPU work while inactive");
    rig.engine.set_active(false);
    assert!(rig.engine.render_parked());
    rig.engine.set_active(true);
    assert!(eventually(Duration::from_secs(3), || !rig
        .engine
        .render_parked()));
    let p = rig.app("poster", json!({ "name": name })).expect("poster");
    assert!(std::path::Path::new(p["path"].as_str().expect("path")).is_file());
}

#[test]
fn playback_moves_the_playhead_and_stops_at_the_end() {
    let rig = Rig::new("play");
    let spec = Spec {
        mic: None,
        camera: false,
        seconds: 2,
        ..Spec::default()
    };
    let dir = make_project(&rig.projects(), &spec);
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(&s, "play", json!({ "from_tl_ns": 1_000_000_000 })).expect("play");
    assert_eq!(
        r,
        json!({ "playhead_tl_ns": 1_000_000_000, "playing": true })
    );
    assert!(
        rig.events
            .wait_for("editor-playhead", Duration::from_secs(5), |v| v["playing"]
                == true
                && v["tl_ns"].as_i64().is_some_and(|t| t > 1_100_000_000))
            .is_some(),
        "the playhead advances while playing"
    );
    assert!(
        rig.events
            .wait_for("editor-playhead", Duration::from_secs(5), |v| v["playing"]
                == false)
            .is_some(),
        "playback stops at the end"
    );
    s.seek(500_000_000);
    assert_eq!(state(&s)["playhead_tl_ns"], 500_000_000);
    let r = call(&s, "pause", json!({})).expect("pause");
    assert_eq!(r["playing"], false);
    s.audio_reset();
    call(&s, "play", json!({})).expect("play again");
    s.audio_reset();
    assert_eq!(state(&s)["playing"], true, "audio_reset keeps playing");
    call(&s, "pause", json!({})).expect("pause");
}

#[test]
fn opening_another_project_retires_the_old_session() {
    let rig = Rig::new("two");
    let a = make_project(&rig.projects(), &Spec::default());
    let spec = Spec {
        folder: "2026-12-01 12.00.00 Other.sc",
        title: "Other",
        ..Spec::default()
    };
    let b = make_project(&rig.projects(), &spec);
    let sa = rig
        .engine
        .clone()
        .open_editor(a.to_string_lossy().into())
        .expect("open a");
    let sb = rig
        .engine
        .clone()
        .open_editor(b.to_string_lossy().into())
        .expect("open b");
    let e = call(&sa, "state", json!({})).expect_err("a is closed");
    assert!(e.contains("closed"), "{e}");
    drop(sa);
    assert_eq!(
        state(&sb)["title"],
        "Other",
        "dropping a stale handle leaves b open"
    );
    let sb = Arc::new(sb);
    sb.close().expect("close");
    sb.close().expect("closing twice is fine");
}

#[test]
fn misc_actions_keep_the_desktop_shapes() {
    let rig = Rig::new("misc");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    assert_eq!(
        call(&s, "captions_status", json!({})).expect("captions_status")["available"],
        true,
        "M10: captions are available (tests/captions.rs covers the actions)"
    );
    for gone in [
        "rect",
        "pick_color",
        "choose_folder",
        "copy_file",
        "open_file",
        "export_start",
    ] {
        assert!(
            call(&s, gone, json!({})).is_err(),
            "{gone} is not a phone action"
        );
    }
    let fonts = call(&s, "fonts", json!({})).expect("fonts");
    assert!(!fonts["bundled"].as_array().expect("bundled").is_empty());
    assert_eq!(fonts["system"], json!([]));
    assert!(
        s.call("state".into(), String::new()).is_ok(),
        "empty args mean {{}}"
    );
    assert!(s.call("state".into(), "{nope".into()).is_err());

    let png = dir.join("bg.png");
    let img = sc_core::image::RgbaImage {
        size: sc_geometry::SizePx { w: 4, h: 4 },
        stride: 16,
        data: vec![200; 64],
    };
    std::fs::write(&png, sc_text::encode_png(&img).expect("png")).expect("write png");
    let bg = call(
        &s,
        "background_image",
        json!({ "path": png.to_string_lossy() }),
    )
    .expect("background");
    assert_eq!(bg["kind"], "image");
    assert!(dir.join(bg["asset"].as_str().expect("asset")).is_file());
}

#[test]
fn export_options_estimate_and_presets() {
    let rig = Rig::new("export");
    let dir = make_project(&rig.projects(), &Spec::default());
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    let o = rig
        .app("export_options", json!({ "name": name }))
        .expect("options from the library");
    assert_eq!(o["available"]["video"]["hevc"]["best"], true);
    assert_eq!(o["available"]["video"]["av1"]["best"], false);
    assert_eq!(o["formats"], json!(["mp4", "mov", "gif"]));
    assert!(
        rig.app("export_options", json!({})).is_err(),
        "no editor open"
    );
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let o = call(&s, "export_options", json!({})).expect("options");
    assert_eq!(o["recording_fps"], 30);
    let mut canvas = state(&s)["doc"]["output"]["canvas"].clone();
    assert_ne!(canvas["aspect"], "9:16");
    canvas["aspect"] = json!("9:16");
    call(
        &s,
        "edit",
        json!({ "op": { "op": "set_canvas", "canvas": canvas } }),
    )
    .expect("a frame");
    let o = call(&s, "export_options", json!({})).expect("options");
    assert_eq!(o["ratio"], json!([9, 16]), "the frame of a moment ago");
    call(&s, "undo", json!({})).expect("undo");
    let mp4 = sc_export::settings::ExportSettings::for_format(sc_export::settings::Format::Mp4);
    let e = call(&s, "export_estimate", json!({ "settings": mp4 })).expect("estimate");
    assert_eq!(e["frames"], 90);
    assert!(e["bytes_high"].as_u64().expect("bytes") > 0);
    let webm = sc_export::settings::ExportSettings::for_format(sc_export::settings::Format::Webm);
    assert!(call(&s, "export_estimate", json!({ "settings": webm })).is_err());
    let st = rig
        .app(
            "export_preset_save",
            json!({ "name": "Small", "settings": mp4 }),
        )
        .expect("save");
    assert_eq!(st["presets"][0]["name"], "Small");
    let st = rig
        .app("export_preset_delete", json!({ "name": "Small" }))
        .expect("delete");
    assert_eq!(st["presets"], json!([]));
    let bad = s.start_export(
        serde_json::to_string(&webm).expect("json"),
        "null".into(),
        rig.tmp.path().join("x.webm").to_string_lossy().into(),
    );
    assert!(bad.is_err(), "WebM is refused before planning");
}

#[test]
fn memory_warning_keeps_the_session_usable() {
    let rig = Rig::new("memory");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    call(&s, "silences", json!({})).expect("silences");
    rig.engine.memory_warning();
    call(
        &s,
        "edit",
        json!({ "op": EditOp::Split { at_tl_ns: 1_000_000_000, track: None } }),
    )
    .expect("edit after a memory warning");
    call(&s, "silences", json!({})).expect("silences after a memory warning");
}

#[test]
fn a_memory_warning_during_playback_reopens_the_decoders_once_paused() {
    let rig = Rig::new("memplay");
    let spec = Spec {
        mic: None,
        camera: false,
        seconds: 3,
        ..Spec::default()
    };
    let dir = make_project(&rig.projects(), &spec);
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    assert!(
        eventually(Duration::from_secs(5), || rig.engine.preview_opens() >= 1),
        "the preview opens its decoders"
    );
    let opened = rig.engine.preview_opens();
    call(&s, "play", json!({})).expect("play");
    rig.engine.memory_warning();
    std::thread::sleep(Duration::from_millis(400));
    call(&s, "pause", json!({})).expect("pause");
    assert!(
        eventually(Duration::from_secs(5), || rig.engine.preview_opens()
            > opened),
        "the trim waits for a paused pass instead of being lost"
    );
}

#[test]
fn set_active_false_waits_for_a_fresh_park_each_time() {
    let rig = Rig::new("toggle");
    let dir = make_project(&rig.projects(), &Spec::default());
    let _s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    for i in 0..30 {
        rig.engine.set_active(false);
        assert!(rig.engine.render_parked(), "parked on return ({i})");
        rig.engine.set_active(true);
        assert!(
            !rig.engine.render_parked(),
            "set_active(true) clears the old park ({i})"
        );
    }
    rig.engine.set_active(false);
    std::thread::sleep(Duration::from_millis(300));
    assert!(rig.engine.render_parked(), "stays parked while inactive");
    rig.engine.set_active(true);
}

#[test]
fn a_stale_handle_dropped_during_open_never_closes_the_new_project() {
    let rig = Rig::new("stale");
    let a = make_project(&rig.projects(), &Spec::default());
    let spec = Spec {
        folder: "2026-12-01 12.00.00 Other.sc",
        title: "Other",
        ..Spec::default()
    };
    let b = make_project(&rig.projects(), &spec);
    for i in 0..20 {
        let old = rig
            .engine
            .clone()
            .open_editor(a.to_string_lossy().into())
            .expect("open a");
        let dropper = std::thread::spawn(move || drop(old));
        let new = rig
            .engine
            .clone()
            .open_editor(b.to_string_lossy().into())
            .expect("open b");
        dropper.join().expect("drop thread");
        assert_eq!(
            state(&new)["title"],
            "Other",
            "the new project stays open ({i})"
        );
        new.close().expect("close");
    }
}

/// Desktop ADR-080 / iOS ADR-065: a camera take recorded in the phone editor goes on the camera
/// lane at the playhead as one undo step, under fresh ids, and a second take goes in too.
#[test]
fn camera_takes_are_added_in_the_editor() {
    let rig = Rig::new("takes");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let scratch = rig.projects().join(".takes-test");
    std::fs::create_dir_all(&scratch).expect("scratch");
    let size = sc_geometry::SizePx { w: 64, h: 64 };
    let take = |n: u32, at: i64| {
        let cam = format!("cam{n}.sctrk");
        let mic = format!("mic{n}.sctrk");
        write_video(&scratch, &cam, size, 1, 10 + n);
        write_audio(&scratch, &mic, &vec![0.1f32; 48_000]);
        json!({
            "camera": {"kind": "camera", "file": scratch.join(&cam), "first_sample_rec_ns": 0, "frames": 0, "dropped": 0},
            "mic": {"kind": "mic", "file": scratch.join(&mic), "first_sample_rec_ns": 0, "frames": 0, "dropped": 0},
            "device": {"id": "front-uid", "name": "Front Camera"},
            "t0_rec_ns": 0, "end_rec_ns": 1_000_000_000, "at_tl_ns": at
        })
    };
    let r = call(&s, "add_take", json!({ "take": take(1, 500_000_000) })).expect("add take");
    assert!(r["warnings"].as_array().expect("warnings").is_empty());
    let d = doc_of(&state(&s));
    let lane = d.camera_edl.as_ref().expect("the camera is unlinked");
    assert!(
        lane.clips
            .iter()
            .any(|c| c.source.as_deref() == Some("camera-2")),
        "{:?}",
        lane.clips
    );
    let p = ProjectV1::load(&dir).expect("saved");
    assert!(
        p.recording
            .tracks
            .iter()
            .any(|t| t.id == "camera-2" && t.take.as_deref() == Some("camera-2"))
    );
    assert!(
        p.recording
            .tracks
            .iter()
            .any(|t| t.take.as_deref() == Some("camera-2") && t.id.starts_with("mic"))
    );
    assert!(
        dir.join("tracks/camera-2.sctrk").exists(),
        "moved into tracks/"
    );
    let thumbs = rig
        .events
        .wait_for("editor-media", Duration::from_secs(20), |v| {
            v["take_thumbs"]["take"] == "camera-2"
                && v["take_thumbs"]["ready"]
                    .as_array()
                    .is_some_and(|r| !r.is_empty())
        })
        .expect("the take's own thumbnails");
    let step = thumbs["take_thumbs"]["step_ms"].as_i64().expect("step");
    assert!(
        dir.join(format!("thumbs/k-camera-2-{step}-0.png")).exists(),
        "{thumbs}"
    );
    assert!(
        dir.join("thumbs/peaks-take-camera-2-v1.bin").exists(),
        "the take's microphone has its own waveform"
    );

    call(&s, "add_take", json!({ "take": take(2, 1_500_000_000) })).expect("second take");
    let d = doc_of(&state(&s));
    let sources: Vec<_> = d
        .camera_edl
        .as_ref()
        .expect("lane")
        .clips
        .iter()
        .filter_map(|c| c.source.clone())
        .collect();
    assert!(
        sources.contains(&"camera-2".into()) && sources.contains(&"camera-3".into()),
        "{sources:?}"
    );

    let undone = doc_of(&call(&s, "undo", json!({})).expect("undo"));
    assert!(
        !undone
            .camera_edl
            .as_ref()
            .expect("lane")
            .clips
            .iter()
            .any(|c| c.source.as_deref() == Some("camera-3")),
        "one undo step removes the second take's clip"
    );
    s.close().expect("close");
}

/// What a full disk does: `project.json` can't be written once the files are in.
#[test]
fn what_was_recorded_stays_where_it_is_when_the_project_cannot_be_saved() {
    let rig = Rig::new("takes-unsaved");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let scratch = rig.projects().join(".takes-test");
    std::fs::create_dir_all(&scratch).expect("scratch");
    let size = sc_geometry::SizePx { w: 64, h: 64 };
    write_video(&scratch, "cam.sctrk", size, 1, 10);
    write_audio(&scratch, "mic.sctrk", &vec![0.1f32; 48_000]);
    let track = |kind: &str, file: &str| json!({"kind": kind, "file": scratch.join(file), "first_sample_rec_ns": 0, "frames": 0, "dropped": 0});
    let take = |at: i64| {
        json!({"take": {
            "camera": track("camera", "cam.sctrk"), "mic": track("mic", "mic.sctrk"),
            "t0_rec_ns": 0, "end_rec_ns": 1_000_000_000, "at_tl_ns": at
        }})
    };
    let voice = json!({"voice": {"mic": track("mic", "mic.sctrk"), "at_tl_ns": 0}});
    let tracks = || {
        std::fs::read_dir(dir.join("tracks"))
            .expect("tracks")
            .count()
    };
    let (before, doc) = (tracks(), doc_of(&state(&s)));
    let untouched = |what: &str| {
        assert!(scratch.join("cam.sctrk").exists(), "{what}: the camera");
        assert!(scratch.join("mic.sctrk").exists(), "{what}: the microphone");
        assert_eq!(tracks(), before, "{what}: nothing is left in the project");
        assert_eq!(doc_of(&state(&s)), doc, "{what}: nor on the timeline");
    };

    call(&s, "add_take", take(3_600_000_000_000)).expect_err("past the end");
    untouched("past the end");

    let file = dir.join(ProjectV1::FILE_NAME);
    let saved = std::fs::read(&file).expect("read");
    std::fs::remove_file(&file).expect("remove");
    std::fs::create_dir_all(file.join("in the way")).expect("block");
    call(&s, "add_take", take(0)).expect_err("a take");
    untouched("a take");
    call(&s, "add_voice", voice.clone()).expect_err("a voice-over");
    untouched("a voice-over");

    std::fs::remove_dir_all(&file).expect("unblock");
    std::fs::write(&file, saved).expect("restore");
    call(&s, "add_take", take(0)).expect("a take after all");
    write_audio(&scratch, "mic.sctrk", &vec![0.1f32; 48_000]);
    call(&s, "add_voice", voice).expect("a voice-over after all");
    s.close().expect("close");
}

#[test]
fn a_voice_over_goes_on_its_own_lane_and_its_voice_can_be_evened_out() {
    let rig = Rig::new("voice-over");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let scratch = rig.projects().join(".takes-test");
    std::fs::create_dir_all(&scratch).expect("scratch");
    write_audio(&scratch, "mic.sctrk", &vec![0.1f32; 48_000]);
    let file = scratch.join("mic.sctrk");
    let voice = json!({
        "mic": {"kind": "mic", "file": file, "first_sample_rec_ns": 0, "frames": 0, "dropped": 0},
        "device": {"id": "mic-uid", "name": "iPhone Microphone"},
        "at_tl_ns": 500_000_000
    });
    let st = call(&s, "add_voice", json!({ "voice": voice })).expect("add voice");
    let track = st["tracks"]
        .as_array()
        .and_then(|t| t.iter().find(|t| t["kind"] == "voice_over"))
        .expect("the voice-over is listed")
        .clone();
    assert_eq!(track["duration_ns"], 1_000_000_000, "{track}");
    let d = doc_of(&st);
    assert_eq!(d.sounds.len(), 1);
    assert_eq!(
        (d.sounds[0].start_tl_ns, d.sounds[0].len()),
        (500_000_000, 1_000_000_000)
    );
    assert!(!file.exists() && dir.join("tracks/voice-1.sctrk").exists());
    rig.events
        .wait_for("editor-media", Duration::from_secs(20), |v| {
            v["peaks"] == true && dir.join("thumbs/peaks-take-voice-1-v1.bin").exists()
        })
        .expect("its waveform");

    let on = call(
        &s,
        "sound_fix",
        json!({ "even_loudness": true, "less_noise": false }),
    )
    .expect("even loudness");
    assert!(doc_of(&on).sound_fix.even_loudness);
    assert!(
        dir.join("thumbs/voice-voice-1-v1.bin").exists(),
        "listened to before the switch changed anything"
    );
    call(&s, "undo", json!({})).expect("undo the switch");
    let undone = doc_of(&call(&s, "undo", json!({})).expect("undo the voice-over"));
    assert!(undone.sounds.is_empty() && !undone.sound_fix.even_loudness);
    s.close().expect("close");
}

/// Desktop ADR-085: the recording's markers come with the editor state, placed on the edited
/// timeline (a marker in a cut-out part is not shown).
#[test]
fn markers_show_where_they_are_on_the_timeline() {
    let rig = Rig::new("markers");
    let dir = make_project(&rig.projects(), &Spec::default());
    let mut p = ProjectV1::load(&dir).expect("load");
    p.recording.markers = serde_json::from_value(json!([
        {"id": "m1", "t_rec_ns": 500_000_000, "label": "Intro"},
        {"id": "m2", "t_rec_ns": 2_500_000_000i64}
    ]))
    .expect("markers");
    p.save(&dir).expect("save");
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let st = state(&s);
    let m = st["markers"].as_array().expect("markers");
    assert_eq!(m.len(), 2, "{st}");
    assert_eq!(m[0]["id"], "m1");
    assert_eq!(m[0]["tl_ns"], 500_000_000);
    assert_eq!(m[0]["label"], "Intro");
    let r = call(
        &s,
        "edit",
        json!({"op": {"op": "delete_range", "a_tl_ns": 0, "b_tl_ns": 1_000_000_000i64}}),
    )
    .expect("delete");
    let m = r["markers"].as_array().expect("markers after the edit");
    assert_eq!(m.len(), 1, "the cut-out marker is gone: {r}");
    assert_eq!(m[0]["id"], "m2");
    assert_eq!(m[0]["tl_ns"], 1_500_000_000i64);

    let marker = json!({"id": "m3", "t_rec_ns": 1_200_000_000i64, "label": " Setup "});
    let r = call(
        &s,
        "edit",
        json!({"op": {"op": "upsert_marker", "marker": marker}}),
    )
    .expect("add");
    assert_eq!(r["markers"][0]["label"], "Setup", "{r}");
    assert_eq!(r["chapters"]["text"], "0:00 Setup", "{r}");
    let r = call(
        &s,
        "edit",
        json!({"op": {"op": "delete_markers", "ids": ["m2", "m3"]}}),
    )
    .expect("remove");
    assert_eq!(r["markers"], json!([]));
    s.close().expect("close");
}

#[test]
fn an_earlier_version_comes_back_as_an_edit() {
    let rig = Rig::new("versions");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    assert_eq!(call(&s, "versions", json!({})).expect("none"), json!([]));
    let cut = json!({"op": {"op": "delete_range", "a_tl_ns": 0, "b_tl_ns": 1_000_000_000i64}});
    call(&s, "edit", cut).expect("cut");
    let list = call(&s, "versions", json!({})).expect("versions");
    assert_eq!(list.as_array().map(Vec::len), Some(1), "{list}");
    assert_eq!(list[0]["duration_ns"], 3_000_000_000i64);
    let r = call(&s, "restore_version", json!({"name": list[0]["name"]})).expect("restore");
    assert_eq!(doc_of(&r).duration(), 3_000_000_000);
    assert_eq!(r["can_undo"], true);
    let back = call(&s, "versions", json!({})).expect("versions");
    assert_eq!(
        back[0]["duration_ns"], 2_000_000_000i64,
        "what was there before is kept: {back}"
    );
    assert!(call(&s, "restore_version", json!({"name": "../x"})).is_err());
    s.close().expect("close");
}

#[test]
fn finding_text_to_hide_looks_through_the_whole_recording() {
    let rig = Rig::new("sensitive");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    assert_eq!(state(&s)["finds_text"], cfg!(target_os = "macos"));
    if cfg!(target_os = "macos") {
        let found = call(&s, "sensitive_find", json!({})).expect("search");
        assert_eq!(found, json!([]), "a drawn pattern has no text");
        let told = rig.events.named("sensitive-progress");
        assert!(told.iter().all(|p| p["fraction"].is_f64()) && !told.is_empty());
    }
    s.close().expect("close");
}

#[test]
fn one_frame_is_saved_as_a_picture() {
    let rig = Rig::new("frame");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let r = call(&s, "export_frame", json!({"tl_ns": 1_200_000_000i64})).expect("frame");
    let file = std::path::PathBuf::from(r["path"].as_str().expect("path"));
    assert!(file.is_file());
    let name = file.file_name().and_then(|n| n.to_str()).expect("name");
    assert!(name.ends_with("Synthetic at 0.01.2.png"), "{name}");
    rig.engine.set_active(false);
    assert!(call(&s, "export_frame", json!({"tl_ns": 0})).is_err());
    rig.engine.set_active(true);
    s.close().expect("close");
}

/// The Mac's `editor_zoom_to_clicks` for a project copied from it (desktop ADR-099).
#[test]
fn zoom_to_clicks_uses_the_macs_pointer_log() {
    let rig = Rig::new("clicks");
    let dir = make_project(&rig.projects(), &Spec::default());
    let open = || {
        rig.engine
            .clone()
            .open_editor(dir.to_string_lossy().into())
            .expect("open")
    };
    let s = open();
    assert_eq!(state(&s)["has_clicks"], false);
    let e = call(&s, "zoom_to_clicks", json!({})).expect_err("no clicks");
    assert!(e.contains("No clicks were recorded"), "{e}");
    s.close().expect("close");

    let mut p = ProjectV1::load(&dir).expect("load");
    p.recording.screen.segments[0].extra.insert(
        sc_core::pointer::SECTION_KEY.into(),
        json!({"x": 0.0, "y": 0.0, "w": 1000.0, "h": 500.0}),
    );
    p.save(&dir).expect("save");
    let press = |t: i64, b: u8| format!("{{\"t\":{t},\"x\":250.0,\"y\":250.0,\"b\":{b}}}\n");
    std::fs::write(
        dir.join(sc_core::pointer::FILE_NAME),
        press(1_000_000_000, 1) + &press(1_050_000_000, 0),
    )
    .expect("pointer log");
    let s = open();
    assert_eq!(state(&s)["has_clicks"], true);
    let r = call(&s, "zoom_to_clicks", json!({})).expect("zooms");
    let d = doc_of(&r);
    assert_eq!(d.zooms.len(), 1, "{r}");
    assert!(d.zooms[0].auto);
    assert!((d.zooms[0].focus_norm.x - 0.25).abs() < 1e-9, "{r}");
    s.close().expect("close");
}

#[test]
fn a_title_given_during_a_save_is_kept() {
    let rig = Rig::new("save-race");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let stop = std::sync::atomic::AtomicBool::new(false);
    std::thread::scope(|t| {
        t.spawn(|| {
            let mut i = 0u32;
            while !stop.load(std::sync::atomic::Ordering::Relaxed) {
                i += 1;
                edit(
                    &s,
                    &EditOp::SetTrackMix {
                        track_id: "mic".into(),
                        gain_db: f64::from(i % 7) - 8.0,
                        muted: i.is_multiple_of(2),
                    },
                );
                rig.engine.set_active(false);
                rig.engine.set_active(true);
            }
        });
        let lost: Vec<String> = (0..60)
            .map(|i| format!("Title {i}"))
            .filter(|title| {
                call(&s, "rename", json!({ "title": title })).expect("rename");
                state(&s)["title"] != json!(title)
                    || ProjectV1::load(&dir).expect("load").title != *title
            })
            .collect();
        stop.store(true, std::sync::atomic::Ordering::Relaxed);
        assert!(
            lost.is_empty(),
            "an autosave put back the old title: {lost:?}"
        );
    });
    s.close().expect("close");
}

/// Desktop ADR-103: the phone says what it leaves out of a later version's project, and keeps it.
#[test]
fn a_project_from_a_later_version_says_what_is_left_out() {
    let rig = Rig::new("newer");
    let dir = make_project(&rig.projects(), &Spec::default());
    let open = || {
        let dir = dir.to_string_lossy().into();
        rig.engine.clone().open_editor(dir).expect("open")
    };
    let s = open();
    assert_eq!(state(&s)["newer"], json!(null));
    s.close().expect("close");

    let uses = json!([{ "id": "from-the-future", "name": "music", "more": 1 }]);
    let mut p = ProjectV1::load(&dir).expect("load");
    p.extra.insert("uses".into(), uses.clone());
    p.save(&dir).expect("save");
    let s = open();
    let said = state(&s)["newer"].as_str().expect("a notice").to_string();
    assert!(said.contains("uses music, which"), "{said}");
    let o = call(&s, "export_options", json!({})).expect("options");
    assert_eq!(o["newer"], said);
    call(&s, "rename", json!({ "title": "Kept" })).expect("rename");
    s.close().expect("close");
    let saved = ProjectV1::load(&dir)
        .or_else(|_| {
            let moved = std::fs::read_dir(rig.projects()).expect("projects");
            let dir = moved
                .flatten()
                .map(|e| e.path())
                .find(|p| p.extension().is_some());
            ProjectV1::load(&dir.expect("the renamed project"))
        })
        .expect("load");
    assert_eq!(
        (saved.title.as_str(), &saved.extra["uses"]),
        ("Kept", &uses)
    );
}

/// Desktop ADR-121, ADR-122, ADR-124: a picture, a sound file and another recording go into the
/// open project, each as one undo step, and the app is told what to select.
#[test]
fn pictures_music_and_recordings_are_added() {
    let rig = Rig::new("additions");
    let dir = make_project(&rig.projects(), &Spec::default());
    let other = make_project(
        &rig.projects(),
        &Spec {
            title: "Second",
            folder: "2026-12-01 11.00.00 Second.sc",
            seconds: 2,
            mic: Some(quiet_speech(2, &[(0, 2000)])),
            ..Spec::default()
        },
    );
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let logo = rig.projects().join("logo.png");
    let size = SizePx { w: 40, h: 20 };
    let red = sc_core::image::RgbaImage {
        size,
        stride: 160,
        data: [255, 0, 0, 255].repeat(800),
    };
    std::fs::write(&logo, sc_text::encode_png(&red).expect("png")).expect("logo");

    s.seek(1_000_000_000);
    let st = call(&s, "add_picture", json!({ "path": logo })).expect("picture");
    let d = doc_of(&st);
    assert_eq!(st["added"]["picture"], json!(d.pictures[0].id));
    assert_eq!(
        (d.pictures[0].px, d.pictures[0].start_tl_ns),
        (size, 1_000_000_000)
    );
    assert!(dir.join(&d.pictures[0].file).is_file());
    std::fs::write(&logo, b"not a picture").expect("write");
    call(&s, "add_picture", json!({ "path": logo })).expect_err("not a picture");

    write_audio(&rig.projects(), "song.sctrk", &vec![0.1f32; 48_000]);
    let song = json!({ "path": rig.projects().join("song.sctrk"), "name": "Song" });
    let st = call(&s, "add_music", song).expect("music");
    let d = doc_of(&st);
    assert_eq!(st["added"]["sound"], json!(d.sounds[0].id));
    let track = st["tracks"].as_array().expect("tracks").last().cloned();
    let track = track.expect("a track");
    assert_eq!(
        (&track["kind"], &track["name"]),
        (&json!("music"), &json!("Song"))
    );
    assert_eq!(d.sounds[0].start_tl_ns, 1_000_000_000);
    assert!(!dir.join(".adding").exists(), "nothing is left over");
    call(&s, "add_music", json!({ "path": logo, "name": "x" })).expect_err("not a sound");
    assert!(!dir.join(".adding").exists());

    let name = other
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    let add = |part: &str, at: i64| {
        call(
            &s,
            "add_recording",
            json!({ "name": name, "part": part, "at_tl_ns": at }),
        )
    };
    let st = add("all", 3_000_000_000).expect("the whole recording");
    assert_eq!(doc_of(&st).duration(), 5_000_000_000);
    assert_eq!(
        st["joined"],
        json!([{ "start_rec_ns": 3_000_000_000i64, "title": "Second" }])
    );
    assert_eq!(st["rec_len_ns"], 5_000_000_000i64);
    let st = add("sound", 0).expect("its sound");
    let d = doc_of(&st);
    assert_eq!((d.duration(), d.sounds.len()), (5_000_000_000, 2));
    let st = add("camera", 0).expect("its camera");
    assert_eq!(doc_of(&st).duration(), 5_000_000_000);
    assert!(
        doc_of(&st).camera_edl.is_some(),
        "laid over on the camera lane"
    );
    let own = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    call(&s, "add_recording", json!({ "name": own, "at_tl_ns": 0 })).expect_err("itself");
    call(
        &s,
        "add_recording",
        json!({ "name": "../x.sc", "at_tl_ns": 0 }),
    )
    .expect_err("outside");

    for _ in 0..5 {
        call(&s, "undo", json!({})).expect("undo");
    }
    let d = doc_of(&state(&s));
    assert!(d.pictures.is_empty() && d.sounds.is_empty() && d.edl.clips.len() == 1);
    for _ in 0..5 {
        call(&s, "redo", json!({})).expect("redo");
    }
    s.close().expect("close");
    let p = ProjectV1::load(&dir).expect("saved");
    assert_eq!(
        (p.pictures.len(), p.sounds.len(), p.recording.joined.len()),
        (1, 2, 1)
    );
}

/// Desktop ADR-128 to ADR-134: stickers, sound effects and videos go in as one step each, and the
/// lists of effects get their pictures.
#[test]
fn stickers_effects_and_videos_are_added_to_the_open_project() {
    let rig = Rig::new("effects");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let st = state(&s);
    assert!(st["finds_people"].is_boolean());
    let file_of = |action: &str, args: Value| {
        let v = call(&s, action, args).unwrap_or_else(|e| panic!("{action}: {e}"));
        std::fs::read(v["path"].as_str().expect("a path")).expect("the file")
    };
    let picture = |bytes: &[u8]| sc_text::decode_image(bytes).expect("a picture").size;

    let groups = call(&s, "stickers", json!({})).expect("stickers");
    let groups = groups.as_array().expect("groups");
    assert!(groups.len() > 1);
    let id = |g: usize| groups[g]["items"][0]["id"].clone();
    for sticker in [id(0), id(groups.len() - 1)] {
        let px = picture(&file_of("sticker_picture", json!({ "id": sticker })));
        assert!((150..=160).contains(&px.w.max(px.h)), "{px:?}");
    }
    call(&s, "sticker_picture", json!({ "id": "../x" })).expect_err("no such sticker");
    assert_eq!(
        &file_of("effect_sound", json!({ "id": "pop" }))[..4],
        b"RIFF"
    );
    call(&s, "effect_sound", json!({ "id": "../../pop" })).expect_err("no such effect");

    s.seek(1_000_000_000);
    let st = call(&s, "add_sticker", json!({ "id": id(0) })).expect("sticker");
    let d = doc_of(&st);
    assert_eq!(st["added"]["picture"], json!(d.pictures[0].id));
    assert_eq!(d.pictures[0].extra["sticker"], id(0));
    let asset = d.pictures[0].file.clone();
    assert!(dir.join(&asset).is_file());

    let st = call(&s, "add_effect", json!({ "id": "pop" })).expect("effect");
    let d = doc_of(&st);
    assert_eq!(st["added"]["sound"], json!(d.sounds[0].id));
    assert_eq!(d.sounds[0].start_tl_ns, 1_000_000_000);
    s.seek(2_000_000_000);
    let st = call(&s, "add_effect", json!({ "id": "pop" })).expect("again");
    let d = doc_of(&st);
    assert_eq!(d.sounds.len(), 2);
    assert_eq!(
        d.sounds[0].track_id, d.sounds[1].track_id,
        "one file for both"
    );
    let effects = |st: &Value| {
        let tracks = st["tracks"].as_array().expect("tracks").clone();
        tracks.iter().filter(|t| t["effect"] == "pop").count()
    };
    assert_eq!(effects(&st), 1);
    call(&s, "add_effect", json!({ "id": "no" })).expect_err("no such effect");

    let screen = ProjectV1::load(&dir).expect("load").recording.tracks[0].clone();
    let video = rig.projects().join("film.sctrk");
    std::fs::copy(dir.join(&screen.file), &video).expect("copy");
    let film = json!({ "path": video, "video": video, "name": "Walk", "at_tl_ns": 0 });
    let st = call(&s, "add_video", film).expect("video");
    let d = doc_of(&st);
    let added = d
        .pictures
        .iter()
        .find(|p| p.film.is_some())
        .expect("a film");
    assert_eq!(st["added"]["picture"], json!(added.id));
    assert_eq!(added.start_tl_ns, 0);
    assert!(!dir.join(".adding").exists(), "nothing is left over");

    let v = call(&s, "add_asset", json!({ "path": dir.join(&asset) })).expect("asset");
    assert_eq!(v["file"], json!(asset));
    let strip = picture(&file_of("looks_strip", json!({ "asset": asset })));
    assert_eq!(
        (strip.w, strip.h),
        (216 * (sc_core::look::FILTERS.len() as u32 + 1), 216)
    );
    for bad in ["../project.json", "assets/../project.json", "project.json"] {
        call(&s, "looks_strip", json!({ "asset": bad })).expect_err(bad);
    }
    let whole = picture(&file_of("whole_screen", json!({ "rec_ns": 0 })));
    assert!(whole.w > 1 && whole.h > 1);

    let plain = file_of("cover", json!({}));
    let op = json!({ "op": "set_cover", "cover": { "file": asset } });
    std::thread::sleep(Duration::from_millis(20));
    call(&s, "edit", json!({ "op": op })).expect("cover");
    assert_ne!(file_of("cover", json!({})), plain);
    s.close().expect("close");
}

/// Desktop ADR-125: the screen, the camera and the sound as files that are equally long.
#[test]
fn separate_files_are_planned_and_their_sounds_written() {
    let rig = Rig::new("separate");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let mut settings = ExportSettings::for_format(Format::Mp4);
    settings.separate = true;
    let settings = serde_json::to_string(&settings).expect("json");
    let out = rig.projects().join("out");
    let run = s
        .start_separate_export(
            settings.clone(),
            "null".into(),
            out.to_string_lossy().into(),
        )
        .expect("start");
    let folder = PathBuf::from(run.folder());
    assert_eq!(folder.parent(), Some(out.as_path()));
    let names: Vec<String> = run
        .videos()
        .iter()
        .map(|v| v.rsplit('/').next().expect("name").to_string())
        .collect();
    assert_eq!(names, ["Screen.mp4", "Camera.mp4"]);
    assert_eq!(run.frames(), 90);
    for i in 0..2 {
        let v = run.start_video(i).expect("video");
        let info = v.info();
        assert_eq!((info.frames, info.has_audio), (90, false));
        assert!(v.next_video().expect("frame").is_some());
        v.cancel();
    }
    assert!(run.start_video(2).is_err());
    run.write_sounds().expect("sounds");
    let wav = std::fs::metadata(folder.join("Microphone.wav")).expect("the microphone");
    assert!(wav.len() > 3 * 48_000 * 8, "{} bytes", wav.len());
    run.finish();

    let gone = s
        .start_separate_export(
            settings,
            "[0, 1000000000]".into(),
            out.to_string_lossy().into(),
        )
        .expect("again");
    assert_ne!(PathBuf::from(gone.folder()), folder, "a folder of its own");
    assert_eq!(gone.frames(), 30);
    gone.cancel();
    assert!(gone.write_sounds().is_err());
    s.close().expect("close");
}
