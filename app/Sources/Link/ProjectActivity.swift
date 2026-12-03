import Foundation
import Observation

/// Which projects the app is changing right now, for the link's `state` (docs/PLAN.md M9.2): a
/// project open in the editor or getting Add Yourself tracks is `busy`. A take the recorder is
/// writing is already `recording` in its `project.json`, and any folder holding the engine's
/// `.lock` (a take between begin and finish, `add_tracks`) is `busy` too; the provider checks
/// both itself.
nonisolated protocol ProjectActivitySource: Sendable {
    /// Absolute project folder paths, standardized.
    func busyDirs() async -> Set<String>
}

/// The app's activity, read from the router: the editor route and the Add Yourself cover name the
/// project they work on.
@MainActor
@Observable
final class ProjectActivity: ProjectActivitySource {
    let router: AppRouter

    init(router: AppRouter) {
        self.router = router
    }

    var busy: Set<String> {
        var out = Set<String>()
        for route in router.path {
            if case .editor(let dir) = route { out.insert(Self.standard(dir)) }
        }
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
