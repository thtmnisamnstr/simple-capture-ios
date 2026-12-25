import Foundation
import SCLink
import SCLinkProtocol

/// When a project was last changed, as the link and the engine both write it (desktop ADR-114).
typealias ProjectEdit = SCLinkProtocol.ProjectEdit

/// Handoff "Continue on Mac" and back (ADR-064; desktop's Handoff ADR is the shared contract).
/// The editor advertises the open project; a device that continues it opens its own copy, or
/// copies it from the device that advertised it (paired both ways) and opens that.
nonisolated enum Handoff {
    static let activityType = "com.simplecapture.project"

    struct Info: Equatable, Sendable {
        var projectID: String
        var folder: String
        var title: String
        var deviceID: String
        var deviceName: String
        /// When the project was last changed; versions before 0.2 don't say (desktop ADR-114).
        var edited: ProjectEdit?

        var userInfo: [String: String] {
            var out = [
                "project_id": projectID, "folder": folder, "title": title, "device_id": deviceID,
                "device_name": deviceName,
            ]
            if let edited {
                out["edited_at"] = String(edited.at)
                out["edited_base"] = edited.base.map { String($0) }
            }
            return out
        }

        init(
            projectID: String, folder: String, title: String, deviceID: String, deviceName: String,
            edited: ProjectEdit? = nil
        ) {
            self.projectID = projectID
            self.folder = folder
            self.title = title
            self.deviceID = deviceID
            self.deviceName = deviceName
            self.edited = edited
        }

        init?(userInfo: [AnyHashable: Any]?) {
            guard let u = userInfo, let id = u["project_id"] as? String, !id.isEmpty,
                let device = u["device_id"] as? String
            else { return nil }
            func number(_ key: String) -> Int64? { (u[key] as? String).flatMap { Int64($0) } }
            self.init(
                projectID: id, folder: u["folder"] as? String ?? "", title: u["title"] as? String ?? "",
                deviceID: device, deviceName: u["device_name"] as? String ?? "your other device",
                edited: number("edited_at").map { ProjectEdit(at: $0, base: number("edited_base")) })
        }
    }

    /// The other device's copy of the open project, when it has changes this one lacks.
    struct Offer: Equatable, Sendable {
        /// The project here.
        var dir: String
        var info: Info
        var other: OtherCopy

        var text: String {
            other == .both
                ? "This project was changed here and on \(info.deviceName)."
                : "This project was changed later on \(info.deviceName)."
        }
    }

    /// What continuing should do on this device.
    enum Plan: Equatable {
        case open(dir: String)
        case copy(from: PairedMac)
        case pairFirst(deviceName: String)
    }

    /// `here`: the copy on this device that is nearest to it.
    static func plan(_ info: Info, here: String?, peers: [PairedMac]) -> Plan {
        if let here { return .open(dir: here) }
        if let peer = peers.first(where: { $0.device_id == info.deviceID && $0.bothWays }) {
            return .copy(from: peer)
        }
        return .pairFirst(deviceName: info.deviceName)
    }
}
