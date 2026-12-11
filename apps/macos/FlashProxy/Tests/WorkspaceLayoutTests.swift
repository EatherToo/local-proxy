import AppKit
import XCTest
@testable import FlashProxyKit

@MainActor
final class WorkspaceLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    func testCompactToolbarAndNarrowGroupSidebarLeaveEditorRoom() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 580),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let vm = RulesViewModel(config: .firstRun())
        let shell = ShellViewController(store: AppStore(), rules: vm, modes: ModeViewModel(),
                                       runtime: RuntimeViewModel(), logs: LogsViewModel(), certificates: CertificateViewModel())
        window.contentViewController = shell
        window.setContentSize(NSSize(width: 900, height: 580))
        window.orderFront(nil)
        window.layoutIfNeeded()
        let root = shell.view
        var controls = descendants(root)
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "Nav.rules" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "RulesPage" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "ModeToolbar" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "ModeToolbarA" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "ModeToolbarB" })
        XCTAssertEqual(controls.compactMap { $0 as? ModeToolbarChip }.count, 2)
        XCTAssertNil(controls.first { $0.identifier?.rawValue == "ModeAProxyPort" })
        XCTAssertNil(controls.first { $0.identifier?.rawValue == "ModeBListenPort" })

        let sidebar = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "RuleGroupSidebar" })
        XCTAssertLessThanOrEqual(sidebar.bounds.width, 148)
        XCTAssertGreaterThanOrEqual(sidebar.bounds.width, 120)

        let apply = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "ApplyRules" } as? NSButton)
        let footerPosition = apply.convert(apply.bounds, to: root)
        XCTAssertTrue(NSContainsRect(root.bounds, footerPosition))

        let editor = shell.rulesPage.test_editor
        let before = editor.frame.height
        window.setContentSize(NSSize(width: 1060, height: 840))
        window.layoutIfNeeded()
        XCTAssertGreaterThan(editor.frame.height, before + 45, "放大窗口时应增加正文可见行数")
        XCTAssertGreaterThan(editor.frame.height, 360)

        let settings = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "ModeASettings" } as? NSButton)
        settings.performClick(nil)
        // Sheet may take a runloop turn; dismiss immediately if presented.
        if let sheet = window.attachedSheet {
            window.endSheet(sheet)
        }

        vm.editSelectedRules("# 保留草稿", composing: false)
        controls = descendants(root)
        for (page, id) in [("runtime", "RuntimePage"), ("logs", "LogsPage"), ("rules", "RulesPage")] {
            let button = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "Nav.\(page)" } as? NSButton)
            button.performClick(nil)
            XCTAssertNotNil(descendants(root).first { $0.identifier?.rawValue == id })
        }
        XCTAssertEqual(vm.selectedGroup?.rulesText, "# 保留草稿")
        XCTAssertTrue(apply.isEnabled)
        let validate = expectation(description: "⌘↩ 从编辑页提交当前草稿")
        vm.validateHandler = { _ in validate.fulfill(); return nil }
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                                 timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                 characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: key))
        await fulfillment(of: [validate], timeout: 1)
    }
}
