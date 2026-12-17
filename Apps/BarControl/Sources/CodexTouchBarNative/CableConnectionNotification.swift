import Foundation

/// The cable fields shown in the Hardware pane, captured when a port appears.
/// Unplug notifications reuse this snapshot because IOKit removes the
/// e-marker metadata together with the port.
struct CablePortSnapshot: Equatable, Sendable {
    let portNumber: Int
    let deviceName: String?
    let isChargerPort: Bool
    let cableProductType: String?
    let cableSpecRevision: Int?
    let cableVendorID: Int?
    let cableProductID: Int?
    let cableCertXID: UInt32?
    let cable: CableCapabilities?
    let notes: [String]
    let chargerSummary: String?
    let chargerRatedWatts: Double?

    init(port: PortSpecs, metrics: SystemMetrics, charger: ChargerSpecs?) {
        portNumber = port.portNumber
        let metricsName = metrics.usbOutputs
            .first { $0.portIndex == port.portNumber }?
            .name
        deviceName = port.deviceName ?? metricsName
        isChargerPort = port.isChargerPort
        cableProductType = port.cableProductType
        cableSpecRevision = port.cableSpecRevision
        cableVendorID = port.cableVendorID
        cableProductID = port.cableProductID
        cableCertXID = port.cableCertXID
        cable = port.cable
        notes = port.notes
        let attachedCharger = port.isChargerPort ? charger : nil
        let summary = attachedCharger?.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        chargerSummary = (summary?.isEmpty ?? true) ? nil : summary
        chargerRatedWatts = attachedCharger?.ratedWatts
    }
}

struct CableConnectionNotice: Equatable, Sendable {
    let title: String
    let subtitle: String
    let body: String
}

enum CableConnectionNoticeBuilder {
    static func make(snapshot: CablePortSnapshot, attached: Bool) -> CableConnectionNotice {
        let verb = attached ? "已接入" : "已拔出"
        let title: String
        if snapshot.isChargerPort {
            if let watts = snapshot.chargerRatedWatts {
                title = "\(Int(watts.rounded())) W 充电器\(verb)"
            } else {
                title = "充电器\(verb)"
            }
        } else if let deviceName = snapshot.deviceName, !deviceName.isEmpty {
            title = "\(deviceName) 数据线\(verb)"
        } else {
            title = "USB-C 数据线\(verb)"
        }

        var subtitleParts: [String] = []
        if !attached {
            subtitleParts.append("上次识别")
        }
        if snapshot.isChargerPort, let chargerSummary = snapshot.chargerSummary {
            subtitleParts.append(chargerSummary)
        }
        if let cable = snapshot.cable {
            var typeParts: [String] = []
            if let productType = snapshot.cableProductType, !productType.isEmpty {
                typeParts.append(productType)
            }
            typeParts.append("插头 \(cable.plugLabel)")
            if let revision = snapshot.cableSpecRevision {
                typeParts.append("规范修订 \(revision)")
            }
            subtitleParts.append(typeParts.joined(separator: " · "))
        } else {
            subtitleParts.append("无 e-marker")
        }
        let subtitle = subtitleParts.joined(separator: " · ")

        let body: String
        if let cable = snapshot.cable {
            let xidText: String
            if let xid = snapshot.cableCertXID, xid != 0 {
                xidText = String(format: "证书 XID 0x%08X", xid)
            } else {
                xidText = "无证书 XID"
            }
            var lines = [
                "速率 \(cable.speedLabel)",
                "供电 \(cable.powerLabel) · \(cable.eprLabel)",
                "厂商 \(snapshot.cableVendorID ?? 0) / 产品 \(snapshot.cableProductID ?? 0) · \(xidText)",
            ]
            lines.append(contentsOf: snapshot.notes.map { "⚠︎ \($0)" })
            body = lines.joined(separator: "\n")
        } else {
            body = "普通被动线，规格不可知（通常 ≤3 A / 60 W）"
        }

        return CableConnectionNotice(title: title, subtitle: subtitle, body: body)
    }
}
