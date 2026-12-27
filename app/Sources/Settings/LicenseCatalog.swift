import Foundation

/// `licenses.json` from `scripts/licenses.sh`: every Rust crate linked into the app, every bundled
/// font and the parts of text to speech, each with its licence text (docs/PLAN.md M8.5).
nonisolated struct LicenseCatalog: Codable, Equatable, Sendable {
    struct Component: Codable, Equatable, Hashable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable {
            case crate
            case font
            /// Text to speech: the voice, its word lists and what runs it (ADR-116).
            case voice
        }

        var name: String
        var version: String
        var kind: Kind
        /// SPDX identifier.
        var license: String
        /// Index into `texts`.
        var text: Int

        var id: String { "\(kind.rawValue)/\(name)/\(version)/\(license)" }
    }

    struct Text: Codable, Equatable, Sendable {
        var license: String
        var name: String
        var text: String
    }

    var components: [Component]
    var texts: [Text]

    var crates: [Component] { components.filter { $0.kind == .crate } }
    var fonts: [Component] { components.filter { $0.kind == .font } }
    var voice: [Component] { components.filter { $0.kind == .voice } }

    func text(for c: Component) -> Text? {
        texts.indices.contains(c.text) ? texts[c.text] : nil
    }

    static func load(bundle: Bundle = .main) throws -> LicenseCatalog {
        guard let url = bundle.url(forResource: "licenses", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(LicenseCatalog.self, from: Data(contentsOf: url))
    }
}
