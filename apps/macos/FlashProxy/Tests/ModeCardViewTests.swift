import AppKit
import XCTest
@testable import FlashProxyKit

@MainActor
final class ModeCardViewTests: XCTestCase {
    private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    func testCompactCardsKeepNamedNativeControlsAndGiveMostHeightToRules() throws {
        _ = NSApplication.shared
        _ = I18nCatalog.shared.bootstrap()
        _ = I18nCatalog.shared.setLocale("zh-CN")
        for (mode, title) in [(ProxyMode.a, L10n.text("mode.a.title")), (.b, L10n.text("mode.b.title"))] {
            let card = ModeCardView(mode: mode)
            let width = card.widthAnchor.constraint(equalToConstant: 480)
            width.isActive = true
            defer { width.isActive = false }
            card.setFrameSize(card.fittingSize)
            card.layoutSubtreeIfNeeded()
            let views = descendants(of: card)
            let labels = views.compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue == title })
            XCTAssertTrue(views.compactMap { $0 as? NSImageView }.contains { $0.image != nil })
            let toggle = try XCTUnwrap(views.compactMap { $0 as? NSSwitch }.first)
            XCTAssertTrue(toggle.accessibilityLabel()?.contains(title) == true)
            XCTAssertGreaterThan(card.convert(toggle.bounds, from: toggle).midX, card.bounds.width - 55)
            card.updateRuntime(phase: .starting, enabled: true, pending: true, proxyState: .off, certificate: .unknown)
            XCTAssertEqual(toggle.state, .on)
            XCTAssertFalse(toggle.isEnabled)
            XCTAssertTrue(labels.contains {
                ($0.stringValue == "启动中" || $0.stringValue == L10n.text("phase.starting") || $0.stringValue == L10n.text("phase.tag.starting"))
                    && !$0.isHiddenOrHasHiddenAncestor
            })
            XCTAssertLessThanOrEqual(card.frame.height, 250)
            XCTAssertGreaterThan(card.editor.frame.height, card.frame.height * 0.55)
            XCTAssertGreaterThanOrEqual(card.editor.frame.height, 132)
            if mode == .a {
                card.updateRuntime(phase: .running, enabled: true, pending: false, proxyState: .on, certificate: .unknown)
                let details = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
                    $0.title.contains("无法确认") || $0.title.contains(L10n.text("cert.state.unknown"))
                })
                XCTAssertNotEqual(details.accessibilityRole(), .checkBox)
                var taps = 0
                card.onTrustTap = { taps += 1 }
                details.performClick(nil)
                XCTAssertEqual(taps, 1)
            }
        }
    }

    func testRunningPortCanBeHitFocusedAndStagedWithoutRuntimeRefreshOrCommit() throws {
        _ = NSApplication.shared
        _ = I18nCatalog.shared.bootstrap()
        _ = I18nCatalog.shared.setLocale("zh-CN")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let card = ModeCardView(mode: .b)
        window.contentView = card
        card.updateRuntime(phase: .running, enabled: true, pending: false, proxyState: .off, certificate: .unknown)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        let fields = descendants(of: card).compactMap { $0 as? NSTextField }
        XCTAssertTrue(fields.contains { !$0.isEditable && $0.stringValue.contains("127.0.0.1") })
        XCTAssertTrue(fields.contains { !$0.isEditable && $0.stringValue.contains("监听") })
        let port = try XCTUnwrap(fields.first { $0.isEditable })
        XCTAssertTrue(port.accessibilityLabel()?.contains("端口") == true)
        XCTAssertTrue(port.isEnabled && port.canBecomeKeyView && port.isBezeled)
        let point = card.convert(NSPoint(x: port.bounds.midX, y: port.bounds.midY), from: port)
        XCTAssertTrue(card.hitTest(point)?.isDescendant(of: port) == true)
        XCTAssertTrue(window.makeFirstResponder(port))
        let editing = try XCTUnwrap(port.currentEditor() as? NSTextView)
        var inputs = [String](), finished = [String]()
        card.onPortInput = { inputs.append($0) }
        card.onPort = { finished.append($0) }
        editing.selectAll(nil)
        editing.insertText("10088", replacementRange: editing.selectedRange())
        card.updateRuntime(phase: .starting, enabled: true, pending: true, proxyState: .off, certificate: .unknown)
        XCTAssertTrue(window.firstResponder === editing)
        XCTAssertEqual(port.stringValue, "10088")
        XCTAssertEqual(inputs.last, "10088")
        XCTAssertTrue(finished.isEmpty)
        XCTAssertTrue(window.makeFirstResponder(card.editor.test_textView))
        XCTAssertEqual(finished, ["10088"])
    }
}
