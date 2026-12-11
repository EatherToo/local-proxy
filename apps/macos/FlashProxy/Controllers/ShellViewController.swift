import AppKit

@MainActor
final class ShellViewController: NSViewController {
    let rulesPage: RulesViewController
    let runtimePage: RuntimeViewController
    let logsPage: LogsViewController
    private let store: AppStore
    private let contentHost = NSView()
    private let connectionLabel = NSTextField(labelWithString: "")
    private let connectionDot = NSImageView()
    private let noticeBanner = NSTextField(wrappingLabelWithString: "")
    private var displayedConnection: ConnectionPhase?
    private var displayedNotice: String?
    private var navButtons: [PageID: NavItemButton] = [:]
    private var current: PageID = .rules
    private var contentTopToRoot: NSLayoutConstraint!
    private var contentTopToNotice: NSLayoutConstraint!
    private var noticeHeightZero: NSLayoutConstraint!
    private var brandNameLabel: NSTextField!
    private var workspaceSectionLabel: NSTextField!
    private var languageLabel: NSTextField!
    private var helpLabel: NSTextField!
    private var helpSheet: RulesHelpSheetController?
    var onOpenLanguage: (() -> Void)?

    init(store: AppStore, rules: RulesViewModel, modes: ModeViewModel, runtime: RuntimeViewModel, logs: LogsViewModel, certificates: CertificateViewModel) {
        self.store = store
        rulesPage = RulesViewController(rules: rules, modes: modes, certificates: certificates)
        runtimePage = RuntimeViewController(runtime: runtime, modes: modes, store: store)
        logsPage = LogsViewController(logs: logs)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.appearance = NSAppearance(named: .aqua)
        root.layer?.backgroundColor = LPTheme.bg.cgColor
        view = root

        let sidebar = NSView()
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = LPTheme.rail.cgColor
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        let mark = NSImageView()
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 9
        mark.layer?.backgroundColor = LPTheme.primary.cgColor
        mark.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)
        mark.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        mark.contentTintColor = .white
        let name = NSTextField(labelWithString: L10n.text("app.title"))
        name.font = .systemFont(ofSize: 17, weight: .bold)
        name.textColor = .white
        brandNameLabel = name
        let brand = NSStackView(views: [mark, name])
        brand.spacing = 9
        let section = NSTextField(labelWithString: L10n.text("nav.workspace"))
        section.font = .systemFont(ofSize: 11, weight: .semibold)
        section.textColor = LPTheme.railSecondary
        workspaceSectionLabel = section
        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.spacing = 4
        navStack.alignment = .leading
        navStack.translatesAutoresizingMaskIntoConstraints = false
        let items: [(PageID, String, String)] = [
            (.rules, "list.bullet.rectangle.portrait", L10n.text("nav.rules")),
            (.runtime, "waveform.path.ecg", L10n.text("nav.runtime")),
            (.logs, "list.bullet.rectangle", L10n.text("nav.logs")),
        ]
        for (page, icon, title) in items {
            let btn = NavItemButton(icon: icon, title: title)
            btn.target = self
            btn.action = #selector(navClicked(_:))
            btn.page = page
            btn.identifier = .init("Nav.\(page.rawValue)")
            navButtons[page] = btn
            navStack.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        connectionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        connectionLabel.textColor = LPTheme.railSecondary
        connectionDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        connectionDot.symbolConfiguration = .init(pointSize: 7, weight: .regular)
        connectionDot.translatesAutoresizingMaskIntoConstraints = false
        let connection = makeRailFooterRow(
            iconView: connectionDot,
            titleView: connectionLabel
        )
        updateConnection(store.state.connection)
        store.observe { [weak self] in self?.updateConnection($0.connection) }

        let (languageRow, languageTitle) = makeRailFooterButton(
            title: L10n.text("nav.language"),
            symbol: "globe",
            action: #selector(languageClicked)
        )
        languageRow.setAccessibilityLabel(L10n.text("menu.language"))
        languageRow.identifier = .init("Nav.language")
        languageLabel = languageTitle

        let (helpRow, helpTitle) = makeRailFooterButton(
            title: L10n.text("help.nav"),
            symbol: "questionmark.circle",
            action: #selector(helpClicked)
        )
        helpRow.toolTip = L10n.text("help.title")
        helpRow.setAccessibilityLabel(L10n.text("help.title"))
        helpRow.identifier = .init("Nav.help")
        helpLabel = helpTitle

        let footer = NSStackView(views: [helpRow, languageRow, connection])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false

        for item in [brand, section, navStack, footer] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(item)
        }
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 32),
            mark.heightAnchor.constraint(equalToConstant: 32),
            brand.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            brand.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 24),
            section.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 18),
            section.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 35),
            navStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
            navStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
            navStack.topAnchor.constraint(equalTo: section.bottomAnchor, constant: 9),
            // Match NavItemButton content inset (sidebar 10 + cell 10).
            footer.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -10),
            footer.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -19),
            helpRow.heightAnchor.constraint(equalToConstant: 22),
            languageRow.heightAnchor.constraint(equalToConstant: 22),
            connection.heightAnchor.constraint(equalToConstant: 22),
        ])

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = LPTheme.line.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        noticeBanner.font = .systemFont(ofSize: 12, weight: .medium)
        noticeBanner.textColor = LPTheme.red
        noticeBanner.drawsBackground = true
        noticeBanner.backgroundColor = LPTheme.amber.withAlphaComponent(0.12)
        noticeBanner.isHidden = true
        noticeBanner.translatesAutoresizingMaskIntoConstraints = false
        noticeBanner.setAccessibilityElement(true)
        noticeBanner.setAccessibilityRole(.staticText)
        noticeBanner.setAccessibilityLabel(L10n.text("runtime.title"))
        store.observe { [weak self] in self?.updateNotice($0.notice) }

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        contentHost.wantsLayer = true
        contentHost.layer?.backgroundColor = LPTheme.bg.cgColor

        root.addSubview(sidebar)
        root.addSubview(divider)
        root.addSubview(noticeBanner)
        root.addSubview(contentHost)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 166),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            noticeBanner.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 14),
            noticeBanner.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            noticeBanner.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            contentHost.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        contentTopToRoot = contentHost.topAnchor.constraint(equalTo: root.topAnchor)
        contentTopToNotice = contentHost.topAnchor.constraint(equalTo: noticeBanner.bottomAnchor, constant: 6)
        noticeHeightZero = noticeBanner.heightAnchor.constraint(equalToConstant: 0)
        contentTopToRoot.isActive = true
        noticeHeightZero.isActive = true
        updateNotice(store.state.notice)
        selectPage(.rules)
    }

    private func updateNotice(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard displayedNotice != trimmed else { return }
        displayedNotice = trimmed
        noticeBanner.stringValue = trimmed
        noticeBanner.toolTip = trimmed.isEmpty ? nil : trimmed
        let show = !trimmed.isEmpty
        noticeBanner.isHidden = !show
        noticeHeightZero.isActive = !show
        contentTopToNotice.isActive = show
        contentTopToRoot.isActive = !show
    }

    private func updateConnection(_ phase: ConnectionPhase) {
        guard displayedConnection != phase else { return }
        displayedConnection = phase
        switch phase {
        case .ready: connectionLabel.stringValue = L10n.text("connection.kernel_ready"); connectionDot.contentTintColor = .systemMint
        case .discovering, .connecting: connectionLabel.stringValue = L10n.text("connection.kernel_connecting"); connectionDot.contentTintColor = .systemYellow
        case .reconnecting: connectionLabel.stringValue = L10n.text("connection.kernel_reconnecting"); connectionDot.contentTintColor = .systemYellow
        case .incompatible: connectionLabel.stringValue = L10n.text("connection.kernel_incompatible"); connectionDot.contentTintColor = .systemOrange
        case .unavailable: connectionLabel.stringValue = L10n.text("connection.kernel_unavailable"); connectionDot.contentTintColor = .systemOrange
        }
    }

    func applyLocalization() {
        brandNameLabel?.stringValue = L10n.text("app.title")
        workspaceSectionLabel?.stringValue = L10n.text("nav.workspace")
        languageLabel?.stringValue = L10n.text("nav.language")
        languageLabel?.superview?.setAccessibilityLabel(L10n.text("menu.language"))
        helpLabel?.stringValue = L10n.text("help.nav")
        helpLabel?.superview?.toolTip = L10n.text("help.title")
        helpLabel?.superview?.setAccessibilityLabel(L10n.text("help.title"))
        let titles: [PageID: String] = [
            .rules: L10n.text("nav.rules"),
            .runtime: L10n.text("nav.runtime"),
            .logs: L10n.text("nav.logs"),
        ]
        for (page, title) in titles {
            navButtons[page]?.setTitle(title)
        }
        displayedConnection = nil
        updateConnection(store.state.connection)
        noticeBanner.setAccessibilityLabel(L10n.text("runtime.title"))
        rulesPage.applyLocalization()
        runtimePage.applyLocalization()
        logsPage.applyLocalization()
    }

    func selectPage(_ page: PageID) {
        store.dispatch(.selectPage(page))
        for (id, button) in navButtons {
            button.isActive = id == page
        }
        let next = hostedContent(for: page)
        if page == current, contentHost.subviews.contains(where: { $0 === next }) {
            return
        }
        current = page
        contentHost.subviews.forEach { $0.removeFromSuperview() }
        next.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(next)
        NSLayoutConstraint.activate([
            next.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            next.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            next.topAnchor.constraint(equalTo: contentHost.topAnchor),
            next.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
    }

    private func hostedContent(for page: PageID) -> NSView {
        switch page {
        case .rules: return rulesPage.view
        case .runtime: return runtimePage.view
        case .logs: return logsPage.view
        }
    }

    func render() {
        rulesPage.renderRuntime()
        runtimePage.render()
        logsPage.render()
    }

    @objc private func navClicked(_ sender: NavItemButton) {
        selectPage(sender.page)
    }

    private static let railFooterIconWidth: CGFloat = 18

    private func makeRailFooterButton(title: String, symbol: String, action: Selector) -> (NSView, NSTextField) {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        icon.contentTintColor = LPTheme.railSecondary

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = LPTheme.railSecondary

        let row = makeRailFooterRow(iconView: icon, titleView: label)
        let hit = NSButton(title: "", target: self, action: action)
        hit.bezelStyle = .inline
        hit.isBordered = false
        hit.setButtonType(.momentaryChange)
        hit.alphaValue = 0
        hit.translatesAutoresizingMaskIntoConstraints = false
        hit.setAccessibilityElement(false)
        row.addSubview(hit)
        NSLayoutConstraint.activate([
            hit.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            hit.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            hit.topAnchor.constraint(equalTo: row.topAnchor),
            hit.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        return (row, label)
    }

    private func makeRailFooterRow(iconView: NSView, titleView: NSView) -> NSStackView {
        let iconSlot = NSView()
        iconSlot.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconSlot.addSubview(iconView)
        let row = NSStackView(views: [iconSlot, titleView])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconSlot.widthAnchor.constraint(equalToConstant: Self.railFooterIconWidth),
            iconSlot.heightAnchor.constraint(equalToConstant: Self.railFooterIconWidth),
            iconView.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
        ])
        return row
    }

    @objc private func languageClicked() {
        onOpenLanguage?()
    }

    @objc private func helpClicked() {
        if helpSheet != nil { return }
        guard let host = view.window else { return }
        let sheet = RulesHelpSheetController()
        helpSheet = sheet
        sheet.onDismiss = { [weak self] in
            self?.helpSheet = nil
        }
        sheet.present(over: host)
    }
}

final class NavItemButton: NSButton {
    var page: PageID = .rules
    private var label: String
    var isActive = false {
        didSet { if oldValue != isActive { updateStyle() } }
    }

    init(icon: String, title: String) {
        label = title
        super.init(frame: .zero)
        cell = PaddedNavCell(textCell: title)
        self.title = title
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 14, weight: .medium)
        imagePosition = .imageLeading
        alignment = .left
        isBordered = false
        focusRingType = .exterior
        wantsLayer = true
        layer?.cornerRadius = 7
        setAccessibilityLabel(title)
        updateStyle()
        heightAnchor.constraint(equalToConstant: 36).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    func setTitle(_ title: String) {
        label = title
        setAccessibilityLabel(title)
        updateStyle()
    }

    private func updateStyle() {
        let ink = isActive ? NSColor.white : LPTheme.railSecondary
        contentTintColor = ink
        attributedTitle = NSAttributedString(string: "\u{2002}\(label)", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: isActive ? .semibold : .medium),
            .foregroundColor: ink,
        ])
        layer?.backgroundColor = (isActive ? LPTheme.railSelected : .clear).cgColor
        setAccessibilityValue(isActive ? L10n.text("nav.current_page") : nil)
    }
}

private final class PaddedNavCell: NSButtonCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame.insetBy(dx: 10, dy: 0), in: controlView)
    }
}
