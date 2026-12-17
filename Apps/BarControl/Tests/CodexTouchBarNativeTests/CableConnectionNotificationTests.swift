import XCTest
@testable import CodexTouchBarNative

final class CableConnectionNotificationTests: XCTestCase {
    private func ipadSnapshot() -> CablePortSnapshot {
        let port = InterfaceSpecs.preview.ports[0]
        return CablePortSnapshot(
            port: port,
            metrics: .preview,
            charger: InterfaceSpecs.preview.charger
        )
    }

    func testAttachedCableNoticeCarriesEveryHardwarePaneCableField() {
        let notice = CableConnectionNoticeBuilder.make(snapshot: ipadSnapshot(), attached: true)
        XCTAssertEqual(notice.title, "iPad 数据线已接入")
        XCTAssertEqual(notice.subtitle, "被动线 · 插头 Type-C · 规范修订 3")
        XCTAssertEqual(
            notice.body,
            """
            速率 USB4 级 · ≥40 Gbps
            供电 50 V / 5 A · 最高 240 W · 支持 EPR（48/50 V）
            厂商 0 / 产品 0 · 无证书 XID
            ⚠︎ 厂商 ID 为 0（未标识，白牌 e-marker 常见）
            """
        )
        XCTAssertFalse(notice.subtitle.contains("端口"))
        XCTAssertFalse(notice.body.contains("端口"))
    }

    func testDetachedCableNoticeMarksCachedSpecsAsLastSeen() {
        let notice = CableConnectionNoticeBuilder.make(snapshot: ipadSnapshot(), attached: false)
        XCTAssertEqual(notice.title, "iPad 数据线已拔出")
        XCTAssertEqual(
            notice.subtitle,
            "上次识别 · 被动线 · 插头 Type-C · 规范修订 3"
        )
        XCTAssertTrue(notice.body.contains("速率 USB4 级 · ≥40 Gbps"))
        XCTAssertTrue(notice.body.contains("最高 240 W"))
    }

    func testChargerNoticeWithoutEMarkerShowsChargerAndCableLimit() {
        let port = InterfaceSpecs.preview.ports[1]
        let snapshot = CablePortSnapshot(
            port: port,
            metrics: .preview,
            charger: InterfaceSpecs.preview.charger
        )
        let notice = CableConnectionNoticeBuilder.make(snapshot: snapshot, attached: true)
        XCTAssertEqual(notice.title, "20 W 充电器已接入")
        XCTAssertEqual(notice.subtitle, "Apple 20W · 9V/2.22A · 无 e-marker")
        XCTAssertEqual(notice.body, "普通被动线，规格不可知（通常 ≤3 A / 60 W）")
    }

    func testUnknownDeviceFallsBackWithoutExposingPortNumber() {
        let snapshot = CablePortSnapshot(
            port: PortSpecs(portNumber: 7),
            metrics: .unavailable,
            charger: nil
        )
        let notice = CableConnectionNoticeBuilder.make(snapshot: snapshot, attached: true)
        XCTAssertEqual(notice.title, "USB-C 数据线已接入")
        XCTAssertEqual(notice.subtitle, "无 e-marker")
        XCTAssertFalse(notice.title.contains("7"))
        XCTAssertFalse(notice.body.contains("7"))
    }

    func testDeviceNameFallsBackToUSBPowerOutputName() {
        let port = PortSpecs(
            portNumber: 1,
            deviceVendorID: 1452,
            deviceProductID: 28951
        )
        let snapshot = CablePortSnapshot(
            port: port,
            metrics: .previewUnderpowered,
            charger: nil
        )
        let notice = CableConnectionNoticeBuilder.make(snapshot: snapshot, attached: true)
        XCTAssertEqual(notice.title, "iPad 数据线已接入")
        XCTAssertTrue(notice.body.contains("普通被动线"))
    }

    func testNonzeroCertificateXIDUsesHardwarePaneFormat() {
        let cable = CableCapabilities(
            speedRaw: 2,
            currentRaw: 1,
            maxVoltsRaw: 0,
            plugRaw: 2,
            eprCapable: false
        )
        let port = PortSpecs(
            portNumber: 1,
            deviceName: "iPad",
            cableProductType: "Passive Cable",
            cableSpecRevision: 2,
            cableVendorID: 123,
            cableProductID: 456,
            cableCertXID: 0x000012AB,
            cable: cable
        )
        let snapshot = CablePortSnapshot(
            port: port,
            metrics: .unavailable,
            charger: nil
        )
        let notice = CableConnectionNoticeBuilder.make(snapshot: snapshot, attached: true)
        XCTAssertTrue(notice.body.contains("厂商 123 / 产品 456 · 证书 XID 0x000012AB"))
        XCTAssertTrue(notice.body.contains("不支持 EPR"))
    }
}
