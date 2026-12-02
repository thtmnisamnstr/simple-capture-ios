import EngineFFI
import Foundation
import Testing

/// Spike S2 (docs/PLAN.md M0.6): the engine's text engine renders Latin text and a colour emoji
/// with the bundled fonts inside the app, through Skia built from source with FreeType.
@Suite struct TextSmokeTests {
    @Test func latinAndEmojiRender() throws {
        let fonts = try #require(Bundle.main.resourceURL?.appendingPathComponent("fonts"))
        let s = try textSmoke(fontsDir: fonts.path)
        #expect(s.freetype)
        #expect(s.unresolved == 0)
        #expect(s.latinInk > 500)
        #expect(s.emojiColorful > 300)
        #expect(s.latinRgba.count == Int(s.latinWidth) * Int(s.latinHeight) * 4)
    }
}
