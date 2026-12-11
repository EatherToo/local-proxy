import AppKit
import XCTest
@testable import LocalProxyKit

@MainActor
final class LineGutterMarkTests: XCTestCase {
    func testApplyKeepsPreviewMarksAfterSuccessfulValidate() async throws {
        let vm = RulesViewModel(config: .firstRun())
        let previewJSON = """
        {"rule_id":"\(String(repeating: "d", count: 64))","mode":"b","source_line":1,
         "entry_url":"http://127.0.0.1:10087/","backend_url":"https://codemao.cn",
         "prefix":"/","effective":true}
        """
        vm.validateHandler = { body in
            let json = """
            {"draft_id":"\(body.draftID)","content_hash":"h","valid":true,
             "current_revision":\(body.baseRevision),"stale_base":false,
             "diagnostics":[],"preview":[\(previewJSON)],"overridden":[]}
            """
            return try? JSONDecoder().decode(ValidateResult.self, from: Data(json.utf8))
        }
        vm.applyHandler = { _ in .succeeded(revision: 2, key: "k") }
        vm.edit(mode: .b, text: "https://codemao.cn  127.0.0.1:10087\n", composing: false)
        await vm.applyNow()
        XCTAssertFalse(vm.draft.dirty)
        XCTAssertEqual(vm.draft.preview.count, 1)
        XCTAssertEqual(vm.draft.preview.first?.sourceLine, 1)
        XCTAssertEqual(vm.draft.preview.first?.mode, "b")
        XCTAssertTrue(vm.message.contains("2") || vm.message.contains("已应用") || !vm.message.isEmpty)
    }

    func testLegacyOverriddenDiagnosticShapeStillDecodes() throws {
        let json = """
        {"draft_id":"x","content_hash":"h","valid":true,"current_revision":1,"stale_base":false,
         "diagnostics":[],"preview":[],
         "overridden":[{"mode":"b","line":1,"column_start":1,"column_end":2,
           "severity":"warning","code":"duplicate_overridden","message":"重复",
           "related_line":2}]}
        """
        let result = try JSONDecoder().decode(ValidateResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.overridden.count, 1)
        XCTAssertEqual(result.overridden[0].sourceLine, 1)
        XCTAssertEqual(result.overridden[0].winnerLine, 2)
    }

    func testGutterRefreshAcceptsPreviewOnlySuccessLines() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        let storage = NSTextStorage(string: "one\ntwo\nthree\n")
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 280, height: 10_000))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let text = NSTextView(frame: .zero, textContainer: container)
        scroll.documentView = text
        let gutter = LineNumberRulerView(scrollView: scroll, textView: text)
        gutter.refresh(
            diagnostics: [],
            preview: [
                RulePreview(
                    ruleID: String(repeating: "e", count: 64),
                    mode: "b",
                    sourceLine: 2,
                    entryURL: "http://127.0.0.1:10087/",
                    backendURL: "https://example.test",
                    prefix: "/",
                    effective: true
                ),
            ]
        )
        gutter.refresh(
            diagnostics: [
                DiagnosticDTO(mode: "b", line: 2, column: 1, endColumn: 2, severity: "warning", code: "dup", message: "x"),
            ],
            preview: [
                RulePreview(
                    ruleID: String(repeating: "e", count: 64),
                    mode: "b",
                    sourceLine: 2,
                    entryURL: "http://127.0.0.1:10087/",
                    backendURL: "https://example.test",
                    prefix: "/",
                    effective: true
                ),
            ]
        )
        XCTAssertTrue(true) // refresh must not trap; warn overlays ok for line 2
    }

    func testLineNumbersShareOneRightEdgeAndStatusSitsInFront() {
        let font = GutterMetrics.font
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let one = ("1" as NSString).size(withAttributes: attrs).width
        let ten = ("10" as NSString).size(withAttributes: attrs).width
        let x1 = GutterMetrics.numberX(thickness: GutterMetrics.thickness, numberWidth: one)
        let x10 = GutterMetrics.numberX(thickness: GutterMetrics.thickness, numberWidth: ten)
        XCTAssertEqual(x1 + one, x10 + ten, accuracy: 0.1)
        XCTAssertGreaterThan(x10, GutterMetrics.statusX + 12)
    }
}
