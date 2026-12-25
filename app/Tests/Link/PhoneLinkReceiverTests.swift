import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// What another device sends, as it lands here.
struct PhoneLinkReceiverTests {
    let root: URL
    let backend = LinkFakeBackend()
    let receiver: PhoneLinkReceiver

    init() throws {
        root = try LinkFixtures.tempDir("link-receiver")
        receiver = PhoneLinkReceiver(
            backend: backend, exports: ExportsFolder(projects: root), projects: root,
            activity: FixedProjectActivity())
    }

    /// The link checked every file against its hash, so the engine need not read them again.
    @Test func theRevTheLinkCheckedIsPassedOn() async throws {
        let staged = root.appendingPathComponent("staged.sc")
        _ = try await receiver.land(kind: .project, name: "A.sc", staged: staged, rev: "r-1", from: nil)
        let back = try await receiver.land(back: staged, name: "A.sc", replaces: "p", rev: "r-2", from: nil)
        #expect(backend.landedRevs == ["r-1", "r-2"])
        #expect(back.replaced && back.rev == "r-2")
    }

    @Test func aVideoAlreadyHereIsFoundUnderAnyNumber() throws {
        let exports = receiver.exports
        exports.ensure()
        func put(_ name: String, _ seed: UInt8) throws {
            try LinkFixtures.bytes(500, seed: seed).write(to: exports.url.appendingPathComponent(name))
        }
        try put("Clip.mp4", 1)
        for n in 2...25 { try put("Clip \(n).mp4", UInt8(n)) }
        try put("Clip two.mp4", 40)
        try put("Clip 3.mov", 41)
        func twin(_ seed: UInt8) throws -> String? {
            let sent = root.appendingPathComponent("sent.mp4")
            try LinkFixtures.bytes(500, seed: seed).write(to: sent)
            return PhoneLinkReceiver.twin(of: sent, named: "Clip.mp4", in: exports)
        }
        #expect(try twin(1) == "Clip.mp4")
        #expect(try twin(21) == "Clip 21.mp4")
        #expect(try twin(40) == nil, "another video's name, not a copy's")
        #expect(try twin(41) == nil)
        #expect(try twin(99) == nil)
    }
}
