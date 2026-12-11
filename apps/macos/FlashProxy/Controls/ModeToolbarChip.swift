import AppKit

/// Compact one-row chip: title, phase tag, intent switch, settings button.
final class ModeToolbarChip: NSView {
    let mode: ProxyMode
    var onIntentChange: ((Bool) -> Void)?
    var onSettings: (() -> Void)?

    private let statusTag = StatusTagView()
    private let toggle = NSSwitch()
    private let settingsButton = NSButton(title: L10n.text("mode.settings"), target: nil, action: nil)
    private let faultLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private var suppress = false
    private var lastPhase: RuntimePhase = .stopped
    private var lastProxy: SystemProxyState = .off
    private var lastEnabled = false
    private var lastPending = false
    private var lastFault: String?

    init(mode: ProxyMode) {
        self.mode = mode
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = LPTheme.line.cgColor
        layer?.backgroundColor = LPTheme.card.cgColor
        identifier = .init(mode == .a ? "ModeToolbarA" : "ModeToolbarB")

        let title = mode == .a ? L10n.text("mode.a.short") : L10n.text("mode.b.short")
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: mode == .a ? "globe" : "desktopcomputer", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = mode == .a ? .systemBlue : .systemTeal
        icon.setAccessibilityElement(false)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = LPTheme.text
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        statusTag.setAccessibilityElement(true)
        statusTag.setAccessibilityRole(.staticText)
        statusTag.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.status_a11y") : L10n.text("mode.b.status_a11y"))

        toggle.controlSize = .small
        toggle.target = self
        toggle.action = #selector(intentChanged)
        toggle.identifier = .init("Mode\(mode.rawValue.uppercased())Switch")
        toggle.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.switch_a11y") : L10n.text("mode.b.switch_a11y"))
        toggle.toolTip = L10n.format("mode.switch_tooltip", title)

        settingsButton.bezelStyle = .roundRect
        settingsButton.controlSize = .small
        settingsButton.target = self
        settingsButton.action = #selector(settingsTapped)
        settingsButton.identifier = .init(mode == .a ? "ModeASettings" : "ModeBSettings")
        settingsButton.toolTip = L10n.text("mode.settings_tooltip")
        settingsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        settingsButton.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        faultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        faultLabel.font = .systemFont(ofSize: 11)
        faultLabel.textColor = LPTheme.red
        faultLabel.lineBreakMode = .byTruncatingTail
        faultLabel.isHidden = true
        faultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [icon, titleLabel, statusTag, Self.spacer(), faultLabel, settingsButton, toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { nil }

    private static func spacer() -> NSView {
        let space = NSView()
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return space
    }

    func applyLocalization() {
        let title = mode == .a ? L10n.text("mode.a.short") : L10n.text("mode.b.short")
        titleLabel.stringValue = title
        statusTag.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.status_a11y") : L10n.text("mode.b.status_a11y"))
        toggle.setAccessibilityLabel(mode == .a ? L10n.text("mode.a.switch_a11y") : L10n.text("mode.b.switch_a11y"))
        toggle.toolTip = L10n.format("mode.switch_tooltip", title)
        settingsButton.title = L10n.text("mode.settings")
        settingsButton.toolTip = L10n.text("mode.settings_tooltip")
        updateRuntime(phase: lastPhase, enabled: lastEnabled, pending: lastPending, proxyState: lastProxy, fault: lastFault)
    }

    func updateRuntime(phase: RuntimePhase, enabled: Bool, pending: Bool,
                       proxyState: SystemProxyState = .off, fault: String? = nil) {
        lastPhase = phase
        lastEnabled = enabled
        lastPending = pending
        lastProxy = proxyState
        lastFault = fault
        suppress = true
        defer { suppress = false }
        let (text, style) = Self.tagContent(phase: phase, proxy: mode == .a ? proxyState : nil)
        statusTag.set(text: text, style: style)
        statusTag.setAccessibilityValue(text)
        toggle.state = enabled ? .on : .off
        toggle.isEnabled = !pending
        let reason = (fault ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if reason.isEmpty {
            faultLabel.stringValue = ""
            faultLabel.isHidden = true
            faultLabel.toolTip = nil
        } else {
            faultLabel.stringValue = reason
            faultLabel.toolTip = reason
            faultLabel.isHidden = false
        }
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

    @objc private func settingsTapped() {
        onSettings?()
    }
}
