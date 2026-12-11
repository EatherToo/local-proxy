import AppKit

/// A compact configuration panel. Only explicit draft loads touch editable content.
final class ModeCardView: LPCardView, NSTextFieldDelegate {
    let mode: ProxyMode
    var onIntentChange: ((Bool) -> Void)?
    var onCORS: ((Bool) -> Void)?
    var onSystemProxy: ((Bool) -> Void)?
    var onTrustTap: (() -> Void)?
    var onPort: ((String) -> Void)?
    var onPortInput: ((String) -> Void)?
    var onProxyPort: ((String) -> Void)?
    var onProxyPortInput: ((String) -> Void)?
    var onText: ((String, Bool) -> Void)?

    private let statusTag = StatusTagView()
    private let faultLabel = NSTextField(wrappingLabelWithString: "")
    private let toggle = NSSwitch()
    private let portField = NSTextField()
    let editor = EmbeddedRuleEditor()
    private let cors = NSButton(checkboxWithTitle: L10n.text("mode.cors"), target: nil, action: nil)
    private let proxy = NSButton(checkboxWithTitle: L10n.text("mode.system_proxy"), target: nil, action: nil)
    private let trust = NSButton(title: "", target: nil, action: nil)
    private var suppress = false
    private let showsEditor: Bool

    init(mode: ProxyMode, showsEditor: Bool = true) {
        self.mode = mode
        self.showsEditor = showsEditor
        super.init(frame: .zero)
        let title = mode == .a ? L10n.text("mode.a.title") : L10n.text("mode.b.title")
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = LPTheme.cardTitle
        titleLabel.textColor = LPTheme.text
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: mode == .a ? "globe" : "server.rack", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        icon.imageScaling = .scaleNone
        let accent: NSColor = mode == .a ? .systemBlue : .systemTeal
        icon.contentTintColor = accent
        icon.wantsLayer = true
        icon.layer?.backgroundColor = accent.withAlphaComponent(0.12).cgColor
        icon.layer?.cornerRadius = 9
        icon.layer?.cornerCurve = .continuous
        icon.setAccessibilityElement(false)
        statusTag.setAccessibilityElement(true)
        statusTag.setAccessibilityRole(.staticText)
        statusTag.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.status_a11y") : L10n.text("mode.b.status_a11y"))
        statusTag.setAccessibilityValue(L10n.text("phase.tag.stopped"))
        toggle.target = self
        toggle.action = #selector(intentChanged)
        toggle.identifier = .init("Mode\(mode.rawValue.uppercased())Switch")
        toggle.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.switch_a11y") : L10n.text("mode.b.switch_a11y"))
        toggle.toolTip = L10n.format("mode.switch_tooltip", title)
        toggle.setAccessibilityHelp(toggle.toolTip)

        if showsEditor {
            editor.setRuleAccessibilityLabel(L10n.text("rules.editor_a11y"))
            editor.onText = { [weak self] text, composing in
                self?.onText?(text, composing)
            }
        }

        let header = NSStackView(views: [icon, titleLabel, statusTag, Self.spacer(), toggle])
        header.alignment = .centerY
        header.spacing = 9
        faultLabel.font = .systemFont(ofSize: 12, weight: .medium)
        faultLabel.textColor = LPTheme.red
        faultLabel.isHidden = true
        faultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        faultLabel.setAccessibilityElement(true)
        faultLabel.setAccessibilityRole(.staticText)
        faultLabel.setAccessibilityLabel(L10n.text("mode.fault_a11y"))

        cors.font = .systemFont(ofSize: 12)
        cors.target = self
        cors.action = #selector(corsChanged)
        cors.setAccessibilityLabel(L10n.text("mode.cors"))
        cors.toolTip = L10n.text("mode.cors_tooltip")
        cors.setAccessibilityHelp(cors.toolTip)
        let optionsRow = NSStackView()
        optionsRow.alignment = .centerY
        optionsRow.spacing = 12
        optionsRow.addArrangedSubview(makeEndpoint())
        if mode == .a {
            proxy.font = cors.font
            proxy.target = self
            proxy.action = #selector(proxyChanged)
            proxy.toolTip = L10n.text("mode.system_proxy_tooltip")
            proxy.setAccessibilityHelp(proxy.toolTip)
            trust.bezelStyle = .roundRect
            trust.controlSize = .small
            trust.image = NSImage(systemSymbolName: "shield", accessibilityDescription: nil)
            trust.imagePosition = .imageLeading
            trust.title = L10n.format("mode.cert_button", PhaseText.certificate(.unknown))
            trust.toolTip = L10n.text("mode.trust_tooltip")
            trust.setAccessibilityHelp(trust.toolTip)
            trust.target = self
            trust.action = #selector(trustTapped)
            optionsRow.addArrangedSubview(proxy)
            optionsRow.addArrangedSubview(trust)
        }
        optionsRow.addArrangedSubview(Self.spacer())
        optionsRow.addArrangedSubview(cors)

        var rows: [NSView] = [header, faultLabel, optionsRow]
        if showsEditor { rows.append(editor) }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        var constraints: [NSLayoutConstraint] = [
            icon.widthAnchor.constraint(equalToConstant: 32),
            icon.heightAnchor.constraint(equalToConstant: 32),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            optionsRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ]
        if showsEditor {
            constraints.append(editor.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32))
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { nil }

    private static func spacer() -> NSView {
        let space = NSView()
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return space
    }

    private func makeEndpoint() -> NSView {
        let isProxy = mode == .a
        let label = NSTextField(labelWithString: isProxy ? L10n.text("mode.proxy_port") : L10n.text("mode.port"))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = LPTheme.sub
        let host = NSTextField(labelWithString: "\(L10n.text("rules.host_loopback")) :")
        host.font = LPTheme.mono
        host.textColor = LPTheme.text
        portField.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        portField.stringValue = isProxy ? "10088" : "10087"
        portField.alignment = .center
        portField.isBezeled = true
        portField.bezelStyle = .roundedBezel
        portField.focusRingType = .exterior
        portField.delegate = self
        portField.identifier = .init(isProxy ? "ModeAProxyPort" : "ModeBListenPort")
        portField.setAccessibilityLabel(isProxy ? L10n.text("mode.proxy_port_a11y") : L10n.text("mode.local_port_a11y"))
        portField.toolTip = L10n.text("mode.port_help")
        portField.setAccessibilityHelp(portField.toolTip)
        portField.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let endpoint = NSStackView(views: [label, host, portField])
        endpoint.alignment = .centerY
        endpoint.spacing = 5
        endpoint.setCustomSpacing(10, after: label)
        return endpoint
    }

    func render(
        phase: RuntimePhase,
        enabled: Bool,
        pending: Bool,
        proxyState: SystemProxyState,
        listen: String?,
        portValue: UInt16,
        portText: String? = nil,
        corsOn: Bool,
        proxyPref: Bool,
        certificate: CATrustState,
        rulesText: String,
        diagnostics: [DiagnosticDTO],
        preview: [RulePreview] = [],
        fault: String? = nil
    ) {
        suppress = true
        defer { suppress = false }
        updateRuntime(phase: phase, enabled: enabled, pending: pending, proxyState: proxyState, certificate: certificate, fault: fault)
        cors.state = corsOn ? .on : .off
        proxy.state = proxyPref ? .on : .off
        let displayPort = portText ?? String(portValue)
        if portField.currentEditor() == nil && portField.stringValue != displayPort {
            portField.stringValue = displayPort
        }
        if showsEditor {
            editor.setTextIfNeeded(rulesText)
            editor.setDiagnostics(diagnostics, preview: preview)
        }
    }

    /// Runtime/SSE updates must never visit either the rule editor or the port field editor.
    func updateRuntime(phase: RuntimePhase, enabled: Bool, pending: Bool,
                       proxyState: SystemProxyState, certificate: CATrustState,
                       fault: String? = nil) {
        let (text, style) = Self.tagContent(phase: phase, proxy: mode == .a ? proxyState : nil)
        statusTag.set(text: text, style: style)
        statusTag.setAccessibilityValue(text)
        toggle.state = enabled ? .on : .off
        toggle.isEnabled = !pending
        let reason = (fault ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if reason.isEmpty {
            if !faultLabel.isHidden {
                faultLabel.stringValue = ""
                faultLabel.isHidden = true
                faultLabel.toolTip = nil
            }
        } else if faultLabel.stringValue != reason || faultLabel.isHidden {
            faultLabel.stringValue = reason
            faultLabel.toolTip = reason
            faultLabel.isHidden = false
        }
        if mode == .a {
            let title = L10n.format("mode.cert_button", PhaseText.certificate(certificate))
            if trust.title != title { trust.title = title }
        }
    }

    var isEditing: Bool { editor.isEditing }

    func reveal(_ range: NSRange) {
        editor.reveal(range)
    }

    private static func tagContent(phase: RuntimePhase, proxy: SystemProxyState?) -> (String, StatusTagView.Style) {
        switch phase {
        case .running:
            if let proxy, proxy == .off { return (L10n.text("phase.tag.listening"), .warn) }
            return (L10n.text("phase.tag.running"), .on)
        case .stopped: return (L10n.text("phase.tag.stopped"), .off)
        case .starting: return (L10n.text("phase.tag.starting"), .warn)
        case .stopping: return (L10n.text("phase.tag.stopping"), .warn)
        case .error: return (L10n.text("phase.tag.error"), .error)
        case .recoveryRequired: return (L10n.text("phase.tag.recovery"), .error)
        case .unknown: return (L10n.text("phase.tag.pending"), .warn)
        }
    }

    @objc private func intentChanged() {
        guard !suppress else { return }
        onIntentChange?(toggle.state == .on)
    }

    @objc private func corsChanged() {
        guard !suppress else { return }
        onCORS?(cors.state == .on)
    }

    @objc private func proxyChanged() {
        guard !suppress else { return }
        onSystemProxy?(proxy.state == .on)
    }

    @objc private func trustTapped() {
        guard !suppress else { return }
        onTrustTap?()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !suppress else { return }
        if mode == .a {
            onProxyPortInput?(portField.stringValue)
        } else {
            onPortInput?(portField.stringValue)
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !suppress else { return }
        if mode == .a {
            onProxyPort?(portField.stringValue)
        } else {
            onPort?(portField.stringValue)
        }
    }

    @discardableResult
    func focusPort() -> Bool {
        portField.scrollToVisible(portField.bounds)
        guard window?.makeFirstResponder(portField) == true else { return false }
        portField.currentEditor()?.selectAll(nil)
        return true
    }
}

/// The ruler uses NSLayoutManager's glyph coordinates. Start in TextKit 1 so
/// drawing the first line number cannot switch TextKit engines mid-display.
final class EmbeddedRuleEditor: NSView {
    var onText: ((String, Bool) -> Void)?

    private let scrollView = NSScrollView()
    private let storage = NSTextStorage()
    private let textView: RuleTextView
    private let gutter: LineNumberRulerView

    var isEditing: Bool {
        window?.firstResponder === textView
    }

    /// Exposed for automated tests.
    var test_textView: NSTextView { textView }
    var test_scrollView: NSScrollView { scrollView }

    override init(frame frameRect: NSRect) {
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        textView = RuleTextView(frame: .zero, textContainer: container)
        scrollView.documentView = textView
        gutter = LineNumberRulerView(scrollView: scrollView, textView: textView)
        super.init(frame: frameRect)

        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = LPTheme.line.cgColor
        layer?.backgroundColor = NSColor.white.cgColor

        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.focusRingType = .exterior

        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        // Keep a usable minimum even in a short window. In the full workspace,
        // spare vertical room goes to the two text viewports, not their headers.
        setContentCompressionResistancePriority(.required, for: .vertical)
        let preferredHeight = heightAnchor.constraint(equalToConstant: 144)
        preferredHeight.priority = .init(200)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 144),
            preferredHeight,
        ])

        textView.onTextChange = { [weak self] text, composing in
            self?.gutter.textChanged()
            self?.onText?(text, composing)
        }
    }

    required init?(coder: NSCoder) { nil }

    func setRuleAccessibilityLabel(_ label: String) {
        textView.setAccessibilityLabel(label)
        textView.setAccessibilityHelp(L10n.text("rules.editor_help"))
    }

    func setTextIfNeeded(_ text: String) {
        // Only explicit content loads call this. A focused placeholder may be
        // replaced by the real config, but never interrupt IME composition.
        guard textView.string != text, !textView.hasMarkedText() else { return }
        textView.setDiagnostics([])
        textView.string = text
        gutter.textChanged()
    }

    func setDiagnostics(_ items: [DiagnosticDTO], preview: [RulePreview] = []) {
        gutter.refresh(diagnostics: items, preview: preview)
        textView.setDiagnostics(items)
    }

    func reveal(_ range: NSRange) {
        window?.makeFirstResponder(textView)
        textView.reveal(range)
    }

    /// Test helper: focus + insert text as if the user typed.
    @discardableResult
    func test_type(_ string: String) -> Bool {
        window?.makeFirstResponder(textView)
        let before = textView.string
        textView.insertText(string, replacementRange: textView.selectedRange())
        return textView.string != before || string.isEmpty
    }
}
