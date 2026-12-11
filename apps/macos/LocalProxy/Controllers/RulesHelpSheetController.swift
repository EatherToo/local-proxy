import AppKit

/// Polished rules / usage guide sheet opened from the sidebar help icon.
@MainActor
final class RulesHelpSheetController: NSWindowController, NSWindowDelegate {
    private let doneButton = NSButton(title: "", target: nil, action: nil)
    private var dismissed = false
    var onDismiss: (() -> Void)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("help.title")
        window.backgroundColor = LPTheme.bg
        super.init(window: window)
        window.delegate = self
        build(in: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func present(over parent: NSWindow) {
        dismissed = false
        parent.beginSheet(window!) { [weak self] _ in
            self?.finishDismiss()
        }
    }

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
        icon.image = NSImage(systemSymbolName: "text.book.closed.fill", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 20, weight: .semibold)
        icon.contentTintColor = LPTheme.primary
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: L10n.text("help.title"))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = LPTheme.text
        let subtitle = NSTextField(wrappingLabelWithString: L10n.text("help.subtitle"))
        subtitle.font = LPTheme.note
        subtitle.textColor = LPTheme.sub

        let titleCol = NSStackView(views: [title, subtitle])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 4

        let header = NSStackView(views: [icon, titleCol])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        header.translatesAutoresizingMaskIntoConstraints = false

        let sections = NSStackView(views: [
            makeSection(titleKey: "help.section.overview", bodyKey: "help.overview.body", exampleKey: nil, symbol: "sparkles"),
            makeSection(titleKey: "help.section.format", bodyKey: "help.format.body", exampleKey: nil, symbol: "text.alignleft"),
            makeSection(titleKey: "help.section.mode_a", bodyKey: "help.mode_a.body", exampleKey: "help.mode_a.example", symbol: "globe"),
            makeSection(titleKey: "help.section.mode_b", bodyKey: "help.mode_b.body", exampleKey: "help.mode_b.example", symbol: "desktopcomputer"),
            makeSection(titleKey: "help.section.tips", bodyKey: "help.tips.body", exampleKey: nil, symbol: "lightbulb"),
        ])
        sections.orientation = .vertical
        sections.alignment = .leading
        sections.spacing = 12
        sections.translatesAutoresizingMaskIntoConstraints = false

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(sections)
        NSLayoutConstraint.activate([
            sections.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 4),
            sections.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -4),
            sections.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            sections.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
            sections.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -8),
        ])

        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // Keep document width synced with clip view.
        if let clip = scroll.contentView as NSClipView? {
            document.widthAnchor.constraint(equalTo: clip.widthAnchor).isActive = true
        }

        doneButton.title = L10n.text("help.done")
        doneButton.bezelStyle = .rounded
        doneButton.bezelColor = LPTheme.primary
        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(closeSheet)
        doneButton.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(header)
        root.addSubview(scroll)
        root.addSubview(doneButton)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 44),
            icon.heightAnchor.constraint(equalToConstant: 44),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: doneButton.topAnchor, constant: -14),

            doneButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            doneButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
        ])
    }

    private func makeSection(titleKey: String, bodyKey: String, exampleKey: String?, symbol: String) -> NSView {
        let card = LPCardView()
        card.translatesAutoresizingMaskIntoConstraints = false

        let badge = NSImageView()
        badge.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        badge.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        badge.contentTintColor = LPTheme.primary
        badge.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: L10n.text(titleKey))
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = LPTheme.text

        let headRow = NSStackView(views: [badge, heading])
        headRow.orientation = .horizontal
        headRow.alignment = .centerY
        headRow.spacing = 8

        let body = NSTextField(wrappingLabelWithString: L10n.text(bodyKey))
        body.font = .systemFont(ofSize: 12.5)
        body.textColor = LPTheme.sub
        body.setContentHuggingPriority(.defaultLow, for: .horizontal)

        var rows: [NSView] = [headRow, body]
        if let exampleKey {
            let sample = makeCodeBlock(L10n.text(exampleKey))
            rows.append(sample)
        }

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 16),
            badge.heightAnchor.constraint(equalToConstant: 16),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
        ])
        return card
    }

    private func makeCodeBlock(_ text: String) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = LPTheme.sidebar.cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = LPTheme.line.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false

        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        field.textColor = LPTheme.text
        field.isSelectable = true
        field.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            field.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
            field.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
        ])
        return box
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
