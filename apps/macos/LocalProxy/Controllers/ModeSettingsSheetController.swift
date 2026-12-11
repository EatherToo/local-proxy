import AppKit

/// Per-mode settings sheet: port, CORS, and (A) system proxy + certificate entry.
@MainActor
final class ModeSettingsSheetController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let mode: ProxyMode
    private let rules: RulesViewModel
    private let certificates: CertificateViewModel

    private let portField = NSTextField()
    private let cors = NSButton(checkboxWithTitle: L10n.text("mode.cors"), target: nil, action: nil)
    private let proxy = NSButton(checkboxWithTitle: L10n.text("mode.system_proxy"), target: nil, action: nil)
    private let trust = NSButton(title: "", target: nil, action: nil)
    private let doneButton = NSButton(title: L10n.text("cert.done"), target: nil, action: nil)
    private var suppress = false
    private var retainSelf: ModeSettingsSheetController?
    private var certificateSheet: CertificateSheetController?
    var onDismiss: (() -> Void)?
    var onOpenCertificate: (() -> Void)?

    init(mode: ProxyMode, rules: RulesViewModel, certificates: CertificateViewModel) {
        self.mode = mode
        self.rules = rules
        self.certificates = certificates
        let title = mode == .a ? L10n.text("mode.settings_a") : L10n.text("mode.settings_b")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: mode == .a ? 260 : 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.backgroundColor = LPTheme.bg
        super.init(window: window)
        window.delegate = self
        buildUI(in: window, title: title)
        rules.addChangeListener { [weak self] _ in self?.render() }
        render()
    }

    required init?(coder: NSCoder) { nil }

    private func buildUI(in window: NSWindow, title: String) {
        let root = NSView()
        root.appearance = NSAppearance(named: .aqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = LPTheme.bg.cgColor
        window.contentView = root

        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 16, weight: .bold)
        heading.textColor = LPTheme.text

        let isProxy = mode == .a
        let portLabel = NSTextField(labelWithString: isProxy ? L10n.text("mode.proxy_port") : L10n.text("mode.port"))
        portLabel.font = .systemFont(ofSize: 12, weight: .medium)
        portLabel.textColor = LPTheme.sub
        let host = NSTextField(labelWithString: "\(L10n.text("rules.host_loopback")) :")
        host.font = LPTheme.mono
        host.textColor = LPTheme.text
        portField.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        portField.alignment = .center
        portField.isBezeled = true
        portField.bezelStyle = .roundedBezel
        portField.delegate = self
        portField.identifier = .init(isProxy ? "ModeAProxyPort" : "ModeBListenPort")
        portField.setAccessibilityLabel(isProxy ? L10n.text("mode.proxy_port_a11y") : L10n.text("mode.local_port_a11y"))
        portField.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let portRow = NSStackView(views: [portLabel, host, portField])
        portRow.alignment = .centerY
        portRow.spacing = 6

        cors.font = .systemFont(ofSize: 13)
        cors.target = self
        cors.action = #selector(corsChanged)
        cors.toolTip = L10n.text("mode.cors_tooltip")

        var rows: [NSView] = [heading, portRow, cors]
        if mode == .a {
            proxy.font = .systemFont(ofSize: 13)
            proxy.target = self
            proxy.action = #selector(proxyChanged)
            proxy.toolTip = L10n.text("mode.system_proxy_tooltip")
            trust.bezelStyle = .rounded
            trust.image = NSImage(systemSymbolName: "shield", accessibilityDescription: nil)
            trust.imagePosition = .imageLeading
            trust.target = self
            trust.action = #selector(trustTapped)
            trust.toolTip = L10n.text("mode.trust_tooltip")
            rows.append(proxy)
            rows.append(trust)
        }

        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(done)
        doneButton.bezelColor = LPTheme.primary

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        root.addSubview(doneButton)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            doneButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            doneButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            doneButton.topAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: 16),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 88),
        ])
    }

    func present(over parent: NSWindow) {
        retainSelf = self
        parent.beginSheet(window!) { [weak self] _ in
            self?.retainSelf = nil
            self?.onDismiss?()
        }
    }

    private func render() {
        suppress = true
        defer { suppress = false }
        let draft = rules.draft
        if mode == .a {
            let text = rules.proxyPortText
            if portField.currentEditor() == nil, portField.stringValue != text {
                portField.stringValue = text
            }
            cors.state = draft.candidate.modeA.injectCORS ? .on : .off
            proxy.state = draft.candidate.modeA.systemProxyEnabled ? .on : .off
            let title = L10n.format("mode.cert_button", PhaseText.certificate(certificates.state))
            if trust.title != title { trust.title = title }
        } else {
            let text = rules.portText
            if portField.currentEditor() == nil, portField.stringValue != text {
                portField.stringValue = text
            }
            cors.state = draft.candidate.modeB.injectCORS ? .on : .off
        }
    }

    @discardableResult
    func focusPort() -> Bool {
        portField.scrollToVisible(portField.bounds)
        guard window?.makeFirstResponder(portField) == true else { return false }
        portField.currentEditor()?.selectAll(nil)
        return true
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !suppress else { return }
        if mode == .a {
            rules.stageProxyPort(portField.stringValue)
        } else {
            rules.stagePort(portField.stringValue)
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !suppress else { return }
        commitPort()
    }

    private func commitPort() {
        if mode == .a {
            rules.editProxyPort(portField.stringValue, undoManager: window?.undoManager)
        } else {
            rules.editPort(portField.stringValue, undoManager: window?.undoManager)
        }
    }

    @objc private func corsChanged() {
        guard !suppress else { return }
        rules.setCORS(mode: mode, enabled: cors.state == .on)
    }

    @objc private func proxyChanged() {
        guard !suppress else { return }
        rules.setSystemProxy(proxy.state == .on)
    }

    @objc private func trustTapped() {
        onOpenCertificate?()
    }

    @objc private func done() {
        commitPort()
        guard let sheet = window, let parent = sheet.sheetParent else {
            window?.close()
            return
        }
        parent.endSheet(sheet)
    }

    func windowWillClose(_ notification: Notification) {
        retainSelf = nil
        onDismiss?()
    }
}
