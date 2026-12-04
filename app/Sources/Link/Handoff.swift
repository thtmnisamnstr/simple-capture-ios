import Foundation
import SCLink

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

        var userInfo: [String: String] {
            [
                "project_id": projectID, "folder": folder, "title": title, "device_id": deviceID,
                "device_name": deviceName,
            ]
        }

        init(projectID: String, folder: String, title: String, deviceID: String, deviceName: String) {
            self.projectID = projectID
            self.folder = folder
            self.title = title
            self.deviceID = deviceID
            self.deviceName = deviceName
        }

        init?(userInfo: [AnyHashable: Any]?) {
            guard let u = userInfo, let id = u["project_id"] as? String, !id.isEmpty,
                let device = u["device_id"] as? String
            else { return nil }
            self.init(
                projectID: id, folder: u["folder"] as? String ?? "", title: u["title"] as? String ?? "",
                deviceID: device, deviceName: u["device_name"] as? String ?? "your other device")
        }
    }

    /// What continuing should do on this device.
    enum Plan: Equatable {
        case open(dir: String)
        case copy(from: PairedMac)
        case pairFirst(deviceName: String)
    }

    static func plan(_ info: Info, localDirs: [(dir: String, projectID: String?)], peers: [PairedMac]) -> Plan
    {
        if let local = localDirs.first(where: { $0.projectID == info.projectID }) {
            return .open(dir: local.dir)
        }
        if let peer = peers.first(where: { $0.device_id == info.deviceID && $0.bothWays }) {
            return .copy(from: peer)
        }
        return .pairFirst(deviceName: info.deviceName)
    }
}
