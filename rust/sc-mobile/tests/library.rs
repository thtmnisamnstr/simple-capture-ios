mod common;

use common::{Rig, Spec, TempDir, make_project, projects_dir};
use sc_core::folder::ProjectLock;
use sc_core::project::{ProjectState, ProjectV1};
use serde_json::json;

#[test]
fn library_lists_renames_and_trashes() {
    let rig = Rig::new("library");
    let a = make_project(&rig.projects(), &Spec::default());
    let spec = Spec {
        folder: "2026-12-02 09.30.00 Newer.sc",
        title: "Newer",
        ..Spec::default()
    };
    let b = make_project(&rig.projects(), &spec);
    std::fs::create_dir_all(rig.projects().join("not a project")).expect("dir");

    let lib = rig.app("library", json!({})).expect("library");
    assert_eq!(lib["root"], json!(rig.projects()));
    assert!(lib["free_bytes"].is_null());
    let items = lib["items"].as_array().expect("items");
    assert_eq!(items.len(), 2);
    assert_eq!(items[0]["dir"], json!(b), "newest first");
    assert_eq!(items[1]["title"], "Synthetic");
    assert_eq!(items[1]["state"], "finalized");
    assert_eq!(items[1]["duration_ns"], 3_000_000_000i64);
    assert_eq!(items[1]["has_camera"], true);
    assert!(items[1]["bytes"].as_u64().expect("bytes") > 0);

    let name = a.file_name().expect("name").to_string_lossy().into_owned();
    let item = rig
        .app("library_item", json!({ "name": name }))
        .expect("item");
    assert_eq!(item["title"], "Synthetic");
    assert!(rig.app("library_item", json!({ "name": "../x" })).is_err());
    assert!(
        rig.app("library_item", json!({ "name": "nope.sc" }))
            .is_err()
    );

    rig.events.clear();
    let r = rig
        .app(
            "library_rename",
            json!({ "name": name, "title": "Weekly update" }),
        )
        .expect("rename");
    let moved = rig.projects().join("2026-12-01 10.00.00 Weekly update.sc");
    assert_eq!(r["dir"], json!(moved));
    assert!(moved.is_dir() && !a.exists());
    assert_eq!(
        ProjectV1::load(&moved).expect("load").title,
        "Weekly update"
    );
    assert!(!rig.events.named("library-changed").is_empty());
    assert!(
        rig.events
            .named("project-renamed")
            .iter()
            .any(|e| e["to"] == json!(moved))
    );

    let p = rig
        .app(
            "poster",
            json!({ "name": "2026-12-01 10.00.00 Weekly update.sc" }),
        )
        .expect("poster");
    let png = std::path::PathBuf::from(p["path"].as_str().expect("path"));
    assert!(png.is_file() && png.ends_with("thumbs/poster-v1.png"));

    rig.events.clear();
    let r = rig
        .app(
            "library_trash",
            json!({ "name": "2026-12-01 10.00.00 Weekly update.sc" }),
        )
        .expect("trash");
    assert!(r.is_null());
    assert!(!moved.exists());
    assert!(!rig.events.named("library-changed").is_empty());
    let lib = rig.app("library", json!({})).expect("library");
    assert_eq!(lib["items"].as_array().map(Vec::len), Some(1));
}

#[test]
fn a_take_in_progress_is_left_alone() {
    let rig = Rig::new("busy");
    let dir = make_project(&rig.projects(), &Spec::default());
    let mut p = ProjectV1::load(&dir).expect("load");
    p.state = ProjectState::Recording;
    p.save(&dir).expect("save");
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    let held = ProjectLock::acquire(&dir).expect("lock");
    let e = rig
        .app("library_trash", json!({ "name": name }))
        .expect_err("busy");
    assert!(e.contains("in progress"), "{e}");
    assert!(dir.is_dir());
    assert!(
        rig.engine
            .clone()
            .open_editor(dir.to_string_lossy().into())
            .is_err()
    );
    drop(held);
    rig.app("library_trash", json!({ "name": name }))
        .expect("a take nobody writes can be deleted");
}

#[test]
fn launch_clears_stale_locks_and_recovers() {
    let tmp = TempDir::new("launch");
    let projects = projects_dir(tmp.path());
    std::fs::create_dir_all(&projects).expect("projects");
    let dir = make_project(&projects, &Spec::default());
    std::fs::write(
        dir.join(sc_core::folder::LOCK_FILE_NAME),
        format!("{} stale\n", std::process::id()),
    )
    .expect("lock");
    let spec = Spec {
        folder: "2026-12-01 13.00.00 Crashed.sc",
        ..Spec::default()
    };
    let crashed = make_project(&projects, &spec);
    let mut p = ProjectV1::load(&crashed).expect("load");
    p.state = ProjectState::Recording;
    p.recording.stop_host_ns = None;
    for s in &mut p.recording.screen.segments {
        s.end_rec_ns = None;
        s.end_reason = None;
    }
    p.save(&crashed).expect("save");

    let rig = common::Rig::in_dir(tmp);
    assert!(
        !dir.join(sc_core::folder::LOCK_FILE_NAME).exists(),
        "the stale lock is gone"
    );
    let report = rig.app("recovery_report", json!({})).expect("report");
    let reports = report.as_array().expect("reports");
    assert_eq!(reports.len(), 1, "{report}");
    assert_eq!(reports[0]["dir"], json!(crashed));
    assert_eq!(reports[0]["outcome"], "recovered", "{report}");
    let item = rig
        .app(
            "library_item",
            json!({ "name": "2026-12-01 13.00.00 Crashed.sc" }),
        )
        .expect("item");
    assert_eq!(item["state"], "recovered");
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    rig.app("library_trash", json!({ "name": name }))
        .expect("an unlocked project can be deleted");
}

#[test]
fn fonts_and_camera_key_from_the_app() {
    let rig = Rig::new("fonts");
    let f = rig.app("fonts", json!({})).expect("fonts");
    assert!(
        f["bundled"]
            .as_array()
            .expect("bundled")
            .iter()
            .any(|x| x["name"] == "Inter")
    );
    let k = rig.app("default_camera_key", json!({})).expect("key");
    assert_eq!(k["shape"], "circle");
    assert!(rig.app("nope", json!({})).is_err());
}

#[test]
fn unreadable_folders_are_listed_and_can_be_deleted() {
    let rig = Rig::new("unreadable");
    make_project(&rig.projects(), &Spec::default());
    let broken = rig.projects().join("2026-12-01 08.00.00 Broken.sc");
    std::fs::create_dir_all(&broken).expect("broken");
    std::fs::write(broken.join(ProjectV1::FILE_NAME), b"{ not json").expect("broken json");
    let newer = rig.projects().join("2026-12-01 07.00.00 Newer.sc");
    std::fs::create_dir_all(&newer).expect("newer");
    std::fs::write(
        newer.join(ProjectV1::FILE_NAME),
        br#"{"schema_version": 2, "id": "x"}"#,
    )
    .expect("newer json");
    std::fs::create_dir_all(rig.projects().join(".sc-incoming")).expect("incoming");

    let lib = rig.app("library", json!({})).expect("library");
    let items = lib["items"].as_array().expect("items");
    assert_eq!(items.len(), 3, "{lib}");
    let by = |title: &str| {
        items
            .iter()
            .find(|i| i["title"] == title)
            .unwrap_or_else(|| panic!("{title} listed: {lib}"))
    };
    assert!(by("Synthetic").get("unreadable").is_none());
    let b = by("2026-12-01 08.00.00 Broken");
    assert_eq!(b["state"], "damaged");
    assert!(
        b["unreadable"]
            .as_str()
            .is_some_and(|w| w.starts_with("This recording can't be read")),
        "{b}"
    );
    assert_eq!(
        by("2026-12-01 07.00.00 Newer")["unreadable"],
        "This recording was made by a newer version of simple-capture."
    );

    let item = rig
        .app(
            "library_item",
            json!({ "name": "2026-12-01 08.00.00 Broken.sc" }),
        )
        .expect("item");
    assert!(item.is_null(), "{item}");
    assert!(
        rig.engine
            .clone()
            .open_editor(broken.to_string_lossy().into())
            .is_err()
    );

    rig.events.clear();
    rig.app(
        "library_trash",
        json!({ "name": "2026-12-01 08.00.00 Broken.sc" }),
    )
    .expect("an unreadable folder can be deleted");
    assert!(!broken.exists());
    assert!(!rig.events.named("library-changed").is_empty());
}

#[test]
fn a_project_with_missing_track_files_does_not_open() {
    let rig = Rig::new("missing");
    let dir = make_project(&rig.projects(), &Spec::default());
    std::fs::remove_file(dir.join("tracks/camera.sctrk")).expect("remove camera");
    let e = match rig.engine.clone().open_editor(dir.to_string_lossy().into()) {
        Ok(_) => panic!("a project with a missing track opened"),
        Err(e) => e.to_string(),
    };
    assert!(
        e.contains("This recording is missing files: tracks/camera.sctrk"),
        "{e}"
    );
}
