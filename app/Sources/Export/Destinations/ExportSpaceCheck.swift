import Foundation

/// The free-space rule of docs/PLAN.md D.6: an export refuses to start with less than 500 MB
/// free (plus the estimated file size, when known) and says how much more is needed.
nonisolated enum ExportSpaceCheck {
    static let minimumFreeBytes: Int64 = 500_000_000

    enum Verdict: Equatable {
        case enough
        case insufficient(neededBytes: Int64)
    }

    static func verdict(availableBytes: Int64, estimatedBytes: Int64 = 0) -> Verdict {
        let required = minimumFreeBytes + max(0, estimatedBytes)
        return availableBytes >= required ? .enough : .insufficient(neededBytes: required - availableBytes)
    }

    /// Space the system would free up for an important, user-started task.
    static func availableBytes(at directory: URL) throws -> Int64 {
        let values = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func check(directory: URL, estimatedBytes: Int64 = 0) throws -> Verdict {
        verdict(availableBytes: try availableBytes(at: directory), estimatedBytes: estimatedBytes)
    }

    static func message(neededBytes: Int64) -> String {
        let amount = ByteCountFormatter.string(fromByteCount: neededBytes, countStyle: .file)
        return "There isn't enough free space to export. Free up \(amount) and try again."
    }
}
