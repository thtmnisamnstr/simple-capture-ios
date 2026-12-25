//! Recently Deleted (ADR-067): deleting a project on the phone moves it here, as the Mac moves
//! it to the Trash, and it is deleted for good after 30 days or when the user empties it. The
//! folder starts with a dot, so the Library, the device link and the Files app leave it out.

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::Serialize;

use crate::library::{ProjectSummary, free_folder_name};

pub const FOLDER: &str = ".recently-deleted";
/// A dot file in each deleted project: when it was deleted, in seconds since 1970.
const DELETED_AT: &str = ".deleted-at";
pub const KEEP: Duration = Duration::from_secs(30 * 24 * 60 * 60);

#[derive(Debug, Clone, Serialize)]
pub struct DeletedProject {
    #[serde(flatten)]
    pub summary: ProjectSummary,
    pub deleted_at_s: u64,
}

fn secs(t: SystemTime) -> u64 {
    t.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

fn file_name(dir: &Path) -> Result<String, String> {
    dir.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .ok_or_else(|| format!("{} has no folder name", dir.display()))
}

/// Moves `dir` (a project directly in `root`) into Recently Deleted.
pub fn delete(root: &Path, dir: &Path, now: SystemTime) -> Result<PathBuf, String> {
    let bin = root.join(FOLDER);
    std::fs::create_dir_all(&bin).map_err(|e| format!("{}: {e}", bin.display()))?;
    let dest = bin.join(free_folder_name(&bin, &file_name(dir)?));
    std::fs::rename(dir, &dest).map_err(|e| format!("{}: {e}", dir.display()))?;
    let _ = std::fs::write(dest.join(DELETED_AT), secs(now).to_string());
    Ok(dest)
}

fn deleted_at(dir: &Path) -> u64 {
    std::fs::read_to_string(dir.join(DELETED_AT))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .or_else(|| {
            std::fs::metadata(dir)
                .and_then(|m| m.modified())
                .ok()
                .map(secs)
        })
        .unwrap_or(0)
}

/// The deleted projects, most recently deleted first.
pub fn list(root: &Path) -> Vec<DeletedProject> {
    let mut out: Vec<DeletedProject> = crate::library::scan(&root.join(FOLDER))
        .0
        .into_iter()
        .map(|summary| DeletedProject {
            deleted_at_s: deleted_at(&summary.dir),
            summary,
        })
        .collect();
    out.sort_by_key(|d| std::cmp::Reverse(d.deleted_at_s));
    out
}

fn in_bin(root: &Path, name: &str) -> Result<PathBuf, String> {
    crate::library::project_in(&root.join(FOLDER), name)
        .ok_or_else(|| "That project is no longer in Recently Deleted.".to_string())
}

/// Puts a deleted project back in the Library, under a free name.
pub fn restore(root: &Path, name: &str) -> Result<PathBuf, String> {
    let dir = in_bin(root, name)?;
    let dest = root.join(free_folder_name(root, name));
    std::fs::rename(&dir, &dest).map_err(|e| format!("{}: {e}", dir.display()))?;
    let _ = std::fs::remove_file(dest.join(DELETED_AT));
    Ok(dest)
}

/// Deletes one project for good (`Some(name)`) or all of them (`None`); returns how many.
pub fn purge(root: &Path, name: Option<&str>) -> Result<usize, String> {
    let dirs = match name {
        Some(n) => vec![in_bin(root, n)?],
        None => list(root).into_iter().map(|d| d.summary.dir).collect(),
    };
    for d in &dirs {
        std::fs::remove_dir_all(d).map_err(|e| format!("{}: {e}", d.display()))?;
    }
    Ok(dirs.len())
}

/// Deletes for good what was deleted longer ago than [`KEEP`].
pub fn purge_old(root: &Path, now: SystemTime) -> usize {
    let cutoff = secs(now).saturating_sub(KEEP.as_secs());
    list(root)
        .into_iter()
        .filter(|d| d.deleted_at_s < cutoff)
        .filter(|d| std::fs::remove_dir_all(&d.summary.dir).is_ok())
        .count()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn project(root: &Path, name: &str) -> PathBuf {
        let dir = root.join(name);
        std::fs::create_dir_all(&dir).expect("dir");
        let mut p = sc_core::project::ProjectV1::new_recording(
            sc_core::ids::new_id(),
            "Walk".into(),
            "2026-12-04T10:00:00+00:00".into(),
            "0.1.0".into(),
            sc_core::ClockKind::MachHost,
        );
        p.state = sc_core::project::ProjectState::Finalized;
        p.save(&dir).expect("save");
        dir
    }

    fn temp(tag: &str) -> PathBuf {
        let root = std::env::temp_dir().join(format!(
            "sc-mobile-deleted-{tag}-{}-{:?}",
            std::process::id(),
            std::thread::current().id()
        ));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).expect("root");
        root
    }

    #[test]
    fn deleting_moves_out_of_the_library_and_restoring_brings_it_back() {
        let root = temp("restore");
        let dir = project(&root, "2026-12-04 10.00.00 Walk.sc");
        let now = SystemTime::now();
        delete(&root, &dir, now).expect("delete");
        assert!(
            crate::library::scan(&root).0.is_empty(),
            "gone from the Library"
        );
        let bin = list(&root);
        assert_eq!(bin.len(), 1);
        assert_eq!(bin[0].deleted_at_s, secs(now));
        // A new project took the name meanwhile: the restored one gets a free name.
        project(&root, "2026-12-04 10.00.00 Walk.sc");
        let back = restore(&root, "2026-12-04 10.00.00 Walk.sc").expect("restore");
        assert!(
            back.ends_with("2026-12-04 10.00.00 Walk 2.sc"),
            "{}",
            back.display()
        );
        assert!(!back.join(DELETED_AT).exists());
        assert_eq!(crate::library::scan(&root).0.len(), 2);
        assert!(list(&root).is_empty());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn old_ones_go_after_thirty_days_and_purge_empties() {
        let root = temp("purge");
        let a = project(&root, "A.sc");
        let b = project(&root, "B.sc");
        let now = SystemTime::now();
        delete(&root, &a, now - KEEP - Duration::from_secs(60)).expect("old");
        delete(&root, &b, now).expect("new");
        assert_eq!(purge_old(&root, now), 1);
        assert_eq!(list(&root).len(), 1);
        assert!(
            purge(&root, Some("../B.sc")).is_err(),
            "names stay inside the folder"
        );
        assert_eq!(purge(&root, None).expect("purge"), 1);
        assert!(list(&root).is_empty());
        let _ = std::fs::remove_dir_all(&root);
    }
}
