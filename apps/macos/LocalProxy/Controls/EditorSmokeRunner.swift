import AppKit

/// Hosts real rule cards with in-memory fixtures; never discovers or starts a kernel.
public enum EditorSmokeRunner {
    @MainActor
    public static func run(
        capture: (NSWindow, [NSScrollView], String, String) throws -> [String]
    ) -> Int32 {
        _ = NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        var failures: [String] = []
        for host in ["cards", "shell"] {
            let seed = ["域名转发规则正文\nhttps://api.test  https://one.test",
                        "本地服务规则正文\nhttps://two.test  127.0.0.1:10087/api"]
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 760),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            // Both a plain host and the actual layer-backed production page.
            if host == "cards" {
                let cards = [ModeCardView(mode: .a), ModeCardView(mode: .b)]
                let stack = NSStackView(views: cards)
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 16
                window.contentView?.addSubview(stack)
                stack.translatesAutoresizingMaskIntoConstraints = false
                for (i, card) in cards.enumerated() {
                    card.widthAnchor.constraint(equalToConstant: 850).isActive = true
                    card.editor.setTextIfNeeded(seed[i])
                }
                stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 16).isActive = true
                stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 16).isActive = true
            } else {
                window.appearance = NSAppearance(named: .darkAqua)
                var config = ConfigV2.firstRun()
                config.modeA.rulesText = seed[0]
                config.modeB.rulesText = seed[1]
                window.contentViewController = ShellViewController(
                    store: AppStore(), rules: RulesViewModel(config: config), modes: ModeViewModel(),
                    runtime: RuntimeViewModel(), logs: LogsViewModel(), certificates: CertificateViewModel()
                )
                window.setContentSize(NSSize(width: 1060, height: 760))
            }
            func cards(in view: NSView) -> [ModeCardView] {
                if let card = view as? ModeCardView { return [card] }
                return view.subviews.flatMap { cards(in: $0) }
            }
            let pair = cards(in: window.contentView!).sorted { $0.mode == .a && $1.mode == .b }
            guard pair.count == 2 else { failures.append("\(host): missing cards"); continue }
            window.center()
            window.orderFront(nil)
            func check(_ stage: String) {
                // Remove the insertion point/selection from the measurement.
                window.makeFirstResponder(nil)
                do {
                    failures += try capture(window, pair.map { $0.editor.test_scrollView }, host, stage)
                } catch { failures.append("\(host)-\(stage): \(error)") }
            }
            check("seed")
            for card in pair {
                let tv = card.editor.test_textView
                window.makeFirstResponder(tv)
                tv.selectAll(nil)
                tv.deleteBackward(nil)
            }
            check("empty")
            for (i, card) in pair.enumerated() {
                let newText = i == 0 ? "输入后的中文甲\nhttps://typed-a.test" : "输入后的中文乙\nhttps://typed-b.test"
                if !card.editor.test_type(newText) || card.editor.test_textView.string != newText {
                    failures.append("\(host): input did not replace blank text")
                }
            }
            check("typed")
            // An explicit config load is not an SSE refresh: a focused,
            // unmodified editor must not keep the placeholder over the loaded text.
            if let card = pair.first {
                let tv = card.editor.test_textView
                window.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: 1, length: 1))
                card.updateRuntime(phase: .running, enabled: true, pending: false, proxyState: .on, certificate: .trusted)
                if tv.selectedRange() != NSRange(location: 1, length: 1) || tv.string != "输入后的中文甲\nhttps://typed-a.test" {
                    failures.append("\(host): runtime update disturbed focused editor")
                }
                card.editor.setTextIfNeeded("明确加载的正文")
                if tv.string != "明确加载的正文" { failures.append("\(host): focused editor missed explicit load") }
            }
            // A wrapped logical line gets a number on its first visual row
            // only. Scrolling must keep the gutter aligned with the document.
            for card in pair {
                let long = (1...35).map { _ in String(repeating: "中文", count: 40) }.joined(separator: "\r\n")
                card.editor.setTextIfNeeded(long)
                card.editor.test_textView.scrollRangeToVisible(NSRange(location: 0, length: 1))
            }
            check("wrap")
            for card in pair {
                let tv = card.editor.test_textView
                tv.scrollRangeToVisible(NSRange(location: (tv.string as NSString).length - 1, length: 1))
            }
            check("scroll")
            if host == "shell", ProcessInfo.processInfo.environment["EDITOR_SMOKE_OUTPUT"] != nil,
               let shell = window.contentViewController as? ShellViewController {
                var sample = ConfigV2.firstRun()
                sample.modeA.rulesText = "# 将开发域名转发到本地 API\nhttp://127.0.0.1:3000   https://api.test"
                sample.modeB.rulesText = "# 按路径区分两个本地服务\nhttp://127.0.0.1:3000   localhost:10087/api\nhttp://127.0.0.1:5173   localhost:10087/web"
                shell.modeAPage.rules.acceptRemote(sample)
                shell.modeAPage.rules.editPort("18087")
                for page in [PageID.modeA, .modeB, .runtime, .logs] {
                    shell.selectPage(page)
                    do { failures += try capture(window, [], host, "page-\(page.rawValue)") }
                    catch { failures.append("\(host)-\(page.rawValue): \(error)") }
                }
            }
        }
        if failures.isEmpty {
            print("EditorSmoke PASS")
            return 0
        }
        fputs("EditorSmoke FAIL:\n", stderr)
        for f in failures {
            fputs("  - \(f)\n", stderr)
        }
        return 1
    }
}
