//! docs/PLAN.md M2.8 (`just fixture`): writes `build/fixtures/phone-v1.sc`, a phone project made
//! through `assemble` and `sc_av_apple::writers()`, for desktop task D5.3. Not committed.

mod assemble_common;

use std::path::{Path, PathBuf};

use assemble_common::*;
use sc_core::project::{ProjectState, ProjectV1};
use sc_geometry::SizePx;
use sc_platform::synthetic::source_hash;

const MAX_BYTES: u64 = 200 * 1024;

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .expect("repo root")
}

fn folder_bytes(dir: &Path) -> u64 {
    std::fs::read_dir(dir)
        .expect("read dir")
        .map(|e| {
            let p = e.expect("entry").path();
            if p.is_dir() {
                folder_bytes(&p)
            } else {
                std::fs::metadata(&p).expect("metadata").len()
            }
        })
        .sum()
}

#[test]
#[ignore = "writes build/fixtures/phone-v1.sc; run with `just fixture`"]
fn make_phone_fixture() {
    let out_dir = repo_root().join("build/fixtures");
    let staging = out_dir.join(".staging");
    let _ = std::fs::remove_dir_all(&staging);
    std::fs::create_dir_all(&staging).expect("staging");
    let (w, d) = (sc_av_apple::writers(), sc_av_apple::decoder());
    let size = SizePx { w: 320, h: 180 };
    let b = begin(
        &staging,
        &spec(
            "two_cameras",
            (320, 180, 30),
            Some((320, 180, 30)),
            true,
            false,
        )
        .replace(r#""title":null"#, r#""title":"Phone fixture""#),
    );
    write_video(
        w.as_ref(),
        &b.file("screen-000"),
        size,
        30,
        source_hash("back"),
        60,
        0,
    );
    let cam_from = 100_000_000;
    write_video(
        w.as_ref(),
        &b.file("camera"),
        size,
        30,
        source_hash("front"),
        57,
        cam_from,
    );
    let clicks: Vec<(i64, f32)> = (0..4)
        .map(|i| (250_000_000 + i * 500_000_000, 0.8))
        .collect();
    let mic_from = 20_000_000;
    let n = ((2_000_000_000 - mic_from) * i64::from(RATE) / 1_000_000_000) as u64;
    write_audio(
        w.as_ref(),
        &b.file("mic"),
        1,
        &click_samples(n, 1, mic_from, &clicks),
        mic_from,
    );
    let r = result(
        1_000_000_000,
        &[
            ("screen-000", 0, 60),
            ("camera", cam_from, 57),
            ("mic", mic_from, n),
        ],
    );
    let summary = sc_mobile::assemble::finish(&b.dir, &r, d.as_ref()).expect("finish");

    let dest = out_dir.join("phone-v1.sc");
    let _ = std::fs::remove_dir_all(&dest);
    std::fs::rename(&b.dir, &dest).expect("move into place");
    std::fs::remove_dir_all(&staging).expect("remove staging");

    let p = ProjectV1::load(&dest).expect("the fixture loads");
    assert_eq!(p.state, ProjectState::Finalized);
    assert_eq!(p.recording.tracks.len(), 3);
    let bytes = folder_bytes(&dest);
    assert!(bytes < MAX_BYTES, "{bytes} bytes");
    println!("{} ({bytes} bytes): {summary}", dest.display());
}
