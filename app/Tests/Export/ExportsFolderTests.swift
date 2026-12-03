import Foundation
import Testing

@testable import SimpleCapture

/// ADR-059: the device's kept Exports folder.
struct ExportsFolderTests {
    func folder() throws -> ExportsFolder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("docs-\(UUID().uuidString)")
        let f = ExportsFolder(projects: root)
        f.ensure()
        return f
    }

    @Test func itIsExportsInsideTheProjectsFolder() {
        let f = ExportsFolder(projects: URL(fileURLWithPath: "/docs"))
        #expect(f.url.path == "/docs/Exports")
    }

    @Test func listsVideosAndGIFsNewestFirst() throws {
        let f = try folder()
        let fm = FileManager.default
        for (name, age) in [
            ("a.mp4", 30.0), ("b.gif", 10.0), ("c.mov", 20.0), ("notes.txt", 0), (".hidden.mp4", 0),
        ] {
            let url = f.url.appendingPathComponent(name)
            try Data(repeating: 1, count: 3).write(to: url)
            try fm.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        try fm.createDirectory(at: f.url.appendingPathComponent("sub.mp4"), withIntermediateDirectories: true)
        let items = f.items()
        #expect(items.map(\.name) == ["b.gif", "c.mov", "a.mp4"])
        #expect(items.first?.isGIF == true)
        #expect(items.first?.bytes == 3)
        try fm.removeItem(at: f.url.deletingLastPathComponent())
    }

    @Test func adoptingNeverOverwrites() throws {
        let f = try folder()
        let tmp = FileManager.default.temporaryDirectory
        for n in 1...3 {
            let src = tmp.appendingPathComponent("in-\(UUID().uuidString).mp4")
            try Data([UInt8(n)]).write(to: src)
            try f.adopt(src, as: "clip.mp4")
        }
        #expect(f.items().map(\.name).sorted() == ["clip 2.mp4", "clip 3.mp4", "clip.mp4"])
        #expect(f.freeName("other") == "other")
        try FileManager.default.removeItem(at: f.url.deletingLastPathComponent())
    }
}
