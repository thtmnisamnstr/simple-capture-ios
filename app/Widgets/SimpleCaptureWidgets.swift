import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct SimpleCaptureWidgets: WidgetBundle {
    var body: some Widget {
        RecordControl()
        SimpleCaptureLiveActivity()
    }
}

/// Control Center, Lock Screen and Action button: Record Screen, or Stop Recording while one runs
/// (ADR-064).
struct RecordControl: ControlWidget {
    static let kind = "com.simplecapture.desktop.record"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: RecordingStateProvider()) { recording in
            ControlWidgetButton(action: OpenRecordIntent()) {
                Label(
                    recording ? "Stop Recording" : "Record Screen",
                    systemImage: recording ? "stop.circle.fill" : "record.circle")
            }
            .tint(.red)
        }
        .displayName("Record Screen")
        .description("Start or stop a simple-capture screen recording.")
    }
}

struct RecordingStateProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        BroadcastShared.isRecordingNow()
    }
}

/// The Dynamic Island and Lock Screen while recording or copying (ADR-064).
struct SimpleCaptureLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SimpleCaptureActivityAttributes.self) { context in
            HStack(spacing: 12) {
                icon(context.attributes.kind)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title).font(.headline).lineLimit(1)
                    detail(context)
                }
                Spacer(minLength: 0)
                if context.attributes.kind == .recording, !context.state.finished {
                    Link(destination: SimpleCaptureLinks.record) {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .tint(.red)
                }
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.6))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { icon(context.attributes.kind) }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.attributes.kind == .recording, !context.state.finished {
                        Link(destination: SimpleCaptureLinks.record) {
                            Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red)
                        }
                        .accessibilityLabel("Stop recording")
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) { detail(context) }
            } compactLeading: {
                icon(context.attributes.kind)
            } compactTrailing: {
                compact(context)
            } minimal: {
                icon(context.attributes.kind)
            }
            .widgetURL(SimpleCaptureLinks.record)
        }
    }

    @ViewBuilder
    private func icon(_ kind: SimpleCaptureActivityAttributes.Kind) -> some View {
        switch kind {
        case .recording: Image(systemName: "record.circle.fill").foregroundStyle(.red)
        case .copying: Image(systemName: "arrow.up.arrow.down.circle.fill").foregroundStyle(.tint)
        }
    }

    @ViewBuilder
    private func detail(_ context: ActivityViewContext<SimpleCaptureActivityAttributes>) -> some View {
        if context.attributes.kind == .copying, context.isStale {
            // ADR-078: no update for a minute, so the app was suspended mid-copy.
            Text("Paused. Open simple-capture to carry on.").font(.subheadline)
        } else if let p = context.state.progress {
            ProgressView(value: p)
        } else if context.state.finished {
            Text("Saved").font(.subheadline)
        } else {
            Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
                .font(.subheadline.monospacedDigit())
        }
    }

    @ViewBuilder
    private func compact(_ context: ActivityViewContext<SimpleCaptureActivityAttributes>) -> some View {
        if context.attributes.kind == .copying, context.isStale {
            Image(systemName: "pause.fill").accessibilityLabel("Paused")
        } else if let p = context.state.progress {
            Text("\(Int((p * 100).rounded()))%").font(.caption2.monospacedDigit())
        } else {
            Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
                .font(.caption2.monospacedDigit())
                .frame(maxWidth: 44)
        }
    }
}
