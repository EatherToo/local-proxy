import AppKit
import XCTest
@testable import LocalProxyKit

@MainActor
final class WorkspaceLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    func testSplitModePagesKeepApplyAndDraftAcrossNavigation() async throws {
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
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "Nav.modeA" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "Nav.modeB" })
        XCTAssertNil(controls.first { $0.identifier?.rawValue == "Nav.rules" })
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "ModeAPage" })
        XCTAssertEqual(controls.compactMap { $0 as? ModeCardView }.count, 1)

        let modeBNav = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "Nav.modeB" } as? NSButton)
        modeBNav.performClick(nil)
        window.layoutIfNeeded()
        controls = descendants(root)
        XCTAssertNotNil(controls.first { $0.identifier?.rawValue == "ModeBPage" })
        let apply = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "ApplyRules" } as? NSButton)
        let scroller = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "ModeBCardsScroll" } as? NSScrollView)
        let port = try XCTUnwrap(controls.compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.stringValue == "10087" })
        let footerPosition = apply.convert(apply.bounds, to: root)
        XCTAssertTrue(NSContainsRect(root.bounds, footerPosition))
        XCTAssertFalse(apply.isDescendant(of: scroller))
        port.scrollToVisible(port.bounds)
        window.layoutIfNeeded()
        let clip = scroller.contentView
        XCTAssertTrue(NSContainsRect(clip.bounds, port.convert(port.bounds, to: clip)))
        XCTAssertTrue(window.makeFirstResponder(port))
        XCTAssertEqual(apply.convert(apply.bounds, to: root), footerPosition)
        let editors = controls.compactMap { ($0 as? ModeCardView)?.editor }
        XCTAssertEqual(editors.count, 1)
        let before = editors[0].frame.height
        window.setContentSize(NSSize(width: 1060, height: 840))
        window.layoutIfNeeded()
        XCTAssertGreaterThan(editors[0].frame.height, before + 45, "放大窗口时应增加正文可见行数")

        vm.edit(mode: .a, text: "# 保留草稿", composing: false)
        for (page, id) in [("runtime", "RuntimePage"), ("logs", "LogsPage"), ("modeA", "ModeAPage"), ("modeB", "ModeBPage")] {
            let button = try XCTUnwrap(controls.first { $0.identifier?.rawValue == "Nav.\(page)" } as? NSButton)
            button.performClick(nil)
            XCTAssertNotNil(descendants(root).first { $0.identifier?.rawValue == id })
        }
        XCTAssertEqual(vm.draft.candidate.modeA.rulesText, "# 保留草稿")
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
