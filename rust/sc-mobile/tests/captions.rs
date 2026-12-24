//! docs/PLAN.md M10.1 and M10.4: the caption actions with a fake transcript (no microphone,
//! model or network). Generate, one-step undo, remove, editing keeps the `caption` key,
//! regenerate after a cut, and the cached transcript.

mod common;

use std::path::PathBuf;
use std::sync::Arc;

use common::{MS, Rig, Spec, call, make_project};
use sc_core::edit::{Doc, EditOp};
use sc_core::project::TextItem;
use sc_mobile::EditorSession;
use serde_json::{Value, json};

fn doc_of(v: &Value) -> Doc {
    serde_json::from_value(v["doc"].clone()).expect("doc")
}

fn state(s: &EditorSession) -> Value {
    call(s, "state", json!({})).expect("state")
}

/// Recording-time words in the G.6 shape `SCSpeech.Transcriber` writes.
pub fn transcript() -> Value {
    json!({
        "v": 1,
        "locale": "en-US",
        "words": [
            { "start_ns": 100 * MS, "end_ns": 400 * MS, "text": "Hello" },
            { "start_ns": 450 * MS, "end_ns": 800 * MS, "text": "there," },
            { "start_ns": 850 * MS, "end_ns": 1_100 * MS, "text": "friend." },
            { "start_ns": 1_600 * MS, "end_ns": 1_900 * MS, "text": "How" },
            { "start_ns": 1_950 * MS, "end_ns": 2_200 * MS, "text": "are" },
            { "start_ns": 2_250 * MS, "end_ns": 2_600 * MS, "text": "you?" },
        ],
    })
}

fn captions(d: &Doc) -> Vec<&TextItem> {
    d.text
        .iter()
        .filter(|t| t.extra.contains_key("caption"))
        .collect()
}

fn open(rig: &Rig, spec: &Spec) -> (Arc<EditorSession>, PathBuf) {
    let dir = make_project(&rig.projects(), spec);
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    (s, dir)
}

fn plain_text() -> TextItem {
    let mut t = TextItem::new(0, 1_000 * MS, "Title");
    t.id = "title".into();
    t
}

#[test]
fn status_names_the_mic_track_and_nothing_cached() {
    let rig = Rig::new("cap-status");
    let (s, _) = open(&rig, &Spec::default());
    let st = call(&s, "captions_status", json!({})).expect("status");
    assert_eq!(st["available"], true);
    assert_eq!(st["track"], "mic");
    assert_eq!(st["cached"], json!([]));
    assert_eq!(st["count"], 0);
    assert_eq!(st["captions"], Value::Null);
    assert_eq!(st["regenerate"], false);
    assert_eq!(st["fingerprint"].as_str().map(str::len), Some(64));
}

#[test]
fn no_sound_means_no_track_and_no_audio() {
    let rig = Rig::new("cap-silent");
    let (s, _) = open(
        &rig,
        &Spec {
            mic: None,
            ..Spec::default()
        },
    );
    let st = call(&s, "captions_status", json!({})).expect("status");
    assert_eq!(st["available"], true);
    assert_eq!(st["track"], Value::Null);
    let e = call(&s, "captions_audio", json!({})).expect_err("no sound");
    assert!(e.contains("no sound"), "{e}");
    assert!(call(&s, "captions_audio", json!({ "track": "screen" })).is_err());
}

#[test]
fn audio_is_a_16k_mono_wav_of_the_mic_in_recording_time() {
    let rig = Rig::new("cap-wav");
    let (s, dir) = open(&rig, &Spec::default());
    let r = call(&s, "captions_audio", json!({})).expect("audio");
    assert_eq!(r["track"], "mic");
    assert_eq!(r["sample_rate"], 16_000);
    assert_eq!(r["duration_ns"], 3_000 * MS);
    let path = PathBuf::from(r["path"].as_str().expect("path"));
    assert_eq!(path, dir.join("thumbs/speech-mic.wav"));
    let b = std::fs::read(&path).expect("wav");
    assert_eq!(&b[0..4], b"RIFF");
    assert_eq!(&b[8..12], b"WAVE");
    assert_eq!(u16::from_le_bytes([b[22], b[23]]), 1, "mono");
    assert_eq!(u32::from_le_bytes([b[24], b[25], b[26], b[27]]), 16_000);
    assert_eq!(u16::from_le_bytes([b[34], b[35]]), 16, "16-bit");
    let data = u32::from_le_bytes([b[40], b[41], b[42], b[43]]) as usize;
    assert_eq!(data, 3 * 16_000 * 2, "three seconds of recording time");
    assert_eq!(b.len(), 44 + data);
    let peak = |from_ms: usize, to_ms: usize| {
        b[44 + from_ms * 32..44 + to_ms * 32]
            .chunks(2)
            .map(|c| i16::from_le_bytes([c[0], c[1]]).unsigned_abs())
            .max()
            .unwrap_or(0)
    };
    let (loud, quiet) = (peak(600, 1_100), peak(1_300, 1_900));
    assert!(
        loud > quiet * 10,
        "the mic's loud span (500-1200 ms) is where it was recorded: {loud} vs {quiet}"
    );
}

#[test]
fn generate_undo_remove_and_edit() {
    let rig = Rig::new("cap-generate");
    let (s, dir) = open(&rig, &Spec::default());
    call(
        &s,
        "edit",
        json!({ "op": EditOp::UpsertText { item: plain_text() } }),
    )
    .expect("plain text");
    let before = doc_of(&state(&s));

    call(&s, "captions_audio", json!({})).expect("audio");
    let r = call(&s, "captions_apply", json!({ "transcript": transcript() })).expect("apply");
    assert_eq!(r["count"], 2);
    assert_eq!(r["locale"], "en-US");
    assert_eq!(r["track"], "mic");
    let d = doc_of(&r);
    let caps = captions(&d);
    assert_eq!(caps.len(), 2);
    assert_eq!(caps[0].content, "Hello there, friend.");
    assert_eq!(caps[1].content, "How are you?");
    assert_eq!(caps[0].start_tl_ns, 100 * MS);
    assert_eq!(caps[0].extra["caption"]["track"], "mic");
    assert_eq!(caps[0].extra["caption"]["locale"], "en-US");
    assert_eq!(
        caps[0].extra["caption"]["words"][0],
        json!([0, 300 * MS, "Hello"])
    );
    assert_eq!(
        caps[0].anim.in_.as_ref().map(|a| a.kind.as_str()),
        Some("words")
    );
    assert!(caps[0].transform.center_norm.y > 0.75, "bottom centre");
    assert!(d.text.iter().any(|t| t.id == "title"), "plain text stays");

    let st = call(&s, "captions_status", json!({})).expect("status");
    assert_eq!(st["count"], 2);
    assert_eq!(st["cached"], json!(["en-US"]));
    assert_eq!(st["regenerate"], false);
    assert_eq!(st["captions"]["fingerprint"], st["fingerprint"]);
    assert_eq!(st["captions"]["track"], "mic");
    assert_eq!(st["captions"]["v"], 1);
    assert!(dir.join("thumbs/transcript-v1-mic-en-US.json").is_file());
    assert!(
        !dir.join("thumbs/speech-mic.wav").exists(),
        "the WAV goes once the transcript is in"
    );

    let again = call(&s, "captions_apply", json!({ "transcript": transcript() })).expect("again");
    assert_eq!(captions(&doc_of(&again)).len(), 2, "replaced, not added");

    call(&s, "undo", json!({})).expect("undo");
    call(&s, "undo", json!({})).expect("undo");
    assert_eq!(doc_of(&state(&s)), before, "one undo step per generate");
    call(&s, "redo", json!({})).expect("redo");
    assert_eq!(captions(&doc_of(&state(&s))).len(), 2);

    let mut item = captions(&doc_of(&state(&s)))[0].clone();
    item.content = "Hello there, my friend.".into();
    let edited = call(&s, "edit", json!({ "op": EditOp::UpsertText { item } })).expect("edit");
    let d = doc_of(&edited);
    let fixed = d
        .text
        .iter()
        .find(|t| t.content == "Hello there, my friend.")
        .expect("edited caption");
    assert_eq!(fixed.extra["caption"]["locale"], "en-US", "the key stays");
    assert_eq!(captions(&d).len(), 2);

    let with_caps = doc_of(&state(&s));
    let r = call(&s, "captions_remove", json!({})).expect("remove");
    assert_eq!(r["removed"], 2);
    let d = doc_of(&r);
    assert!(captions(&d).is_empty());
    assert!(d.text.iter().any(|t| t.id == "title"), "plain text stays");
    assert!(!d.output.extra.contains_key("captions"));
    call(&s, "undo", json!({})).expect("undo");
    assert_eq!(doc_of(&state(&s)), with_caps, "one undo step per remove");
}

#[test]
fn regenerate_after_a_cut_uses_the_cache() {
    let rig = Rig::new("cap-regen");
    let (s, dir) = open(&rig, &Spec::default());
    call(&s, "captions_apply", json!({ "transcript": transcript() })).expect("apply");
    call(
        &s,
        "edit",
        json!({ "op": EditOp::DeleteRange { a_tl_ns: 0, b_tl_ns: 1_300 * MS } }),
    )
    .expect("cut");
    let st = call(&s, "captions_status", json!({})).expect("status");
    assert_eq!(st["regenerate"], true, "the clips changed");
    assert_ne!(st["captions"]["fingerprint"], st["fingerprint"]);

    assert!(!dir.join("thumbs/speech-mic.wav").exists());
    let r = call(&s, "captions_apply", json!({ "locale": "en-US" })).expect("regenerate");
    let d = doc_of(&r);
    let caps = captions(&d);
    assert_eq!(caps.len(), 1, "the cut words are gone");
    assert_eq!(caps[0].content, "How are you?");
    assert_eq!(
        caps[0].start_tl_ns,
        300 * MS,
        "1600 ms less the 1300 ms cut"
    );
    let st = call(&s, "captions_status", json!({})).expect("status");
    assert_eq!(st["regenerate"], false);

    let e = call(&s, "captions_apply", json!({ "locale": "fr-FR" })).expect_err("no cache");
    assert!(e.contains("generate captions first"), "{e}");
    assert!(call(&s, "captions_apply", json!({})).is_err());
    let bad = json!({ "v": 1, "locale": "../x", "words": [] });
    assert!(call(&s, "captions_apply", json!({ "transcript": bad })).is_err());
}

#[test]
fn captions_survive_save_and_reopen() {
    let rig = Rig::new("cap-reopen");
    let (s, dir) = open(&rig, &Spec::default());
    call(&s, "captions_apply", json!({ "transcript": transcript() })).expect("apply");
    s.close().expect("close");
    let p = sc_core::project::ProjectV1::load(&dir).expect("load");
    assert_eq!(
        p.text
            .iter()
            .filter(|t| t.extra.contains_key("caption"))
            .count(),
        2
    );
    assert_eq!(p.output.extra["captions"]["locale"], "en-US");
}

fn id_of(dir: &std::path::Path) -> String {
    sc_core::project::ProjectV1::load(dir).expect("load").id
}

fn app(rig: &Rig, action: &str, args: Value) -> Value {
    let reply = rig
        .engine
        .app(action.into(), args.to_string())
        .expect(action);
    serde_json::from_str(&reply).expect("json")
}

#[test]
fn a_new_recording_is_captioned_once_also_after_a_rename() {
    let rig = Rig::new("cap-new");
    let dir = make_project(&rig.projects(), &Spec::default());
    let id = json!({ "project_id": id_of(&dir) });
    let audio = app(&rig, "new_captions_audio", id.clone());
    assert_eq!(audio["track"], "mic");
    assert!(std::path::Path::new(audio["path"].as_str().expect("path")).is_file());

    let name = dir.file_name().expect("name").to_string_lossy();
    let moved = app(
        &rig,
        "library_rename",
        json!({ "name": name, "title": "Renamed meanwhile" }),
    );
    let now = PathBuf::from(moved["dir"].as_str().expect("dir"));
    assert_ne!(now, dir);

    let args =
        json!({ "project_id": id["project_id"], "track": "mic", "transcript": transcript() });
    let made = app(&rig, "new_captions_apply", args.clone());
    assert_eq!(made["waiting"], false);
    assert_eq!(made["count"], 2);
    assert_eq!(made["dir"], json!(now));
    let p = sc_core::project::ProjectV1::load(&now).expect("load");
    assert_eq!(p.output.extra["captions"]["locale"], "en-US");
    assert!(!sc_core::captions::wav_path(&now, sc_core::project::TrackKind::Mic).exists());

    assert_eq!(app(&rig, "new_captions_audio", id), Value::Null);
    assert_eq!(app(&rig, "new_captions_apply", args)["count"], 0);
}

#[test]
fn captions_for_the_open_recording_are_one_undo_step() {
    let rig = Rig::new("cap-new-open");
    let (s, dir) = open(&rig, &Spec::default());
    let before = doc_of(&state(&s));
    let args = json!({ "project_id": id_of(&dir), "track": "mic", "transcript": transcript() });
    rig.events.clear();
    assert_eq!(app(&rig, "new_captions_apply", args.clone())["count"], 2);
    assert_eq!(
        rig.events.named("editor-doc").len(),
        1,
        "the editor shows them"
    );
    assert_eq!(captions(&doc_of(&state(&s))).len(), 2);
    call(&s, "undo", json!({})).expect("undo");
    assert_eq!(doc_of(&state(&s)), before);
}

#[test]
fn a_deleted_or_silent_recording_needs_no_captions() {
    let rig = Rig::new("cap-new-gone");
    let gone = json!({ "project_id": "nobody" });
    assert_eq!(app(&rig, "new_captions_audio", gone), Value::Null);
    let args = json!({ "project_id": "nobody", "track": "mic", "transcript": transcript() });
    assert_eq!(app(&rig, "new_captions_apply", args)["count"], 0);
}

#[test]
fn a_recording_in_use_makes_its_captions_wait() {
    let rig = Rig::new("cap-new-wait");
    let dir = make_project(&rig.projects(), &Spec::default());
    let held = sc_core::folder::ProjectLock::acquire(&dir).expect("lock");
    let args = json!({ "project_id": id_of(&dir), "track": "mic", "transcript": transcript() });
    assert_eq!(
        app(&rig, "new_captions_apply", args.clone())["waiting"],
        true
    );
    drop(held);
    assert_eq!(app(&rig, "new_captions_apply", args)["count"], 2);
}
