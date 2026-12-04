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

    /// The ids a local project answers to: its own and, for a copy that got a fresh id, the id
    /// of the project it was copied from (`imported_from.project_id`, as the Mac matches).
    static func ids(of dir: URL) -> [String] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        var out: [String] = []
        if let id = o["id"] as? String { out.append(id) }
        if let from = (o["imported_from"] as? [String: Any])?["project_id"] as? String { out.append(from) }
        return out
    }

    static func plan(_ info: Info, localDirs: [(dir: String, projectIDs: [String])], peers: [PairedMac])
        -> Plan
    {
        let matches = localDirs.filter { $0.projectIDs.contains(info.projectID) }
        if let local = matches.first(where: { ($0.dir as NSString).lastPathComponent == info.folder })
            ?? matches.first
        {
            return .open(dir: local.dir)
        }
        if let peer = peers.first(where: { $0.device_id == info.deviceID && $0.bothWays }) {
            return .copy(from: peer)
        }
        return .pairFirst(deviceName: info.deviceName)
    }
}
