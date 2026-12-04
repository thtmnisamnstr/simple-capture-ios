#if DEBUG
    import SwiftUI
    import UIKit

    /// A timeline on a synthetic project, for screenshots and trying gestures without the engine.
    /// The demo applies the timeline's intents to its own model the way the editor will.
    struct TimelineDemoView: View {
        @State private var model = TimelineDemoView.sampleModel()
        @State private var style: StyleChoice = .automatic
        @State private var log = "Tap, drag, pinch or long-press the timeline."
        @State private var thumbs = DemoThumbnails()

        enum StyleChoice: String, CaseIterable, Identifiable {
            case automatic = "Automatic"
            case compact = "Compact"
            case tall = "Tall"
            var id: String { rawValue }
            var style: TimelineLayoutStyle? {
                switch self {
                case .automatic: nil
                case .compact: .compact
                case .tall: .tall
                }
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Layout", selection: $style) {
                    ForEach(StyleChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text(TimelineMath.formatTime(model.playheadNs))
                        .font(.body.monospacedDigit())
                        .accessibilityLabel("Playhead at \(TimelineMath.formatTime(model.playheadNs))")
                    Spacer()
                    Toggle("Snap", isOn: $model.snapping).fixedSize()
                }
                EditorTimeline(
                    model: model, layoutStyle: style.style,
                    thumbnail: { kind, _, index in thumbs.image(kind: kind, index: index) },
                    actions: actions)
                Text(log)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("timeline-demo-log")
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Timeline")
        }

        private var actions: TimelineView.Actions {
            var a = TimelineView.Actions()
            a.seek = { t, done in
                model.playheadNs = t
                if done { log = "Seek to \(TimelineMath.formatTime(t))" }
            }
            a.select = { ref, additive in
                if let ref {
                    if additive {
                        if model.selection.contains(ref) {
                            model.selection.remove(ref)
                        } else {
                            model.selection.insert(ref)
                        }
                    } else {
                        model.selection = [ref]
                    }
                } else {
                    model.selection = []
                }
                log = ref.map { "Select \($0.kind.rawValue) \($0.id)" } ?? "Clear selection"
            }
            a.trim = { ref, edge, rec in
                let isCamera = ref.kind == .cameraClip
                var clips = isCamera ? (model.cameraClips ?? []) : model.clips
                guard let i = clips.firstIndex(where: { $0.id == ref.id }) else { return }
                if edge == .start { clips[i].srcInRecNs = rec } else { clips[i].srcOutRecNs = rec }
                if isCamera { model.cameraClips = clips } else { model.clips = clips }
                log = "Trim \(ref.id) \(edge.rawValue) to \(TimelineMath.formatTime(rec)) (recording time)"
            }
            a.move = { ref, to in
                guard let i = model.clips.firstIndex(where: { $0.id == ref.id }) else { return }
                let c = model.clips.remove(at: i)
                model.clips.insert(c, at: min(to, model.clips.count))
                log = "Move \(ref.id) to \(to)"
            }
            a.slide = { ref, by in log = "Slide \(ref.id) by \(TimelineMath.formatTime(by))" }
            a.retime = { ref, s, e in
                if ref.kind == .text, let i = model.text.firstIndex(where: { $0.ownerID == ref.id }) {
                    model.text[i].startTlNs = s
                    model.text[i].endTlNs = e
                } else if let i = model.blurs.firstIndex(where: { $0.ownerID == ref.id }) {
                    model.blurs[i].startTlNs = s
                    model.blurs[i].endTlNs = e
                }
                log = "Retime \(ref.id) to \(TimelineMath.formatTime(s))–\(TimelineMath.formatTime(e))"
            }
            a.zoomChanged = { px in model.pxPerSec = px }
            return a
        }

        static func sampleModel() -> TimelineModel {
            let ns = TimelineMath.ns
            var m = TimelineModel()
            m.clips = [
                TimelineClip(id: "c1", srcInRecNs: 0, srcOutRecNs: 6 * ns),
                TimelineClip(
                    id: "c2", srcInRecNs: 8 * ns, srcOutRecNs: 14 * ns, speed: TimelineSpeed(num: 2, den: 1)),
                TimelineClip(id: "c3", srcInRecNs: 15 * ns, srcOutRecNs: 22 * ns, muted: true),
                TimelineClip(id: "c4", srcInRecNs: 24 * ns, srcOutRecNs: 40 * ns),
            ]
            m.cameraClips = m.clips
            m.text = [
                TimelineSpanItem(id: "t1", ownerID: "t1", startTlNs: ns, endTlNs: 4 * ns, label: "Welcome"),
                TimelineSpanItem(
                    id: "t2", ownerID: "t2", startTlNs: 3 * ns, endTlNs: 7 * ns, label: "Tap Record"),
                TimelineSpanItem(
                    id: "t3", ownerID: "t3", startTlNs: 12 * ns, endTlNs: 18 * ns,
                    label: "Trim with the edges"),
            ]
            m.blurs = TimelineSpanItem.blurItems(
                id: "b1", startRecNs: 16 * ns, endRecNs: 19 * ns, black: false, clips: m.clips)
            m.blurs += TimelineSpanItem.blurItems(
                id: "b2", startRecNs: 30 * ns, endRecNs: 33 * ns, black: true, clips: m.clips)
            let bins = 4100
            let mic = (0..<bins).map { i -> UInt8 in
                let s = abs(sin(Double(i) / 23)) * 0.7 + abs(sin(Double(i) / 3.1)) * 0.3
                return UInt8(min(255, s * 230 * (i % 700 < 90 ? 0.08 : 1)))
            }
            let system = (0..<bins).map { i -> UInt8 in UInt8(min(255, abs(cos(Double(i) / 40)) * 140)) }
            m.audio = [
                TimelineAudioLane(id: "mic", title: "Microphone", peaks: mic, follows: .camera),
                TimelineAudioLane(id: "system", title: "Device sound", peaks: system, follows: .main),
            ]
            m.thumbs = TimelineThumbs(stepMs: 1000, count: 41, w: 160, h: 90, ready: Set(0..<41))
            m.cameraThumbs = TimelineThumbs(stepMs: 1000, count: 41, w: 90, h: 90, ready: Set(0..<41))
            m.cameraKeyMarks = [2 * ns, 9 * ns]
            m.marks = [TimelineRange(startNs: 20 * ns, endNs: 21 * ns)]
            m.selection = [.clip("c2")]
            m.playheadNs = 5 * ns
            m.pxPerSec = 30
            return m
        }
    }

    /// Generated thumbnails: a hue per index, so tiles visibly change along the clip.
    final class DemoThumbnails {
        private var cache: [String: UIImage] = [:]

        func image(kind: TimelineItemKind, index: Int) -> UIImage? {
            let key = "\(kind.rawValue):\(index)"
            if let hit = cache[key] { return hit }
            let size = kind == .cameraClip ? CGSize(width: 45, height: 45) : CGSize(width: 80, height: 45)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                let hue = CGFloat(index % 41) / 41
                UIColor(hue: hue, saturation: 0.45, brightness: kind == .cameraClip ? 0.55 : 0.8, alpha: 1)
                    .setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                UIColor.white.withAlphaComponent(0.5).setFill()
                ctx.fill(CGRect(x: 6, y: 8, width: size.width * 0.6, height: 4))
                ctx.fill(CGRect(x: 6, y: 16, width: size.width * 0.4, height: 4))
            }
            cache[key] = img
            return img
        }
    }

    #Preview("Timeline") {
        NavigationStack { TimelineDemoView() }
    }
#endif
