//! A project made on the phone (docs/PLAN.md G.1). Swift writes the track files; this module
//! creates the project before the first frame and finalizes it afterwards. JSON shapes are in
//! docs/FFI_RECORDING.md.
//!
//! STUB: the signatures below are the contract the session layer (engine.rs) calls. The bodies
//! are written by the recording/export port.

use std::path::Path;

use sc_platform::Decoder;

use crate::error::{ScError, ScResult};

/// G.1 `begin`: creates the project folder, `tracks/`, takes the lock and writes `project.json`
/// in state `recording`. Returns `{"id","dir","files":{"<track id>":"<absolute path>"}}`.
pub fn begin(projects_dir: &Path, spec_json: &str, app_version: &str) -> ScResult<String> {
    let _ = (projects_dir, spec_json, app_version);
    Err(ScError::msg("assemble::begin is not implemented yet"))
}

/// G.1 `finish`: probes the files and finalizes. Returns
/// `{"id","dir","duration_ns","warnings":[...]}`.
pub fn finish(dir: &Path, result_json: &str, decoder: &dyn Decoder) -> ScResult<String> {
    let _ = (dir, result_json, decoder);
    Err(ScError::msg("assemble::finish is not implemented yet"))
}

/// G.1 `discard`: deletes a take the user threw away.
pub fn discard(dir: &Path) -> ScResult<()> {
    let _ = dir;
    Err(ScError::msg("assemble::discard is not implemented yet"))
}

/// G.1 `add_tracks` ("add yourself afterward"). Returns the same summary as `finish`.
pub fn add_tracks(dir: &Path, spec_json: &str, decoder: &dyn Decoder) -> ScResult<String> {
    let _ = (dir, spec_json, decoder);
    Err(ScError::msg("assemble::add_tracks is not implemented yet"))
}
