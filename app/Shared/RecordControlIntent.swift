import AppIntents
import Foundation

/// The Record control's action (Control Center, Lock Screen, Action button; ADR-064): opens
/// simple-capture on Record and shows the system screen-recording sheet — Start Broadcast, or
/// Stop Broadcast while a recording runs. iOS does not let an app start or stop a system screen
/// recording without that sheet. Not offered in Shortcuts (the owner asked for no Shortcuts).
struct OpenRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Screen"
    static let description = IntentDescription("Opens simple-capture's screen recorder.")
    static let openAppWhenRun = true
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
            ControlRequests.shared.openRecord()
        #endif
        return .result()
    }
}
