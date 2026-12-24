import Foundation

/// `Documents/.sc-incoming` holds copies on their way in. A copy that was never finished stays
/// there so trying again can carry on, but not for ever: anything untouched for a week goes when
/// the app starts. The folder is kept out of iCloud Backup; finished projects are backed up where
/// they land.
nonisolated enum IncomingCleanup {
    static let keepFor: TimeInterval = 7 * 24 * 60 * 60
    static let keepCloudFor: TimeInterval = 60 * 60

    /// Removes staged items not modified within `keepFor`, two levels down (`from-mac/<token>`,
    /// `from-peer/<id>.part`, `opened/<uuid>`), and marks the folder as not backed up.
    static func run(root: URL, now: Date = Date(), fm: FileManager = .default) {
        guard fm.fileExists(atPath: root.path) else { return }
        var r = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? r.setResourceValues(values)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for group in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            // An iCloud copy starts over when it is tried again, so what a killed one left is no use.
            if group.lastPathComponent.hasPrefix("cloud-") {
                if now.timeIntervalSince(newest(group, fm: fm)) > keepCloudFor {
                    try? fm.removeItem(at: group)
                }
                continue
            }
            for item in (try? fm.contentsOfDirectory(at: group, includingPropertiesForKeys: keys)) ?? [] {
                let modified = newest(item, fm: fm)
                if now.timeIntervalSince(modified) > keepFor { try? fm.removeItem(at: item) }
            }
        }
    }

    /// The latest modification inside `url`, so a copy still receiving files is never old.
    private static func newest(_ url: URL, fm: FileManager) -> Date {
        let own = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        var latest = own ?? .distantPast
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let f as URL in e {
                if let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate,
                    d > latest
                {
                    latest = d
                }
            }
        }
        return latest
    }
}
