import Foundation

/// Any JSON value. Used for action arguments, payloads the app does not model, and the unknown keys
/// a mirror keeps so they survive a round trip back to Rust (docs/PLAN.md G.4).
///
/// Integers decode as `.int` (exactly, so nanosecond times never pass through `Double`); other
/// numbers as `.double`. Equality is numeric across the two (`.int(1) == .double(1.0)`), matching
/// how serde_json and the round-trip tests compare trees.
nonisolated enum JSONValue: Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

typealias JSONObject = [String: JSONValue]

nonisolated extension JSONValue: Codable {
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Int64.self) {
            self = .int(v)
        } else if let v = try? c.decode(Double.self) {
            self = .double(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSONValue].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

nonisolated extension JSONValue: Equatable {
    static func == (a: JSONValue, b: JSONValue) -> Bool {
        switch (a, b) {
        case (.null, .null): true
        case (.bool(let x), .bool(let y)): x == y
        case (.int(let x), .int(let y)): x == y
        case (.double(let x), .double(let y)): x == y
        case (.int(let x), .double(let y)), (.double(let y), .int(let x)): Double(x) == y
        case (.string(let x), .string(let y)): x == y
        case (.array(let x), .array(let y)): x == y
        case (.object(let x), .object(let y)): x == y
        default: false
        }
    }
}

nonisolated extension JSONValue: Hashable {
    func hash(into h: inout Hasher) {
        switch self {
        case .null: h.combine(0)
        case .bool(let v): h.combine(v)
        case .int(let v): h.combine(Double(v))
        case .double(let v): h.combine(v)
        case .string(let v): h.combine(v)
        case .array(let v): h.combine(v)
        case .object(let v): h.combine(v)
        }
    }
}

nonisolated extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByStringLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    init(nilLiteral: ()) { self = .null }
    init(booleanLiteral v: Bool) { self = .bool(v) }
    init(integerLiteral v: Int64) { self = .int(v) }
    init(floatLiteral v: Double) { self = .double(v) }
    init(stringLiteral v: String) { self = .string(v) }
    init(arrayLiteral v: JSONValue...) { self = .array(v) }
    init(dictionaryLiteral v: (String, JSONValue)...) {
        self = .object(Dictionary(v, uniquingKeysWith: { _, last in last }))
    }
}

nonisolated extension JSONValue {
    /// Parses JSON text.
    init(json: String) throws {
        self = try EngineJSON.decode(JSONValue.self, from: json)
    }

    /// The JSON tree of any encodable value.
    init(encoding value: some Encodable) throws {
        let data = try EngineJSON.encoder().encode(value)
        self = try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Compact JSON text with sorted keys.
    func jsonString() throws -> String {
        try EngineJSON.encode(self)
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { o[key] } else { nil }
    }

    var stringValue: String? {
        if case .string(let v) = self { v } else { nil }
    }

    var int64Value: Int64? {
        switch self {
        case .int(let v): v
        case .double(let v) where v.rounded() == v && abs(v) < 9.2e18: Int64(v)
        default: nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .int(let v): Double(v)
        case .double(let v): v
        default: nil
        }
    }

    var boolValue: Bool? {
        if case .bool(let v) = self { v } else { nil }
    }

    var isNull: Bool {
        if case .null = self { true } else { false }
    }
}

/// JSON text in and out of the engine. One encoder configuration for everything Swift sends.
nonisolated enum EngineJSON {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    /// `strict`: fail when a mirror that keeps unknown keys meets one (round-trip tests use this
    /// to prove every field Rust writes has a Swift field).
    static func decoder(strict: Bool = false) -> JSONDecoder {
        let d = JSONDecoder()
        if strict {
            d.userInfo[JSONExtra.strictKey] = true
        }
        return d
    }

    static func encode(_ value: some Encodable) throws -> String {
        let data = try encoder().encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, from json: String, strict: Bool = false) throws -> T {
        try decoder(strict: strict).decode(type, from: Data(json.utf8))
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, strict: Bool = false) throws -> T {
        try decoder(strict: strict).decode(type, from: data)
    }

    /// An arguments object for `Engine.app` / `EditorSession.call`: each value is encoded with
    /// its own `Codable` shape; `nil` becomes JSON `null` (Rust reads a null optional as absent).
    static func args(_ pairs: KeyValuePairs<String, (any Encodable)?>) throws -> String {
        var o = JSONObject()
        for (k, v) in pairs {
            o[k] = try v.map { try JSONValue(encoding: $0) } ?? .null
        }
        return try encode(JSONValue.object(o))
    }
}

/// A coding key for any string, used to read and write the keys a mirror does not name.
nonisolated struct AnyCodingKey: CodingKey, Hashable, Sendable {
    let stringValue: String
    let intValue: Int?

    init(_ s: String) {
        stringValue = s
        intValue = nil
    }

    init?(stringValue: String) { self.init(stringValue) }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

/// Unknown keys of structs that Rust declares with `#[serde(flatten)] extra` (docs/PLAN.md G.4,
/// trap 14): read into a bag on decode, written back beside the known keys on encode.
nonisolated enum JSONExtra {
    static let strictKey = CodingUserInfoKey(rawValue: "sc.strictKeys")!

    static func decode<K: CodingKey & CaseIterable>(
        from decoder: any Decoder, known: K.Type, in type: String
    ) throws -> JSONObject {
        let names = Set(K.allCases.map(\.stringValue))
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        var out = JSONObject()
        for key in c.allKeys where !names.contains(key.stringValue) {
            out[key.stringValue] = try c.decode(JSONValue.self, forKey: key)
        }
        if !out.isEmpty, decoder.userInfo[strictKey] as? Bool == true {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "\(type) has no Swift field for \(out.keys.sorted())"))
        }
        return out
    }

    static func encode<K: CodingKey & CaseIterable>(
        _ extra: JSONObject, to encoder: any Encoder, known: K.Type
    ) throws {
        guard !extra.isEmpty else { return }
        let names = Set(K.allCases.map(\.stringValue))
        var c = encoder.container(keyedBy: AnyCodingKey.self)
        for (k, v) in extra where !names.contains(k) {
            try c.encode(v, forKey: AnyCodingKey(k))
        }
    }
}
