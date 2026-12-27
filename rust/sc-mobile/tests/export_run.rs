//! docs/PLAN.md M6.1: the in-process export runner on a synthetic project.

mod assemble_common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use assemble_common::*;
use sc_core::folder::LocalDateTime;
use sc_core::project::{Cover, ProjectV1};
use sc_export::audio::mix_samples;
use sc_export::plan::{ExportRequest, plan};
use sc_export::settings::{AudioCodec, ExportSettings, Format, Quality, VideoCodec};
use sc_geometry::SizePx;
use sc_mobile::EngineEvents;
use sc_mobile::export_run::{
    ExportKind, ExportRun, ExportStart, check_format, gif_delay_ms, i420_to_nv12,
};
use sc_platform::synthetic::{Scenario, SyntheticPlatform};
use sc_platform::{Decoder, Platform};
use serde_json::Value;

#[derive(Default)]
struct Events(Mutex<Vec<(String, Value)>>);

impl EngineEvents for Events {
    fn on_event(&self, name: String, json: String) {
        let v = serde_json::from_str(&json).expect("event json");
        self.0.lock().expect("events").push((name, v));
    }
}

impl Events {
    fn states(&self) -> Vec<String> {
        self.0
            .lock()
            .expect("events")
            .iter()
            .filter(|(n, _)| n == "export-state")
            .map(|(_, v)| v["state"].as_str().unwrap_or_default().to_string())
            .collect()
    }

    fn last(&self, name: &str) -> Option<Value> {
        self.0
            .lock()
            .expect("events")
            .iter()
            .rev()
            .find(|(n, _)| n == name)
            .map(|(_, v)| v.clone())
    }
}

struct Fixture {
    _tmp: TempDir,
    dir: PathBuf,
    decoder: Arc<dyn Decoder>,
}

/// A finalized synthetic take: 1 s at 30 fps, 320×180 main video, a camera, and a microphone
/// when `mic`.
fn project(name: &str, mic: bool) -> Fixture {
    let platform = SyntheticPlatform::new(Scenario::new());
    let (w, d) = (platform.writers(), platform.decoder());
    let tmp = TempDir::new(name);
    let b = begin(
        tmp.path(),
        &spec(
            "two_cameras",
            (320, 180, 30),
            Some((320, 180, 30)),
            mic,
            false,
        ),
    );
    let size = SizePx { w: 320, h: 180 };
    write_video(w.as_ref(), &b.file("screen-000"), size, 30, 1, 30, 0);
    write_video(w.as_ref(), &b.file("camera"), size, 30, 2, 30, 0);
    let mut r = vec![("screen-000", 0, 30), ("camera", 0, 30)];
    if mic {
        let s = click_samples(48_000, 1, 0, &[(500_000_000, 0.5)]);
        write_audio(w.as_ref(), &b.file("mic"), 1, &s, 0);
        r.push(("mic", 0, 48_000));
    }
    sc_mobile::assemble::finish(&b.dir, &result(1, &r), d.as_ref()).expect("finish");
    Fixture {
        dir: b.dir,
        _tmp: tmp,
        decoder: d,
    }
}

fn video_settings(format: Format, video: VideoCodec) -> ExportSettings {
    ExportSettings {
        video,
        audio: AudioCodec::Aac,
        ..ExportSettings::for_format(format)
    }
}

fn start(f: &Fixture, settings: ExportSettings, events: &Arc<Events>) -> Arc<ExportRun> {
    ExportRun::start(ExportStart {
        project_dir: f.dir.clone(),
        settings,
        range: None,
        out_path: f.dir.with_extension("out"),
        export_id: f.dir.to_string_lossy().into_owned(),
        decoder: f.decoder.clone(),
        events: events.clone(),
    })
    .expect("start")
}

fn the_plan(f: &Fixture, settings: &ExportSettings) -> sc_export::plan::Plan {
    let p = ProjectV1::load(&f.dir).expect("load");
    plan(
        &p,
        &ExportRequest {
            project_dir: f.dir.clone(),
            settings: settings.clone(),
            out_path: Some(f.dir.with_extension("out")),
            canvas: None,
            range: None,
        },
        LocalDateTime::now(),
    )
    .expect("plan")
}

/// Swift writes the video; the cover goes into it afterwards and counts towards a size limit.
#[test]
fn a_size_limit_counts_the_cover() {
    let f = project("export-cover-limit", false);
    let mut p = ProjectV1::load(&f.dir).expect("load");
    p.output.cover = Some(Cover {
        at_tl_ns: Some(0),
        ..Default::default()
    });
    p.save(&f.dir).expect("save");
    let out = f.dir.with_extension("out");
    for (video, goes_in) in [(1_000u32, true), (99_900, false)] {
        let st = ExportSettings {
            quality: Quality::TargetSize { mb: 0.1 },
            ..video_settings(Format::Mp4, VideoCodec::H264)
        };
        let run = start(&f, st, &Arc::new(Events::default()));
        let mut mp4 = [b"\0\0\0\x08moov", &video.to_be_bytes()[..], b"mdat"].concat();
        mp4.resize(8 + video as usize, 0);
        std::fs::write(&out, &mp4).expect("write");
        run.finish(None);
        let made = std::fs::read(&out).expect("read");
        assert_eq!(made.windows(4).any(|w| w == b"covr"), goes_in);
        assert!(made.len() <= 100_000, "{} bytes", made.len());
    }
}

#[test]
fn an_mp4_export_pulls_every_planned_frame_and_sample() {
    let f = project("export-mp4", true);
    let events = Arc::new(Events::default());
    let st = video_settings(Format::Mp4, VideoCodec::H264);
    let plan = the_plan(&f, &st);
    let run = start(&f, st, &events);
    let info = run.info();
    assert_eq!(info.kind, ExportKind::Video);
    assert_eq!((info.width, info.height), (plan.canvas.w, plan.canvas.h));
    assert_eq!((info.width, info.height), (320, 180));
    assert_eq!(info.fps, plan.fps);
    assert_eq!(info.frames, plan.frames);
    assert_eq!(info.frames, 30);
    assert!(info.has_audio);
    assert_eq!((info.sample_rate, info.channels), (48_000, 2));
    assert_eq!(
        (info.video_codec.as_str(), info.container.as_str()),
        ("h264", "mp4")
    );
    assert!(info.bitrate > 0);
    assert_eq!(events.states(), ["preparing", "rendering"]);

    let nv12_len = (info.width * info.height * 3 / 2) as usize;
    let mut n = 0u64;
    while let Some(fr) = run.next_video().expect("frame") {
        assert_eq!(fr.index, n);
        assert_eq!(fr.nv12.len(), nv12_len);
        let y = &fr.nv12[..(info.width * info.height) as usize];
        assert!(
            y.iter().all(|&v| (16..=235).contains(&v)),
            "limited-range luma"
        );
        n += 1;
    }
    assert_eq!(n, plan.frames);
    assert!(run.next_video().expect("after the end").is_none());

    let mut samples = 0u64;
    while let Some(b) = run.next_audio(100_000).expect("audio") {
        assert_eq!(b.first_frame, samples);
        assert_eq!(b.pcm_f32le.len() % 8, 0);
        let frames = (b.pcm_f32le.len() / 8) as u64;
        assert!(frames <= 4800);
        samples += frames;
    }
    assert_eq!(samples, mix_samples(plan.fps, plan.frames));
    assert_eq!(samples, 48_000);

    let progress = events.last("export-progress").expect("progress");
    assert_eq!(progress["frames_done"], 30);
    assert_eq!(progress["frames_total"], 30);
    assert_eq!(
        progress["id"].as_str(),
        Some(f.dir.to_string_lossy().as_ref())
    );
    assert!(progress["fps"].as_f64().is_some());
    run.finish(None);
    run.finish(Some("late".into()));
    assert_eq!(
        events.states(),
        ["preparing", "rendering", "finalizing", "done"]
    );
    let done = events.last("export-state").expect("done");
    assert_eq!(
        done["path"].as_str(),
        Some(f.dir.with_extension("out").to_string_lossy().as_ref())
    );
}

#[test]
fn the_click_reaches_the_export_audio_on_time() {
    let f = project("export-click", true);
    let events = Arc::new(Events::default());
    let run = start(&f, video_settings(Format::Mp4, VideoCodec::H264), &events);
    let mut pcm = Vec::new();
    while let Some(b) = run.next_audio(4800).expect("audio") {
        pcm.extend(
            b.pcm_f32le
                .as_chunks::<4>()
                .0
                .iter()
                .map(|c| f32::from_le_bytes(*c)),
        );
    }
    let k = first_loud(&pcm, 2, 0, 0.2).expect("click");
    assert!((k as i64 - 24_000).abs() < 48, "click at frame {k}");
}

/// The click is half a second in: a part from 0.25 s has it at 0.25 s.
#[test]
fn a_part_of_the_timeline_exports_only_that() {
    let f = project("export-part", true);
    let events = Arc::new(Events::default());
    let run = ExportRun::start(ExportStart {
        project_dir: f.dir.clone(),
        settings: video_settings(Format::Mp4, VideoCodec::H264),
        range: Some((250_000_000, 750_000_000)),
        out_path: f.dir.with_extension("out"),
        export_id: f.dir.to_string_lossy().into_owned(),
        decoder: f.decoder.clone(),
        events: events.clone(),
    })
    .expect("start");
    assert_eq!(run.info().frames, 15);
    for _ in 0..2 {
        let mut pcm = Vec::new();
        while let Some(b) = run.next_audio(4800).expect("audio") {
            let samples = b.pcm_f32le.as_chunks::<4>().0.iter();
            pcm.extend(samples.map(|c| f32::from_le_bytes(*c)));
        }
        assert_eq!(pcm.len(), 24_000 * 2);
        let k = first_loud(&pcm, 2, 0, 0.2).expect("click");
        assert!((k as i64 - 12_000).abs() < 48, "click at frame {k}");
        run.restart();
    }

    let whole = start(&f, video_settings(Format::Mp4, VideoCodec::H264), &events);
    let frame = |run: &ExportRun, n: usize| {
        for _ in 0..n {
            run.next_video().expect("frame");
        }
        run.next_video().expect("frame").expect("a frame").nv12
    };
    assert!(frame(&run, 0) == frame(&whole, 7), "the picture at 0.25 s");
}

#[test]
fn hevc_mov_uses_less_bitrate_than_h264() {
    let f = project("export-hevc", true);
    let events = Arc::new(Events::default());
    let hevc = start(&f, video_settings(Format::Mov, VideoCodec::Hevc), &events).info();
    let h264 = start(&f, video_settings(Format::Mov, VideoCodec::H264), &events).info();
    assert_eq!(
        (hevc.video_codec.as_str(), hevc.container.as_str()),
        ("hevc", "mov")
    );
    assert_eq!(h264.video_codec, "h264");
    assert!(hevc.bitrate < h264.bitrate);
    let custom = ExportSettings {
        quality: Quality::Custom {
            crf: None,
            kbps: Some(2500),
        },
        ..video_settings(Format::Mp4, VideoCodec::H264)
    };
    assert_eq!(start(&f, custom, &events).info().bitrate, 2_500_000);
}

#[test]
fn a_project_without_sound_exports_no_audio() {
    let f = project("export-silent", false);
    let events = Arc::new(Events::default());
    let run = start(&f, video_settings(Format::Mp4, VideoCodec::H264), &events);
    assert!(!run.info().has_audio);
    assert!(run.next_audio(4800).expect("audio").is_none());
    assert!(run.next_video().expect("video").is_some());
}

#[test]
fn cancel_stops_both_pulls_and_says_canceled_once() {
    let f = project("export-cancel", true);
    let events = Arc::new(Events::default());
    let run = start(&f, video_settings(Format::Mp4, VideoCodec::H264), &events);
    for _ in 0..3 {
        assert!(run.next_video().expect("frame").is_some());
    }
    assert!(run.next_audio(4800).expect("audio").is_some());
    run.cancel();
    assert!(run.next_video().expect("canceled").is_none());
    assert!(run.next_audio(4800).expect("canceled").is_none());
    run.cancel();
    run.finish(Some("the writer was canceled".into()));
    assert_eq!(events.states(), ["preparing", "rendering", "canceled"]);
}

#[test]
fn restart_rewinds_to_frame_zero_and_sample_zero() {
    let f = project("export-restart", true);
    let events = Arc::new(Events::default());
    let run = start(&f, video_settings(Format::Mp4, VideoCodec::H264), &events);
    let first = run.next_video().expect("frame").expect("frame 0");
    let first_audio = run.next_audio(4800).expect("audio").expect("block 0");
    for _ in 0..4 {
        run.next_video().expect("frame");
        run.next_audio(4800).expect("audio");
    }
    run.restart();
    let again = run.next_video().expect("frame").expect("frame 0 again");
    assert_eq!(again.index, 0);
    assert_eq!(again.nv12, first.nv12);
    let audio = run.next_audio(4800).expect("audio").expect("block 0 again");
    assert_eq!(audio.first_frame, 0);
    assert_eq!(audio.pcm_f32le, first_audio.pcm_f32le);
    let mut n = 1;
    while run.next_video().expect("frame").is_some() {
        n += 1;
    }
    assert_eq!(n, run.info().frames);
}

#[test]
fn video_and_audio_pull_from_different_threads() {
    let f = project("export-threads", true);
    let events = Arc::new(Events::default());
    let run = start(&f, video_settings(Format::Mp4, VideoCodec::Hevc), &events);
    let v = {
        let run = run.clone();
        std::thread::spawn(move || {
            let mut n = 0u64;
            while run.next_video().expect("frame").is_some() {
                n += 1;
            }
            n
        })
    };
    let a = {
        let run = run.clone();
        std::thread::spawn(move || {
            let mut n = 0u64;
            while let Some(b) = run.next_audio(1024).expect("audio") {
                n += (b.pcm_f32le.len() / 8) as u64;
            }
            n
        })
    };
    assert_eq!(v.join().expect("video thread"), 30);
    assert_eq!(a.join().expect("audio thread"), 48_000);
}

#[test]
fn a_gif_has_the_planned_frames_and_delays() {
    let f = project("export-gif", true);
    let events = Arc::new(Events::default());
    let st = ExportSettings::for_format(Format::Gif);
    let plan = the_plan(&f, &st);
    let run = start(&f, st, &events);
    let info = run.info();
    assert_eq!(info.kind, ExportKind::Gif);
    assert!(!info.has_audio);
    assert_eq!(
        (info.video_codec.as_str(), info.container.as_str()),
        ("", "gif")
    );
    assert_eq!(info.bitrate, 0);
    assert_eq!(info.fps, 15);
    assert_eq!(info.frames, plan.frames);
    assert!(run.next_video().is_err(), "a GIF run has no video frames");
    assert!(run.next_audio(4800).expect("audio").is_none());
    let mut n = 0u64;
    let mut total_ms = 0u64;
    while let Some(g) = run.next_gif().expect("gif frame") {
        assert_eq!(g.index, n);
        assert_eq!(g.rgba.len(), (info.width * info.height * 4) as usize);
        assert!(g.delay_ms == 60 || g.delay_ms == 70, "{}", g.delay_ms);
        total_ms += u64::from(g.delay_ms);
        n += 1;
    }
    assert_eq!(n, plan.frames);
    assert_eq!(n, 15);
    assert_eq!(total_ms, 1000);
    run.finish(Some("disk full".into()));
    let failed = events.last("export-state").expect("failed");
    assert_eq!(failed["state"], "failed");
    assert_eq!(failed["error"], "disk full");
}

#[test]
fn every_format_outside_the_whitelist_is_refused_before_planning() {
    let missing = Path::new("/nonexistent/never.sc");
    let formats = [
        Format::Mp4,
        Format::Webm,
        Format::Gif,
        Format::Mov,
        Format::Webp,
    ];
    let videos = [
        VideoCodec::H264,
        VideoCodec::Hevc,
        VideoCodec::Av1,
        VideoCodec::Vp9,
        VideoCodec::Vp8,
        VideoCodec::Prores,
        VideoCodec::Gif,
        VideoCodec::Webp,
    ];
    let audios = [
        AudioCodec::Aac,
        AudioCodec::Opus,
        AudioCodec::Flac,
        AudioCodec::Alac,
        AudioCodec::Vorbis,
        AudioCodec::Pcm,
        AudioCodec::None,
    ];
    let mut allowed = 0;
    for format in formats {
        for video in videos {
            for audio in audios {
                let st = ExportSettings {
                    video,
                    audio,
                    ..ExportSettings::for_format(format)
                };
                let ok = matches!(
                    (format, video, audio),
                    (
                        Format::Mp4 | Format::Mov,
                        VideoCodec::H264 | VideoCodec::Hevc,
                        AudioCodec::Aac | AudioCodec::None
                    ) | (Format::Gif, VideoCodec::Gif, AudioCodec::None)
                );
                assert_eq!(
                    check_format(&st).is_ok(),
                    ok,
                    "{format:?} {video:?} {audio:?}"
                );
                let events = Arc::new(Events::default());
                let r = ExportRun::start(ExportStart {
                    project_dir: missing.to_path_buf(),
                    settings: st,
                    range: None,
                    out_path: PathBuf::from("/nonexistent/out"),
                    export_id: "x".into(),
                    decoder: Arc::new(sc_platform::synthetic::SctrkDecoder),
                    events: events.clone(),
                });
                let e = r.err().expect("a missing project never starts").to_string();
                assert_eq!(
                    e.contains("cannot export"),
                    !ok,
                    "{format:?} {video:?} {audio:?}: {e}"
                );
                assert!(events.states().is_empty());
                allowed += usize::from(ok);
            }
        }
    }
    // MP4 and MOV × H.264 and HEVC × AAC or no sound (ADR-063), and GIF.
    assert_eq!(allowed, 9);
}

#[test]
fn nv12_interleaves_the_chroma_planes() {
    let i420 = [1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 20, 21];
    let nv12 = i420_to_nv12(&i420, 4, 2).expect("convert");
    assert_eq!(nv12, [1, 2, 3, 4, 5, 6, 7, 8, 10, 20, 11, 21]);
    assert!(i420_to_nv12(&i420[..11], 4, 2).is_err());
}

#[test]
fn gif_delays_add_up_to_the_frame_rate() {
    for fps in [5u32, 8, 10, 12, 15, 20, 25, 30, 50] {
        let total: u64 = (0..u64::from(fps) * 3)
            .map(|i| u64::from(gif_delay_ms(i, fps)))
            .sum();
        assert_eq!(total, 3000, "{fps} fps");
    }
}
