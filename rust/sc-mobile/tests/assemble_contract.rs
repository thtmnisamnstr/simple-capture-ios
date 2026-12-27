//! docs/PLAN.md G.4 for the recording JSON (docs/FFI_RECORDING.md): every spec and reply as a
//! fixture with every key present at least once and no `null` (full struct literals, so a new
//! field stops this compiling), the begin fixtures accepted by `begin`, and every JSON example
//! in the doc parses as the type it documents.

use std::collections::BTreeMap;
use std::path::Path;

use sc_core::project::Speed;
use sc_geometry::RectPt;
use sc_mobile::assemble::{
    AddTrack, AddTracksSpec, AudioSpec, BeginReply, BeginSpec, BeginTrack, DeviceSpec,
    FinishResult, PhoneTrackKind, RecordingCase, ScreenSpec, Summary, TakeClip, TrackResult,
    VideoSpec, begin, discard,
};
use serde::Serialize;
use serde::de::DeserializeOwned;

fn no_null(v: &serde_json::Value, at: &str) {
    match v {
        serde_json::Value::Null => panic!("null at {at}"),
        serde_json::Value::Array(a) => {
            for (i, x) in a.iter().enumerate() {
                no_null(x, &format!("{at}[{i}]"));
            }
        }
        serde_json::Value::Object(o) => {
            for (k, x) in o {
                no_null(x, &format!("{at}.{k}"));
            }
        }
        _ => {}
    }
}

fn write_fixture<T: Serialize + DeserializeOwned + PartialEq + std::fmt::Debug>(name: &str, v: &T) {
    no_null(&serde_json::to_value(v).expect("to value"), name);
    let mut json = serde_json::to_string_pretty(v).expect("serialize");
    json.push('\n');
    let back: T = serde_json::from_str(&json).expect("round trip");
    assert_eq!(&back, v, "{name}");
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures")
        .join(format!("{name}.json"));
    if std::fs::read_to_string(&path).ok().as_deref() != Some(json.as_str()) {
        std::fs::write(&path, json).expect("write fixture");
    }
}

fn device(id: &str, name: &str) -> DeviceSpec {
    DeviceSpec {
        id: id.into(),
        name: name.into(),
    }
}

/// Fixtures Swift decodes and re-encodes (G.4). An absent option is left out, never `null`
/// (as Swift's synthesized `Codable` does), and every optional key is set at least once per
/// fixture, so a misspelled key in a Swift mirror breaks the round trip.
fn begin_spec() -> BeginSpec {
    BeginSpec {
        title: Some("Morning walk".into()),
        case: RecordingCase::TwoCameras,
        tracks: vec![
            BeginTrack {
                id: "screen-000".into(),
                kind: PhoneTrackKind::Screen,
                video: Some(VideoSpec {
                    width: 1920,
                    height: 1080,
                    fps: 30,
                }),
                audio: None,
                device: Some(device("back-uid", "Back Camera")),
                mirror: None,
            },
            BeginTrack {
                id: "camera".into(),
                kind: PhoneTrackKind::Camera,
                video: Some(VideoSpec {
                    width: 1280,
                    height: 720,
                    fps: 30,
                }),
                audio: None,
                device: Some(device("front-uid", "Front Camera")),
                mirror: Some(true),
            },
            BeginTrack {
                id: "mic".into(),
                kind: PhoneTrackKind::Mic,
                video: None,
                audio: Some(AudioSpec {
                    sample_rate: 48_000,
                    channels: 1,
                }),
                device: Some(device("mic-uid", "iPhone Microphone")),
                mirror: None,
            },
        ],
        device: Some(device("back-uid", "Back Camera")),
        screen: None,
    }
}

/// A screen take with a selection, the live camera, the microphone and the app's sound.
fn begin_screen_spec() -> BeginSpec {
    let video = |width, height, fps| Some(VideoSpec { width, height, fps });
    let audio = |sample_rate, channels| {
        Some(AudioSpec {
            sample_rate,
            channels,
        })
    };
    BeginSpec {
        title: Some("Screen".into()),
        case: RecordingCase::Screen,
        tracks: vec![
            BeginTrack {
                id: "screen-000".into(),
                kind: PhoneTrackKind::Screen,
                video: video(1200, 1600, 60),
                audio: None,
                device: None,
                mirror: None,
            },
            BeginTrack {
                id: "camera".into(),
                kind: PhoneTrackKind::Camera,
                video: video(1280, 720, 30),
                audio: None,
                device: Some(device("front-uid", "Front Camera")),
                mirror: Some(true),
            },
            BeginTrack {
                id: "mic".into(),
                kind: PhoneTrackKind::Mic,
                video: None,
                audio: audio(48_000, 1),
                device: None,
                mirror: None,
            },
            BeginTrack {
                id: "device_audio".into(),
                kind: PhoneTrackKind::DeviceAudio,
                video: None,
                audio: audio(48_000, 2),
                device: None,
                mirror: None,
            },
        ],
        device: None,
        screen: Some(ScreenSpec {
            display_name: "iPad screen".into(),
            scale: 2.0,
            frame_pt: RectPt {
                x: 0.0,
                y: 0.0,
                w: 834.0,
                h: 1194.0,
            },
            region_pt: Some(RectPt {
                x: 100.0,
                y: 200.0,
                w: 600.0,
                h: 800.0,
            }),
            capture: None,
        }),
    }
}

fn begin_import_spec() -> BeginSpec {
    BeginSpec {
        title: Some("Screen recording".into()),
        case: RecordingCase::ImportScreenRecording,
        tracks: vec![
            BeginTrack {
                id: "screen-000".into(),
                kind: PhoneTrackKind::Screen,
                video: Some(VideoSpec {
                    width: 886,
                    height: 1920,
                    fps: 60,
                }),
                audio: None,
                device: None,
                mirror: None,
            },
            BeginTrack {
                id: "device_audio".into(),
                kind: PhoneTrackKind::DeviceAudio,
                video: None,
                audio: Some(AudioSpec {
                    sample_rate: 44_100,
                    channels: 2,
                }),
                device: None,
                mirror: None,
            },
        ],
        device: None,
        screen: None,
    }
}

/// The begin fixtures are specs `begin` accepts, so Swift code modelled on them works.
#[test]
fn begin_fixtures_are_accepted() {
    let projects = std::env::temp_dir().join(format!("sc-mobile-contract-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&projects);
    std::fs::create_dir_all(&projects).expect("projects dir");
    for spec in [begin_spec(), begin_import_spec(), begin_screen_spec()] {
        let json = serde_json::to_string(&spec).expect("serialize");
        let reply = begin(&projects, &json, "0.1.0-test")
            .unwrap_or_else(|e| panic!("begin refused {json}: {e}"));
        let reply: BeginReply = serde_json::from_str(&reply).expect("reply");
        let ids: Vec<&String> = reply.files.keys().collect();
        let mut want: Vec<&String> = spec.tracks.iter().map(|t| &t.id).collect();
        want.sort();
        assert_eq!(ids, want);
        discard(Path::new(&reply.dir)).expect("discard");
    }
    let _ = std::fs::remove_dir_all(&projects);
}

#[test]
fn recording_fixtures() {
    write_fixture("recording_begin_spec", &begin_spec());
    write_fixture("recording_begin_import_spec", &begin_import_spec());
    write_fixture("recording_begin_screen_spec", &begin_screen_spec());
    write_fixture(
        "recording_begin_reply",
        &BeginReply {
            id: "5f0c7c2e-0000-4000-8000-000000000001".into(),
            dir: "/var/mobile/Documents/2026-12-01 09.30.00 Morning walk.sc".into(),
            files: BTreeMap::from([
                (
                    "camera".to_string(),
                    "/var/mobile/Documents/2026-12-01 09.30.00 Morning walk.sc/tracks/camera.mov"
                        .to_string(),
                ),
                (
                    "screen-000".to_string(),
                    "/var/mobile/Documents/2026-12-01 09.30.00 Morning walk.sc/tracks/screen-000.mov"
                        .to_string(),
                ),
            ]),
        },
    );
    write_fixture(
        "recording_finish_result",
        &FinishResult {
            t0_host_ns: 123_456_789_000,
            tracks: BTreeMap::from([
                (
                    "camera".to_string(),
                    TrackResult {
                        first_sample_rec_ns: 4_000_000,
                        frames: 899,
                        dropped: 1,
                    },
                ),
                (
                    "mic".to_string(),
                    TrackResult {
                        first_sample_rec_ns: 1_000_000,
                        frames: 1_440_000,
                        dropped: 2,
                    },
                ),
            ]),
            clips: vec![
                TakeClip {
                    start_rec_ns: 0,
                    end_rec_ns: 12_000_000_000,
                    speed: Speed::ONE,
                },
                TakeClip {
                    start_rec_ns: 18_000_000_000,
                    end_rec_ns: 30_000_000_000,
                    speed: Speed { num: 1, den: 2 },
                },
            ],
        },
    );
    write_fixture(
        "recording_summary",
        &Summary {
            id: "5f0c7c2e-0000-4000-8000-000000000001".into(),
            dir: "/var/mobile/Documents/2026-12-01 09.30.00 Morning walk.sc".into(),
            duration_ns: 30_000_000_000,
            warnings: vec!["camera track unreadable: the file is empty".into()],
        },
    );
    write_fixture(
        "add_tracks_spec",
        &AddTracksSpec {
            t0_host_ns: 987_654_321_000,
            device: Some(device("front-uid", "Front Camera")),
            mirror: Some(false),
            placement: None,
            tracks: vec![
                AddTrack {
                    kind: PhoneTrackKind::Camera,
                    file: "/var/mobile/tmp/add/camera.mov".into(),
                    first_sample_rec_ns: 33_000_000,
                    frames: 300,
                    dropped: 3,
                    video: Some(VideoSpec {
                        width: 1280,
                        height: 720,
                        fps: 30,
                    }),
                    audio: None,
                },
                AddTrack {
                    kind: PhoneTrackKind::Mic,
                    file: "/var/mobile/tmp/add/mic.mov".into(),
                    first_sample_rec_ns: 12_000_000,
                    frames: 480_000,
                    dropped: 4,
                    video: None,
                    audio: Some(AudioSpec {
                        sample_rate: 48_000,
                        channels: 1,
                    }),
                },
            ],
        },
    );
}

type Check = (&'static str, fn(&str) -> bool);

fn parses<T: DeserializeOwned>(block: &str) -> bool {
    serde_json::from_str::<T>(block).is_ok()
}

#[test]
fn every_example_in_ffi_recording_md_parses() {
    let doc = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../docs/FFI_RECORDING.md"),
    )
    .expect("docs/FFI_RECORDING.md");
    let blocks: Vec<&str> = doc
        .split("```json")
        .skip(1)
        .filter_map(|b| b.split("```").next())
        .collect();
    assert_eq!(blocks.len(), 7, "examples in docs/FFI_RECORDING.md");
    let checks: [Check; 7] = [
        ("recording_begin spec", parses::<BeginSpec>),
        ("recording_begin screen spec", parses::<BeginSpec>),
        ("recording_begin reply", parses::<BeginReply>),
        ("recording_finish result", parses::<FinishResult>),
        ("recording_finish reply", parses::<Summary>),
        ("add_tracks spec", parses::<AddTracksSpec>),
        ("add_tracks reply", parses::<Summary>),
    ];
    for (block, (what, ok)) in blocks.iter().zip(checks) {
        assert!(ok(block), "{what} example does not parse:\n{block}");
    }
}
