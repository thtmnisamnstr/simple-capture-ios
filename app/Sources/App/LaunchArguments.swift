import Foundation
import SwiftUI

/// Debug-only launch-argument router (docs/PLAN.md D.3): every screen is reachable without taps,
/// so UI screenshots in acceptance checks can be taken with `just sim-shot NAME -scScreen …`.
/// Besides the plan's arguments, `-scFresh 1` empties the Library first (UI tests).
nonisolated struct LaunchArguments: Sendable, Equatable {
    enum Screen: String, Sendable {
        case library, record, editor, export, `import`, settings, link, lab, exports, cloud
        case addYourself = "add-yourself"
        /// The newest project arrives as a Screen + Camera "right after" recording would
        /// (`AppRouter.arrive` with the front camera), for the ADR-077 UI tests.
        case addYourselfArrival = "add-yourself-arrival"
    }

    var screen: Screen?
    var demo = false
    /// `-scDemo camera`: the demo project also has a camera track (camera bubble UI tests).
    var demoCamera = false
    /// `-scDemo store`: the App Store screenshots' Library instead (`debug_make_store_demo`).
    var demoStore = false
    /// `-scDemo newer`: the demo project says it uses something this version can't show.
    var demoNewer = false
    var appearance: ColorScheme?
    var largestText = false
    /// `-scLab <item>` runs one Lab item on launch (UI tests).
    var labItem: String?
    /// `-scFresh 1` deletes every project and the remembered export settings before the engine
    /// starts, so a UI test begins with an empty Library. Debug builds only.
    var fresh = false
    /// `-scTool camera`: the editor opens with that tool's panel, or Join (screenshots of the panels).
    var tool: String?
    /// `-scCaptureFake flow|recording`: Record for This Mac opens with a scripted Mac (ADR-071).
    var captureFake: String?
    /// `-scNoAnimations 1`: UIKit animations off (UI tests). On the iOS 26 simulator the context
    /// menu's animation never reports itself finished, so every step after a long press waited
    /// XCUITest's full 60 s idle timeout.
    var noAnimations = false
    /// `-scSlowKeys 1`: the app is busy for 0.8 s after every editor key, as when a panel opens on
    /// a slow device, so UIKit takes a tap for a held key (`KeyPresses`).
    var slowKeys = false
    /// `-scStoreShots 1`: no debug-only buttons, for App Store screenshots (`just store-shots`).
    var storeShots = false
    /// `-scSeek <seconds>`: the editor opens with the playhead there.
    var seekNs: Int64?
    /// `-scSelect text:<id>` or `blur:<id>`: the editor opens with that item selected (and its
    /// tool open).
    var select: String?

    /// `-scCloud off|on|other`: an empty folder stands in for iCloud, with copying off or on;
    /// `other` puts the demo project in it as another device's copy (with `-scDemo 1`).
    var cloud: String?

    /// `-scKept 1`: the demo project has a camera take that is not in the video yet (ADR-094).
    var kept = false
    /// `-scOffer 1`: another device has a later version of the demo project.
    var offer = false
    /// `-scSecond 1`: the Library has a second recording, "Second", with a camera.
    var second = false
    /// `-scAdd picture,video,music`: the editor adds a drawn picture, the recording's own screen as a
    /// video over it and a tone, as if they were chosen in Photos and Files.
    var add: Set<String> = []

    /// `-scQuiet 1`: speech that is listened to makes no sound.
    var quiet = false

    static func parse(_ args: [String]) -> LaunchArguments {
        var out = LaunchArguments()
        #if DEBUG
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            out.screen = value("-scScreen").flatMap(Screen.init(rawValue:))
            out.demo = ["1", "camera", "store", "newer"].contains(value("-scDemo"))
            out.demoCamera = value("-scDemo") == "camera"
            out.demoStore = value("-scDemo") == "store"
            out.demoNewer = value("-scDemo") == "newer"
            switch value("-scAppearance") {
            case "light": out.appearance = .light
            case "dark": out.appearance = .dark
            default: break
            }
            out.largestText = value("-scTextSize") == "xxxl"
            out.labItem = value("-scLab")
            out.fresh = value("-scFresh") == "1"
            out.tool = value("-scTool")
            out.captureFake = value("-scCaptureFake")
            out.noAnimations = value("-scNoAnimations") == "1"
            out.slowKeys = value("-scSlowKeys") == "1"
            out.storeShots = value("-scStoreShots") == "1"
            out.seekNs = value("-scSeek").flatMap(Double.init).map {
                Int64(($0 * 1000).rounded()) * 1_000_000
            }
            out.select = value("-scSelect")
            out.cloud = value("-scCloud")
            out.kept = value("-scKept") == "1"
            out.offer = value("-scOffer") == "1"
            out.second = value("-scSecond") == "1"
            out.quiet = value("-scQuiet") == "1"
            out.add = Set((value("-scAdd") ?? "").split(separator: ",").map(String.init))
        #endif
        return out
    }

    static let current = LaunchArguments.parse(ProcessInfo.processInfo.arguments)
}
