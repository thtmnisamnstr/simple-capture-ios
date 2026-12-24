import Foundation
import Testing

@testable import SimpleCapture

@Suite struct IncomingCleanupTests {
    @Test func whatAKilledICloudCopyLeftGoesTheNextTimeButNotOneUnderWay() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(".sc-incoming")
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        let old = root.appendingPathComponent("cloud-1.part")
        let underWay = root.appendingPathComponent("cloud-2.part")
        let now = Date()
        for d in [old, underWay] {
            let file = d.appendingPathComponent("project.json")
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data([1]).write(to: file)
            let recorded = now.addingTimeInterval(-10 * 24 * 60 * 60)
            try fm.setAttributes([.modificationDate: recorded], ofItemAtPath: file.path)
        }
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-7200)], ofItemAtPath: old.path)

        IncomingCleanup.run(root: root, now: now)

        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: underWay.appendingPathComponent("project.json").path))
    }

    @Test func unfinishedCopiesGoAfterAWeekAndTheFolderIsNotBackedUp() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(".sc-incoming")
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        let old = root.appendingPathComponent("from-peer/old.part")
        let fresh = root.appendingPathComponent("from-mac/fresh")
        let oldButBusy = root.appendingPathComponent("from-mac/still-arriving")
        for d in [old, fresh, oldButBusy] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        let file = oldButBusy.appendingPathComponent("screen.sctrk")
        try Data([1]).write(to: file)
        let now = Date()
        let tenDaysAgo = now.addingTimeInterval(-10 * 24 * 60 * 60)
        try fm.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: old.path)
        try fm.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: oldButBusy.path)

        IncomingCleanup.run(root: root, now: now)

        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: fresh.path))
        #expect(fm.fileExists(atPath: file.path), "a file written recently keeps its copy")
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}
