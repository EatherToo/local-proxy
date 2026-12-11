import AppKit

public enum LocalProxyMain {
    @MainActor
    public static func start() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        retained = delegate
        app.delegate = delegate
        delegate.installMainMenu()
        app.run()
    }

    private static var retained: AppDelegate?
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let coordinator = AppCoordinator()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await coordinator.start() }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Stay in menu bar after closing the window.
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator.showMainWindow()
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            let allow = await withTimeout(seconds: 8) {
                await self.coordinator.shutdown()
            } ?? true // timed out waiting for kernel — still leave the UI
            NSApp.reply(toApplicationShouldTerminate: allow)
        }
        return .terminateLater
    }

    public func requestQuit() {
        coordinator.requestQuit()
    }

    func installMainMenu() {
        let main = NSMenu()
        let appName = "Flash Proxy"

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "退出 \(appName)", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        appMenuItem.submenu = appMenu
        main.addItem(appMenuItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "打开主窗口", action: #selector(openMain), keyEquivalent: "0")
        windowMenu.items.last?.target = self
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    @objc private func quitFromMenu() {
        requestQuit()
    }

    @objc private func openMain() {
        coordinator.showMainWindow()
    }
}

@MainActor
private func withTimeout<T: Sendable>(seconds: Double, body: @escaping @MainActor () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { @MainActor in
            await body()
        }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first ?? nil
    }
}
