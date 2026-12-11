import AppKit

@MainActor
final class CertificateSheetController: NSWindowController, NSWindowDelegate {
    private let model: CertificateViewModel

    private let heroIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L10n.text("cert.panel"))
    private let subtitleLabel = NSTextField(wrappingLabelWithString: L10n.text("cert.subtitle"))
    private let statusBadge = StatusTagView()

    private let infoCard = LPCardView()
    private let subjectCaption = NSTextField(labelWithString: L10n.text("cert.subject"))
    private let subjectValue = NSTextField(labelWithString: "—")
    private let fingerprintCaption = NSTextField(labelWithString: L10n.text("cert.fingerprint"))
    private let fingerprintValue = NSTextField(wrappingLabelWithString: "—")
    private let copyButton = NSButton(title: L10n.text("cert.copy"), target: nil, action: nil)

    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let installButton = NSButton(title: "", target: nil, action: nil)
    private let uninstallButton = NSButton(title: "", target: nil, action: nil)
    private let exportButton = NSButton(title: "", target: nil, action: nil)
    private let generateButton = NSButton(title: "", target: nil, action: nil)
    private let doneButton = NSButton(title: "", target: nil, action: nil)
    private var busy = false
    /// Kept alive for the sheet lifetime; cleared when the sheet ends.
    private var retainSelf: CertificateSheetController?
    var onDismiss: (() -> Void)?

    init(model: CertificateViewModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("cert.panel")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = LPTheme.bg
        super.init(window: window)
        window.delegate = self
        buildUI(in: window)
        model.onChange = { [weak self] in self?.render() }
    }

    required init?(coder: NSCoder) { nil }

    private func buildUI(in window: NSWindow) {
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = LPTheme.text
        subtitleLabel.font = LPTheme.note
        subtitleLabel.textColor = LPTheme.sub

        heroIcon.wantsLayer = true
        heroIcon.layer?.cornerRadius = 12
        heroIcon.layer?.cornerCurve = .continuous
        heroIcon.symbolConfiguration = .init(pointSize: 22, weight: .semibold)
        heroIcon.imageScaling = .scaleNone
        heroIcon.translatesAutoresizingMaskIntoConstraints = false

        subjectCaption.font = .systemFont(ofSize: 11, weight: .semibold)
        subjectCaption.textColor = LPTheme.sub
        subjectValue.font = LPTheme.body
        subjectValue.textColor = LPTheme.text
        subjectValue.lineBreakMode = .byTruncatingMiddle
        fingerprintCaption.font = subjectCaption.font
        fingerprintCaption.textColor = LPTheme.sub
        fingerprintValue.font = LPTheme.monoSmall
        fingerprintValue.textColor = LPTheme.text
        fingerprintValue.isSelectable = true
        fingerprintValue.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyButton.bezelStyle = .roundRect
        copyButton.controlSize = .small
        copyButton.target = self
        copyButton.action = #selector(copyFingerprint)
        copyButton.toolTip = L10n.text("cert.copy")
        copyButton.setAccessibilityLabel(L10n.text("cert.copy"))

        hintLabel.font = LPTheme.note
        hintLabel.textColor = LPTheme.sub
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        for button in [generateButton, installButton, uninstallButton, exportButton, doneButton] {
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .rounded
            button.target = self
            button.controlSize = .regular
        }
        generateButton.title = L10n.text("cert.generate")
        installButton.title = L10n.text("cert.install")
        uninstallButton.title = L10n.text("cert.uninstall")
        exportButton.title = L10n.text("cert.export")
        doneButton.title = L10n.text("cert.done")
        doneButton.keyEquivalent = "\r"
        doneButton.bezelColor = LPTheme.primary
        doneButton.action = #selector(closeSheet)
        generateButton.action = #selector(generate)
        installButton.action = #selector(install)
        uninstallButton.action = #selector(uninstall)
        exportButton.action = #selector(exportCert)

        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        let heroText = NSStackView(views: [titleStack, statusBadge])
        heroText.orientation = .vertical
        heroText.alignment = .leading
        heroText.spacing = 10
        let hero = NSStackView(views: [heroIcon, heroText])
        hero.orientation = .horizontal
        hero.alignment = .top
        hero.spacing = 14
        heroIcon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        heroIcon.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let subjectRow = labeledRow(caption: subjectCaption, value: subjectValue, trailing: nil)
        let fingerprintRow = labeledRow(caption: fingerprintCaption, value: fingerprintValue, trailing: copyButton)
        let infoStack = NSStackView(views: [subjectRow, fingerprintRow])
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 12
        infoStack.edgeInsets = .init(top: 14, left: 14, bottom: 14, right: 14)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoCard.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor),
            infoStack.topAnchor.constraint(equalTo: infoCard.topAnchor),
            infoStack.bottomAnchor.constraint(equalTo: infoCard.bottomAnchor),
            fingerprintValue.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])

        let secondary = NSStackView(views: [generateButton, exportButton, uninstallButton])
        secondary.orientation = .horizontal
        secondary.spacing = 8
        secondary.alignment = .centerY
        let primaryRow = NSStackView(views: [secondary, NSView(), installButton])
        primaryRow.orientation = .horizontal
        primaryRow.alignment = .centerY
        primaryRow.spacing = 8

        let footerLeft = NSStackView(views: [progress, hintLabel])
        footerLeft.orientation = .horizontal
        footerLeft.alignment = .centerY
        footerLeft.spacing = 8
        hintLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [footerLeft, doneButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 12

        let divider = NSBox()
        divider.boxType = .separator

        let stack = NSStackView(views: [hero, infoCard, primaryRow, divider, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 22, bottom: 18, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(18, after: infoCard)

        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = LPTheme.bg.cgColor
        window.contentView = content
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            infoCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44),
            primaryRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44),
            hintLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
        ])
    }

    private func labeledRow(caption: NSTextField, value: NSTextField, trailing: NSView?) -> NSStackView {
        let labels = NSStackView(views: [caption, value])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [labels])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        if let trailing {
            row.addArrangedSubview(NSView())
            row.addArrangedSubview(trailing)
        }
        labels.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        return row
    }

    func present(over parent: NSWindow) {
        // Retain until endSheet — otherwise @objc button targets become dangling
        // and every click appears to do nothing (no loading, no dismiss).
        retainSelf = self
        render()
        Task { await model.refreshStatus() }
        parent.beginSheet(window!) { [weak self] _ in
            guard let self else { return }
            self.retainSelf = nil
            self.onDismiss?()
            self.onDismiss = nil
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeSheet()
        return false
    }

    private func render() {
        let state = model.state
        let (badge, style, symbol, tint, soft) = Self.visual(for: state)
        statusBadge.set(text: badge, style: style)
        statusBadge.setAccessibilityLabel("\(L10n.text("cert.status")) \(badge)")
        heroIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: badge)
        heroIcon.contentTintColor = tint
        heroIcon.layer?.backgroundColor = soft.cgColor

        if let subject = model.subject, !subject.isEmpty {
            subjectValue.stringValue = subject
        } else {
            subjectValue.stringValue = state == .notCreated ? L10n.text("cert.state.not_created") : "—"
        }
        if let fp = model.fingerprint, !fp.isEmpty {
            fingerprintValue.stringValue = fp
            copyButton.isEnabled = !busy
        } else {
            fingerprintValue.stringValue = L10n.text("cert.state.not_created")
            copyButton.isEnabled = false
        }

        let created = !(model.fingerprint ?? "").isEmpty || state == .untrusted || state == .trusted
        generateButton.isEnabled = !busy
        installButton.isEnabled = !busy && created && state != .trusted
        uninstallButton.isEnabled = !busy && created && state == .trusted
        exportButton.isEnabled = !busy && created
        doneButton.isEnabled = !busy
        generateButton.title = busy && model.operationPhase == "running"
            ? L10n.text("cert.generating")
            : L10n.text("cert.generate")
        installButton.bezelColor = installButton.isEnabled ? LPTheme.primary : nil

        if busy {
            progress.startAnimation(nil)
        } else {
            progress.stopAnimation(nil)
        }
        if busy, model.operationPhase == "running" {
            hintLabel.stringValue = L10n.text("mode.pending")
            hintLabel.textColor = LPTheme.amber
        } else if let err = model.lastError, !err.isEmpty {
            hintLabel.stringValue = err
            hintLabel.textColor = LPTheme.red
        } else {
            hintLabel.stringValue = L10n.text("cert.hint")
            hintLabel.textColor = LPTheme.sub
        }
    }

    private static func visual(for state: CATrustState) -> (String, StatusTagView.Style, String, NSColor, NSColor) {
        switch state {
        case .trusted:
            return (L10n.text("cert.state.trusted"), .on, "checkmark.shield.fill", LPTheme.green, LPTheme.greenSoft)
        case .untrusted:
            return (L10n.text("cert.state.untrusted"), .warn, "exclamationmark.shield.fill", LPTheme.amber, LPTheme.amberSoft)
        case .notCreated:
            return (L10n.text("cert.state.not_created"), .off, "shield", LPTheme.sub, NSColor(calibratedWhite: 0.95, alpha: 1))
        case .error:
            return (L10n.text("cert.state.error"), .error, "xmark.shield.fill", LPTheme.red, NSColor(calibratedRed: 0.996, green: 0.949, blue: 0.949, alpha: 1))
        case .unknown:
            return (L10n.text("cert.state.unknown"), .warn, "questionmark.circle.fill", LPTheme.amber, LPTheme.amberSoft)
        }
    }

    @objc private func copyFingerprint() {
        guard let fp = model.fingerprint, !fp.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fp, forType: .string)
        hintLabel.stringValue = L10n.text("cert.copied")
        hintLabel.textColor = LPTheme.green
    }

    @objc private func closeSheet() {
        guard !busy else { return }
        guard let sheet = window, let parent = sheet.sheetParent else {
            window?.close()
            retainSelf = nil
            return
        }
        parent.endSheet(sheet, returnCode: .continue)
    }

    @objc private func generate() {
        runAction(busyTitle: L10n.text("cert.generating")) { await self.model.ensureGenerated() }
    }

    @objc private func install() {
        runAction(busyTitle: L10n.text("cert.installing")) { await self.model.install() }
    }

    @objc private func uninstall() {
        runAction(busyTitle: L10n.text("cert.uninstalling")) { await self.model.uninstall() }
    }

    @objc private func exportCert() {
        guard !busy else { return }
        busy = true
        render()
        Task { @MainActor in
            let outcome = await model.exportPublicKey()
            busy = false
            render()
            guard case .succeeded = outcome else {
                if case let .failed(code, _, _, detail) = outcome {
                    model.noteError(PhaseText.error(code: code, message: model.lastError?.isEmpty == false ? model.lastError! : detail))
                    render()
                }
                return
            }
            guard let pem = model.exportedPEM, !pem.isEmpty else {
                model.noteError(L10n.text("cert.export_empty"))
                render()
                return
            }
            let panel = NSSavePanel()
            panel.allowedFileTypes = ["crt", "pem", "cer"]
            panel.nameFieldStringValue = model.exportedFilename ?? "FlashProxy-root.crt"
            panel.canCreateDirectories = true
            // Save panel must attach to the sheet itself (or its parent).
            let host = self.window ?? self.window?.sheetParent
            guard let host else { return }
            let response = await panel.beginSheetModal(for: host)
            if response == .OK, let url = panel.url {
                do {
                    try pem.write(to: url, atomically: true, encoding: .utf8)
                } catch {
                    model.noteError(error.localizedDescription)
                    render()
                }
            }
        }
    }

    private func runAction(busyTitle: String, _ work: @escaping @MainActor () async -> CommandOutcome) {
        guard !busy else { return }
        busy = true
        generateButton.title = busyTitle
        render()
        Task { @MainActor in
            let outcome = await work()
            busy = false
            if case let .failed(code, _, _, detail) = outcome {
                model.noteError(model.lastError?.isEmpty == false ? model.lastError! : PhaseText.error(code: code, message: detail))
            }
            render()
        }
    }
}
