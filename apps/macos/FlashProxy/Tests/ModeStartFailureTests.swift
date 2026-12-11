import AppKit
import XCTest
@testable import FlashProxyKit

@MainActor
final class ModeStartFailureTests: XCTestCase {
    func testPhaseTextPrefersConcreteServerMessage() {
        _ = I18nCatalog.shared.bootstrap()
        _ = I18nCatalog.shared.setLocale("zh-CN")
        XCTAssertEqual(
            PhaseText.error(code: "port_in_use", message: "端口 10086 已被占用，请更换端口或关闭占用进程后重试"),
            "端口 10086 已被占用，请更换端口或关闭占用进程后重试"
        )
        XCTAssertEqual(
            PhaseText.error(code: "ca_not_trusted", message: ""),
            L10n.text("error.ca_not_trusted")
        )
        XCTAssertEqual(
            PhaseText.modeFault(code: "start_failed", message: "监听器启动异常"),
            "监听器启动异常"
        )
    }

    func testModeViewModelKeepsLastErrorAndFaultTextAfterFailedStart() async {
        let modes = ModeViewModel()
        let queue = CommandQueue(transport: FixedTransport(results: [
            .failed(code: "port_in_use", message: "端口 10086 已被占用，请更换端口或关闭占用进程后重试"),
        ]))
        let outcome = await modes.setEnabled(mode: .a, value: true, baseRevision: 1, queue: queue)
        guard case let .failed(code, _, _, message) = outcome else {
            return XCTFail("expected failed")
        }
        XCTAssertEqual(code, "port_in_use")
        XCTAssertTrue(message.contains("10086"))
        XCTAssertEqual(modes.phase(for: .a), .error)
        XCTAssertFalse(modes.intent(for: .a))
        XCTAssertEqual(modes.lastError(for: .a)?.code, "port_in_use")
        XCTAssertEqual(
            modes.faultText(for: .a),
            "端口 10086 已被占用，请更换端口或关闭占用进程后重试"
        )
    }

    func testModeCardShowsFaultReason() {
        _ = NSApplication.shared
        let card = ModeCardView(mode: .a)
        card.updateRuntime(phase: .error, enabled: false, pending: false, proxyState: .off,
                           certificate: .untrusted, fault: "根证书尚未受信任，请先安装并信任根证书")
        let labels = descendants(card).compactMap { $0 as? NSTextField }
        XCTAssertTrue(labels.contains { !$0.isHidden && $0.stringValue.contains("根证书尚未受信任") })
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}

private final class FixedTransport: CommandTransport {
    private var results: [TransportResult]
    init(results: [TransportResult]) { self.results = results }
    func perform(key: String, bodyHash: String, kind: CommandKind) async -> TransportResult {
        results.isEmpty ? .failed(code: "empty") : results.removeFirst()
    }
}
