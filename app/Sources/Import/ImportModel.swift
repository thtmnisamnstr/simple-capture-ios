import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit

/// The Import sheet's state (docs/PLAN.md D.8): pick, fetch from Photos, re-encode, done.
@Observable
final class ImportModel {
    enum Stage: Equatable {
        case choose
        /// The picker is handing over the file (it may download from iCloud). 0...1, or nil.
        case fetching(Double?)
        /// A file from the Files app is being copied.
        case copying
        case preparing(Double)
        case finishing
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .fetching, .copying, .preparing, .finishing: true
            case .choose, .failed: false
            }
        }
    }

    private(set) var stage: Stage = .choose
    private let app: AppModel
    private let copyFile: @Sendable (URL) throws -> PickedMovie
    /// The import the sheet shows; one that was cancelled may still be winding down.
    private var current: Run?

    private final class Run {
        var cancelled = false
        var job: ImportJob?
        var loadProgress: Progress?

        func cancel() {
            cancelled = true
            loadProgress?.cancel()
            job?.cancel()
        }
    }

    init(
        app: AppModel, copyFile: @escaping @Sendable (URL) throws -> PickedMovie = PickedMovie.init(copying:)
    ) {
        self.app = app
        self.copyFile = copyFile
    }

    /// Starts importing the item the user picked after choosing `chosen`.
    func start(item: PhotosPickerItem, chosen: ImportKind, onDone: @escaping (String) -> Void) {
        let kind = ImportClassifier.kind(
            chosen: chosen,
            isScreenRecording: ImportClassifier.photosSaysScreenRecording(itemIdentifier: item.itemIdentifier)
        )
        start(.fetching(nil), kind: kind, onDone: onDone) { run in
            try await self.fetch(item, for: run)
        }
    }

    /// Imports a video chosen in the Files app (or handed over by another app) as a new project
    /// (ADR-063, the Mac's "plain video → project" parity).
    func start(fileURL: URL, onDone: @escaping (String) -> Void) {
        let copyFile = copyFile
        start(.copying, kind: .video, onDone: onDone) { _ in
            try await Task.detached { try copyFile(fileURL) }.value
        }
    }

    private func start(
        _ first: Stage, kind: ImportKind, onDone: @escaping (String) -> Void,
        pick: @escaping (Run) async throws -> PickedMovie?
    ) {
        guard !stage.isBusy else { return }
        guard let client = app.client else {
            stage = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        let run = Run()
        current = run
        stage = first
        ScreenAwake.shared.set("import", true)
        let projects = app.paths.projects
        Task {
            var picked: PickedMovie?
            defer {
                picked?.remove()
                if self.current === run { ScreenAwake.shared.set("import", false) }
            }
            do {
                picked = try await pick(run)
                guard let picked else { throw ImportError.noVideo }
                if run.cancelled { throw ImportError.cancelled }
                let job = ImportJob(
                    source: picked.url, kind: kind, backend: EngineRecordingBackend(client: client),
                    projectsDir: projects)
                run.job = job
                let summary = try await job.run { phase in
                    Task { @MainActor in self.show(phase, of: run) }
                }
                guard self.current === run else { return }
                self.stage = .finishing
                onDone(summary.dir)
            } catch {
                // cancel() and interrupt() already chose what the sheet shows.
                guard !run.cancelled else { return }
                self.stage = .failed(Self.message(for: error))
            }
        }
    }

    private func show(_ phase: ImportJob.Phase, of run: Run) {
        guard current === run, stage.isBusy, !run.cancelled else { return }
        switch phase {
        case .checking: stage = .preparing(0)
        case .preparing(let p): stage = .preparing(p)
        case .finishing: stage = .finishing
        }
    }

    private func fetch(_ item: PhotosPickerItem, for run: Run) async throws -> PickedMovie? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<PickedMovie?, any Error>) in
            let progress = item.loadTransferable(type: PickedMovie.self) { result in
                cont.resume(with: result)
            }
            run.loadProgress = progress
            self.watch(progress, of: run)
        }
    }

    private func watch(_ progress: Progress, of run: Run) {
        Task { [weak self] in
            while let self, self.current === run, case .fetching = self.stage, !progress.isFinished,
                !progress.isCancelled
            {
                let f = progress.totalUnitCount > 0 ? progress.fractionCompleted : nil
                self.stage = .fetching(f)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// Cancels whatever is running; the sheet returns to the two choices.
    func cancel() { stop(.choose) }

    /// The app left the screen: the encoder cannot run in the background, so the import stops.
    func interrupt() { stop(.failed(ImportError.interrupted.localizedDescription)) }

    private func stop(_ then: Stage) {
        guard stage.isBusy else { return }
        current?.cancel()
        stage = then
    }

    func reset() {
        if !stage.isBusy { stage = .choose }
    }

    static func message(for error: any Error) -> String {
        if let e = error as? ImportError { return e.localizedDescription }
        if error is CancellationError { return ImportError.cancelled.localizedDescription }
        return ImportError.failed(EngineErrorText.of(error)).localizedDescription
    }
}
