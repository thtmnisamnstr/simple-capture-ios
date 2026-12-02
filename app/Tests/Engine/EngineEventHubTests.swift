import Dispatch
import Foundation
import Testing

@testable import SimpleCapture

/// Desktop payloads for every event name, as engine/app/src emits them.
enum EventSamples {
    static let doc = """
        {"edl":{"clips":[{"id":"c0","src_in_rec_ns":0,"src_out_rec_ns":30000000000,"speed":{"num":1,"den":1},"muted":false}]},
         "camera_edl":null,"text":[\(MirrorRoundTripTests.textItem)],"redactions":[],
         "camera_layout":{"overlays":[{"id":"cam0","track_id":"camera","keyframes":[\(MirrorRoundTripTests.cameraKey)]}]},
         "audio_mix":{"mic":{"gain_db":0,"muted":false}},
         "output":{"canvas":\(MirrorRoundTripTests.canvas(MirrorRoundTripTests.backgrounds[0])),
                   "segment_framing":{"s0":\(MirrorRoundTripTests.segmentFraming)},
                   "captions":{"v":1,"track":"mic","locale":"en-US","fingerprint":"3f9a"}}}
        """

    static let byName: [(String, String)] = [
        (
            "editor-doc",
            #"{"doc":\#(doc),"revision":3,"can_undo":true,"can_redo":false,"playhead_tl_ns":1200000000}"#
        ),
        ("editor-playhead", #"{"tl_ns":1234567890123,"playing":true}"#),
        (
            "editor-frame",
            #"{"text":[{"id":"t1","quad":[[1,2],[3,4],[5,6],[7,8]],"unresolved":0}],"native":true,"canvas_px":{"w":1920,"h":1080},"rect":{"x":0,"y":10.5,"w":390,"h":219.4},"camera":null,"screen":{"x":0,"y":10.5,"w":390,"h":219.4},"rec_ns":42,"camera_rec_ns":null,"segment":"s0"}"#
        ),
        ("editor-media", #"{"session":2,"peaks":true,"peaks_per_s":100}"#),
        (
            "editor-media",
            #"{"session":2,"camera_thumbs":{"step_ms":1000,"count":31,"w":160,"h":90,"ready":[0,15,30]}}"#
        ),
        ("export-state", #"{"id":"j","state":"done","path":"/o.mp4"}"#),
        ("export-state", #"{"id":"j","state":"failed","error":"disk full"}"#),
        ("export-state", #"{"id":"j","state":"rendering"}"#),
        ("export-progress", #"{"id":"j","frames_done":10,"frames_total":900,"fps":59.5,"eta_s":null}"#),
        ("library-changed", "{}"),
        ("engine-log", #"{"level":"warn","target":"sc_mobile::editor","message":"autosave: disk full"}"#),
    ]
}

@Suite struct EngineEventDecodeTests {
    @Test(arguments: EventSamples.byName.map { $0.0 + "\n" + $0.1 })
    func decodesEveryEvent(_ sample: String) throws {
        let parts = sample.split(separator: "\n", maxSplits: 1).map(String.init)
        let event = try EngineEvent.decode(name: parts[0], json: parts[1])
        #expect(event.name == parts[0])
        if case .other = event { Issue.record("\(parts[0]) decoded as an unknown event") }
    }

    @Test func typedPayloads() throws {
        guard
            case .editorDoc(let u) = try EngineEvent.decode(
                name: "editor-doc", json: EventSamples.byName[0].1)
        else { Issue.record("not editor-doc"); return }
        #expect(u.revision == 3 && u.can_undo == true && u.playhead_tl_ns == 1_200_000_000)
        #expect(u.doc?.linked == true)
        #expect(u.doc?.output.captions?.fingerprint == "3f9a")
        #expect(u.doc?.text.first?.caption?.locale == "en-US")

        guard
            case .exportState(let s) = try EngineEvent.decode(
                name: "export-state", json: EventSamples.byName[5].1)
        else { Issue.record("not export-state"); return }
        #expect(s.state == .done(path: "/o.mp4") && s.state.isFinished)

        guard
            case .editorPlayhead(let p) = try EngineEvent.decode(
                name: "editor-playhead", json: EventSamples.byName[1].1)
        else { Issue.record("not editor-playhead"); return }
        #expect(p.tl_ns == 1_234_567_890_123)
    }

    @Test func unknownNameKeepsThePayload() throws {
        let e = try EngineEvent.decode(name: "future-event", json: #"{"project_dir":"/p"}"#)
        #expect(e == .other(name: "future-event", payload: ["project_dir": "/p"]))
    }

    @Test func malformedPayloadThrows() {
        #expect(throws: (any Error).self) {
            try EngineEvent.decode(name: "editor-playhead", json: #"{"tl_ns":"x"}"#)
        }
        #expect(throws: (any Error).self) {
            try EngineEvent.decode(name: "export-state", json: #"{"id":"j","state":"melted"}"#)
        }
        #expect(throws: (any Error).self) {
            try EngineEvent.decode(name: "library-changed", json: "not json")
        }
    }

    @Test func engineLogIsLenient() throws {
        #expect(
            try EngineEvent.decode(name: "engine-log", json: #""plain line""#)
                == .engineLog(EngineLog(level: "info", target: nil, message: "plain line")))
        #expect(
            try EngineEvent.decode(name: "engine-log", json: #"{"message":"m","fields":{"a":1}}"#)
                == .engineLog(EngineLog(level: "info", target: nil, message: "m")))
    }
}

@MainActor
@Suite struct EngineEventHubTests {
    /// Waits (letting the main queue run) until `done` or five seconds pass.
    func waitUntil(_ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func deliversOnTheMainActorInOrderFromRustThreads() async throws {
        let hub = EngineEventHub()
        var got: [Int64] = []
        var allOnMain = true
        let sub = hub.subscribe { event in
            allOnMain = allOnMain && Thread.isMainThread
            if case .editorPlayhead(let p) = event { got.append(p.tl_ns) }
        }
        let thread = Thread {
            for i in 0..<200 {
                hub.post(name: "editor-playhead", json: #"{"tl_ns":\#(i),"playing":true}"#)
            }
        }
        thread.start()
        try await waitUntil { got.count == 200 }
        #expect(got == (0..<200).map(Int64.init))
        #expect(allOnMain)
        sub.cancel()
        #expect(hub.subscriberCount == 0)
    }

    @Test func dropsUndecodablePayloads() async throws {
        let hub = EngineEventHub()
        var got: [EngineEvent] = []
        let sub = hub.subscribe { got.append($0) }
        DispatchQueue.global().async {
            hub.post(name: "editor-playhead", json: "{broken")
            hub.post(name: "library-changed", json: "{}")
        }
        try await waitUntil { got.count == 1 }
        #expect(got == [.libraryChanged])
        #expect(hub.undecodable == 1)
        sub.cancel()
    }

    @Test func cancelledSubscriptionStopsDelivery() async throws {
        let hub = EngineEventHub()
        var count = 0
        let sub = hub.subscribe { _ in count += 1 }
        hub.deliver(.libraryChanged)
        sub.cancel()
        hub.deliver(.libraryChanged)
        #expect(count == 1)
    }

    @Test func asyncStreamReceivesEvents() async throws {
        let hub = EngineEventHub()
        let stream = hub.events()
        #expect(hub.subscriberCount == 1)
        DispatchQueue.global().async {
            hub.post(name: "export-progress", json: EventSamples.byName[8].1)
            hub.post(name: "library-changed", json: "{}")
        }
        var seen: [String] = []
        for await event in stream {
            seen.append(event.name)
            if seen.count == 2 { break }
        }
        #expect(seen == ["export-progress", "library-changed"])
        // `stream` stays alive until the end; breaking out of the loop alone must unregister it.
        try await waitUntil { hub.subscriberCount == 0 }
        #expect(hub.subscriberCount == 0)
        withExtendedLifetime(stream) {}
    }

    @Test func returningFromTheLoopUnregistersTheStream() async throws {
        let hub = EngineEventHub()
        func firstEvent() async -> EngineEvent? {
            for await event in hub.events() { return event }
            return nil
        }
        DispatchQueue.global().async { hub.post(name: "library-changed", json: "{}") }
        #expect(await firstEvent() == .libraryChanged)
        try await waitUntil { hub.subscriberCount == 0 }
        #expect(hub.subscriberCount == 0)
    }

    @Test func cancellingTheConsumerUnregistersTheStream() async throws {
        let hub = EngineEventHub()
        let stream = hub.events()
        let consumer = Task { @MainActor in
            for await _ in stream {}
        }
        #expect(hub.subscriberCount == 1)
        consumer.cancel()
        _ = await consumer.value
        try await waitUntil { hub.subscriberCount == 0 }
        #expect(hub.subscriberCount == 0)
    }

    @Test func droppedStreamThatWasNeverIteratedUnregisters() async throws {
        let hub = EngineEventHub()
        do { _ = hub.events() }
        try await waitUntil { hub.subscriberCount == 0 }
        #expect(hub.subscriberCount == 0)
    }
}
