import AppKit

/// Menu bar (system tray) controller: show window / shell export / system proxy / modes / quit.
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private var onOpen: (() -> Void)?
    private var onQuit: (() -> Void)?
    private var onToggle: ((ProxyMode) -> Void)?
    private var onCopyShell: (() -> Void)?
    private var onToggleSystemProxy: (() -> Void)?
    private let modeA = NSMenuItem()
    private let modeB = NSMenuItem()
    private let statusSummary = NSMenuItem()
    private let copyShell = NSMenuItem()
    private let systemProxy = NSMenuItem()
    private let openItem = NSMenuItem()
    private let quitItem = NSMenuItem()

    var test_menu: NSMenu? { item?.menu }

    func install(
        onOpen: @escaping () -> Void,
        onCopyShell: @escaping () -> Void,
        onToggleSystemProxy: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        onToggle: @escaping (ProxyMode) -> Void
    ) {
        self.onOpen = onOpen
        self.onCopyShell = onCopyShell
        self.onToggleSystemProxy = onToggleSystemProxy
        self.onQuit = onQuit
        self.onToggle = onToggle
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = TrayIconImage.normal()
            button.imagePosition = .imageOnly
            button.toolTip = L10n.text("app.title")
        }

        let menu = NSMenu()
        openItem.title = L10n.text("tray.show_window")
        openItem.action = #selector(openWindow)
        openItem.keyEquivalent = "o"
        openItem.keyEquivalentModifierMask = [.command, .shift]
        openItem.target = self
        menu.addItem(openItem)

        statusSummary.isEnabled = false
        menu.addItem(statusSummary)

        copyShell.target = self
        copyShell.action = #selector(copyShellCommand)
        menu.addItem(copyShell)

        systemProxy.target = self
        systemProxy.action = #selector(toggleSystemProxy)
        menu.addItem(systemProxy)
        menu.addItem(.separator())

        modeA.target = self
        modeA.action = #selector(toggleA)
        modeB.target = self
        modeB.action = #selector(toggleB)
        menu.addItem(modeA)
        menu.addItem(modeB)
        menu.addItem(.separator())

        quitItem.title = L10n.format("menu.quit_named", L10n.text("app.title"))
        quitItem.action = #selector(quit)
        quitItem.keyEquivalent = "q"
        quitItem.target = self
        menu.addItem(quitItem)
        item.menu = menu
        self.item = item
        update(phaseA: .unknown, phaseB: .unknown, proxy: .unknown, shellPort: nil, systemProxyBusy: false)
    }

    func update(
        phaseA: RuntimePhase,
        phaseB: RuntimePhase,
        proxy: SystemProxyState,
        shellPort: UInt16?,
        systemProxyBusy: Bool
    ) {
        openItem.title = L10n.text("tray.show_window")
        quitItem.title = L10n.format("menu.quit_named", L10n.text("app.title"))
        item?.button?.toolTip = L10n.text("app.title")

        statusSummary.title = L10n.format("tray.kernel_summary", short(phaseA == .error || phaseB == .error ? .error : phaseA == .running || phaseB == .running ? .running : phaseA))
        modeA.title = L10n.format("tray.mode_a", PhaseText.title(phaseA, systemProxy: proxy))
        modeB.title = L10n.format("tray.mode_b", PhaseText.title(phaseB))

        if let shellPort {
            copyShell.title = L10n.text("tray.copy_shell")
            copyShell.isEnabled = true
            copyShell.toolTip = Self.shellExportCommand(port: shellPort)
        } else {
            copyShell.title = L10n.text("tray.copy_shell_disabled")
            copyShell.isEnabled = false
            copyShell.toolTip = L10n.text("tray.copy_shell_hint")
        }

        switch proxy {
        case .on:
            systemProxy.title = L10n.text("tray.proxy_on")
            systemProxy.state = .on
        case .applying:
            systemProxy.title = L10n.text("tray.proxy_applying")
            systemProxy.state = .mixed
        case .restoring:
            systemProxy.title = L10n.text("tray.proxy_restoring")
            systemProxy.state = .mixed
        case .error:
            systemProxy.title = L10n.text("tray.proxy_error")
            systemProxy.state = .off
        default:
            systemProxy.title = L10n.text("tray.proxy_off")
            systemProxy.state = .off
        }
        systemProxy.isEnabled = !systemProxyBusy && proxy != .applying && proxy != .restoring

        let fault = phaseA == .error || phaseA == .recoveryRequired || phaseB == .error || proxy == .error
        item?.button?.image = fault ? TrayIconImage.fault() : TrayIconImage.normal()
    }

    static func shellExportCommand(port: UInt16) -> String {
        let endpoint = "http://127.0.0.1:\(port)"
        return "export http_proxy=\(endpoint) https_proxy=\(endpoint) ALL_PROXY=\(endpoint)"
    }

    static func resolveShellPort(listenAddress: String?, appliedProxyPort: UInt16?) -> UInt16? {
        if let listenAddress, let port = port(fromListenAddress: listenAddress) {
            return port
        }
        return appliedProxyPort
    }

    private static func port(fromListenAddress address: String) -> UInt16? {
        guard let colon = address.lastIndex(of: ":") else { return nil }
        let text = String(address[address.index(after: colon)...])
        guard let value = UInt16(text), value > 0 else { return nil }
        return value
    }

    private func short(_ phase: RuntimePhase) -> String {
        switch phase {
        case .running: return L10n.text("tray.short.running")
        case .stopped: return L10n.text("tray.short.stopped")
        case .error, .recoveryRequired: return L10n.text("tray.short.error")
        default: return L10n.text("tray.short.pending")
        }
    }

    @objc private func openWindow() { onOpen?() }
    @objc private func quit() { onQuit?() }
    @objc private func toggleA() { onToggle?(.a) }
    @objc private func toggleB() { onToggle?(.b) }
    @objc private func copyShellCommand() { onCopyShell?() }
    @objc private func toggleSystemProxy() { onToggleSystemProxy?() }
}
