import Foundation
import Observation

/// Which projects the app is changing right now, for the link's `state` (docs/PLAN.md M9.2, as
/// changed by ADR-066): a project getting Add Yourself tracks is `busy`. One open in the editor
/// is not, as on the Mac: the editor saves atomically and a copy that sees the project change
/// mid-way fails its `rev` check, so Handoff can copy what is being edited. A take the recorder is
/// writing is already `recording` in its `project.json`, and any folder holding the engine's
/// `.lock` (a take between begin and finish, `add_tracks`) is `busy` too; the provider checks
/// both itself.
nonisolated protocol ProjectActivitySource: Sendable {
    /// Absolute project folder paths, standardized.
    func busyDirs() async -> Set<String>
}

/// The app's activity, read from the router: the Add Yourself cover names the project it works
/// on.
@MainActor
@Observable
final class ProjectActivity: ProjectActivitySource {
    let router: AppRouter

    init(router: AppRouter) {
        self.router = router
    }

    var busy: Set<String> {
        var out = Set<String>()
        if case .addYourself(let dir, _) = router.cover { out.insert(Self.standard(dir)) }
        return out
    }

    /// True while Record, Add Yourself or Export keeps the screen awake itself, so the link must
    /// not turn the idle timer back on when a Mac disconnects.
    var holdsScreenAwake: Bool {
        if router.cover != nil { return true }
        if case .export = router.sheet { return true }
        return false
    }

    func busyDirs() async -> Set<String> { busy }

    nonisolated static func standard(_ dir: String) -> String {
        URL(fileURLWithPath: dir).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

/// A fixed set (tests).
nonisolated struct FixedProjectActivity: ProjectActivitySource {
    var dirs: Set<String> = []
    func busyDirs() async -> Set<String> { Set(dirs.map(ProjectActivity.standard)) }
}
