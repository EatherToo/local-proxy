import Foundation
import XCTest
@testable import LocalProxyKit

@MainActor
final class LocalPortEditingTests: XCTestCase {
    func testRewriteOnlyCompleteMatchingEntryTokens() {
        let unchanged = [
            "  # https://localhost:7890  127.0.0.1:7890",
            "\u{3000}#中文注释  127.0.0.1:7890",
            "https://127.0.0.1:7890/  localhost:4567",
            "http://host.test 127.0.0.1:78901",
            "http://host.test 127.0.0.1:7890/path # not an inline comment",
            "http://host.test http://127.0.0.1:7890",
            "http://host.test 127.0.0.1:7890/%20",
            "http://host.test 127.0.0.1:7890/a/../b",
            "127.0.0.1:7890",
        ].joined(separator: "\n")
        let prefix = "\u{FEFF}https://127.0.0.1:7890/\t LoCaLhOsT:"
        let source = prefix + "07890/path\t\r\n \thost.test:1234  127.0.0.1:7890 \r" + unchanged
        let expected = prefix + "1024/path\t\r\n \thost.test:1234  127.0.0.1:1024 \r" + unchanged
        let result = DiagnosticRange.replaceLoopbackPort(in: source, from: 7890, to: 1024)
        XCTAssertEqual(result.text, expected)
        XCTAssertEqual(result.affected, 2)
    }

    func testOversizedRuleIsKeptForValidation() {
        let line = String(repeating: " ", count: 8192) + "origin.test:9000 localhost:1024"
        let result = DiagnosticRange.replaceLoopbackPort(in: line, from: 1024, to: 2048)
        XCTAssertEqual(result.affected, 0)
        XCTAssertTrue(result.text == line)
    }

    func testApplyWhileFieldIsFocusedUsesLastTypedValueAndEmptyRules() async {
        var config = ConfigV2.firstRun()
        config.setSingleGroupRules("")
        let model = RulesViewModel(config: config)
        var validated: [ModeBConfig] = []
        var applied: [ModeBConfig] = []
        model.validateHandler = { body in
            validated.append(body.candidate.modeB)
            return self.valid(body)
        }
        model.applyHandler = { command in
            if case let .applyConfig(body) = command.kind { applied.append(body.candidate.modeB) }
            return .succeeded(revision: 2, key: "port")
        }
        for value in ["", "1", "1023", "-1024", "+1024", "5000.0", "65536", "5000x"] {
            model.stagePort(value)
            XCTAssertFalse(model.canApply, value)
            await model.applyNow()
            XCTAssertEqual(model.draft.candidate.modeB, config.modeB)
        }
        XCTAssertTrue(validated.isEmpty)
        XCTAssertTrue(applied.isEmpty)
        for value in ["6", "65", "655", "6553", "65535"] { model.stagePort(value) }
        XCTAssertTrue(model.canApply)
        XCTAssertEqual(model.draft.candidate.modeB, config.modeB)
        await model.applyNow()
        var expected = config.modeB
        expected.localPort = 65535
        XCTAssertEqual(validated, [expected])
        XCTAssertEqual(applied, [expected])
        XCTAssertFalse(model.draft.dirty)
    }

    func testPortOnlyEditsMergeWithNewRemoteRules() {
        var config = ConfigV2.firstRun()
        config.setSingleGroupRules("origin.test:9000 localhost:10087/a")
        let model = RulesViewModel(config: config)
        model.editPort("1024")
        var remote = config.withRevision(4)
        remote.modeB.localPort = 8100
        remote.setSingleGroupRules("# new rules\norigin.test:9000 localhost:8100/remote")
        model.loadKeepingEdits(remote)
        XCTAssertEqual(model.draft.candidate.ruleGroups.first?.rulesText, "# new rules\norigin.test:9000 localhost:1024/remote")
        XCTAssertEqual(model.draft.candidate.modeB.localPort, 1024)
        XCTAssertEqual(model.draft.baseRevision, 4)
    }

    func testOccupiedPortIsRetryableWithoutReload() async {
        let model = RulesViewModel(config: .firstRun())
        var focusedPorts: [String] = []
        model.onPortInUse = { focusedPorts.append(model.portText) }
        model.validateHandler = { self.valid($0) }
        model.applyHandler = { _ in .conflict(code: "port_in_use", key: "test", preservedBodyHash: "") }
        model.editPort("1024")
        await model.applyNow()
        XCTAssertTrue(model.canApply)
        XCTAssertFalse(model.needsReload)
        XCTAssertEqual(model.draft.baseRevision, 1)
        XCTAssertEqual(model.draft.candidate.modeB.localPort, 1024)
        XCTAssertEqual(focusedPorts, ["1024"])
        XCTAssertFalse(model.message.isEmpty)
    }

    func testUndoAndRedoRestorePortAndOriginalSpellingTogether() {
        var config = ConfigV2.firstRun()
        config.setSingleGroupRules("origin.test:9000 LOCALHOST:010087/a\norigin.test:9000 localhost:1024/b")
        let model = RulesViewModel(config: config)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        model.editPort("1024", undoManager: undo)
        undo.endUndoGrouping()
        let changedPort = model.draft.candidate.modeB.localPort
        let changedText = model.draft.candidate.ruleGroups.first?.rulesText
        XCTAssertEqual(changedPort, 1024)
        XCTAssertEqual(model.draft.portAffectedLines, 1)
        undo.undo()
        XCTAssertEqual(model.draft.candidate.modeB, config.modeB)
        XCTAssertEqual(model.draft.candidate.ruleGroups, config.ruleGroups)
        undo.redo()
        XCTAssertEqual(model.draft.candidate.modeB.localPort, changedPort)
        XCTAssertEqual(model.draft.candidate.ruleGroups.first?.rulesText, changedText)
    }

    private func valid(_ body: ValidateBody) -> ValidateResult {
        let json = """
        {"draft_id":"\(body.draftID)","content_hash":"test","valid":true,"current_revision":\(body.baseRevision),"stale_base":false}
        """
        return try! JSONDecoder().decode(ValidateResult.self, from: Data(json.utf8))
    }
}
