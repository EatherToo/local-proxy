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
            var editors: [EmbeddedRuleEditor] = []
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
                editors = cards.map(\.editor)
            } else {
                window.appearance = NSAppearance(named: .darkAqua)
                var config = ConfigV2.firstRun()
                config.setSingleGroupRules(seed[0] + "\n" + seed[1])
                let shell = ShellViewController(
                    store: AppStore(), rules: RulesViewModel(config: config), modes: ModeViewModel(),
                    runtime: RuntimeViewModel(), logs: LogsViewModel(), certificates: CertificateViewModel()
                )
                window.contentViewController = shell
                window.setContentSize(NSSize(width: 1060, height: 760))
                shell.selectPage(.rules)
                window.layoutIfNeeded()
                editors = [shell.rulesPage.test_editor]
            }
            guard !editors.isEmpty else { failures.append("\(host): missing editors"); continue }
            window.center()
            window.orderFront(nil)
            func check(_ stage: String) {
                window.makeFirstResponder(nil)
                do {
                    failures += try capture(window, editors.map { $0.test_scrollView }, host, stage)
                } catch { failures.append("\(host)-\(stage): \(error)") }
            }
            check("seed")
            for editor in editors {
                let tv = editor.test_textView
                window.makeFirstResponder(tv)
                tv.selectAll(nil)
                tv.deleteBackward(nil)
            }
            check("empty")
            for (i, editor) in editors.enumerated() {
                let newText = i == 0 ? "输入后的中文甲\nhttps://typed-a.test" : "输入后的中文乙\nhttps://typed-b.test"
                if !editor.test_type(newText) || editor.test_textView.string != newText {
                    failures.append("\(host): input did not replace blank text")
                }
            }
            check("typed")
            if let editor = editors.first {
                let tv = editor.test_textView
                window.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: 1, length: 1))
                if host == "cards", let card = (window.contentView?.subviews.flatMap { descendants($0) }.compactMap { $0 as? ModeCardView }.first) {
                    card.updateRuntime(phase: .running, enabled: true, pending: false, proxyState: .on, certificate: .trusted)
                }
                if tv.selectedRange() != NSRange(location: 1, length: 1) || tv.string != "输入后的中文甲\nhttps://typed-a.test" {
                    failures.append("\(host): runtime update disturbed focused editor")
                }
                editor.setTextIfNeeded("明确加载的正文")
                if tv.string != "明确加载的正文" { failures.append("\(host): focused editor missed explicit load") }
            }
            for editor in editors {
                let long = (1...35).map { _ in String(repeating: "中文", count: 40) }.joined(separator: "\r\n")
                editor.setTextIfNeeded(long)
                editor.test_textView.scrollRangeToVisible(NSRange(location: 0, length: 1))
            }
            check("wrap")
            for editor in editors {
                let tv = editor.test_textView
                tv.scrollRangeToVisible(NSRange(location: (tv.string as NSString).length - 1, length: 1))
            }
            check("scroll")
            if host == "shell", ProcessInfo.processInfo.environment["EDITOR_SMOKE_OUTPUT"] != nil,
               let shell = window.contentViewController as? ShellViewController {
                var sample = ConfigV2.firstRun()
                sample.setSingleGroupRules(
                    "# 将开发域名转发到本地 API\nhttps://api.test   https://backend.test\n" +
                    "# 按路径区分两个本地服务\nhttps://api.test   localhost:10087/api\nhttps://web.test   localhost:10087/web"
                )
                shell.rulesPage.rules.acceptRemote(sample)
                shell.rulesPage.rules.editPort("18087")
                for page in [PageID.rules, .runtime, .logs] {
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

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
