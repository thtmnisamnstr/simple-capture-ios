import Foundation
import UIKit

/// A device this phone paired with: a Mac, or (ADR-076) another iPhone or iPad. Only names and
/// dates: a device paired both ways has its link key in the Keychain (`LinkService.peerKey`).
nonisolated struct PairedMac: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Eight lowercase hex digits: the device's Bonjour TXT `id`.
    var mac_id: String
    var mac_name: String
    var paired_at: Date
    /// The device's full id, model and role (`mac`, `phone`, `peer`), from a pairing both ways.
    var device_id: String? = nil
    var model: String? = nil
    var role: String? = nil

    var id: String { mac_id }
    /// This phone can also connect to it (it handed its key over when pairing).
    var bothWays: Bool { device_id != nil }
    var isMac: Bool { role == nil || role == "mac" }

    var symbol: String {
        if isMac { return "laptopcomputer" }
        return (model ?? "").lowercased().contains("ipad") ? "ipad" : "iphone"
    }
}

/// What the phone remembers about the link besides the key: its own `device_id` and the paired
/// Macs (`<Application Support>/simple-capture/link/<file>`). Not secret; written atomically.
nonisolated struct LinkPeerFile: Sendable {
    struct Contents: Codable, Equatable, Sendable {
        var v = 1
        /// 32 lowercase hex digits; the first eight are the Bonjour TXT `id`.
        var device_id: String
        var macs: [PairedMac] = []
    }

    let url: URL

    init(directory: URL, name: String = "peers.json") {
        url = directory.appendingPathComponent(name)
    }

    func load() -> Contents {
        if let data = try? Data(contentsOf: url),
            let c = try? JSONDecoder.link.decode(Contents.self, from: data),
            Self.isDeviceID(c.device_id)
        {
            return c
        }
        let fresh = Contents(device_id: Self.makeDeviceID())
        try? save(fresh)
        return fresh
    }

    func save(_ c: Contents) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.link.encode(c).write(to: url, options: [.atomic])
    }

    /// Adds `mac`, replacing an earlier pairing with the same Mac.
    func add(_ mac: PairedMac) throws -> Contents {
        var c = load()
        c.macs.removeAll { $0.mac_id == mac.mac_id }
        c.macs.append(mac)
        try save(c)
        return c
    }

    func removeAllMacs() throws -> Contents {
        var c = load()
        c.macs = []
        try save(c)
        return c
    }

    static func makeDeviceID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func isDeviceID(_ s: String) -> Bool {
        s.utf8.count == 32 && s.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}

extension JSONEncoder {
    nonisolated static var link: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    nonisolated static var link: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// The phone as `hello_ok` and `pair_ok` describe it.
enum LinkDeviceDescription {
    /// The model identifier (`iPhone18,1`); the simulator reports the device it simulates.
    nonisolated static func model() -> String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// The name the Mac shows. Without the user-assigned-name entitlement iOS reports the model
    /// name ("iPhone", "iPad"), which is what the Mac lists.
    static func name() -> String {
        UIDevice.current.name
    }
}
