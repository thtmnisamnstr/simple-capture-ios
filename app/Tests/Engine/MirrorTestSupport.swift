import Foundation
import Testing

@testable import SimpleCapture

/// Locates the test bundle.
final class MirrorBundleToken {}

enum MirrorCheck {
    /// The JSON tree of some JSON text.
    static func tree(_ json: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    static func tree(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Where two trees differ (key order ignored, `1 == 1.0`), or nil when they are equal.
    static func difference(_ a: JSONValue, _ b: JSONValue, at path: String = "$") -> String? {
        switch (a, b) {
        case (.object(let x), .object(let y)):
            for key in Set(x.keys).union(y.keys).sorted() {
                guard let xv = x[key] else {
                    return "\(path).\(key): missing in the original, \(y[key]!) after"
                }
                guard let yv = y[key] else { return "\(path).\(key): \(xv) in the original, missing after" }
                if let d = difference(xv, yv, at: "\(path).\(key)") { return d }
            }
            return nil
        case (.array(let x), .array(let y)):
            guard x.count == y.count else {
                return "\(path): \(x.count) items in the original, \(y.count) after"
            }
            for (i, (xv, yv)) in zip(x, y).enumerated() {
                if let d = difference(xv, yv, at: "\(path)[\(i)]") { return d }
            }
            return nil
        default:
            return a == b ? nil : "\(path): \(a) in the original, \(b) after"
        }
    }

    /// Decodes `data` as `T` (strictly: a mirror that keeps unknown keys must name every key it
    /// meets), encodes it again, and returns where the two trees differ, or nil.
    static func roundTrip<T: Codable>(_ type: T.Type, _ data: Data, strict: Bool = true) throws -> String? {
        let value = try EngineJSON.decode(T.self, from: data, strict: strict)
        let again = try EngineJSON.encoder().encode(value)
        return difference(try tree(data), try tree(again))
    }

    static func roundTrip<T: Codable>(_ type: T.Type, _ json: String, strict: Bool = true) throws -> String? {
        try roundTrip(type, Data(json.utf8), strict: strict)
    }
}
