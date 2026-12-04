import Foundation

// `capture.json`: the Swift mirror of `sc_core::remote_capture::CaptureManifest` (desktop
// ADR-086, crates/core/src/remote_capture.rs). The golden fixture is
// crates/core/tests/fixtures/capture_v1.json, copied to app/Tests/Capture/Fixtures/. Field names
// are the Rust ones; every struct keeps unknown keys, as Rust's `#[serde(flatten)] extra` does.

nonisolated struct CaptureManifest: Hashable, Sendable {
    static let fileName = "capture.json"
    static let version = 1

    var v: Int
    var session: String
    /// The link device id of the Mac that armed the capture.
    var mac_device_id: String
    /// The Mac recording's `start_host_ns`; recording time 0.
    var start_mac_ns: Int64
    var stop_mac_ns: Int64? = nil
    /// The Mac's pauses as the phone heard them, `[start, end)` in Mac host time.
    var pauses_mac: [[Int64]] = []
    var device: CaptureDevice
    var tracks: [CaptureTrack]
    /// Each change of the phone's live mapping from its host time to Mac host time.
    var applied: [CaptureAppliedSync] = []
    /// `stopped`, `interrupted:<reason>`, `no_space`, `mac_lost` or `user`.
    var ended: String
    var extra: JSONObject = [:]
}

nonisolated extension CaptureManifest: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case v, session, mac_device_id, start_mac_ns, stop_mac_ns, pauses_mac, device, tracks, applied
        case ended
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        session = try c.decode(String.self, forKey: .session)
        mac_device_id = try c.decode(String.self, forKey: .mac_device_id)
        start_mac_ns = try c.decode(Int64.self, forKey: .start_mac_ns)
        stop_mac_ns = try c.decodeIfPresent(Int64.self, forKey: .stop_mac_ns)
        pauses_mac = try c.decodeIfPresent([[Int64]].self, forKey: .pauses_mac) ?? []
        guard pauses_mac.allSatisfy({ $0.count == 2 }) else {
            throw DecodingError.dataCorruptedError(
                forKey: .pauses_mac, in: c, debugDescription: "a pause is [start, end]")
        }
        device = try c.decode(CaptureDevice.self, forKey: .device)
        tracks = try c.decode([CaptureTrack].self, forKey: .tracks)
        applied = try c.decodeIfPresent([CaptureAppliedSync].self, forKey: .applied) ?? []
        ended = try c.decode(String.self, forKey: .ended)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureManifest")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(session, forKey: .session)
        try c.encode(mac_device_id, forKey: .mac_device_id)
        try c.encode(start_mac_ns, forKey: .start_mac_ns)
        try c.encodeIfPresent(stop_mac_ns, forKey: .stop_mac_ns)
        try c.encode(pauses_mac, forKey: .pauses_mac)
        try c.encode(device, forKey: .device)
        try c.encode(tracks, forKey: .tracks)
        try c.encode(applied, forKey: .applied)
        try c.encode(ended, forKey: .ended)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CaptureDevice: Hashable, Sendable {
    var name: String
    /// The hardware model, e.g. `iPhone16,1`.
    var model: String
    /// This phone's link device id.
    var id: String
    var extra: JSONObject = [:]
}

nonisolated extension CaptureDevice: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case name, model, id }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        model = try c.decode(String.self, forKey: .model)
        id = try c.decode(String.self, forKey: .id)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureDevice")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(model, forKey: .model)
        try c.encode(id, forKey: .id)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CaptureTrack: Hashable, Sendable {
    /// `camera` or `mic`.
    var kind: TrackKind
    /// Relative to the capture folder, e.g. `tracks/camera.mov`.
    var file: String
    var codec: String
    /// Recording time of the first sample, which is also its file time.
    var first_sample_rec_ns: Int64
    var duration_ns: Int64
    var video: CaptureVideo? = nil
    var audio: CaptureAudio? = nil
    var health: CaptureHealth
    var extra: JSONObject = [:]
}

nonisolated extension CaptureTrack: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, file, codec, first_sample_rec_ns, duration_ns, video, audio, health
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(TrackKind.self, forKey: .kind)
        file = try c.decode(String.self, forKey: .file)
        codec = try c.decode(String.self, forKey: .codec)
        first_sample_rec_ns = try c.decode(Int64.self, forKey: .first_sample_rec_ns)
        duration_ns = try c.decode(Int64.self, forKey: .duration_ns)
        video = try c.decodeIfPresent(CaptureVideo.self, forKey: .video)
        audio = try c.decodeIfPresent(CaptureAudio.self, forKey: .audio)
        health = try c.decode(CaptureHealth.self, forKey: .health)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureTrack")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(file, forKey: .file)
        try c.encode(codec, forKey: .codec)
        try c.encode(first_sample_rec_ns, forKey: .first_sample_rec_ns)
        try c.encode(duration_ns, forKey: .duration_ns)
        try c.encodeIfPresent(video, forKey: .video)
        try c.encodeIfPresent(audio, forKey: .audio)
        try c.encode(health, forKey: .health)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CaptureVideo: Hashable, Sendable {
    var width: Int
    var height: Int
    var fps: Int
    var extra: JSONObject = [:]
}

nonisolated extension CaptureVideo: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case width, height, fps }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        fps = try c.decode(Int.self, forKey: .fps)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureVideo")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(fps, forKey: .fps)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CaptureAudio: Hashable, Sendable {
    var sample_rate: Int
    var channels: Int
    var extra: JSONObject = [:]
}

nonisolated extension CaptureAudio: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case sample_rate, channels }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sample_rate = try c.decode(Int.self, forKey: .sample_rate)
        channels = try c.decode(Int.self, forKey: .channels)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureAudio")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sample_rate, forKey: .sample_rate)
        try c.encode(channels, forKey: .channels)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

nonisolated struct CaptureHealth: Hashable, Sendable {
    var frames: Int64
    var dropped: Int64
    var extra: JSONObject = [:]
}

nonisolated extension CaptureHealth: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case frames, dropped }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        frames = try c.decode(Int64.self, forKey: .frames)
        dropped = try c.decode(Int64.self, forKey: .dropped)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureHealth")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(frames, forKey: .frames)
        try c.encode(dropped, forKey: .dropped)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}

/// From phone host time `at_phone_ns` on, `L(h) = at_mac_ns + slope·(h − at_phone_ns)`.
nonisolated struct CaptureAppliedSync: Hashable, Sendable {
    var at_phone_ns: Int64
    var at_mac_ns: Int64
    var slope: Double
    var extra: JSONObject = [:]

    /// `L(h)` on this segment, rounded to the nanosecond.
    func macNs(phoneNs h: Int64) -> Int64 {
        at_mac_ns + Int64((slope * Double(h - at_phone_ns)).rounded())
    }
}

nonisolated extension CaptureAppliedSync: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case at_phone_ns, at_mac_ns, slope }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at_phone_ns = try c.decode(Int64.self, forKey: .at_phone_ns)
        at_mac_ns = try c.decode(Int64.self, forKey: .at_mac_ns)
        slope = try c.decode(Double.self, forKey: .slope)
        extra = try JSONExtra.decode(from: decoder, known: CodingKeys.self, in: "CaptureAppliedSync")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(at_phone_ns, forKey: .at_phone_ns)
        try c.encode(at_mac_ns, forKey: .at_mac_ns)
        try c.encode(slope, forKey: .slope)
        try JSONExtra.encode(extra, to: encoder, known: CodingKeys.self)
    }
}
