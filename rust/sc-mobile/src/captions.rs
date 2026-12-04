//! Captions in the editor (docs/PLAN.md M10.1 and G.7). Swift asks `captions_audio` for a 16 kHz
//! mono 16-bit WAV of one track in recording time, runs `SCSpeech.Transcriber` on it and hands
//! the transcript to `captions_apply`, which caches it, places the words through the clips with
//! `sc_core::captions` and swaps all caption items for new ones in one undo step.

use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use sc_core::captions::{
    Limits, OUTPUT_KEY, OutputCaptions, Transcript, caption_ids, fingerprint, group, to_timeline,
};
use sc_core::edit::{Doc, EditOp};
use sc_core::project::{
    Anim, Extra, ProjectV1, Rgba, TextAnim, TextBackground, TextBackgroundKind, TextItem,
    TextStyle, TextTransform, TrackKind,
};
use sc_decode::TrackAudio;
use sc_geometry::PointF;
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, lock, opt_arg as opt};

pub const SAMPLE_RATE: u32 = 16_000;
/// The tracks captions can be made from, in the order G.7 prefers them.
pub const TRACK_ORDER: [TrackKind; 3] = [
    TrackKind::Mic,
    TrackKind::DeviceAudio,
    TrackKind::SystemAudio,
];
/// A WAV's sizes are 32-bit: about 37 hours at 16 kHz mono 16-bit.
const MAX_WAV_DATA: u64 = u32::MAX as u64 - 64;
static WRITING: Mutex<()> = Mutex::new(());

pub fn track_name(k: TrackKind) -> &'static str {
    match k {
        TrackKind::Screen => "screen",
        TrackKind::Camera => "camera",
        TrackKind::Mic => "mic",
        TrackKind::SystemAudio => "system_audio",
        TrackKind::DeviceAudio => "device_audio",
    }
}

fn parse_track(s: &str) -> Result<TrackKind, String> {
    TRACK_ORDER
        .into_iter()
        .find(|k| track_name(*k) == s)
        .ok_or_else(|| format!("captions can't be made from the {s:?} track"))
}

/// `mic` if the recording has one, else `device_audio`, else `system_audio`.
pub fn choose_track(p: &ProjectV1) -> Option<TrackKind> {
    TRACK_ORDER.into_iter().find(|k| {
        p.recording
            .tracks
            .iter()
            .any(|t| t.kind == *k && t.take.is_none())
    })
}

/// A BCP 47 identifier; it also names the cached transcript's file.
fn check_locale(l: &str) -> Result<&str, String> {
    let ok = !l.is_empty()
        && l.len() <= 64
        && l.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if ok {
        Ok(l)
    } else {
        Err(format!("{l:?} is not a language identifier"))
    }
}

pub fn wav_path(dir: &Path, track: TrackKind) -> PathBuf {
    crate::editor_media::thumbs_dir(dir).join(format!("speech-{}.wav", track_name(track)))
}

pub fn transcript_path(dir: &Path, track: TrackKind, locale: &str) -> PathBuf {
    crate::editor_media::thumbs_dir(dir)
        .join(format!("transcript-v1-{}-{locale}.json", track_name(track)))
}

/// Locales with a cached transcript for `track`, sorted.
fn cached_locales(dir: &Path, track: TrackKind) -> Vec<String> {
    let prefix = format!("transcript-v1-{}-", track_name(track));
    let mut out: Vec<String> = std::fs::read_dir(crate::editor_media::thumbs_dir(dir))
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().into_owned();
            let l = name.strip_prefix(&prefix)?.strip_suffix(".json")?;
            check_locale(l).ok().map(str::to_string)
        })
        .collect();
    out.sort();
    out
}

fn read_cached(dir: &Path, track: TrackKind, locale: &str) -> Result<Transcript, String> {
    let path = transcript_path(dir, track, locale);
    let bytes = std::fs::read(&path).map_err(|_| {
        format!(
            "There is no saved transcript in {locale} for this recording; generate captions first."
        )
    })?;
    serde_json::from_slice(&bytes).map_err(|e| format!("{}: {e}", path.display()))
}

/// The caption look (G.7): a bottom-centre preset that reveals the words as they are spoken.
pub fn caption_style() -> TextStyle {
    TextStyle {
        font_family: "Inter".into(),
        size_1080: 60.0,
        weight: 700,
        line_height: 1.15,
        background: Some(TextBackground {
            kind: TextBackgroundKind::PerLine,
            color: Rgba([0.0, 0.0, 0.0, 0.6]),
            radius_1080: 10.0,
            padding_1080: PointF { x: 18.0, y: 6.0 },
            extra: Extra::new(),
        }),
        ..TextStyle::default()
    }
}

/// `words` reveals word k of n at k/n of its duration, so the last word shows when it is said.
fn words_anim(item_ns: i64, last_word_rel_ns: i64, n: usize) -> TextAnim {
    let len_s = item_ns as f64 / 1e9;
    let d = if n > 1 {
        last_word_rel_ns as f64 / 1e9 * n as f64 / (n - 1) as f64
    } else {
        0.1
    };
    TextAnim {
        in_: Some(Anim {
            kind: "words".into(),
            duration_s: d.clamp(0.1, len_s.max(0.1)),
            easing: "linear".into(),
            extra: Extra::new(),
        }),
        out: None,
        emphasis: None,
        extra: Extra::new(),
    }
}

/// The caption items for `words` (recording time of `track`) on `doc`.
pub fn caption_items(
    doc: &Doc,
    words: &[sc_core::captions::Word],
    track: TrackKind,
    locale: &str,
) -> Vec<TextItem> {
    group(&to_timeline(words, doc, track), Limits::default())
        .iter()
        .map(|c| {
            let mut item = c.to_item(track, locale);
            item.style = caption_style();
            item.transform = TextTransform {
                center_norm: PointF { x: 0.5, y: 0.86 },
                ..TextTransform::default()
            };
            let last = c.words.last().map_or(0, |w| w.start_ns - c.start_ns);
            item.anim = words_anim(c.end_ns - c.start_ns, last, c.words.len());
            item
        })
        .collect()
}

/// `doc` with its caption items swapped for `items` and the output's marker set, by sequential
/// `sc_core::edit::apply` calls (there is no caption `EditOp`).
pub fn with_captions(
    doc: &Doc,
    items: &[TextItem],
    marker: Option<&OutputCaptions>,
    lim: &sc_core::edit::Limits,
) -> Result<Doc, String> {
    let mut next = doc.clone();
    let old = caption_ids(doc);
    if !old.is_empty() {
        next = sc_core::edit::apply(&next, &EditOp::DeleteText { ids: old }, lim)
            .map_err(|e| e.to_string())?;
    }
    for item in items {
        next = sc_core::edit::apply(&next, &EditOp::UpsertText { item: item.clone() }, lim)
            .map_err(|e| e.to_string())?;
    }
    match marker {
        Some(m) => m.write(&mut next.output),
        None => OutputCaptions::clear(&mut next.output),
    }
    Ok(next)
}

fn write_wav(
    engine: &Engine,
    dir: &Path,
    project: &ProjectV1,
    track: TrackKind,
    len_ns: i64,
) -> Result<PathBuf, String> {
    let ids: Vec<&str> = project
        .recording
        .tracks
        .iter()
        .filter(|t| t.kind == track && t.take.is_none())
        .map(|t| t.id.as_str())
        .collect();
    if ids.is_empty() {
        return Err(format!(
            "This recording has no {} track.",
            track_name(track)
        ));
    }
    let frames = u64::try_from(i128::from(len_ns.max(0)) * i128::from(SAMPLE_RATE) / 1_000_000_000)
        .unwrap_or(u64::MAX);
    if frames.saturating_mul(2) > MAX_WAV_DATA {
        return Err("This recording is too long to caption.".into());
    }
    let mut readers = ids
        .iter()
        .map(|id| {
            TrackAudio::open(project, dir, id, engine.decoder.clone(), SAMPLE_RATE, 1)
                .map_err(|e| e.to_string())
        })
        .collect::<Result<Vec<_>, _>>()?;
    let path = wav_path(dir, track);
    std::fs::create_dir_all(crate::editor_media::thumbs_dir(dir)).map_err(|e| e.to_string())?;
    let tmp = path.with_extension("wav.part");
    let written = (|| -> std::io::Result<()> {
        let mut w = BufWriter::new(File::create(&tmp)?);
        w.write_all(&wav_header(frames as u32 * 2))?;
        let mut mix = vec![0f32; SAMPLE_RATE as usize];
        let mut buf = vec![0f32; SAMPLE_RATE as usize];
        let mut bytes = Vec::with_capacity(mix.len() * 2);
        let mut left = frames as usize;
        while left > 0 {
            let n = left.min(mix.len());
            mix[..n].fill(0.0);
            for r in &mut readers {
                r.read(&mut buf[..n]).map_err(std::io::Error::other)?;
                for (m, s) in mix[..n].iter_mut().zip(&buf[..n]) {
                    *m += *s;
                }
            }
            bytes.clear();
            for s in &mix[..n] {
                let v = (s.clamp(-1.0, 1.0) * 32767.0).round() as i16;
                bytes.extend_from_slice(&v.to_le_bytes());
            }
            w.write_all(&bytes)?;
            left -= n;
        }
        w.into_inner().map_err(|e| e.into_error())?.sync_all()
    })();
    if let Err(e) = written.and_then(|()| std::fs::rename(&tmp, &path)) {
        let _ = std::fs::remove_file(&tmp);
        return Err(format!("writing {}: {e}", path.display()));
    }
    Ok(path)
}

/// A canonical 44-byte PCM header: 16 kHz, mono, 16-bit.
pub fn wav_header(data_bytes: u32) -> [u8; 44] {
    let mut h = [0u8; 44];
    let mut at = 0;
    let mut put = |b: &[u8]| {
        h[at..at + b.len()].copy_from_slice(b);
        at += b.len();
    };
    put(b"RIFF");
    put(&(36 + data_bytes).to_le_bytes());
    put(b"WAVEfmt ");
    put(&16u32.to_le_bytes());
    put(&1u16.to_le_bytes());
    put(&1u16.to_le_bytes());
    put(&SAMPLE_RATE.to_le_bytes());
    put(&(SAMPLE_RATE * 2).to_le_bytes());
    put(&2u16.to_le_bytes());
    put(&16u16.to_le_bytes());
    put(b"data");
    put(&data_bytes.to_le_bytes());
    h
}

impl Engine {
    pub fn editor_captions(&self, action: &str, args: &Value) -> Reply {
        match action {
            "captions_status" => self.captions_status(),
            "captions_audio" => self.captions_audio(opt::<String>(args, "track")?.as_deref()),
            "captions_apply" => self.captions_apply(
                opt::<Transcript>(args, "transcript")?,
                opt::<String>(args, "locale")?,
                opt::<String>(args, "track")?.as_deref(),
            ),
            "captions_remove" => self.captions_remove(),
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    fn captions_track(&self, asked: Option<&str>) -> Result<TrackKind, String> {
        let project = self.with_session(|s| Ok(s.project.clone()))?;
        match asked {
            Some(t) => parse_track(t),
            None => choose_track(&project)
                .ok_or_else(|| "This recording has no sound to caption.".to_string()),
        }
    }

    fn captions_status(&self) -> Reply {
        let (dir, project, doc) =
            self.with_session(|s| Ok((s.dir.clone(), s.project.clone(), s.history.doc().clone())))?;
        let track = choose_track(&project);
        let stored = OutputCaptions::read(&doc.output);
        let current = fingerprint(&doc);
        let count = caption_ids(&doc).len();
        Ok(json!({
            "available": true,
            "track": track.map(track_name),
            "cached": track.map(|t| cached_locales(&dir, t)).unwrap_or_default(),
            "count": count,
            "captions": doc.output.extra.get(OUTPUT_KEY),
            "fingerprint": current,
            "regenerate": count > 0 && stored.is_some_and(|c| c.fingerprint != current),
        }))
    }

    fn captions_audio(&self, track: Option<&str>) -> Reply {
        let track = self.captions_track(track)?;
        let (dir, project, len) =
            self.with_session(|s| Ok((s.dir.clone(), s.project.clone(), s.limits.rec_len_ns)))?;
        let _one = lock(&WRITING);
        let path = write_wav(self, &dir, &project, track, len)?;
        Ok(json!({
            "path": path,
            "track": track_name(track),
            "sample_rate": SAMPLE_RATE,
            "duration_ns": len,
        }))
    }

    /// From `transcript` (then cached, and its WAV deleted) or, without one, from the transcript
    /// cached for `locale`.
    fn captions_apply(
        &self,
        transcript: Option<Transcript>,
        locale: Option<String>,
        track: Option<&str>,
    ) -> Reply {
        let track = self.captions_track(track)?;
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let transcript = match transcript {
            Some(t) => {
                if t.v != sc_core::captions::MARKER_VERSION {
                    return Err(format!("transcript version {} is not supported", t.v));
                }
                check_locale(&t.locale)?;
                let bytes = serde_json::to_vec(&t).map_err(|e| e.to_string())?;
                std::fs::create_dir_all(crate::editor_media::thumbs_dir(&dir))
                    .map_err(|e| e.to_string())?;
                sc_core::fsio::atomic_write(&transcript_path(&dir, track, &t.locale), &bytes)
                    .map_err(|e| e.to_string())?;
                let _ = std::fs::remove_file(wav_path(&dir, track));
                t
            }
            None => {
                let l = locale.ok_or("missing argument \"transcript\" or \"locale\"")?;
                read_cached(&dir, track, check_locale(&l)?)?
            }
        };
        self.with_session(|s| {
            let doc = s.history.doc().clone();
            let items = caption_items(&doc, &transcript.words, track, &transcript.locale);
            let marker = OutputCaptions::new(track, &transcript.locale, &doc);
            let next = with_captions(&doc, &items, Some(&marker), &s.limits)?;
            let mut v = self.commit_captions(s, next);
            v["count"] = json!(items.len());
            v["locale"] = json!(transcript.locale);
            v["track"] = json!(track_name(track));
            Ok(v)
        })
    }

    fn captions_remove(&self) -> Reply {
        self.with_session(|s| {
            let doc = s.history.doc().clone();
            let removed = caption_ids(&doc).len();
            let next = with_captions(&doc, &[], None, &s.limits)?;
            let mut v = self.commit_captions(s, next);
            v["removed"] = json!(removed);
            Ok(v)
        })
    }

    /// One `History` commit, sealed on both sides so it is its own undo step.
    fn commit_captions(&self, s: &mut crate::editor::Session, next: Doc) -> Value {
        s.history.seal();
        let changed = s.history.commit(next, None);
        s.history.seal();
        if changed {
            self.doc_changed(s)
        } else {
            json!({ "revision": s.history.revision() })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_header_is_16k_mono_16_bit() {
        let h = wav_header(32_000);
        assert_eq!(&h[0..4], b"RIFF");
        assert_eq!(u32::from_le_bytes([h[4], h[5], h[6], h[7]]), 36 + 32_000);
        assert_eq!(&h[8..16], b"WAVEfmt ");
        assert_eq!(u16::from_le_bytes([h[22], h[23]]), 1, "mono");
        assert_eq!(u32::from_le_bytes([h[24], h[25], h[26], h[27]]), 16_000);
        assert_eq!(u16::from_le_bytes([h[34], h[35]]), 16, "16-bit");
        assert_eq!(&h[36..40], b"data");
        assert_eq!(u32::from_le_bytes([h[40], h[41], h[42], h[43]]), 32_000);
    }

    #[test]
    fn a_camera_take_microphone_is_not_the_recording_sound() {
        let mut p = sc_core::project::ProjectV1::new_recording(
            "cap".into(),
            "Captions".into(),
            "2026-12-04T10:00:00+00:00".into(),
            "0.1.0".into(),
            sc_core::ClockKind::MachHost,
        );
        let track = |take: Option<&str>| {
            serde_json::from_value(serde_json::json!({
                "id": "mic", "kind": "mic", "file": "tracks/mic.sctrk", "container": "sctrk",
                "codec": "sctrk", "first_sample_offset_ns": 0, "duration_ns": null,
                "fragment_interval_s": 1.0, "take": take,
                "health": { "frames": 0, "dropped": 0, "writer_not_ready": 0, "gaps": [] }
            }))
            .expect("mic track")
        };
        p.recording.tracks.push(track(Some("camera-2")));
        assert_eq!(
            choose_track(&p),
            None,
            "a take's microphone runs on its own clock"
        );
        p.recording.tracks[0] = track(None);
        assert_eq!(choose_track(&p), Some(TrackKind::Mic));
    }

    #[test]
    fn locales_must_be_safe_file_name_parts() {
        assert!(check_locale("en-US").is_ok());
        assert!(check_locale("zh_Hant_TW").is_ok());
        for bad in ["", "../x", "en US", "a/b"] {
            assert!(check_locale(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn the_reveal_lands_the_last_word_when_it_is_said() {
        let a = words_anim(2_000_000_000, 1_500_000_000, 4);
        let d = a.in_.expect("in").duration_s;
        assert!((d - 2.0).abs() < 1e-9, "{d}");
        let one = words_anim(500_000_000, 0, 1);
        assert!((one.in_.expect("in").duration_s - 0.1).abs() < 1e-9);
    }
}
