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
        /// Copies in iCloud; with a project, copies that one there (ADR-098).
        case cloud(projectDir: String?)
        /// `-scCaptureFake`: Record for This Mac with a scripted Mac (debug builds, ADR-071).
        case captureFake(script: String)

        var id: String {
            switch self {
            case .exports: "exports"
            case .recentlyDeleted: "recently-deleted"
            case .cloud(let dir): "cloud:\(dir ?? "")"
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

    /// What is on screen, or offered, changed (a Screen + Camera recording's camera may be
    /// settled now, ADR-091).
    @ObservationIgnored var onChange: () -> Void = {}

    var path: [Route] = []
    var sheet: Sheet?
    var cover: Cover? { didSet { onChange() } }

    /// The Record screen is recording, or the editor's own take or Export sheet is up: nothing
    /// opens over it (ADR-108). Those screens set it.
    var occupied = false

    /// Recording or exporting: work that would compete for the device waits.
    var isWorking: Bool {
        if case .export = sheet { return true }
        return occupied || cover != nil
    }

    /// A project that became ready while the user was busy elsewhere (an export, another
    /// project, a sheet): offered by a notice instead of taking the screen away.
    struct Arrival: Equatable {
        var message: String
        var dir: String
        var camera: BroadcastRequest.Camera?
    }

    private(set) var pendingArrival: Arrival? { didSet { onChange() } }

    /// The recording Add Yourself was opened on after a Screen + Camera arrival: cancelling it
    /// still opens the editor on the recording (ADR-077). Nil for every other presentation.
    private(set) var addYourselfArrival: String?

    /// True when jumping to another screen would interrupt the user: a sheet is up, a recording
    /// or Add Yourself is running, or a project is open in the editor. The Record screen alone is
    /// not busy: the editor opening after a screen recording is what it promises.
    var isBusy: Bool {
        if sheet != nil || occupied { return true }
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

    /// The project open in the editor.
    var editing: String? {
        guard case .editor(let dir) = path.last else { return nil }
        return dir
    }

    /// The same for a project that took a while to come: it opens only where it was asked for, in
    /// the Library or, with `over`, in that project's editor. A recording is never interrupted.
    func arrive(dir: String, over editor: String?, message: String) {
        let asked: [Route] = editor.map { [.editor(projectDir: $0)] } ?? []
        if sheet == nil, cover == nil, !occupied, path == asked {
            openEditor(dir)
        } else {
            pendingArrival = Arrival(message: message, dir: dir, camera: nil)
        }
    }

    func openPendingArrival() {
        guard let a = pendingArrival else { return }
        pendingArrival = nil
        open(a)
    }

    func dismissPendingArrival() {
        pendingArrival = nil
    }

    /// Whether the camera for the recording in `dir` is being recorded, or still offered.
    func awaitsCamera(_ dir: String) -> Bool {
        if let a = pendingArrival, a.dir == dir, a.camera != nil { return true }
        if case .addYourself(dir, _) = cover { return true }
        return false
    }

    /// With a camera, Add Yourself opens over the Library, not over the editor: the editor
    /// opens once `add_tracks` has added the camera, or on the recording alone when the user
    /// cancels (ADR-077).
    private func open(_ a: Arrival) {
        if let camera = a.camera {
            present(.addYourself(projectDir: a.dir, camera: camera))
            addYourselfArrival = a.dir
        } else {
            openEditor(a.dir)
        }
    }

    func openEditor(_ projectDir: String) {
        sheet = nil
        cover = nil
        addYourselfArrival = nil
        path = [.editor(projectDir: projectDir)]
    }

    func showLibrary() {
        sheet = nil
        cover = nil
        addYourselfArrival = nil
        path = []
    }

    func present(_ sheet: Sheet) {
        cover = nil
        addYourselfArrival = nil
        self.sheet = sheet
    }

    /// Add Yourself never runs over an open editor: `add_tracks` changes the project under it,
    /// and SwiftUI would keep the old editor when the same route came back (ADR-077).
    func present(_ cover: Cover) {
        sheet = nil
        addYourselfArrival = nil
        if case .addYourself = cover { path = [] }
        self.cover = cover
    }

    /// Record, Import and Add Yourself end here: with a project the editor opens on it (the
    /// desktop's `after_recording`); with nil (cancelled, discarded) the presentation just closes,
    /// except that Add Yourself opened after a recording still opens the editor on it.
    func finished(with projectDir: String?) {
        if let dir = projectDir ?? addYourselfArrival {
            openEditor(dir)
        } else {
            sheet = nil
            cover = nil
        }
    }

    func dismissSheet() { sheet = nil }

    /// A project folder followed a rename (`project-renamed`). The editor's route is left alone:
    /// while a project is open its folder moves only when the editor closes.
    func projectMoved(from: String, to: String) {
        guard from != to else { return }
        if case .export(let dir) = sheet, dir == from { sheet = .export(projectDir: to) }
        if case .addYourself(let dir, let camera) = cover, dir == from {
            cover = .addYourself(projectDir: to, camera: camera)
        }
        if addYourselfArrival == from { addYourselfArrival = to }
        if pendingArrival?.dir == from { pendingArrival?.dir = to }
    }
}
