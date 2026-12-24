import Foundation
import SCLink
import SCLinkProtocol

/// What the Mac sends to this device (ADR-059, desktop ADR-074): a project lands in the Library
/// through the engine (`library_land`: checked, a fresh id when the Library already has that one,
/// never merged), an exported video lands in the Exports folder under a free name. An export
/// identical to one already there is reported as `already`.
nonisolated struct PhoneLinkReceiver: LinkReceiver {
    let backend: any LibraryBackend
    let exports: ExportsFolder
    let projects: URL
    let activity: any ProjectActivitySource

    func land(kind: PushKind, name: String, staged: URL) async throws -> LandResult {
        try await land(kind: kind, name: name, staged: staged, from: nil)
    }

    func land(kind: PushKind, name: String, staged: URL, from sender: ConnectedPeer?) async throws
        -> LandResult
    {
        switch kind {
        case .project:
            do {
                let r = try await backend.land(staged: staged.path, deviceID: sender?.deviceID, rev: nil)
                return LandResult(name: r.name, already: r.already)
            } catch {
                throw ReceiverError.badRequest(EngineErrorText.of(error))
            }
        case .export:
            if let twin = Self.twin(of: staged, named: name, in: exports) {
                try? FileManager.default.removeItem(at: staged)
                return LandResult(name: twin, already: true)
            }
            do {
                let kept = try exports.adopt(staged, as: name)
                return LandResult(name: kept.lastPathComponent, already: false)
            } catch {
                throw ReceiverError.io(error.localizedDescription)
            }
        default:
            throw ReceiverError.badRequest("simple-capture can't receive this kind of item.")
        }
    }

    let replacesOriginals = true

    /// Desktop ADR-096: an edited copy comes back from another device; the original it replaces
    /// goes to Recently Deleted.
    func land(back staged: URL, name: String, replaces: String, from sender: ConnectedPeer?) async throws
        -> LandResult
    {
        let r: LibraryLandBackResult
        do {
            r = try await backend.landBack(
                staged: staged.path, deviceID: sender?.deviceID, busy: activity.busyDirs().sorted())
        } catch {
            throw ReceiverError.badRequest(EngineErrorText.of(error))
        }
        if r.in_use {
            throw ReceiverError.inUse("It is open, being exported or getting a camera take there.")
        }
        return LandResult(
            name: r.name ?? name, already: r.already ?? false, replaced: r.replaced ?? false, rev: r.rev,
            kept: r.kept)
    }

    func freeBytes() -> Int64? {
        let v = try? projects.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }

    /// An export already in the folder with the same bytes: `name` or one of its " 2", " 3" …
    /// copies.
    static func twin(of file: URL, named name: String, in folder: ExportsFolder) -> String? {
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        let fm = FileManager.default
        let candidates = [name] + (2...20).map { ext.isEmpty ? "\(base) \($0)" : "\(base) \($0).\(ext)" }
        for c in candidates {
            let url = folder.url.appendingPathComponent(c)
            guard fm.fileExists(atPath: url.path) else { continue }
            if fm.contentsEqual(atPath: url.path, andPath: file.path) { return c }
        }
        return nil
    }
}
