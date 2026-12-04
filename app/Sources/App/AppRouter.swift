import Foundation
import Observation

/// Where the app is: the navigation stack under the Library and the one sheet or full-screen cover
/// on top of it (docs/PLAN.md D.8). Screens change it through these methods; `RootView` renders
/// it. Opening one presentation closes any other, because SwiftUI shows one at a time.
@Observable
final class AppRouter {
    enum Route: Hashable {
        case editor(projectDir: String)
    }

    enum Sheet: Identifiable, Hashable {
        case importer
        case export(projectDir: String)
        case settings
        case link
        case lab
        case exports
        case send(SendItem)
        /// Import a video file as a new project (from Exports).
        case importFile(path: String)
        /// Deleted projects kept for 30 days (ADR-067).
        case recentlyDeleted
        /// `-scCaptureFake`: Record for This Mac with a scripted Mac (debug builds, ADR-071).
        case captureFake(script: String)

        var id: String {
            switch self {
            case .exports: "exports"
            case .recentlyDeleted: "recently-deleted"
            case .send(let item): "send:\(item.id)"
            case .importFile(let path): "import-file:\(path)"
            case .importer: "import"
            case .export(let dir): "export:\(dir)"
            case .settings: "settings"
            case .link: "link"
            case .lab: "lab"
            case .captureFake(let script): "capture-fake:\(script)"
            }
        }
    }

    enum Cover: Identifiable, Hashable {
        case record
        /// Add Yourself on a project; `camera` is the camera to record (front by default, or
        /// what Screen + Camera chose).
        case addYourself(projectDir: String, camera: BroadcastRequest.Camera = .front)

        var id: String {
            switch self {
            case .record: "record"
            case .addYourself(let dir, let camera): "add:\(camera.rawValue):\(dir)"
            }
        }
    }

    var path: [Route] = []
    var sheet: Sheet?
    var cover: Cover?

    /// A project that became ready while the user was busy elsewhere (an export, another
    /// project, a sheet): offered by a notice instead of taking the screen away.
    struct Arrival: Equatable {
        var message: String
        var dir: String
        var camera: BroadcastRequest.Camera?
    }

    private(set) var pendingArrival: Arrival?

    /// True when jumping to another screen would interrupt the user: a sheet is up, Add
    /// Yourself is running, or a project is open in the editor. The Record screen is not busy:
    /// the editor opening after a recording is what it promises.
    var isBusy: Bool {
        if sheet != nil { return true }
        if case .addYourself = cover { return true }
        return cover == nil && !path.isEmpty
    }

    /// A finished screen recording or an opened project: open it now, or offer it when the user
    /// is busy (ADR-063). With `camera`, Add Yourself opens on it (Screen + Camera "right after").
    func arrive(dir: String, camera: BroadcastRequest.Camera?, message: String) {
        if isBusy {
            pendingArrival = Arrival(message: message, dir: dir, camera: camera)
        } else {
            open(Arrival(message: message, dir: dir, camera: camera))
        }
    }

    func openPendingArrival() {
        guard let a = pendingArrival else { return }
        pendingArrival = nil
        open(a)
    }

    func dismissPendingArrival() { pendingArrival = nil }

    private func open(_ a: Arrival) {
        if let camera = a.camera {
            path = [.editor(projectDir: a.dir)]
            present(.addYourself(projectDir: a.dir, camera: camera))
        } else {
            openEditor(a.dir)
        }
    }

    func openEditor(_ projectDir: String) {
        sheet = nil
        cover = nil
        path = [.editor(projectDir: projectDir)]
    }

    func showLibrary() {
        sheet = nil
        cover = nil
        path = []
    }

    func present(_ sheet: Sheet) {
        cover = nil
        self.sheet = sheet
    }

    func present(_ cover: Cover) {
        sheet = nil
        self.cover = cover
    }

    /// Record, Import and Add Yourself end here: with a project the editor opens on it (the
    /// desktop's `after_recording`); with nil (cancelled, discarded) the presentation just closes.
    func finished(with projectDir: String?) {
        if let projectDir {
            openEditor(projectDir)
        } else {
            sheet = nil
            cover = nil
        }
    }

    func dismissSheet() { sheet = nil }

    func dismissCover() { cover = nil }

    /// A project folder followed a rename (`project-renamed`). The editor's route is left alone:
    /// while a project is open its folder moves only when the editor closes.
    func projectMoved(from: String, to: String) {
        guard from != to else { return }
        if case .export(let dir) = sheet, dir == from { sheet = .export(projectDir: to) }
        if case .addYourself(let dir, let camera) = cover, dir == from {
            cover = .addYourself(projectDir: to, camera: camera)
        }
    }
}
