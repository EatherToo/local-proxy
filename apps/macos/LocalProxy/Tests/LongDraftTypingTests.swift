import AppKit
import XCTest
@testable import LocalProxyKit

@MainActor
final class LongDraftTypingTests: XCTestCase {
    func testTypingAtEndOfFiveThousandLinesDoesNotTouchOtherEditor() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        var config = ConfigV2.firstRun()
        config.modeA.rulesText = (0..<5000).map { "https://backend.test https://r\($0).test" }.joined(separator: "\n")
        config.modeB.rulesText = (0..<5000).map { "https://backend.test 127.0.0.1:10087/r\($0)" }.joined(separator: "\n")
        let vm = RulesViewModel(config: config)
        let shell = ShellViewController(store: AppStore(), rules: vm, modes: ModeViewModel(),
                                       runtime: RuntimeViewModel(), logs: LogsViewModel(),
                                       certificates: CertificateViewModel())
        window.contentViewController = shell
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        // Force both mode pages so idle editors stay alive while the other is typed.
        _ = shell.modeAPage.view
        _ = shell.modeBPage.view
        func card(on page: RulesViewController) throws -> ModeCardView {
            func cards(_ view: NSView) -> [ModeCardView] {
                if let card = view as? ModeCardView { return [card] }
                return view.subviews.flatMap(cards)
            }
            return try XCTUnwrap(cards(page.view).first)
        }
        for mode in [ProxyMode.a, .b] {
            shell.selectPage(mode == .a ? .modeA : .modeB)
            window.layoutIfNeeded()
            let activePage = mode == .a ? shell.modeAPage : shell.modeBPage
            let otherPage = mode == .a ? shell.modeBPage : shell.modeAPage
            let tv = try card(on: activePage).editor.test_textView
            let other = try card(on: otherPage).editor.test_textView
            let idle = expectation(forNotification: NSTextStorage.didProcessEditingNotification,
                                   object: try XCTUnwrap(other.textStorage))
            idle.isInverted = true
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
            let stored = mode == .a ? vm.draft.candidate.modeA.rulesText : vm.draft.candidate.modeB.rulesText
            XCTAssertTrue(stored.hasSuffix(String(repeating: "x", count: 24)))
            wait(for: [idle], timeout: 0.02)
            print(String(format: "5000-line mode %@: median key dispatch+display %.2f ms, max %.2f ms",
                         mode.rawValue, durations.sorted()[12], durations.max()!))
        }
    }
}
