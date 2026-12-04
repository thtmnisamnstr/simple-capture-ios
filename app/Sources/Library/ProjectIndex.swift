import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Projects in Spotlight (ADR-063): search a title on the Home Screen and open it in the editor.
/// Indexed on this device only (`CSSearchableIndex` is local); refreshed whenever the Library
/// loads.
enum ProjectIndex {
    static let domain = "com.simplecapture.projects"

    static func update(_ items: [ProjectSummary]) {
        let searchable = items.filter { $0.unreadable == nil }.map { item -> CSSearchableItem in
            let attrs = CSSearchableItemAttributeSet(contentType: UTType.movie)
            attrs.title = item.title
            attrs.contentDescription = "simple-capture project"
            attrs.contentCreationDate = LibraryFormat.date(item.created_at)
            if let ns = Optional(item.length_ns), ns > 0 {
                attrs.duration = NSNumber(value: Double(ns) / 1e9)
            }
            let poster = URL(fileURLWithPath: item.dir).appendingPathComponent("thumbs/poster-v1.png")
            if FileManager.default.fileExists(atPath: poster.path) { attrs.thumbnailURL = poster }
            return CSSearchableItem(
                uniqueIdentifier: (item.dir as NSString).lastPathComponent, domainIdentifier: domain,
                attributeSet: attrs)
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(searchable) { _ in }
        }
    }

    /// The project folder name a Spotlight result stands for.
    static func folderName(from activity: NSUserActivity) -> String? {
        guard activity.activityType == CSSearchableItemActionType else { return nil }
        return activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
    }
}
