import AppKit

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let shell: ShellViewController

    init(
        store: AppStore,
        rules: RulesViewModel,
        modes: ModeViewModel,
        runtime: RuntimeViewModel,
        logs: LogsViewModel,
        certificates: CertificateViewModel
    ) {
        shell = ShellViewController(
            store: store,
            rules: rules,
            modes: modes,
            runtime: runtime,
            logs: logs,
            certificates: certificates
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 720),
            // No fullSizeContentView — content must start below the titlebar so the
            // sidebar nav is not covered by traffic lights / title.
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("app.title")
        window.titlebarAppearsTransparent = false
        window.backgroundColor = LPTheme.bg
        // The editors keep their own viewports; only the cards scroll at compact heights.
        window.contentMinSize = NSSize(width: 840, height: 540)
        window.contentViewController = shell
        window.setFrameAutosaveName("LocalProxyMain")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func render() {
        shell.render()
    }

    func show(page: PageID? = nil) {
        // Reopen / Dock click must not tear down the current page hierarchy.
        // Rebuilding views on every reopen races with in-place binary replacement
        // and also loses editor focus/draft chrome.
        if let page {
            shell.selectPage(page)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Close button hides to menu bar; does not quit.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
