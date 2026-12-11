import AppKit
import XCTest
@testable import FlashProxyKit

@MainActor
final class CertificateSheetLayoutTests: XCTestCase {
    func testSheetShowsStatusBadgeFingerprintCopyAndPrimaryInstall() throws {
        _ = NSApplication.shared
        _ = I18nCatalog.shared.bootstrap()
        _ = I18nCatalog.shared.setLocale("zh-CN")
        let model = CertificateViewModel()
        model.apply(status: CertificateStatus(
            state: "untrusted",
            fingerprintSHA256: "d8a684f1207c67f6edee1f33658850fc6ce92bfbe18d889d181fde1d2bf57d11",
            subject: "Flash Proxy Local Root f363dff1"
        ))
        let sheet = CertificateSheetController(model: model)
        defer { sheet.close() }
        // Force view materialization and bind status into chrome.
        let root = try XCTUnwrap(sheet.window?.contentView)
        sheet.window?.layoutIfNeeded()
        // render() is private; trigger via apply again after window exists.
        model.apply(status: CertificateStatus(
            state: "untrusted",
            fingerprintSHA256: "d8a684f1207c67f6edee1f33658850fc6ce92bfbe18d889d181fde1d2bf57d11",
            subject: "Flash Proxy Local Root f363dff1"
        ))
        root.layoutSubtreeIfNeeded()
        let views = descendants(root)
        let labels = views.compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(labels.contains(where: { $0.contains("未信任") || $0.contains("根证书") }))
        XCTAssertTrue(labels.contains(where: { $0.contains("d8a684f1") }))
        let buttons = views.compactMap { $0 as? NSButton }
        XCTAssertNotNil(buttons.first { $0.title.contains("安装并信任") })
        XCTAssertNotNil(buttons.first { $0.title.contains("复制") || $0.toolTip?.contains("复制") == true })
        XCTAssertNotNil(buttons.first { $0.title.contains("完成") })
        XCTAssertLessThanOrEqual(sheet.window?.frame.height ?? 999, 520)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
