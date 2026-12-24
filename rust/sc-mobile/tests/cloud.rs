//! ADR-098: two phones that share a stand-in folder copy a project from one to the other.

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use common::{Rig, Spec, TempDir, make_project};
use sc_core::edit::EditOp;
use sc_core::project::ProjectV1;
use serde_json::{Value, json};

fn app(rig: &Rig, action: &str, args: Value) -> Result<Value, String> {
    rig.engine
        .app(action.into(), args.to_string())
        .map(|r| serde_json::from_str(&r).expect("json"))
        .map_err(|e| e.to_string())
}

fn setup(rig: &Rig, folder: &Path, id: &str) {
    let args = json!({ "folder": folder, "device_id": id, "device_name": format!("{id}'s phone") });
    app(rig, "cloud_setup", args).expect("setup");
}

fn finished(rig: &Rig) -> Value {
    let until = Instant::now() + Duration::from_secs(20);
    loop {
        let s = app(rig, "cloud_status", json!({})).expect("status");
        if s["running"].is_null() && !s["last"].is_null() {
            return s;
        }
        assert!(Instant::now() < until, "still copying: {s}");
        std::thread::sleep(Duration::from_millis(10));
    }
}

fn name(dir: &Path) -> String {
    dir.file_name().expect("name").to_string_lossy().into()
}

#[test]
fn a_project_goes_from_one_phone_to_another() {
    let cloud = TempDir::new("cloud-folder");
    let (a, b) = (Rig::new("cloud-a"), Rig::new("cloud-b"));
    let dir = make_project(&a.projects(), &Spec::default());
    let made = ProjectV1::load(&dir).expect("load");

    let off = app(&a, "cloud_put", json!({ "name": name(&dir) }));
    assert!(off.is_err_and(|e| e.contains("Turn on iCloud first")));

    setup(&a, cloud.path(), "a");
    app(&a, "cloud_put", json!({ "name": name(&dir) })).expect("put");
    let s = finished(&a);
    assert_eq!(s["last"]["ok"], true, "{s}");
    assert_eq!(s["items"][0]["mine"], true);
    assert_eq!(s["items"][0]["in_library"], true);

    setup(&b, cloud.path(), "b");
    let there = app(&b, "cloud_status", json!({})).expect("status");
    let item = &there["items"][0];
    assert_eq!(item["device_name"], "a's phone");
    assert_eq!(
        (&item["mine"], &item["in_library"]),
        (&json!(false), &json!(false))
    );

    app(&b, "cloud_take", json!({ "item": item["name"] })).expect("take");
    let s = finished(&b);
    let landed = s["last"]["dir"].as_str().unwrap_or_else(|| panic!("{s}"));
    let got = ProjectV1::load(Path::new(landed)).expect("landed");
    assert_eq!(got.title, made.title);
    assert!(got.missing_files(Path::new(landed)).is_empty());
    assert_eq!(s["items"], json!([]), "the copy leaves iCloud");
    b.events
        .wait_for("cloud-changed", Duration::from_secs(5), |v| {
            v["op"] == "take"
        });
    assert_eq!(b.events.named("library-changed").len(), 1);
    assert!(a.events.named("library-changed").is_empty());
}

#[test]
fn an_open_project_is_saved_before_it_is_copied() {
    let cloud = TempDir::new("cloud-open");
    let rig = Rig::new("cloud-open");
    let dir = make_project(&rig.projects(), &Spec::default());
    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let before = std::fs::read(dir.join("project.json")).expect("before");
    let cut = EditOp::Split {
        at_tl_ns: 1_000 * common::MS,
        track: None,
    };
    common::call(&s, "edit", json!({ "op": cut })).expect("split");
    setup(&rig, cloud.path(), "a");
    app(&rig, "cloud_put", json!({ "name": name(&dir) })).expect("put");
    let st = finished(&rig);
    let copy = cloud
        .path()
        .join("Outbox")
        .join(st["items"][0]["name"].as_str().expect("name"))
        .join("files");
    let copied = std::fs::read(copy.join("project.json")).expect("copied");
    assert_ne!(copied, before, "the cut is in the copy");
    assert_eq!(
        copied,
        std::fs::read(dir.join("project.json")).expect("here")
    );
}
