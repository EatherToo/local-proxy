import AppKit

public enum FlashProxyMain {
    @MainActor
    public static func start() {
        // Language packs must be ready before any UI / menu construction.
        _ = I18nCatalog.shared.bootstrap()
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
        coordinator.onMenuNeedsReload = { [weak self] in self?.installMainMenu() }
        Task { await coordinator.start() }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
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
            } ?? true
            NSApp.reply(toApplicationShouldTerminate: allow)
        }
        return .terminateLater
    }

    public func requestQuit() {
        coordinator.requestQuit()
    }

    func installMainMenu() {
        let main = NSMenu()
        let appName = L10n.text("app.title")

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.format("menu.about", appName), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let language = appMenu.addItem(withTitle: L10n.text("menu.language"), action: #selector(openLanguage), keyEquivalent: "")
        language.target = self
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: L10n.format("menu.quit_named", appName), action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        appMenuItem.submenu = appMenu
        main.addItem(appMenuItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L10n.text("menu.edit"))
        edit.addItem(withTitle: L10n.text("menu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L10n.text("menu.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.text("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.text("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.text("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.text("menu.select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.text("menu.window"))
        windowMenu.addItem(withTitle: L10n.text("menu.open_main"), action: #selector(openMain), keyEquivalent: "0")
        windowMenu.items.last?.target = self
        windowMenu.addItem(withTitle: L10n.text("menu.minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.text("menu.close_window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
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

    @objc private func openLanguage() {
        coordinator.openLanguage()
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
