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
        case preparing(Double)
        case finishing
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .fetching, .preparing, .finishing: true
            case .choose, .failed: false
            }
        }
    }

    private(set) var stage: Stage = .choose
    private let app: AppModel
    private var task: Task<Void, Never>?
    private var job: ImportJob?
    private var loadProgress: Progress?
    private var cancelled = false

    init(app: AppModel) {
        self.app = app
    }

    /// Starts importing the item the user picked after choosing `chosen`.
    func start(item: PhotosPickerItem, chosen: ImportKind, onDone: @escaping (String) -> Void) {
        guard !stage.isBusy else { return }
        guard let client = app.client else {
            stage = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        cancelled = false
        stage = .fetching(nil)
        UIApplication.shared.isIdleTimerDisabled = true
        let kind = ImportClassifier.kind(
            chosen: chosen,
            isScreenRecording: ImportClassifier.photosSaysScreenRecording(itemIdentifier: item.itemIdentifier)
        )
        let projects = app.paths.projects
        task = Task { [weak self] in
            guard let self else { return }
            var picked: PickedMovie?
            defer {
                picked?.remove()
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                picked = try await self.fetch(item)
                guard let picked else { throw ImportError.noVideo }
                if self.cancelled { throw ImportError.cancelled }
                let job = ImportJob(
                    source: picked.url, kind: kind, backend: EngineRecordingBackend(client: client),
                    projectsDir: projects)
                self.job = job
                let summary = try await job.run { phase in
                    Task { @MainActor in self.show(phase) }
                }
                self.job = nil
                self.stage = .finishing
                onDone(summary.dir)
            } catch {
                self.job = nil
                // cancel() and interrupt() already chose what the sheet shows.
                if !self.cancelled { self.stage = .failed(Self.message(for: error)) }
            }
        }
    }

    /// Imports a video chosen in the Files app (or handed over by another app) as a new project
    /// (ADR-063, the Mac's "plain video → project" parity).
    func start(fileURL: URL, onDone: @escaping (String) -> Void) {
        guard !stage.isBusy else { return }
        guard let client = app.client else {
            stage = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        cancelled = false
        stage = .fetching(nil)
        UIApplication.shared.isIdleTimerDisabled = true
        let projects = app.paths.projects
        let tmp = app.paths.tmp.appendingPathComponent("files-import-\(UUID().uuidString)", isDirectory: true)
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                try? FileManager.default.removeItem(at: tmp)
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let copy = try Self.copyIn(fileURL, to: tmp)
                if self.cancelled { throw ImportError.cancelled }
                let job = ImportJob(
                    source: copy, kind: .video, backend: EngineRecordingBackend(client: client),
                    projectsDir: projects)
                self.job = job
                let summary = try await job.run { phase in
                    Task { @MainActor in self.show(phase) }
                }
                self.job = nil
                self.stage = .finishing
                onDone(summary.dir)
            } catch {
                self.job = nil
                if !self.cancelled { self.stage = .failed(Self.message(for: error)) }
            }
        }
    }

    nonisolated static func copyIn(_ url: URL, to dir: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }

    private func show(_ phase: ImportJob.Phase) {
        guard stage.isBusy, !cancelled else { return }
        switch phase {
        case .checking: stage = .preparing(0)
        case .preparing(let p): stage = .preparing(p)
        case .finishing: stage = .finishing
        }
    }

    private func fetch(_ item: PhotosPickerItem) async throws -> PickedMovie? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<PickedMovie?, any Error>) in
            let progress = item.loadTransferable(type: PickedMovie.self) { result in
                cont.resume(with: result)
            }
            self.loadProgress = progress
            self.watch(progress)
        }
    }

    private func watch(_ progress: Progress) {
        Task { [weak self] in
            while let self, case .fetching = self.stage, !progress.isFinished, !progress.isCancelled {
                let f = progress.totalUnitCount > 0 ? progress.fractionCompleted : nil
                self.stage = .fetching(f)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// Cancels whatever is running; the sheet returns to the two choices.
    func cancel() {
        guard stage.isBusy else { return }
        cancelled = true
        loadProgress?.cancel()
        job?.cancel()
        stage = .choose
    }

    /// The app left the screen: the encoder cannot run in the background, so the import stops.
    func interrupt() {
        guard stage.isBusy else { return }
        cancelled = true
        loadProgress?.cancel()
        job?.cancel()
        stage = .failed(ImportError.interrupted.localizedDescription)
    }

    func reset() {
        if !stage.isBusy { stage = .choose }
    }

    static func message(for error: any Error) -> String {
        if let e = error as? ImportError { return e.localizedDescription }
        if error is CancellationError { return ImportError.cancelled.localizedDescription }
        return ImportError.failed(error.localizedDescription).localizedDescription
    }
}
