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
    private var languageButton: NSButton!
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
        let connection = NSStackView(views: [connectionDot, connectionLabel])
        connection.spacing = 7
        updateConnection(store.state.connection)
        store.observe { [weak self] in self?.updateConnection($0.connection) }

        let language = NSButton(title: L10n.text("nav.language"), target: self, action: #selector(languageClicked))
        language.bezelStyle = .inline
        language.controlSize = .regular
        language.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        language.imagePosition = .imageLeading
        language.contentTintColor = LPTheme.railSecondary
        language.font = .systemFont(ofSize: 12, weight: .medium)
        language.isBordered = false
        language.setButtonType(.momentaryChange)
        language.setAccessibilityLabel(L10n.text("menu.language"))
        language.identifier = .init("Nav.language")
        languageButton = language

        for item in [brand, section, navStack, language, connection] as [NSView] {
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
            language.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            language.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -10),
            language.bottomAnchor.constraint(equalTo: connection.topAnchor, constant: -10),
            connection.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            connection.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -19),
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
        languageButton?.title = L10n.text("nav.language")
        languageButton?.setAccessibilityLabel(L10n.text("menu.language"))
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

    @objc private func languageClicked() {
        onOpenLanguage?()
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
