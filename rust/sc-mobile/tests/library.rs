mod common;

use common::{Rig, Spec, TempDir, make_project, projects_dir};
use std::path::{Path, PathBuf};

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

    // ADR-067: it waits in Recently Deleted, comes back, and goes for good when emptied.
    let bin = rig.app("library_deleted", json!({})).expect("deleted");
    let items = bin["items"].as_array().expect("items");
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["title"], "Weekly update");
    assert!(items[0]["deleted_at_s"].as_u64().expect("when") > 0);
    rig.events.clear();
    let back = rig
        .app(
            "library_restore",
            json!({ "name": "2026-12-01 10.00.00 Weekly update.sc" }),
        )
        .expect("restore");
    assert_eq!(back["dir"], json!(moved));
    assert!(moved.is_dir());
    assert!(!rig.events.named("library-changed").is_empty());
    rig.app(
        "library_trash",
        json!({ "name": "2026-12-01 10.00.00 Weekly update.sc" }),
    )
    .expect("trash again");
    let n = rig.app("library_purge", json!({})).expect("purge");
    assert_eq!(n["deleted"], 1);
    let bin = rig.app("library_deleted", json!({})).expect("deleted");
    assert_eq!(bin["items"].as_array().map(Vec::len), Some(0));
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

/// ADR-059: a project a Mac sent lands in the Library; the same content again is `already`;
/// the same id with other content gets a fresh id and its own folder; a broken copy is refused.
#[test]
fn a_project_from_the_mac_lands_once() {
    let rig = Rig::new("land");
    let incoming = rig.projects().join(".sc-incoming");
    let stage = |n: &str| {
        let dir = make_project(&incoming.join(n), &Spec::default());
        let mut c = dir.clone();
        c.pop();
        (c, dir)
    };
    let name = Spec::default().folder;
    let (_, first) = stage("a");
    let landed = rig
        .app("library_land", json!({"staged": first, "name": name}))
        .expect("land");
    assert_eq!(landed["already"], false);
    assert_eq!(landed["name"], name);
    let lib = rig.app("library", json!({})).expect("library");
    assert_eq!(
        lib["items"].as_array().expect("items").len(),
        1,
        "staging is not listed"
    );
    let original_id = ProjectV1::load(&rig.projects().join(name))
        .expect("load")
        .id;

    let (_, again) = stage("b");
    let same = rig
        .app("library_land", json!({"staged": again, "name": name}))
        .expect("land again");
    assert_eq!(same["already"], true);
    assert!(!again.exists(), "the duplicate staging is removed");

    let (_, changed) = stage("c");
    let mut p = ProjectV1::load(&changed).expect("load");
    p.title = "Edited on the Mac".into();
    p.save(&changed).expect("save");
    let other = rig
        .app(
            "library_land",
            json!({"staged": changed, "name": name, "device_id": "mac-1", "rev": "r-edited"}),
        )
        .expect("land changed");
    assert_eq!(other["already"], false);
    assert_eq!(other["fresh_id"], true);
    let other_name = other["name"].as_str().expect("name");
    assert_ne!(other_name, name);
    assert!(
        other_name.ends_with(" Edited on the Mac.sc"),
        "named from its date and title, as on the Mac: {other_name}"
    );
    let copy = ProjectV1::load(&rig.projects().join(other_name)).expect("load copy");
    assert_ne!(copy.id, original_id, "a fresh id");
    assert_eq!(copy.title, "Edited on the Mac");
    // desktop ADR-084: where it came from, so Handoff and the Mac can match it.
    let from = &copy.extra["imported_from"];
    assert_eq!(from["project_id"], json!(original_id));
    assert_eq!(from["device_id"], "mac-1");
    assert_eq!(from["rev"], "r-edited");

    // The same edited copy sent again lands once.
    let (_, resent) = stage("e");
    let mut p = ProjectV1::load(&resent).expect("load");
    p.title = "Edited on the Mac".into();
    p.save(&resent).expect("save");
    let again = rig
        .app(
            "library_land",
            json!({"staged": resent, "device_id": "mac-1", "rev": "r-edited"}),
        )
        .expect("land resent");
    assert_eq!(again["already"], true);
    assert!(!resent.exists(), "the duplicate staging is removed");

    let (_, broken) = stage("d");
    let track = ProjectV1::load(&broken).expect("load").recording.tracks[0]
        .file
        .clone();
    std::fs::remove_file(broken.join(&track)).expect("remove track");
    let err = rig
        .app("library_land", json!({"staged": broken, "name": name}))
        .expect_err("missing track");
    assert!(err.contains("missing"), "{err}");
    assert!(
        rig.app("library_land", json!({"staged": broken, "name": "../x.sc"}))
            .is_err()
    );
    assert_eq!(
        rig.app("library", json!({})).expect("library")["items"]
            .as_array()
            .expect("items")
            .len(),
        2
    );
}

/// iOS ADR-084: Add Yourself's composing step gets the composed first frame and where the
/// screen sits on it.
#[test]
fn compose_still_renders_the_first_frame_and_the_screen_rect() {
    let rig = Rig::new("compose-still");
    let dir = make_project(&rig.projects(), &Spec::default());
    let name = dir
        .file_name()
        .expect("name")
        .to_string_lossy()
        .into_owned();
    let r = rig
        .app("compose_still", json!({ "name": name }))
        .expect("still");
    let path = std::path::PathBuf::from(r["path"].as_str().expect("path"));
    assert!(path.is_file() && path.starts_with(rig.engine.tmp_dir()));
    let w = r["canvas_px"]["w"].as_u64().expect("w");
    let h = r["canvas_px"]["h"].as_u64().expect("h");
    assert_eq!(w.max(h), 1280, "the long side");
    assert!(w.is_multiple_of(2) && h.is_multiple_of(2));
    let png = std::fs::read(&path).expect("png");
    assert_eq!(&png[1..4], b"PNG");
    assert_eq!(
        u32::from_be_bytes([png[16], png[17], png[18], png[19]]),
        w as u32
    );
    let s = &r["screen"];
    assert!(s["w"].as_u64().expect("screen w") > 0 && s["h"].as_u64().expect("screen h") > 0);
    assert!(s["x"].as_i64().expect("x") >= 0 && s["y"].as_i64().expect("y") >= 0);
    assert!(s["x"].as_i64().expect("x") + s["w"].as_i64().expect("w") <= w as i64);

    let again = rig
        .app(
            "compose_still",
            json!({ "name": name, "at_ns": 1_000_000_000 }),
        )
        .expect("at one second");
    assert_ne!(again["path"], r["path"], "a new file each time");
    assert!(rig.app("compose_still", json!({ "name": "../x" })).is_err());
    rig.engine.set_active(false);
    assert!(
        rig.app("compose_still", json!({ "name": name })).is_err(),
        "no GPU work while inactive"
    );
}

/// Desktop ADR-096: a project copied from here comes back edited and takes its original's place;
/// the original is in Recently Deleted. The copy's `rev` follows, open in the editor or not.
#[test]
fn a_project_sent_back_replaces_its_original() {
    let rig = Rig::new("back");
    let original = make_project(&rig.projects(), &Spec::default());
    let p = ProjectV1::load(&original).expect("load");
    let id = p.id.clone();
    let base = sc_core::landing::rev(&original).expect("rev");
    let incoming = rig.projects().join(".sc-incoming");
    let stage = |n: &str, title: &str, base: &str| {
        let dir = make_project(&incoming.join(n), &Spec::default());
        let mut c = p.clone();
        c.title = title.into();
        c.extra.insert(
            "imported_from".into(),
            json!({"device_id": "me", "project_id": id, "rev": base}),
        );
        c.save(&dir).expect("save");
        dir
    };
    let staged = stage("a", "Edited", &base);
    let refused = rig
        .app(
            "library_land_back",
            json!({"staged": staged, "busy": [original]}),
        )
        .expect("busy");
    assert_eq!(
        refused,
        json!({"in_use": true}),
        "Add Yourself is recording"
    );
    assert!(original.is_dir());
    let back = rig
        .app(
            "library_land_back",
            json!({"staged": staged, "device_id": "ipad"}),
        )
        .expect("back");
    assert_eq!(back["replaced"], true, "{back}");
    assert_eq!(back["in_use"], false);
    let landed = back["name"].as_str().expect("name");
    let lib = rig.app("library", json!({})).expect("library");
    assert_eq!(lib["items"].as_array().expect("items").len(), 1);
    assert_eq!(lib["items"][0]["title"], "Edited");
    let bin = rig.app("library_deleted", json!({})).expect("deleted");
    assert_eq!(bin["items"].as_array().expect("items").len(), 1);

    let replaced = bin["items"][0]["dir"].as_str().expect("dir");
    let replaced = Path::new(replaced).file_name().expect("name");
    let restored = rig
        .app(
            "library_restore",
            json!({"name": replaced.to_str().expect("utf-8")}),
        )
        .expect("restore");
    let restored = PathBuf::from(restored["dir"].as_str().expect("dir"));
    rig.app("library", json!({})).expect("library");
    assert_ne!(ProjectV1::load(&restored).expect("load").id, id);
    let kept_id = ProjectV1::load(&rig.projects().join(landed))
        .expect("load")
        .id;
    assert_eq!(kept_id, id, "the newer one keeps it");

    let stale = stage("b", "Edited again", &base);
    let kept = rig
        .app("library_land_back", json!({"staged": stale}))
        .expect("copy");
    assert_eq!(kept["replaced"], false, "{kept}");
    assert_eq!(kept["kept"], "changed");
    assert_ne!(kept["name"].as_str().expect("name"), landed);

    let mine = rig
        .app(
            "library_land_back",
            json!({"staged": stage("c", "Edited once more", &base), "rev": "r-sent"}),
        )
        .expect("the rev the sender gave");
    let mine = mine["name"].as_str().expect("name");
    let landed_copy = ProjectV1::load(&rig.projects().join(mine)).expect("load");
    assert_eq!(landed_copy.extra["imported_from"]["rev"], "r-sent");

    let copy = kept["name"].as_str().expect("name").to_owned();
    let from = |n: &str| {
        ProjectV1::load(&rig.projects().join(n))
            .expect("load")
            .extra["imported_from"]["rev"]
            .clone()
    };
    rig.app(
        "library_based_on",
        json!({"name": copy, "project_id": "another", "rev": "r1"}),
    )
    .expect("ignored");
    assert_ne!(from(&copy), "r1");
    rig.app(
        "library_based_on",
        json!({"name": copy, "project_id": id, "rev": "r2", "edited_at": 5}),
    )
    .expect("based on");
    assert_eq!(from(&copy), "r2");
    let edit = rig
        .app("library_edit", json!({ "name": copy }))
        .expect("edit");
    assert_eq!(edit["base"], 5, "{edit}");
}

#[test]
fn a_duplicate_is_a_project_of_its_own_and_copies_compare_by_their_last_change() {
    let rig = Rig::new("duplicate");
    let a = make_project(&rig.projects(), &Spec::default());
    let name = a.file_name().expect("name").to_string_lossy().into_owned();
    let r = rig
        .app("library_duplicate", json!({ "name": name }))
        .expect("duplicate");
    let copy = PathBuf::from(r["dir"].as_str().expect("dir"));
    let (p, q) = (
        ProjectV1::load(&a).expect("load"),
        ProjectV1::load(&copy).expect("load"),
    );
    assert_ne!(p.id, q.id);
    assert_eq!(q.title, "Synthetic copy");
    assert!(q.missing_files(&copy).is_empty());

    let edits = rig.app("library_edits", json!({})).expect("edits");
    let at = edits[&name]["at"].as_i64().expect("when it was changed");
    let items = json!([
        { "id": p.id, "edited": { "at": at } },
        { "id": p.id, "edited": { "at": at + 5, "base": at } },
        { "id": p.id, "edited": { "at": at - 5 } },
        { "id": p.id },
        { "id": "someone else's", "edited": { "at": at } },
        { "name": name, "edited": { "at": at + 5, "base": at } },
        { "name": "Nowhere.sc", "edited": { "at": at } },
    ]);
    assert_eq!(
        rig.app("library_compare", json!({ "items": items }))
            .expect("compare"),
        json!(["same", "newer", "older", null, null, "newer", null])
    );
    assert_eq!(
        rig.app("library_edit", json!({ "name": name }))
            .expect("one edit"),
        edits[&name]
    );
}

/// Handoff (desktop ADR-119): the engine picks the copy to open for a project open elsewhere.
#[test]
fn the_nearest_copy_opens_for_a_project_open_on_another_device() {
    let rig = Rig::new("nearest");
    let own = make_project(&rig.projects(), &Spec::default());
    let p = ProjectV1::load(&own).expect("load");
    let staged = make_project(&rig.projects().join(".sc-incoming/a"), &Spec::default());
    let mut q = p.clone();
    q.title = "Edited on the Mac".into();
    q.save(&staged).expect("save");
    let landed = rig
        .app(
            "library_land",
            json!({"staged": staged, "device_id": "mac-1", "rev": "r1"}),
        )
        .expect("land");
    let copy = landed["dir"].as_str().expect("dir").to_owned();
    let edits = rig.app("library_edits", json!({})).expect("edits");
    let changed = &edits[landed["name"].as_str().expect("name")];

    let nearest = |args: serde_json::Value| rig.app("library_nearest", args).expect("nearest");
    assert_eq!(nearest(json!({"project_id": p.id})), json!(own));
    assert_eq!(
        nearest(json!({"project_id": p.id, "edited": {"at": changed["at"]}})),
        json!(copy),
        "the one with the same last change"
    );
    assert_eq!(nearest(json!({"project_id": "nobody's"})), json!(null));
}
