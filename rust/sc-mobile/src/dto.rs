//! Event DTOs from the desktop engine/app/src/dto.rs, mirrored by ui/src/lib/types.ts.

use sc_export::{ExportProgress, ExportState};
use sc_record::recovery::{Outcome, RecoveryReport};
use serde_json::{Value, json};

pub fn export_state(id: &str, s: &ExportState) -> Value {
    match s {
        ExportState::Preparing => json!({"id": id, "state": "preparing"}),
        ExportState::Rendering => json!({"id": id, "state": "rendering"}),
        ExportState::Finalizing => json!({"id": id, "state": "finalizing"}),
        ExportState::Canceled => json!({"id": id, "state": "canceled"}),
        ExportState::Done { path } => {
            json!({"id": id, "state": "done", "path": path.to_string_lossy()})
        }
        ExportState::Failed { error } => json!({"id": id, "state": "failed", "error": error}),
    }
}

pub fn export_progress(id: &str, p: &ExportProgress) -> Value {
    json!({"id": id, "frames_done": p.frames_done, "frames_total": p.frames_total,
           "fps": p.fps, "eta_s": p.eta_s})
}

pub fn recovery(r: &RecoveryReport) -> Value {
    let outcome = match r.outcome {
        Outcome::Recovered => "recovered",
        Outcome::Damaged => "damaged",
        Outcome::AlreadyFinal => "already_final",
        Outcome::Locked => "locked",
        Outcome::NotAProject => "not_a_project",
    };
    json!({"dir": r.dir.to_string_lossy(), "outcome": outcome, "segments": r.segments,
           "dropped_segments": r.dropped_segments, "notes": r.notes})
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[test]
    fn event_payloads() {
        assert_eq!(
            export_state(
                "j",
                &ExportState::Done {
                    path: PathBuf::from("/o.mp4")
                }
            ),
            json!({"id":"j","state":"done","path":"/o.mp4"})
        );
        let r = RecoveryReport {
            dir: PathBuf::from("/d"),
            outcome: Outcome::AlreadyFinal,
            segments: 2,
            dropped_segments: vec![],
            notes: vec!["n".into()],
        };
        assert_eq!(recovery(&r)["outcome"], "already_final");
    }
}
