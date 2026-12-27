import SwiftUI

/// The engine's speeds for a sound or a video over the video.
struct SpeedGrid: View {
    let speed: Speed
    let id: String
    let onPick: (Speed) -> Void

    static func same(_ a: Speed, _ b: Speed) -> Bool { a.num * b.den == b.num * a.den }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                EditorEdits.speeds.contains { Self.same($0.speed, speed) }
                    ? "Speed" : "Speed (\(SpeechText.speed(speed.rate)))"
            )
            .font(.subheadline.weight(.semibold))
            ChoiceGrid(
                items: Array(EditorEdits.speeds.indices), minWidth: 64,
                label: { EditorEdits.speeds[$0].label }, spoken: { "Speed \(EditorEdits.speeds[$0].label)" },
                isOn: { Self.same(EditorEdits.speeds[$0].speed, speed) },
                id: { "\(id)-speed-\(EditorEdits.speeds[$0].speed.num)-\(EditorEdits.speeds[$0].speed.den)" },
                pick: { onPick(EditorEdits.speeds[$0].speed) })
        }
    }
}
