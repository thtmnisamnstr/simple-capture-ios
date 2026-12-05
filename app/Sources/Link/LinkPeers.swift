import Foundation
import SCLink
import UIKit

/// A device this phone paired with: a Mac, or (ADR-076) another iPhone or iPad. Only names and
/// dates: a device paired both ways has its key in the Keychain (`LinkService.peerKey`): its link
/// key, or with `key_id` (desktop ADR-091) the secret of the key the two made for each other.
nonisolated struct PairedMac: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Eight lowercase hex digits: the device's Bonjour TXT `id`.
    var mac_id: String
    var mac_name: String
    var paired_at: Date
    /// The device's full id, model and role (`mac`, `phone`, `peer`), from a pairing both ways.
    var device_id: String? = nil
    var model: String? = nil
    var role: String? = nil
    /// Desktop ADR-091: the pair key's id (16 hex digits). Nil for a device paired before pair
    /// keys or by a version without them: it uses the link keys, and may hold this device's.
    var key_id: String? = nil

    var id: String { mac_id }
    /// Paired the earlier way: it may connect here with this device's link key, so Forget alone
    /// does not lock it out while any such device is paired.
    var usesLinkKey: Bool { key_id.map { !LinkPairKey.isValidID($0) } ?? true }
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

    /// A paired device said who it is now (`hello`, `hello_ok`; desktop ADR-091): keeps its new
    /// name and model, as the Mac's `PeerStore.update` does. Empty values (an older device sends
    /// none) keep what is stored. Returns the new contents when something changed.
    func update(deviceID: String, name: String?, model: String?) throws -> Contents? {
        var c = load()
        guard let i = c.macs.firstIndex(where: { $0.device_id == deviceID }) else { return nil }
        var m = c.macs[i]
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            m.mac_name = String(name.prefix(256))
        }
        if let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            m.model = String(model.prefix(64))
        }
        guard m != c.macs[i] else { return nil }
        c.macs[i] = m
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

    /// The name other devices show (ADR-081): the one typed in Your Devices › Name, else what
    /// iOS reports, which without the user-assigned-name entitlement is the model name
    /// ("iPhone", "iPad").
    static func name(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: nameKey).flatMap(normalized) ?? defaultName()
    }

    static func defaultName() -> String { UIDevice.current.name }

    nonisolated static let nameKey = "link.deviceName"

    /// Bonjour's limit for a service name, in UTF-8 bytes.
    nonisolated static let maxNameBytes = 63

    /// Stores `text` as this device's name; empty (or only spaces) goes back to the default.
    static func setName(_ text: String, defaults: UserDefaults = .standard) {
        if let name = normalized(text), name != defaultName() {
            defaults.set(name, forKey: nameKey)
        } else {
            defaults.removeObject(forKey: nameKey)
        }
    }

    /// Trimmed and cut to whole characters within `maxNameBytes`; nil when nothing is left.
    nonisolated static func normalized(_ text: String) -> String? {
        var out = ""
        for c in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard out.utf8.count + String(c).utf8.count <= maxNameBytes else { break }
            out.append(c)
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }
}
