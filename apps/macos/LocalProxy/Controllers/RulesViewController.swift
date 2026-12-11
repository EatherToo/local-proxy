import AppKit

@MainActor
final class RulesViewController: NSViewController {
    let mode: ProxyMode
    let rules: RulesViewModel
    private let modes: ModeViewModel
    private let certificates: CertificateViewModel
    private let card: ModeCardView
    private let applyButton = NSButton(title: "应用", target: nil, action: nil)
    private let reloadButton = NSButton(title: "处理冲突…", target: nil, action: nil)
    private let applyStatus = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let statusIcon = NSImageView()
    private var lastSymbol = ""
    /// Must retain the sheet controller — beginSheet does not keep the NSWindowController alive.
    private var certificateSheet: CertificateSheetController?

    init(mode: ProxyMode, rules: RulesViewModel, modes: ModeViewModel, certificates: CertificateViewModel) {
        self.mode = mode
        self.rules = rules
        self.modes = modes
        self.certificates = certificates
        card = ModeCardView(mode: mode)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        // The card palette is light; use matching native button and field labels.
        root.appearance = NSAppearance(named: .aqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = LPTheme.bg.cgColor
        root.identifier = NSUserInterfaceItemIdentifier(mode == .a ? "ModeAPage" : "ModeBPage")
        view = root

        card.onText = { [weak self] text, composing in
            guard let self else { return }
            self.rules.edit(mode: self.mode, text: text, composing: composing)
        }
        card.onIntentChange = { [weak self] value in
            guard let self else { return }
            self.toggle(self.mode, value)
        }
        card.onCORS = { [weak self] value in
            guard let self else { return }
            self.rules.setCORS(mode: self.mode, enabled: value)
        }
        if mode == .a {
            card.onSystemProxy = { [weak self] value in self?.rules.setSystemProxy(value) }
            card.onProxyPort = { [weak self] text in
                guard let self else { return }
                self.rules.editProxyPort(text, undoManager: self.view.window?.undoManager)
            }
            card.onProxyPortInput = { [weak self] text in self?.rules.stageProxyPort(text) }
            card.onTrustTap = { [weak self] in self?.showCertificate() }
        } else {
            card.onPort = { [weak self] text in
                guard let self else { return }
                self.rules.editPort(text, undoManager: self.view.window?.undoManager)
            }
            card.onPortInput = { [weak self] text in self?.rules.stagePort(text) }
        }

        let heading = mode == .a
            ? WorkspaceHeading("域名转发", subtitle: "按域名将 HTTP/HTTPS 请求转发到后端；可改代理端口并接管系统代理。")
            : WorkspaceHeading("本地服务", subtitle: "在本机端口按路径前缀转发到后端；可改监听端口。")
        let document = TopAlignedStack(views: [heading, card])
        document.orientation = .vertical
        document.alignment = .leading
        document.spacing = 14
        document.edgeInsets = .init(top: 18, left: 22, bottom: 16, right: 22)
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = .init(mode == .a ? "ModeACardsScroll" : "ModeBCardsScroll")
        scroll.contentView = TopAlignedClip()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false

        applyButton.target = self
        applyButton.action = #selector(applyRules)
        applyButton.identifier = NSUserInterfaceItemIdentifier("ApplyRules")
        applyButton.bezelStyle = .rounded
        applyButton.controlSize = .large
        applyButton.bezelColor = LPTheme.primary
        applyButton.keyEquivalent = "\r"
        applyButton.keyEquivalentModifierMask = [.command]
        applyButton.toolTip = "校验并应用草稿（⌘↩）"
        reloadButton.target = self
        reloadButton.action = #selector(reloadRules)
        reloadButton.bezelStyle = .rounded
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.isHidden = true
        statusIcon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        applyStatus.font = .systemFont(ofSize: 12, weight: .medium)
        applyStatus.textColor = LPTheme.sub
        applyStatus.lineBreakMode = .byTruncatingTail
        applyStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [progress, statusIcon, applyStatus, spacer, reloadButton, applyButton])
        actions.alignment = .centerY
        actions.spacing = 9
        actions.edgeInsets = .init(top: 8, left: 22, bottom: 8, right: 22)
        actions.wantsLayer = true
        actions.layer?.backgroundColor = LPTheme.card.cgColor
        actions.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        root.addSubview(actions)
        root.addSubview(divider)
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: actions.topAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
            card.editor.heightAnchor.constraint(greaterThanOrEqualToConstant: 280),
            card.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -44),
            actions.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            actions.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            actions.heightAnchor.constraint(equalToConstant: 54),
            applyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 92),
            divider.topAnchor.constraint(equalTo: actions.topAnchor),
            divider.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
        ])

        rules.addChangeListener { [weak self] _ in self?.renderApplyStatus() }
        rules.addContentListener { [weak self] in self?.loadDraftIntoCard() }
        rules.addPortInUseListener { [weak self] in
            guard let self else { return }
            let proxyDirty = self.rules.draft.candidate.modeA.proxyPort != self.rules.appliedConfig.modeA.proxyPort
            let localDirty = self.rules.draft.candidate.modeB.localPort != self.rules.appliedConfig.modeB.localPort
            if self.mode == .a, proxyDirty { _ = self.card.focusPort() }
            if self.mode == .b, localDirty { _ = self.card.focusPort() }
        }
        _ = modes.observe { [weak self] in self?.renderRuntime() }
        loadDraftIntoCard()
        renderApplyStatus()
    }

    private var lastDiagnostics = [DiagnosticDTO]()
    private var lastPreview = [RulePreview]()

    private func renderApplyStatus() {
        var text = rules.isApplying ? "正在应用…" : (!rules.message.isEmpty ? rules.message : (rules.draft.dirty ? "有未应用的更改" : "无待应用的更改"))
        if !rules.isApplying && rules.message.isEmpty && rules.draft.dirty && rules.draft.portAffectedLines > 0 {
            text += " · 已更新 \(rules.draft.portAffectedLines) 行入口端口"
        }
        if applyStatus.stringValue != text { applyStatus.stringValue = text; applyStatus.toolTip = text }
        let problem = rules.needsReload || (rules.draft.dirty && !rules.message.isEmpty)
        let symbol = problem ? "exclamationmark.triangle" : (rules.draft.dirty ? "pencil.circle" : "checkmark.circle")
        if lastSymbol != symbol {
            lastSymbol = symbol
            statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            statusIcon.contentTintColor = problem ? LPTheme.amber : (rules.draft.dirty ? LPTheme.primary : LPTheme.sub)
        }
        if statusIcon.isHidden != rules.isApplying {
            statusIcon.isHidden = rules.isApplying
            progress.isHidden = !rules.isApplying
            if rules.isApplying { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        }
        if applyButton.isEnabled != rules.canApply { applyButton.isEnabled = rules.canApply }
        if reloadButton.isHidden == rules.needsReload { reloadButton.isHidden = !rules.needsReload }
        let diagnostics = rules.draft.diagnostics
        let preview = rules.draft.preview
        if lastDiagnostics != diagnostics || lastPreview != preview {
            lastDiagnostics = diagnostics
            lastPreview = preview
            let filteredDiag = diagnostics.filter {
                mode == .a ? ($0.mode == "a" || $0.mode == nil) : $0.mode == "b"
            }
            let filteredPreview = preview.filter {
                mode == .a ? $0.mode == "a" : $0.mode == "b"
            }
            card.editor.setDiagnostics(filteredDiag, preview: filteredPreview)
        }
    }

    func renderRuntime() {
        card.updateRuntime(phase: modes.phase(for: mode), enabled: modes.intent(for: mode),
                           pending: modes.isPending(mode), proxyState: mode == .a ? modes.systemProxyA : .off,
                           certificate: certificates.state, fault: modes.faultText(for: mode))
    }

    private func loadDraftIntoCard() {
        let draft = rules.draft
        if mode == .a {
            card.render(
                phase: modes.phase(for: .a),
                enabled: modes.intent(for: .a),
                pending: modes.isPending(.a),
                proxyState: modes.systemProxyA,
                listen: modes.listenA,
                portValue: draft.candidate.modeA.proxyPort,
                portText: rules.proxyPortText,
                corsOn: draft.candidate.modeA.injectCORS,
                proxyPref: draft.candidate.modeA.systemProxyEnabled,
                certificate: certificates.state,
                rulesText: draft.candidate.modeA.rulesText,
                diagnostics: draft.diagnostics.filter { $0.mode == "a" || $0.mode == nil },
                preview: draft.preview.filter { $0.mode == "a" },
                fault: modes.faultText(for: .a)
            )
        } else {
            card.render(
                phase: modes.phase(for: .b),
                enabled: modes.intent(for: .b),
                pending: modes.isPending(.b),
                proxyState: .off,
                listen: modes.listenB,
                portValue: draft.candidate.modeB.localPort,
                portText: rules.portText,
                corsOn: draft.candidate.modeB.injectCORS,
                proxyPref: false,
                certificate: certificates.state,
                rulesText: draft.candidate.modeB.rulesText,
                diagnostics: draft.diagnostics.filter { $0.mode == "b" },
                preview: draft.preview.filter { $0.mode == "b" },
                fault: modes.faultText(for: .b)
            )
        }
    }

    @objc private func applyRules() {
        // Resign editors so port fields commit; do not abort Apply if resign fails (IME).
        _ = view.window?.makeFirstResponder(nil)
        Task { await rules.applyNow() }
    }

    @objc private func reloadRules() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "已保存的配置有变化"
        alert.informativeText = "可以保留你改过的字段，或加载已保存版本并放弃草稿。保留后仍需点击「应用」才会提交。"
        alert.addButton(withTitle: "保留草稿")
        alert.addButton(withTitle: "放弃草稿并加载")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            Task { await self.rules.reloadAfterConflict(keepingEdits: response == .alertFirstButtonReturn) }
        }
    }

    private func toggle(_ mode: ProxyMode, _ value: Bool) {
        if modes.isPending(mode) {
            renderRuntime()
            return
        }
        Task {
            await modes.submit?(mode, value)
            renderRuntime()
        }
    }

    private func showCertificate() {
        guard certificateSheet == nil, let parent = view.window else { return }
        let sheet = CertificateSheetController(model: certificates)
        sheet.onDismiss = { [weak self] in
            self?.certificateSheet = nil
        }
        certificateSheet = sheet
        sheet.present(over: parent)
    }
}

private final class TopAlignedStack: NSStackView {
    override var isFlipped: Bool { true }
}

private final class TopAlignedClip: NSClipView {
    override var isFlipped: Bool { true }
}
