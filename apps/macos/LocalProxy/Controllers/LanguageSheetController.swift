import AppKit
import UniformTypeIdentifiers

@MainActor
final class LanguageSheetController: NSWindowController, NSWindowDelegate {
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let listStack = NSStackView()
    private let importButton = NSButton(title: "", target: nil, action: nil)
    private let doneButton = NSButton(title: "", target: nil, action: nil)
    private var dismissed = false
    var onChanged: (() -> Void)?
    var onDismiss: (() -> Void)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("language.title")
        window.backgroundColor = LPTheme.bg
        super.init(window: window)
        window.delegate = self
        build(in: window)
        reloadChrome()
        reloadRows()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func build(in window: NSWindow) {
        let root = NSView()
        root.wantsLayer = true
        root.appearance = NSAppearance(named: .aqua)
        root.layer?.backgroundColor = LPTheme.bg.cgColor
        window.contentView = root

        let icon = NSImageView()
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 12
        icon.layer?.cornerCurve = .continuous
        icon.layer?.backgroundColor = LPTheme.primary.withAlphaComponent(0.12).cgColor
        icon.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 20, weight: .semibold)
        icon.contentTintColor = LPTheme.primary
        icon.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = LPTheme.text
        subtitleLabel.font = LPTheme.note
        subtitleLabel.textColor = LPTheme.sub
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = LPTheme.sub

        let titleCol = NSStackView(views: [titleLabel, subtitleLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 4

        let header = NSStackView(views: [icon, titleCol])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        header.translatesAutoresizingMaskIntoConstraints = false

        listStack.orientation = .vertical
        listStack.spacing = 8
        listStack.alignment = .width
        listStack.translatesAutoresizingMaskIntoConstraints = false

        let listCard = LPCardView()
        listCard.translatesAutoresizingMaskIntoConstraints = false
        listStack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        listCard.addSubview(listStack)

        importButton.bezelStyle = .rounded
        importButton.target = self
        importButton.action = #selector(importPack)
        importButton.identifier = .init("LanguageImport")
        importButton.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        importButton.imagePosition = .imageLeading

        doneButton.bezelStyle = .rounded
        doneButton.target = self
        doneButton.action = #selector(closeSheet)
        doneButton.keyEquivalent = "\r"
        doneButton.bezelColor = LPTheme.primary

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actions = NSStackView(views: [importButton, spacer, doneButton])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 10
        actions.translatesAutoresizingMaskIntoConstraints = false

        for view in [header, listCard, hintLabel, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 44),
            icon.heightAnchor.constraint(equalToConstant: 44),

            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),

            listCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            listCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            listCard.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),

            listStack.leadingAnchor.constraint(equalTo: listCard.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: listCard.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: listCard.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: listCard.bottomAnchor),

            hintLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            hintLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            hintLabel.topAnchor.constraint(equalTo: listCard.bottomAnchor, constant: 12),

            actions.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            actions.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            actions.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 16),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
        ])
    }

    func present(over parent: NSWindow) {
        dismissed = false
        parent.beginSheet(window!) { [weak self] _ in
            self?.finishDismiss()
        }
    }

    private func reloadChrome() {
        window?.title = L10n.text("language.title")
        titleLabel.stringValue = L10n.text("language.title")
        subtitleLabel.stringValue = L10n.text("language.subtitle")
        hintLabel.stringValue = L10n.text("language.hint")
        importButton.title = L10n.text("language.import")
        doneButton.title = L10n.text("language.done")
    }

    private func reloadRows() {
        listStack.arrangedSubviews.forEach {
            listStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let active = I18nCatalog.shared.locale
        for info in I18nCatalog.shared.available {
            let row = LanguagePackRowView(info: info, active: info.locale == active)
            row.onSelect = { [weak self] locale in self?.activate(locale) }
            listStack.addArrangedSubview(row)
        }
    }

    private func activate(_ locale: String) {
        guard locale != I18nCatalog.shared.locale else { return }
        guard I18nCatalog.shared.setLocale(locale) else { return }
        reloadChrome()
        reloadRows()
        onChanged?()
    }

    @objc private func importPack() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.text("language.import")
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            do {
                let info = try I18nCatalog.shared.importPack(from: url, activate: true)
                self.reloadChrome()
                self.reloadRows()
                self.onChanged?()
                let alert = NSAlert()
                alert.messageText = L10n.format("language.import_ok", info.displayName)
                alert.informativeText = L10n.text("language.restart_hint")
                alert.addButton(withTitle: L10n.text("ok"))
                alert.beginSheetModal(for: window)
            } catch {
                let alert = NSAlert()
                alert.messageText = L10n.text("language.import_fail")
                alert.addButton(withTitle: L10n.text("ok"))
                alert.beginSheetModal(for: window)
            }
        }
    }

    @objc private func closeSheet() {
        guard let window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
            finishDismiss()
        }
    }

    func windowWillClose(_ notification: Notification) {
        finishDismiss()
    }

    private func finishDismiss() {
        guard !dismissed else { return }
        dismissed = true
        onDismiss?()
    }
}

@MainActor
private final class LanguagePackRowView: NSView {
    var onSelect: ((String) -> Void)?
    private let locale: String
    private let check = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let active: Bool

    init(info: I18nCatalog.PackInfo, active: Bool) {
        self.locale = info.locale
        self.active = active
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        check.symbolConfiguration = .init(pointSize: 14, weight: .bold)
        check.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = LPTheme.text
        nameLabel.stringValue = info.displayName
        metaLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = LPTheme.sub
        metaLabel.stringValue = info.locale

        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.alignment = .center
        badge.drawsBackground = true
        badge.isBezeled = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 6
        badge.stringValue = "  \(info.builtin ? L10n.text("language.builtin") : L10n.text("language.imported"))  "

        let textCol = NSStackView(views: [nameLabel, metaLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 2

        let flex = NSView()
        flex.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [check, textCol, flex, badge])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            check.widthAnchor.constraint(equalToConstant: 18),
            check.heightAnchor.constraint(equalToConstant: 18),
            badge.heightAnchor.constraint(equalToConstant: 20),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            heightAnchor.constraint(equalToConstant: 52),
        ])

        if active {
            layer?.backgroundColor = LPTheme.primary.withAlphaComponent(0.10).cgColor
            layer?.borderColor = LPTheme.primary.withAlphaComponent(0.35).cgColor
            check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
            check.contentTintColor = LPTheme.primary
            badge.textColor = LPTheme.primary
            badge.backgroundColor = LPTheme.primary.withAlphaComponent(0.12)
        } else {
            layer?.backgroundColor = NSColor.white.cgColor
            layer?.borderColor = LPTheme.line.cgColor
            check.image = NSImage(systemSymbolName: "circle", accessibilityDescription: nil)
            check.contentTintColor = LPTheme.sub
            badge.textColor = LPTheme.sub
            badge.backgroundColor = NSColor(calibratedWhite: 0.94, alpha: 1)
        }

        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(click)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(info.displayName)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped() { onSelect?(locale) }
}
