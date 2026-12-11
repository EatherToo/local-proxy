import AppKit
import XCTest
@testable import LocalProxyKit

@MainActor
final class LongDraftTypingTests: XCTestCase {
    func testTypingAtEndOfFiveThousandLinesKeepsDraft() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        var config = ConfigV2.firstRun()
        let lines = (0..<5000).map { "https://backend.test https://r\($0).test" }.joined(separator: "\n")
        config.setSingleGroupRules(lines)
        let vm = RulesViewModel(config: config)
        let shell = ShellViewController(store: AppStore(), rules: vm, modes: ModeViewModel(),
                                       runtime: RuntimeViewModel(), logs: LogsViewModel(),
                                       certificates: CertificateViewModel())
        window.contentViewController = shell
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        shell.selectPage(.rules)
        window.layoutIfNeeded()
        let tv = shell.rulesPage.test_editor.test_textView
        XCTAssertTrue(window.makeFirstResponder(tv))
        let end = NSRange(location: (tv.string as NSString).length, length: 0)
        tv.setSelectedRange(end)
        tv.scrollRangeToVisible(end)
        window.displayIfNeeded()
        var durations: [Double] = []
        for _ in 0..<24 {
            let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber,
                                                     context: nil, characters: "x", charactersIgnoringModifiers: "x",
                                                     isARepeat: false, keyCode: 7))
            let start = ProcessInfo.processInfo.systemUptime
            window.sendEvent(key)
            window.displayIfNeeded()
            durations.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        XCTAssertTrue(vm.selectedGroup?.rulesText.hasSuffix(String(repeating: "x", count: 24)) == true)
        print(String(format: "5000-line rules editor: median key dispatch+display %.2f ms, max %.2f ms",
                     durations.sorted()[12], durations.max()!))
    }
}
