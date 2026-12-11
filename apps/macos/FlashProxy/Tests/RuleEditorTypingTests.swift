import AppKit
import XCTest
@testable import FlashProxyKit

/// Keep AppKit window lifecycle out of XCTest's process. The child captures
/// only its own synthetic windows, without launching or connecting to a kernel.
final class RuleEditorTypingTests: XCTestCase {
    func testCompositedABEditorPixels() throws {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("EditorSmoke")
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
    }

    func testEmbeddedRuleEditorDefaultsAreEditable() {
        let editor = EmbeddedRuleEditor(frame: NSRect(x: 0, y: 0, width: 400, height: 168))
        XCTAssertTrue(editor.test_textView.isEditable)
        XCTAssertTrue(editor.test_textView.isSelectable)
        XCTAssertFalse(editor.test_textView.isRichText)
        editor.setTextIfNeeded("# seed\n")
        XCTAssertEqual(editor.test_textView.string, "# seed\n")
        // While "editing" (no window → isEditing false), setTextIfNeeded still applies.
        editor.setTextIfNeeded("# next\n")
        XCTAssertEqual(editor.test_textView.string, "# next\n")
    }

    func testModeCardExposesIndependentEditors() {
        let cardA = ModeCardView(mode: .a)
        let cardB = ModeCardView(mode: .b)
        XCTAssertTrue(cardA.editor.test_textView.isEditable)
        XCTAssertTrue(cardB.editor.test_textView.isEditable)
        cardA.editor.setTextIfNeeded("a\n")
        cardB.editor.setTextIfNeeded("b\n")
        XCTAssertEqual(cardA.editor.test_textView.string, "a\n")
        XCTAssertEqual(cardB.editor.test_textView.string, "b\n")
    }

    func testRenderingUnchangedDraftDoesNotReattributeStorage() throws {
        let editor = EmbeddedRuleEditor(frame: NSRect(x: 0, y: 0, width: 400, height: 168))
        let text = "中文规则\nhttps://api.test"
        editor.setTextIfNeeded(text)
        let storage = try XCTUnwrap(editor.test_textView.textStorage)
        let untouched = expectation(forNotification: NSTextStorage.didProcessEditingNotification, object: storage)
        untouched.isInverted = true
        for _ in 0..<4 {
            editor.setTextIfNeeded(text)
            editor.layoutSubtreeIfNeeded()
        }
        wait(for: [untouched], timeout: 0.02)
    }

    func testUpdatingRuntimeLeavesEditorAndSelectionUntouched() throws {
        let card = ModeCardView(mode: .a)
        let text = "第一行\n第二行"
        card.editor.setTextIfNeeded(text)
        let tv = card.editor.test_textView
        let selection = NSRange(location: 1, length: 1)
        tv.setSelectedRange(selection)
        let untouched = expectation(forNotification: NSTextStorage.didProcessEditingNotification,
                                    object: try XCTUnwrap(tv.textStorage))
        untouched.isInverted = true
        card.updateRuntime(phase: .running, enabled: true, pending: false, proxyState: .on, certificate: .trusted)
        XCTAssertEqual(tv.selectedRange(), selection)
        XCTAssertEqual(tv.string, text)
        wait(for: [untouched], timeout: 0.02)
    }

    func testDiagnosticsUseTemporaryUnderlinesAcrossCRLFAndEmoji() throws {
        let editor = EmbeddedRuleEditor(frame: NSRect(x: 0, y: 0, width: 400, height: 168))
        let text = "规则\r\n🙂错误\n下一行"
        editor.setTextIfNeeded(text)
        let tv = editor.test_textView
        let layout = try XCTUnwrap(tv.layoutManager)
        let target = (text as NSString).range(of: "错误")
        let diagnostic = DiagnosticDTO(line: 2, column: 2, endColumn: 4, severity: "error", code: "bad", message: "")
        editor.setDiagnostics([diagnostic])
        var effective = NSRange()
        XCTAssertNotNil(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: target.location, effectiveRange: &effective))
        XCTAssertEqual(effective, target)
        XCTAssertNil(tv.textStorage?.attribute(.underlineStyle, at: target.location, effectiveRange: nil))
        editor.setDiagnostics([])
        XCTAssertNil(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: target.location, effectiveRange: nil))
    }
}
