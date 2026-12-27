//! docs/PLAN.md G.4: real examples of every event payload and action result (decode fixtures)
//! and exhaustive values of every type Swift sends back inside an op (round-trip fixtures),
//! written to tests/fixtures/ for the Swift mirror tests.

mod common;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::Duration;

use common::{Rig, Spec, TempDir, call, eventually, full, make_project, projects_dir};
use sc_core::edit::{Clipboard, Edge, EditOp, Track};
use sc_core::project::{ProjectState, ProjectV1};
use sc_export::{ExportProgress, ExportState};
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::{Value, json};

const APP: &str = "/var/mobile/Containers/Data/Application/APP";

fn fixtures_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures")
}

fn is_uuid(s: &str) -> bool {
    s.len() == 36
        && s.char_indices().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => c == '-',
            _ => c.is_ascii_hexdigit(),
        })
}

/// Machine paths, random ids and clock readings become fixed values, so a rerun rewrites
/// nothing and the committed files stay put.
struct Norm {
    swaps: Vec<(String, String)>,
    ids: HashMap<String, String>,
}

impl Norm {
    fn new(root: &Path) -> Norm {
        let mut swaps = Vec::new();
        for r in [
            root.to_path_buf(),
            Path::new("/private").join(root.strip_prefix("/").unwrap_or(root)),
        ] {
            let r = r.to_string_lossy().into_owned();
            swaps.push((format!("{r}/Projects"), format!("{APP}/Documents")));
            swaps.push((
                format!("{r}/Data"),
                format!("{APP}/Library/Application Support"),
            ));
            swaps.push((format!("{r}/Tmp"), format!("{APP}/tmp")));
            swaps.push((r, APP.into()));
        }
        swaps.sort_by_key(|(from, _)| std::cmp::Reverse(from.len()));
        Norm {
            swaps,
            ids: HashMap::new(),
        }
    }

    fn swap(&mut self, from: &str, to: &str) {
        self.swaps.insert(0, (from.into(), to.into()));
    }

    fn value(&mut self, v: Value) -> Value {
        match v {
            Value::String(s) => Value::String(self.string(s)),
            Value::Array(a) => Value::Array(a.into_iter().map(|x| self.value(x)).collect()),
            Value::Object(o) => Value::Object(
                o.into_iter()
                    .map(|(k, x)| {
                        let x = match (k.as_str(), &x) {
                            ("modified_s", Value::Number(_)) => json!(1_764_583_200u64),
                            ("bytes", Value::Number(_)) => json!(1_048_576u64),
                            ("first_frame_ms", Value::Number(_)) => json!(40),
                            ("frames_presented", Value::Number(_)) => json!(12),
                            ("created_at", Value::String(_)) => json!("2026-12-01T10:00:00+00:00"),
                            _ => self.value(x),
                        };
                        (k, x)
                    })
                    .collect(),
            ),
            other => other,
        }
    }

    fn string(&mut self, s: String) -> String {
        if is_uuid(&s) {
            let n = self.ids.len() + 1;
            return self
                .ids
                .entry(s)
                .or_insert_with(|| format!("00000000-0000-4000-8000-{n:012}"))
                .clone();
        }
        let mut s = s;
        for (from, to) in &self.swaps {
            if s.contains(from.as_str()) {
                s = s.replace(from.as_str(), to);
            }
        }
        s
    }
}

fn write_raw(name: &str, v: &Value) {
    let mut text = serde_json::to_string_pretty(v).expect("json");
    text.push('\n');
    std::fs::create_dir_all(fixtures_dir()).expect("fixtures folder");
    let path = fixtures_dir().join(format!("{name}.json"));
    if std::fs::read_to_string(&path).ok().as_deref() != Some(text.as_str()) {
        std::fs::write(&path, text).expect("write fixture");
    }
}

fn write(name: &str, root: &Path, v: &Value) {
    write_with(name, Norm::new(root), v);
}

fn write_with(name: &str, mut norm: Norm, v: &Value) {
    let v = norm.value(v.clone());
    write_raw(name, &v);
}

fn state_doc(s: &sc_mobile::EditorSession) -> Value {
    call(s, "state", json!({})).expect("state")["doc"].clone()
}

fn last(rig: &Rig, event: &str) -> Value {
    rig.events
        .named(event)
        .pop()
        .unwrap_or_else(|| panic!("no {event} event"))
}

#[cfg(target_os = "macos")]
mod layer {
    use std::ffi::c_void;

    #[link(name = "QuartzCore", kind = "framework")]
    unsafe extern "C" {}

    #[link(name = "objc", kind = "dylib")]
    unsafe extern "C" {
        fn objc_getClass(name: *const std::ffi::c_char) -> *mut c_void;
        fn sel_registerName(name: *const std::ffi::c_char) -> *mut c_void;
        fn objc_msgSend();
    }

    type Send0 = unsafe extern "C" fn(*mut c_void, *mut c_void) -> *mut c_void;

    fn send(receiver: *mut c_void, selector: &std::ffi::CStr) -> *mut c_void {
        // SAFETY: objc_msgSend called through the signature of a no-argument method that
        // returns an object, which `new` and `release` both are (release returns void, ignored).
        unsafe {
            let f: Send0 = std::mem::transmute(objc_msgSend as unsafe extern "C" fn());
            f(receiver, sel_registerName(selector.as_ptr()))
        }
    }

    /// A `CAMetalLayer` outside any window, released by `Drop`.
    pub struct MetalLayer(pub *mut c_void);

    impl MetalLayer {
        pub fn new() -> MetalLayer {
            // SAFETY: looking up a class by its C name.
            let cls = unsafe { objc_getClass(c"CAMetalLayer".as_ptr()) };
            assert!(!cls.is_null(), "CAMetalLayer class");
            MetalLayer(send(cls, c"new"))
        }
    }

    impl Drop for MetalLayer {
        fn drop(&mut self) {
            send(self.0, c"release");
        }
    }
}

#[test]
fn decode_fixtures_for_every_event_and_action() {
    let tmp = TempDir::new("fixtures");
    let root = tmp.path().to_path_buf();
    let projects = projects_dir(&root);
    std::fs::create_dir_all(&projects).expect("projects");
    let dir = make_project(&projects, &Spec::default());
    let crashed_spec = Spec {
        folder: "2026-12-01 09.00.00 Crashed.sc",
        title: "Crashed",
        camera: false,
        ..Spec::default()
    };
    let crashed = make_project(&projects, &crashed_spec);
    let mut p = ProjectV1::load(&crashed).expect("load");
    p.state = ProjectState::Recording;
    p.recording.stop_host_ns = None;
    for s in &mut p.recording.screen.segments {
        s.end_rec_ns = None;
        s.end_reason = None;
    }
    p.save(&crashed).expect("save");
    let rig = Rig::in_dir(tmp);
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();

    tracing::info!(project = "Synthetic", "fixture log line");
    let log = rig
        .events
        .wait_for("engine-log", Duration::from_secs(2), |v| {
            v["message"]
                .as_str()
                .is_some_and(|m| m.starts_with("fixture log line"))
        })
        .expect("engine-log");
    write("event-engine-log", &root, &log);

    write(
        "app-recovery-report",
        &root,
        &rig.app("recovery_report", json!({})).expect("recovery"),
    );
    write(
        "app-library",
        &root,
        &rig.app("library", json!({})).expect("library"),
    );
    write(
        "app-library-item",
        &root,
        &rig.app("library_item", json!({ "name": name }))
            .expect("item"),
    );
    write(
        "app-library-item-recovered",
        &root,
        &rig.app(
            "library_item",
            json!({ "name": "2026-12-01 09.00.00 Crashed.sc" }),
        )
        .expect("recovered item"),
    );
    write(
        "app-fonts",
        &root,
        &rig.app("fonts", json!({})).expect("fonts"),
    );
    write(
        "app-default-camera-key",
        &root,
        &rig.app("default_camera_key", json!({})).expect("key"),
    );
    write(
        "app-export-options",
        &root,
        &rig.app("export_options", json!({ "name": name }))
            .expect("options"),
    );
    let (_, custom) = full::export_settings().remove(0);
    write(
        "app-export-preset-save",
        &root,
        &rig.app(
            "export_preset_save",
            json!({ "name": "Phone 1080", "settings": custom }),
        )
        .expect("preset save"),
    );
    write(
        "app-export-preset-delete",
        &root,
        &rig.app("export_preset_delete", json!({ "name": "Nope" }))
            .expect("preset delete"),
    );
    write(
        "app-poster",
        &root,
        &rig.app("poster", json!({ "name": name })).expect("poster"),
    );
    write(
        "app-compose-still",
        &root,
        &rig.app("compose_still", json!({ "name": name }))
            .expect("compose still"),
    );

    rig.events.clear();
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    write("event-editor-open", &root, &last(&rig, "editor-open"));
    let peaks = rig
        .events
        .wait_for("editor-media", Duration::from_secs(20), |v| {
            v["peaks"] == true
        })
        .expect("peaks");
    write("event-editor-media-peaks", &root, &peaks);
    let thumbs = rig
        .events
        .wait_for("editor-media", Duration::from_secs(20), |v| {
            v["thumbs"]["ready"]
                .as_array()
                .is_some_and(|r| !r.is_empty())
        })
        .expect("thumbs");
    write("event-editor-media-thumbs", &root, &thumbs);
    let cthumbs = rig
        .events
        .wait_for("editor-media", Duration::from_secs(20), |v| {
            v["camera_thumbs"]["ready"]
                .as_array()
                .is_some_and(|r| !r.is_empty())
        })
        .expect("camera thumbs");
    write("event-editor-media-camera-thumbs", &root, &cthumbs);

    rig.events.clear();
    full::put_picture_file(&dir);
    let mut key = full::camera_key();
    key.t_rec_ns = 0;
    key.visible = true;
    for op in [
        EditOp::UpsertText {
            item: full::text_item(full::linear_fill()),
        },
        EditOp::UpsertRedaction {
            item: full::redaction(),
        },
        EditOp::UpsertZoom { item: full::zoom() },
        EditOp::UpsertMarker {
            marker: full::marker(),
        },
        EditOp::UpsertAnnotation {
            item: full::annotation(),
        },
        EditOp::SetCameraKey {
            overlay_id: "cam0".into(),
            key,
        },
        EditOp::SetSegmentFraming {
            segment_id: "s0".into(),
            framing: Some(full::segment_framing()),
        },
        EditOp::SetTrackMix {
            track_id: "mic".into(),
            gain_db: -3.0,
            muted: false,
        },
        EditOp::Split {
            at_tl_ns: 2_000_000_000,
            track: None,
        },
        EditOp::UpsertPicture {
            item: full::picture(),
        },
        EditOp::SetFades {
            in_ns: 500_000_000,
            out_ns: 1_000_000_000,
        },
        EditOp::SetVoiceEffect {
            track_id: "mic".into(),
            effect: Some(sc_core::voice_effect::VoiceEffect::Echo),
        },
        EditOp::SetCover {
            cover: Some(full::cover()),
        },
        EditOp::SetCameraLook {
            overlay_id: "cam0".into(),
            look: Some(full::look()),
        },
        EditOp::SetCameraCutout {
            overlay_id: "cam0".into(),
            cutout: Some(full::cutout(sc_core::cutout::Behind::Nothing)),
        },
        EditOp::SetCameraTurn {
            overlay_id: "cam0".into(),
            quarter_turns: 1,
        },
    ] {
        call(&s, "edit", json!({ "op": op })).expect("edit");
    }
    let second = state_doc(&s)["edl"]["clips"][1]["id"].clone();
    let last_clip = || vec![second.as_str().expect("an id").to_string()];
    for op in [
        EditOp::SetRamp {
            ids: last_clip(),
            ramp: Some(full::ramp()),
        },
        EditOp::SetReversed {
            ids: last_clip(),
            reversed: true,
        },
        EditOp::SetCrop {
            ids: last_clip(),
            crop: Some(full::crop()),
        },
        EditOp::SetLook {
            ids: last_clip(),
            look: Some(full::look()),
        },
        EditOp::SetCutout {
            ids: last_clip(),
            cutout: Some(full::cutout(sc_core::cutout::Behind::Blur { amount: 0.5 })),
        },
    ] {
        call(&s, "edit", json!({ "op": op })).expect("effect");
    }
    write(
        "editor-effects",
        &root,
        &call(&s, "effects", json!({})).expect("effects"),
    );
    write(
        "editor-stickers",
        &root,
        &call(&s, "stickers", json!({})).expect("stickers"),
    );
    write(
        "editor-sticker-picture",
        &root,
        &call(&s, "sticker_picture", json!({ "id": "star" })).expect("sticker"),
    );
    let second = state_doc(&s)["edl"]["clips"][1]["id"].clone();
    let slide =
        json!({ "op": "set_transition", "ids": [second], "transition": full::transition() });
    call(&s, "edit", json!({ "op": slide })).expect("transition");
    let r = call(
        &s,
        "edit",
        json!({ "op": EditOp::SetLinked { linked: false } }),
    )
    .expect("unlink");
    write("editor-edit", &root, &r);
    write("event-editor-doc", &root, &last(&rig, "editor-doc"));
    let r = call(
        &s,
        "edit",
        json!({ "op": EditOp::SetLinked { linked: false } }),
    )
    .expect("same");
    write("editor-edit-unchanged", &root, &r);
    write(
        "editor-undo",
        &root,
        &call(&s, "undo", json!({})).expect("undo"),
    );
    write(
        "editor-redo",
        &root,
        &call(&s, "redo", json!({})).expect("redo"),
    );
    write(
        "editor-seal",
        &root,
        &call(&s, "seal", json!({})).expect("seal"),
    );
    write(
        "editor-copy",
        &root,
        &call(
            &s,
            "copy",
            json!({ "range": { "a_tl_ns": 0, "b_tl_ns": 500_000_000 } }),
        )
        .expect("copy"),
    );
    write(
        "editor-paste",
        &root,
        &call(&s, "paste", json!({ "at_tl_ns": 3_000_000_000i64 })).expect("paste"),
    );
    write(
        "editor-cut",
        &root,
        &call(
            &s,
            "cut",
            json!({ "range": { "a_tl_ns": 3_000_000_000i64, "b_tl_ns": 3_500_000_000i64 } }),
        )
        .expect("cut"),
    );
    write(
        "editor-silences",
        &root,
        &call(&s, "silences", json!({ "min_ms": 300, "pad_ms": 50 })).expect("silences"),
    );
    let png = root.join("Tmp/background.png");
    let img = sc_core::image::RgbaImage {
        size: sc_geometry::SizePx { w: 8, h: 8 },
        stride: 32,
        data: [40u8, 90, 160, 255].repeat(64),
    };
    std::fs::write(&png, sc_text::encode_png(&img).expect("png")).expect("write png");
    write(
        "editor-background-image",
        &root,
        &call(
            &s,
            "background_image",
            json!({ "path": png.to_string_lossy() }),
        )
        .expect("background"),
    );
    write(
        "editor-fonts",
        &root,
        &call(&s, "fonts", json!({})).expect("fonts"),
    );
    write(
        "editor-captions-audio",
        &root,
        &call(&s, "captions_audio", json!({})).expect("captions_audio"),
    );
    let transcript = json!({ "v": 1, "locale": "en-US", "words": [
        { "start_ns": 100_000_000, "end_ns": 400_000_000, "text": "Hello" },
        { "start_ns": 450_000_000, "end_ns": 800_000_000, "text": "there." },
    ] });
    write(
        "editor-captions-apply",
        &root,
        &call(&s, "captions_apply", json!({ "transcript": transcript })).expect("captions_apply"),
    );
    write(
        "editor-captions-status",
        &root,
        &call(&s, "captions_status", json!({})).expect("captions_status"),
    );
    write(
        "editor-captions-remove",
        &root,
        &call(&s, "captions_remove", json!({})).expect("captions_remove"),
    );
    let asked = json!({
        "text": "Hello from simple-capture. Привет!\n\nAnother paragraph.",
        "voice": "af_heart", "speed": 1.0, "say_as": [],
    });
    for (name, action, args) in [
        ("editor-speech-voices", "speech_voices", json!({})),
        (
            "editor-speech-look",
            "speech_look",
            json!({ "asked": asked }),
        ),
        ("editor-speech-status", "speech_status", json!({})),
    ] {
        write(name, &root, &call(&s, action, args).expect(action));
    }
    write_raw("track-speech", &json!(full::speech()));
    call(&s, "undo", json!({})).expect("undo remove");
    call(&s, "undo", json!({})).expect("undo apply");
    write(
        "editor-export-options",
        &root,
        &call(&s, "export_options", json!({})).expect("options"),
    );
    let mp4 = sc_export::settings::ExportSettings::for_format(sc_export::settings::Format::Mp4);
    write(
        "editor-export-estimate",
        &root,
        &call(
            &s,
            "export_estimate",
            json!({ "settings": mp4, "out_path": root.join("Tmp/export.mp4") }),
        )
        .expect("estimate"),
    );

    rig.events.clear();
    write(
        "editor-play",
        &root,
        &call(&s, "play", json!({ "from_tl_ns": 1_000_000_000 })).expect("play"),
    );
    let playing = rig.events.named("editor-playhead");
    write("event-editor-playhead", &root, &playing[0]);
    let mut paused = call(&s, "pause", json!({})).expect("pause");
    paused["playhead_tl_ns"] = json!(1_250_000_000);
    write("editor-pause", &root, &paused);

    #[cfg(target_os = "macos")]
    {
        rig.events.clear();
        let layer = layer::MetalLayer::new();
        s.attach_layer(layer.0 as u64, 640, 360).expect("attach");
        let frame = rig
            .events
            .wait_for("editor-frame", Duration::from_secs(10), |_| true)
            .expect("an editor-frame after attaching a layer");
        assert_eq!(frame["native"], true);
        for (what, id) in [("text", "text-1"), ("pictures", "picture-1")] {
            let drawn = frame[what].as_array();
            assert!(
                drawn.is_some_and(|t| t.iter().any(|x| x["id"] == id)),
                "{frame}"
            );
        }
        write("event-editor-frame", &root, &frame);
        s.resize(320, 180);
        assert!(
            rig.events
                .wait_for("editor-frame", Duration::from_secs(10), |v| {
                    v["canvas_px"]["w"] == 320
                })
                .is_some()
        );
        rig.engine.set_active(false);
        rig.engine.set_active(true);
        s.detach_layer();
        drop(layer);
        assert!(eventually(Duration::from_secs(5), || {
            call(&s, "state", json!({}))
                .is_ok_and(|st| st["frames_presented"].as_u64().is_some_and(|n| n >= 2))
        }));
    }

    write(
        "editor-state",
        &root,
        &call(&s, "state", json!({})).expect("state"),
    );

    rig.events.clear();
    write(
        "editor-rename",
        &root,
        &call(&s, "rename", json!({ "title": "Fixture take" })).expect("rename"),
    );
    write(
        "event-project-renamed",
        &root,
        &last(&rig, "project-renamed"),
    );
    write(
        "event-library-changed",
        &root,
        &last(&rig, "library-changed"),
    );
    s.close().expect("close");

    let moved = rig.projects().join("2026-12-01 10.00.00 Fixture take.sc");
    assert!(moved.is_dir());
    write(
        "app-library-rename",
        &root,
        &rig.app(
            "library_rename",
            json!({ "name": "2026-12-01 10.00.00 Fixture take.sc", "title": "Fixture" }),
        )
        .expect("library rename"),
    );
    write(
        "app-library-trash",
        &root,
        &rig.app(
            "library_trash",
            json!({ "name": "2026-12-01 10.00.00 Fixture.sc" }),
        )
        .expect("trash"),
    );
    let newer = rig.projects().join("2026-12-01 07.00.00 Newer.sc");
    std::fs::create_dir_all(&newer).expect("newer");
    std::fs::write(
        newer.join(ProjectV1::FILE_NAME),
        br#"{"schema_version": 2, "id": "x"}"#,
    )
    .expect("newer json");
    write(
        "app-library-unreadable",
        &root,
        &rig.app("library", json!({}))
            .expect("library with unreadable folders"),
    );
    std::fs::remove_dir_all(&newer).expect("remove newer");
    let from_mac = Spec {
        folder: "2026-12-01 11.00.00 From Mac.sc",
        title: "From Mac",
        ..Spec::default()
    };
    let staged = make_project(
        &rig.projects().join(".sc-incoming").join("fixture"),
        &from_mac,
    );
    write(
        "app-library-land",
        &root,
        &rig.app(
            "library_land",
            json!({ "staged": staged, "name": from_mac.folder }),
        )
        .expect("land"),
    );
    let demo = rig
        .app(
            "debug_make_demo",
            json!({ "seconds": 2, "sctrk": true, "camera": true }),
        )
        .expect("demo");
    let mut norm = Norm::new(&root);
    let folder = Path::new(demo["dir"].as_str().expect("dir"))
        .file_name()
        .expect("folder")
        .to_string_lossy()
        .into_owned();
    norm.swap(&folder, "2026-12-01 10.00.00 Demo.sc");
    write_with("app-debug-make-demo", norm, &demo);

    let id = format!("{APP}/Documents/2026-12-01 10.00.00 Synthetic.sc");
    for (name, st) in [
        ("preparing", ExportState::Preparing),
        ("rendering", ExportState::Rendering),
        ("finalizing", ExportState::Finalizing),
        (
            "done",
            ExportState::Done {
                path: PathBuf::from(format!("{APP}/tmp/Synthetic.mp4")),
            },
        ),
        ("canceled", ExportState::Canceled),
        (
            "failed",
            ExportState::Failed {
                error: "the writer stopped".into(),
            },
        ),
    ] {
        write_raw(
            &format!("event-export-state-{name}"),
            &sc_export::dto::export_state(&id, &st),
        );
    }
    write_raw(
        "event-export-progress",
        &sc_export::dto::export_progress(
            &id,
            &ExportProgress {
                frames_done: 45,
                frames_total: 90,
                fps: 58.5,
                eta_s: Some(0.8),
            },
        ),
    );
    write_raw(
        "event-export-progress-no-eta",
        &sc_export::dto::export_progress(
            &id,
            &ExportProgress {
                frames_done: 0,
                frames_total: 90,
                fps: 0.0,
                eta_s: None,
            },
        ),
    );
}

fn round_trip<T: Serialize + DeserializeOwned + PartialEq + std::fmt::Debug>(name: &str, v: &T) {
    let j = serde_json::to_value(v).expect("encode");
    let back: T = serde_json::from_value(j.clone()).expect("decode");
    assert_eq!(&back, v, "{name} survives a Rust round trip");
    write_raw(&format!("roundtrip-{name}"), &j);
}

#[test]
fn round_trip_fixtures_with_every_field_set() {
    round_trip("text-item", &full::text_item(full::linear_fill()));
    round_trip("text-item-solid-fill", &full::text_item(full::solid_fill()));
    round_trip("redaction", &full::redaction());
    round_trip("zoom", &full::zoom());
    round_trip("annotation", &full::annotation());
    round_trip(
        "annotation-later-kind",
        &sc_core::project::Annotation {
            kind: sc_core::project::AnnotationKind::Other("spiral".into()),
            ..full::annotation()
        },
    );
    for (name, bg) in full::backgrounds() {
        round_trip(&format!("canvas-{name}"), &full::canvas(bg));
    }
    round_trip("camera-key", &full::camera_key());
    round_trip("segment-framing", &full::segment_framing());
    round_trip("speed", &full::speed());
    round_trip("picture", &full::picture());
    round_trip("picture-film", &full::film());
    round_trip("crop", &full::crop());
    round_trip("look", &full::look());
    round_trip("ramp", &full::ramp());
    for (name, behind) in full::behinds() {
        round_trip(&format!("cutout-{name}"), &full::cutout(behind));
    }
    round_trip("sound", &full::sound());
    for (name, st) in full::export_settings() {
        round_trip(&format!("export-settings-{name}"), &st);
    }
}

/// One example of each `EditOp`, in the shape `call("edit", {"op": …})` takes.
#[test]
fn edit_op_examples() {
    let clip = sc_core::project::Clip {
        id: "clip-1".into(),
        src_in_rec_ns: 0,
        src_out_rec_ns: 1_000_000_000,
        speed: full::speed(),
        muted: true,
        hidden: false,
        source: Some("camera-2".into()),
        transition: Some(full::transition()),
        fx: full::effects(),
        extra: Default::default(),
    };
    let ids = || vec!["clip-1".to_string()];
    let ops: Vec<(&str, EditOp)> = vec![
        (
            "add-camera-take",
            EditOp::AddCameraTake {
                track_id: "camera-2".into(),
                at_tl_ns: 12_000_000_000,
                src_in_rec_ns: 85_000_000,
                src_out_rec_ns: 30_085_000_000,
                key: Some(sc_core::project::CameraKey::default_placement()),
                speed: None,
                muted: false,
                fx: Default::default(),
            },
        ),
        (
            "split",
            EditOp::Split {
                at_tl_ns: 1_000_000_000,
                track: Some(Track::Camera),
            },
        ),
        (
            "trim",
            EditOp::Trim {
                clip_id: "clip-1".into(),
                edge: Edge::End,
                rec_ns: 900_000_000,
            },
        ),
        (
            "delete_range",
            EditOp::DeleteRange {
                a_tl_ns: 100,
                b_tl_ns: 200,
            },
        ),
        (
            "delete_ranges",
            EditOp::DeleteRanges {
                ranges: vec![(100, 200), (300, 400)],
            },
        ),
        (
            "delete_clips",
            EditOp::DeleteClips {
                ids: vec!["clip-1".into()],
            },
        ),
        (
            "paste",
            EditOp::Paste {
                at_tl_ns: 0,
                clipboard: Clipboard {
                    clips: vec![clip],
                    text: vec![full::text_item(full::solid_fill())],
                    pictures: vec![full::picture()],
                    track: Some(Track::Screen),
                },
            },
        ),
        (
            "duplicate",
            EditOp::Duplicate {
                ids: vec!["clip-1".into()],
            },
        ),
        (
            "move_clip",
            EditOp::MoveClip {
                id: "clip-1".into(),
                to_index: 2,
            },
        ),
        (
            "set_speed",
            EditOp::SetSpeed {
                ids: vec!["clip-1".into()],
                speed: full::speed(),
            },
        ),
        (
            "set_muted",
            EditOp::SetMuted {
                ids: vec!["clip-1".into()],
                muted: true,
            },
        ),
        (
            "set_camera_key",
            EditOp::SetCameraKey {
                overlay_id: "cam0".into(),
                key: full::camera_key(),
            },
        ),
        (
            "delete_camera_key",
            EditOp::DeleteCameraKey {
                overlay_id: "cam0".into(),
                t_rec_ns: 1_500_000_000,
            },
        ),
        (
            "set_camera_static",
            EditOp::SetCameraStatic {
                overlay_id: "cam0".into(),
                key: full::camera_key(),
            },
        ),
        (
            "set_track_mix",
            EditOp::SetTrackMix {
                track_id: "mic".into(),
                gain_db: -6.0,
                muted: true,
            },
        ),
        (
            "set_canvas",
            EditOp::SetCanvas {
                canvas: full::canvas(full::backgrounds().remove(1).1),
            },
        ),
        (
            "upsert_text",
            EditOp::UpsertText {
                item: full::text_item(full::linear_fill()),
            },
        ),
        (
            "delete_text",
            EditOp::DeleteText {
                ids: vec!["text-1".into()],
            },
        ),
        (
            "upsert_redaction",
            EditOp::UpsertRedaction {
                item: full::redaction(),
            },
        ),
        (
            "delete_redactions",
            EditOp::DeleteRedactions {
                ids: vec!["blur-1".into()],
            },
        ),
        (
            "add_redactions",
            EditOp::AddRedactions {
                items: vec![full::redaction()],
            },
        ),
        (
            "upsert_marker",
            EditOp::UpsertMarker {
                marker: full::marker(),
            },
        ),
        (
            "delete_markers",
            EditOp::DeleteMarkers {
                ids: vec!["marker-1".into()],
            },
        ),
        ("upsert_zoom", EditOp::UpsertZoom { item: full::zoom() }),
        (
            "delete_zooms",
            EditOp::DeleteZooms {
                ids: vec!["zoom-1".into()],
            },
        ),
        (
            "upsert_annotation",
            EditOp::UpsertAnnotation {
                item: full::annotation(),
            },
        ),
        (
            "delete_annotations",
            EditOp::DeleteAnnotations {
                ids: vec!["draw-1".into()],
            },
        ),
        ("set_linked", EditOp::SetLinked { linked: false }),
        (
            "upsert_picture",
            EditOp::UpsertPicture {
                item: full::picture(),
            },
        ),
        (
            "delete_pictures",
            EditOp::DeletePictures {
                ids: vec!["picture-1".into()],
            },
        ),
        (
            "upsert_sound",
            EditOp::UpsertSound {
                item: full::sound(),
            },
        ),
        (
            "repeat_sound",
            EditOp::RepeatSound {
                id: "sound-1".into(),
            },
        ),
        (
            "sync_sound",
            EditOp::SyncSound {
                id: "sound-1".into(),
                src_ns: 1_200_000_000,
                at_tl_ns: 3_000_000_000,
            },
        ),
        (
            "fit_sound",
            EditOp::FitSound {
                id: "sound-1".into(),
                end_tl_ns: 4_000_000_000,
            },
        ),
        (
            "set_transition",
            EditOp::SetTransition {
                ids: vec!["clip-2".into()],
                transition: Some(full::transition()),
            },
        ),
        (
            "set_transition_cut",
            EditOp::SetTransition {
                ids: vec!["clip-2".into()],
                transition: None,
            },
        ),
        (
            "set_fades",
            EditOp::SetFades {
                in_ns: 500_000_000,
                out_ns: 1_000_000_000,
            },
        ),
        (
            "set_reversed",
            EditOp::SetReversed {
                ids: ids(),
                reversed: true,
            },
        ),
        (
            "set_ramp",
            EditOp::SetRamp {
                ids: ids(),
                ramp: Some(full::ramp()),
            },
        ),
        (
            "set_ramp_none",
            EditOp::SetRamp {
                ids: ids(),
                ramp: None,
            },
        ),
        (
            "set_crop",
            EditOp::SetCrop {
                ids: ids(),
                crop: Some(full::crop()),
            },
        ),
        (
            "set_look",
            EditOp::SetLook {
                ids: ids(),
                look: Some(full::look()),
            },
        ),
        (
            "set_cutout",
            EditOp::SetCutout {
                ids: ids(),
                cutout: Some(full::cutout(sc_core::cutout::Behind::Nothing)),
            },
        ),
        (
            "set_camera_look",
            EditOp::SetCameraLook {
                overlay_id: "cam0".into(),
                look: Some(full::look()),
            },
        ),
        (
            "set_camera_cutout",
            EditOp::SetCameraCutout {
                overlay_id: "cam0".into(),
                cutout: None,
            },
        ),
        (
            "set_camera_turn",
            EditOp::SetCameraTurn {
                overlay_id: "cam0".into(),
                quarter_turns: 3,
            },
        ),
        (
            "split_picture",
            EditOp::SplitPicture {
                id: "picture-1".into(),
                at_tl_ns: 500_000_000,
            },
        ),
        (
            "set_caption_look",
            EditOp::SetCaptionLook {
                id: Some("karaoke".into()),
                like: None,
            },
        ),
        (
            "set_voice_effect",
            EditOp::SetVoiceEffect {
                track_id: "mic".into(),
                effect: Some(sc_core::voice_effect::VoiceEffect::Robot),
            },
        ),
        (
            "set_cover",
            EditOp::SetCover {
                cover: Some(full::cover()),
            },
        ),
        ("set_cover_none", EditOp::SetCover { cover: None }),
        (
            "slide_clip",
            EditOp::SlideClip {
                id: "clip-1".into(),
                by_tl_ns: -250_000_000,
            },
        ),
        (
            "set_segment_framing",
            EditOp::SetSegmentFraming {
                segment_id: "s0".into(),
                framing: Some(full::segment_framing()),
            },
        ),
        (
            "set_segment_framing_default",
            EditOp::SetSegmentFraming {
                segment_id: "s0".into(),
                framing: None,
            },
        ),
    ];
    for (name, op) in ops {
        round_trip(&format!("editop-{}", name.replace('_', "-")), &op);
    }
}

#[test]
fn placeholder_is_gone() {
    assert!(!fixtures_dir().join("_placeholder.json").exists());
}
