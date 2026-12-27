//! Text to speech in the editor (ADR-116), with the real voice. `scripts/voice.sh host` makes it.

mod common;

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use common::{MS, Rig, Spec, call, make_project};
use sc_core::edit::Doc;
use sc_core::speech::Speech;
use sc_mobile::EditorSession;
use serde_json::{Value, json};

const TEXT: &str = "Open the app. Then press the green button.";

fn doc_of(v: &Value) -> Doc {
    serde_json::from_value(v["doc"].clone()).expect("doc")
}

fn open(rig: &Rig) -> (Arc<EditorSession>, PathBuf) {
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let voices = call(&s, "speech_voices", json!({})).expect("voices");
    assert_eq!(voices["ready"], true, "run scripts/voice.sh host");
    (s, dir)
}

fn asked(text: &str) -> Value {
    json!({ "text": text, "voice": "af_heart", "speed": 1.0, "say_as": [] })
}

/// What the speech that was just added says. The one it replaced stays listed, for Undo.
fn speech_of(st: &Value) -> Speech {
    let d = doc_of(st);
    let added = d
        .sounds
        .iter()
        .find(|s| st["added"]["sound"] == json!(s.id));
    let track = &added.expect("the added sound").track_id;
    let tracks = st["tracks"].as_array().expect("tracks");
    let one = tracks.iter().find(|t| t["id"] == json!(track));
    let one = one.expect("its track");
    assert_eq!(one["kind"], "voice_over");
    serde_json::from_value(one["speech"].clone()).expect("speech")
}

/// When word `w` of sentence `line` is heard on the timeline.
fn heard(d: &Doc, speech: &Speech, line: usize, w: usize) -> i64 {
    let at = speech.lines[line].words[w].start_ns;
    let s = d
        .sounds
        .iter()
        .find(|s| s.src_in_ns <= at && at < s.src_out_ns)
        .expect("the word is on the timeline");
    s.start_tl_ns + (at - s.src_in_ns) * i64::from(s.speed.den) / i64::from(s.speed.num)
}

#[test]
fn a_typed_text_is_heard_added_fitted_changed_and_captioned() {
    let rig = Rig::new("speech");
    let (s, dir) = open(&rig);
    let voices = call(&s, "speech_voices", json!({})).expect("voices");
    assert_eq!(voices["voices"].as_array().map(Vec::len), Some(15));

    let look = call(&s, "speech_look", json!({ "asked": asked(TEXT) })).expect("look");
    assert_eq!(look["lines"].as_array().map(Vec::len), Some(2));
    let listen = |line: usize| {
        let args = json!({ "asked": asked(TEXT), "line": line });
        let v = call(&s, "speech_listen", args).expect("listen");
        PathBuf::from(v["path"].as_str().expect("a path"))
    };
    let (first, second) = (listen(0), listen(1));
    assert_ne!(first, second, "one plays while the next is made");
    let wav = std::fs::read(&first).expect("the sentence");
    assert!(&wav[..4] == b"RIFF" && wav.len() > 24_000, "{}", wav.len());
    call(&s, "speech_close", json!({})).expect("close the sheet");
    assert!(!first.exists() && !second.exists());

    s.seek(500 * MS);
    let args = json!({ "asked": asked(TEXT), "captions": true });
    let st = call(&s, "speech_add", args).expect("add");
    let (d, speech) = (doc_of(&st), speech_of(&st));
    assert_eq!((d.sounds.len(), speech.lines.len()), (2, 2));
    assert_eq!(st["added"]["sound"], json!(d.sounds[0].id));
    assert_eq!(d.sounds[0].start_tl_ns, 500 * MS);
    assert!(d.sounds[1].start_tl_ns >= d.sounds[0].start_tl_ns + d.sounds[0].len());
    assert!(!d.text.is_empty(), "the answer has the captions too");
    assert!(!dir.join(".adding").exists());
    call(&s, "undo", json!({})).expect("undo");
    nothing_added(&s, &dir);
    let back = doc_of(&call(&s, "redo", json!({})).expect("redo"));
    assert_eq!((&back.sounds, &back.text), (&d.sounds, &d.text));

    let green = speech.lines[1]
        .words
        .iter()
        .position(|w| w.text == "green")
        .expect("green");
    let edit = |op: Value| call(&s, "edit", json!({ "op": op })).expect("edit");
    let moved = doc_of(&edit(json!({
        "op": "sync_sound", "id": d.sounds[1].id,
        "src_ns": speech.lines[1].words[green].start_ns, "at_tl_ns": 2_600 * MS,
    })));
    assert!((heard(&moved, &speech, 1, green) - 2_600 * MS).abs() < 2 * MS);
    let status = call(&s, "speech_status", json!({})).expect("status");
    assert_eq!(
        status["stale"], true,
        "the captions are where the word was: {status}"
    );
    let again = call(&s, "speech_caption", json!({})).expect("caption");
    assert_eq!(again["count"], json!(doc_of(&again).text.len()));
    let status = call(&s, "speech_status", json!({})).expect("status");
    assert_eq!(status["stale"], false);

    let fitted = doc_of(&edit(json!({
        "op": "fit_sound", "id": d.sounds[0].id, "end_tl_ns": 500 * MS + d.sounds[0].len() * 3 / 4,
    })));
    let one = fitted.sounds.iter().find(|x| x.id == d.sounds[0].id);
    let speed = one.expect("the first").speed;
    assert!(speed.num * 5 > speed.den * 6, "{speed:?}");

    let track = d.sounds[0].track_id.clone();
    let text = "Open the app. Then press the red button.";
    let args = json!({ "asked": asked(text), "instead": track });
    let st = call(&s, "speech_add", args).expect("change");
    assert_eq!(speech_of(&st).text, text);
    let shown: Vec<_> = doc_of(&st).text.into_iter().map(|t| t.content).collect();
    let shown = shown.join(" ");
    assert!(shown.contains("red") && !shown.contains("green"), "{shown}");

    let none = call(&s, "speech_uncaption", json!({})).expect("uncaption");
    assert!(doc_of(&none).text.is_empty());
    s.close().expect("close");
}

/// `args` in the background until it has made a sentence; then `then` runs beside it.
fn while_adding(rig: &Rig, s: &Arc<EditorSession>, then: impl FnOnce(&AtomicBool)) -> Value {
    let one = |n| format!("Sentence number {n} of many takes a while to say. ");
    let long: String = (1..=60).map(one).collect();
    let done = Arc::new(AtomicBool::new(false));
    let adding = {
        let (s, done, args) = (s.clone(), done.clone(), json!({ "asked": asked(&long) }));
        std::thread::spawn(move || {
            let added = call(&s, "speech_add", args);
            done.store(true, Ordering::SeqCst);
            added
        })
    };
    rig.events
        .wait_for("speech-progress", Duration::from_secs(60), |v| {
            v["fraction"].as_f64().is_some_and(|f| f > 0.0 && f < 1.0)
        })
        .expect("progress");
    then(&done);
    adding.join().expect("no panic").expect("no error")
}

fn nothing_added(s: &EditorSession, dir: &Path) {
    let st = call(s, "state", json!({})).expect("state");
    assert!(doc_of(&st).sounds.is_empty());
    assert_eq!(st["can_undo"], false);
    assert!(!dir.join(".adding").exists());
}

#[test]
fn adding_speech_can_be_stopped() {
    let rig = Rig::new("speech-stop");
    let (s, dir) = open(&rig);
    let added = while_adding(&rig, &s, |_| {
        call(&s, "speech_stop", json!({})).expect("stop");
    });
    assert_eq!(added, Value::Null);
    nothing_added(&s, &dir);
    s.close().expect("close");
}

/// The warning comes on the main thread, which must not wait for a sentence.
#[test]
fn a_memory_warning_does_not_wait_for_the_voice() {
    let rig = Rig::new("speech-memory");
    let (s, dir) = open(&rig);
    while_adding(&rig, &s, |done| {
        rig.engine.memory_warning();
        rig.engine.set_active(false);
        assert!(!done.load(Ordering::SeqCst), "it waited until all was said");
        rig.engine.set_active(true);
        call(&s, "speech_stop", json!({})).expect("stop");
    });
    nothing_added(&s, &dir);
    let args = json!({ "asked": asked(TEXT), "line": 0 });
    let heard = call(&s, "speech_listen", args).expect("the voice opens again");
    assert!(heard["path"].is_string());
    s.close().expect("close");
}
