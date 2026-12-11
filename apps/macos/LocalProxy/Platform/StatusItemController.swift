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
            if #available(macOS 11.0, *) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                button.image = NSImage(systemSymbolName: "network", accessibilityDescription: "LocalProxy")?
                    .withSymbolConfiguration(cfg)
            } else {
                button.title = "LP"
            }
            button.toolTip = "LocalProxy"
        }

        let menu = NSMenu()
        let open = NSMenuItem(title: "显示窗口", action: #selector(openWindow), keyEquivalent: "o")
        open.keyEquivalentModifierMask = [.command, .shift]
        open.target = self
        menu.addItem(open)

        statusSummary.isEnabled = false
        menu.addItem(statusSummary)

        copyShell.title = "复制 Shell 命令"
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

        let quit = NSMenuItem(title: "退出 LocalProxy", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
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
        statusSummary.title = "内核 · \(short(phaseA == .error || phaseB == .error ? .error : phaseA == .running || phaseB == .running ? .running : phaseA))"
        modeA.title = "模式① 域名转发 · \(PhaseText.title(phaseA, systemProxy: proxy))"
        modeB.title = "模式② 本地服务转发 · \(PhaseText.title(phaseB))"

        if let shellPort {
            copyShell.title = "复制 Shell 命令"
            copyShell.isEnabled = true
            copyShell.toolTip = Self.shellExportCommand(port: shellPort)
        } else {
            copyShell.title = "复制 Shell 命令（代理端口未就绪）"
            copyShell.isEnabled = false
            copyShell.toolTip = "等待配置加载或模式 A 监听后再复制。"
        }

        switch proxy {
        case .on:
            systemProxy.title = "关闭系统代理"
            systemProxy.state = .on
        case .applying:
            systemProxy.title = "正在设置系统代理…"
            systemProxy.state = .mixed
        case .restoring:
            systemProxy.title = "正在恢复系统代理…"
            systemProxy.state = .mixed
        case .error:
            systemProxy.title = "系统代理出错 · 重试开启"
            systemProxy.state = .off
        default:
            systemProxy.title = "开启系统代理"
            systemProxy.state = .off
        }
        systemProxy.isEnabled = !systemProxyBusy && proxy != .applying && proxy != .restoring

        let fault = phaseA == .error || phaseA == .recoveryRequired || phaseB == .error || proxy == .error
        if #available(macOS 11.0, *) {
            let name = fault ? "exclamationmark.triangle.fill" : "network"
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            item?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "LocalProxy")?
                .withSymbolConfiguration(cfg)
        } else {
            item?.button?.title = fault ? "LP!" : "LP"
        }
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
        case .running: return "运行中"
        case .stopped: return "已停止"
        case .error, .recoveryRequired: return "异常"
        default: return "…"
        }
    }

    @objc private func openWindow() { onOpen?() }
    @objc private func quit() { onQuit?() }
    @objc private func toggleA() { onToggle?(.a) }
    @objc private func toggleB() { onToggle?(.b) }
    @objc private func copyShellCommand() { onCopyShell?() }
    @objc private func toggleSystemProxy() { onToggleSystemProxy?() }
}
