import AppKit
import XCTest
@testable import FlashProxyKit

@MainActor
final class ProxyPortAndTrayTests: XCTestCase {
    func testModeAProxyPortDefaultsWhenJSONOmitsField() throws {
        let json = """
        {"version":2,"revision":1,"rule_groups":[{"id":"default","name":"Default","enabled":true,"rules_text":"# a\\n"}],"mode_a":{"enabled":false,"inject_cors":true,"system_proxy_enabled":true},"mode_b":{"enabled":true,"inject_cors":false,"local_port":10087},"platform":{"launch_at_login":false}}
        """
        let config = try JSONDecoder().decode(ConfigV2.self, from: Data(json.utf8))
        XCTAssertEqual(config.modeA.proxyPort, 10088)
        let first = ConfigV2.firstRun()
        XCTAssertEqual(first.modeA.proxyPort, 10088)
        let encoded = try JSONEncoder().encode(first)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertTrue(text.contains("\"proxy_port\":10088") || text.contains("\"proxy_port\": 10088"))
    }

    func testProxyPortEditDoesNotRewriteRulesAndEnablesApply() async {
        var config = ConfigV2.firstRun()
        config.setSingleGroupRules("https://api.test  https://backend.test")
        let model = RulesViewModel(config: config)
        var validated: [ModeAConfig] = []
        model.validateHandler = { body in
            validated.append(body.candidate.modeA)
            return self.valid(body)
        }
        model.applyHandler = { _ in .succeeded(revision: 2, key: "proxy") }
        for value in ["", "1", "1023", "65536", "x"] {
            model.stageProxyPort(value)
            XCTAssertFalse(model.canApply, value)
            await model.applyNow()
        }
        XCTAssertTrue(validated.isEmpty)
        model.stageProxyPort("11088")
        XCTAssertTrue(model.canApply)
        XCTAssertEqual(model.draft.candidate.ruleGroups.first?.rulesText, config.ruleGroups.first?.rulesText)
        XCTAssertEqual(model.draft.candidate.modeA.proxyPort, 10088)
        await model.applyNow()
        XCTAssertEqual(validated.count, 1)
        XCTAssertEqual(validated[0].proxyPort, 11088)
        XCTAssertEqual(model.draft.candidate.ruleGroups.first?.rulesText, config.ruleGroups.first?.rulesText)
        XCTAssertFalse(model.draft.dirty)
    }

    func testProxyPortOnlyEditsSurviveRemoteReload() {
        let model = RulesViewModel(config: .firstRun())
        model.editProxyPort("11086")
        var remote = ConfigV2.firstRun().withRevision(3)
        remote.modeA.proxyPort = 10088
        remote.setSingleGroupRules("# remote a")
        model.loadKeepingEdits(remote)
        XCTAssertEqual(model.draft.candidate.modeA.proxyPort, 11086)
        XCTAssertEqual(model.draft.candidate.ruleGroups.first?.rulesText, "# remote a")
        XCTAssertEqual(model.draft.baseRevision, 3)
    }

    func testModeACardShowsEditableProxyPortAndRuntimeRefreshKeepsEditing() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let card = ModeCardView(mode: .a)
        window.contentView = card
        card.render(phase: .running, enabled: true, pending: false, proxyState: .on, listen: "127.0.0.1:10088",
                    portValue: 10088, corsOn: true, proxyPref: true, certificate: .trusted,
                    rulesText: "# a", diagnostics: [])
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        let fields = descendants(of: card).compactMap { $0 as? NSTextField }
        XCTAssertTrue(fields.contains { !$0.isEditable && $0.stringValue.contains("127.0.0.1") })
        let port = try XCTUnwrap(fields.first { $0.isEditable })
        XCTAssertEqual(port.stringValue, "10088")
        XCTAssertTrue(port.accessibilityLabel()?.contains("端口") == true)
        XCTAssertTrue(window.makeFirstResponder(port))
        let editing = try XCTUnwrap(port.currentEditor() as? NSTextView)
        var inputs = [String](), finished = [String]()
        card.onProxyPortInput = { inputs.append($0) }
        card.onProxyPort = { finished.append($0) }
        editing.selectAll(nil)
        editing.insertText("10089", replacementRange: editing.selectedRange())
        card.updateRuntime(phase: .starting, enabled: true, pending: true, proxyState: .applying, certificate: .trusted)
        card.render(phase: .starting, enabled: true, pending: true, proxyState: .applying, listen: nil,
                    portValue: 10088, corsOn: true, proxyPref: true, certificate: .trusted,
                    rulesText: "# a", diagnostics: [])
        XCTAssertTrue(window.firstResponder === editing)
        XCTAssertEqual(port.stringValue, "10089")
        XCTAssertEqual(inputs.last, "10089")
        XCTAssertTrue(finished.isEmpty)
        XCTAssertTrue(window.makeFirstResponder(card.editor.test_textView))
        XCTAssertEqual(finished, ["10089"])
    }

    func testShellExportUsesListenPortThenAppliedProxyPort() {
        XCTAssertEqual(
            StatusItemController.shellExportCommand(port: 10088),
            "export http_proxy=http://127.0.0.1:10088 https_proxy=http://127.0.0.1:10088 ALL_PROXY=http://127.0.0.1:10088"
        )
        XCTAssertEqual(StatusItemController.resolveShellPort(listenAddress: "127.0.0.1:18086", appliedProxyPort: 10088), 18086)
        XCTAssertEqual(StatusItemController.resolveShellPort(listenAddress: nil, appliedProxyPort: 10088), 10088)
        XCTAssertNil(StatusItemController.resolveShellPort(listenAddress: nil, appliedProxyPort: nil))
    }

    func testTrayMenuShowsWindowShellProxyAndModeActions() throws {
        _ = NSApplication.shared
        _ = I18nCatalog.shared.bootstrap()
        _ = I18nCatalog.shared.setLocale("zh-CN")
        let status = StatusItemController()
        var opened = 0, copied = 0, proxied = 0, toggled: [ProxyMode] = [], quit = 0
        status.install(
            onOpen: { opened += 1 },
            onCopyShell: { copied += 1 },
            onToggleSystemProxy: { proxied += 1 },
            onQuit: { quit += 1 },
            onToggle: { toggled.append($0) }
        )
        let menu = try XCTUnwrap(status.test_menu)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("显示窗口"))
        XCTAssertTrue(titles.contains(where: { $0.contains("复制 Shell 命令") }))
        XCTAssertTrue(titles.contains(where: { $0.contains("系统代理") }))
        XCTAssertTrue(titles.contains(where: { $0.contains("域名转发") }))
        XCTAssertTrue(titles.contains(where: { $0.contains("本地服务") }))
        XCTAssertTrue(titles.contains(where: { $0.contains("退出") }))

        status.update(phaseA: .stopped, phaseB: .stopped, proxy: .off, shellPort: 10088, systemProxyBusy: false)
        let copy = try XCTUnwrap(menu.items.first { $0.title.contains("复制 Shell 命令") })
        XCTAssertTrue(copy.isEnabled)
        _ = copy.target?.perform(copy.action, with: copy)
        XCTAssertEqual(copied, 1)

        status.update(phaseA: .stopped, phaseB: .stopped, proxy: .off, shellPort: nil, systemProxyBusy: false)
        XCTAssertFalse(copy.isEnabled)

        status.update(phaseA: .running, phaseB: .stopped, proxy: .on, shellPort: 10088, systemProxyBusy: false)
        let proxyItem = try XCTUnwrap(menu.items.first { $0.title.contains("系统代理") })
        XCTAssertEqual(proxyItem.state, .on)
        XCTAssertTrue(proxyItem.title.contains("关闭"))
        _ = proxyItem.target?.perform(proxyItem.action, with: proxyItem)
        XCTAssertEqual(proxied, 1)

        status.update(phaseA: .running, phaseB: .stopped, proxy: .off, shellPort: 10088, systemProxyBusy: false)
        XCTAssertEqual(proxyItem.state, .off)
        XCTAssertTrue(proxyItem.title.contains("开启"))

        status.update(phaseA: .running, phaseB: .stopped, proxy: .applying, shellPort: 10088, systemProxyBusy: true)
        XCTAssertFalse(proxyItem.isEnabled)
    }

    private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    private func valid(_ body: ValidateBody) -> ValidateResult {
        let json = """
        {"draft_id":"\(body.draftID)","content_hash":"test","valid":true,"current_revision":\(body.baseRevision),"stale_base":false}
        """
        return try! JSONDecoder().decode(ValidateResult.self, from: Data(json.utf8))
    }
}
