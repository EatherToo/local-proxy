import AppKit

@MainActor
final class RulesViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    let rules: RulesViewModel
    private let modes: ModeViewModel
    private let certificates: CertificateViewModel
    private let chipA: ModeToolbarChip
    private let chipB: ModeToolbarChip
    private let groupTable = NSTableView()
    private let editor = EmbeddedRuleEditor()
    private let applyButton = NSButton(title: L10n.text("rules.apply"), target: nil, action: nil)
    private let reloadButton = NSButton(title: L10n.text("rules.conflict"), target: nil, action: nil)
    private let applyStatus = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let statusIcon = NSImageView()
    private let addGroupButton = NSButton(title: L10n.text("group.add"), target: nil, action: nil)
    private let renameGroupButton = NSButton(title: L10n.text("group.rename"), target: nil, action: nil)
    private let deleteGroupButton = NSButton(title: L10n.text("group.delete"), target: nil, action: nil)
    private let groupHeader = NSTextField(labelWithString: L10n.text("group.title"))
    private var lastSymbol = ""
    private var certificateSheet: CertificateSheetController?
    private var settingsSheet: ModeSettingsSheetController?
    private var lastDiagnostics = [DiagnosticDTO]()
    private var lastPreview = [RulePreview]()
    private var suppressGroupSelection = false

    init(rules: RulesViewModel, modes: ModeViewModel, certificates: CertificateViewModel) {
        self.rules = rules
        self.modes = modes
        self.certificates = certificates
        chipA = ModeToolbarChip(mode: .a)
        chipB = ModeToolbarChip(mode: .b)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        root.appearance = NSAppearance(named: .aqua)
        root.wantsLayer = true
        root.layer?.backgroundColor = LPTheme.bg.cgColor
        root.identifier = NSUserInterfaceItemIdentifier("RulesPage")
        view = root

        chipA.onIntentChange = { [weak self] value in self?.toggle(.a, value) }
        chipB.onIntentChange = { [weak self] value in self?.toggle(.b, value) }
        chipA.onSettings = { [weak self] in self?.showSettings(for: .a) }
        chipB.onSettings = { [weak self] in self?.showSettings(for: .b) }

        let modeBar = NSStackView(views: [chipA, chipB])
        modeBar.orientation = .horizontal
        modeBar.distribution = .fillEqually
        modeBar.spacing = 10
        modeBar.alignment = .centerY
        modeBar.identifier = .init("ModeToolbar")
        modeBar.translatesAutoresizingMaskIntoConstraints = false

        groupHeader.font = .systemFont(ofSize: 12, weight: .semibold)
        groupHeader.textColor = LPTheme.sub
        groupHeader.setContentHuggingPriority(.required, for: .vertical)
        groupHeader.setContentCompressionResistancePriority(.required, for: .vertical)
        configureGroupTable()
        let groupScroll = NSScrollView()
        groupScroll.identifier = .init("RuleGroupList")
        groupScroll.hasVerticalScroller = true
        groupScroll.hasHorizontalScroller = false
        groupScroll.autohidesScrollers = true
        groupScroll.scrollerStyle = .overlay
        groupScroll.borderType = .noBorder
        groupScroll.drawsBackground = false
        groupScroll.wantsLayer = true
        groupScroll.layer?.cornerRadius = 6
        groupScroll.layer?.borderWidth = 1
        groupScroll.layer?.borderColor = LPTheme.line.cgColor
        groupScroll.layer?.backgroundColor = NSColor.white.cgColor
        groupScroll.documentView = groupTable
        groupScroll.translatesAutoresizingMaskIntoConstraints = false
        groupScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        groupScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        addGroupButton.target = self
        addGroupButton.action = #selector(addGroup)
        addGroupButton.bezelStyle = .rounded
        addGroupButton.controlSize = .small
        addGroupButton.identifier = .init("RuleGroupAdd")
        renameGroupButton.target = self
        renameGroupButton.action = #selector(renameGroup)
        renameGroupButton.bezelStyle = .rounded
        renameGroupButton.controlSize = .small
        deleteGroupButton.target = self
        deleteGroupButton.action = #selector(deleteGroup)
        deleteGroupButton.bezelStyle = .rounded
        deleteGroupButton.controlSize = .small
        let groupActions = NSStackView(views: [addGroupButton, renameGroupButton, deleteGroupButton])
        groupActions.spacing = 4
        groupActions.translatesAutoresizingMaskIntoConstraints = false
        groupActions.setContentHuggingPriority(.required, for: .vertical)
        groupActions.setContentCompressionResistancePriority(.required, for: .vertical)

        let left = NSStackView(views: [groupHeader, groupScroll, groupActions])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 6
        left.distribution = .fill
        left.identifier = .init("RuleGroupSidebar")
        left.translatesAutoresizingMaskIntoConstraints = false

        editor.identifier = .init("RulesEditor")
        editor.setRuleAccessibilityLabel(L10n.text("rules.editor_a11y"))
        editor.onText = { [weak self] text, composing in
            self?.rules.editSelectedRules(text, composing: composing)
        }
        editor.translatesAutoresizingMaskIntoConstraints = false

        let body = NSStackView(views: [left, editor])
        body.orientation = .horizontal
        body.alignment = .top
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false

        applyButton.target = self
        applyButton.action = #selector(applyRules)
        applyButton.identifier = NSUserInterfaceItemIdentifier("ApplyRules")
        applyButton.bezelStyle = .rounded
        applyButton.controlSize = .large
        applyButton.bezelColor = LPTheme.primary
        applyButton.keyEquivalent = "\r"
        applyButton.keyEquivalentModifierMask = [.command]
        applyButton.toolTip = L10n.text("rules.apply_tooltip")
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
        actions.edgeInsets = .init(top: 8, left: 16, bottom: 8, right: 16)
        actions.wantsLayer = true
        actions.layer?.backgroundColor = LPTheme.card.cgColor
        actions.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(modeBar)
        root.addSubview(body)
        root.addSubview(actions)
        root.addSubview(divider)
        NSLayoutConstraint.activate([
            modeBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            modeBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            modeBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),

            body.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            body.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            body.topAnchor.constraint(equalTo: modeBar.bottomAnchor, constant: 8),
            body.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -8),

            left.widthAnchor.constraint(equalToConstant: 140),
            left.heightAnchor.constraint(equalTo: body.heightAnchor),
            groupScroll.widthAnchor.constraint(equalTo: left.widthAnchor),
            editor.heightAnchor.constraint(equalTo: body.heightAnchor),
            editor.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -148),

            actions.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            actions.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            actions.heightAnchor.constraint(equalToConstant: 54),
            applyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 92),
            divider.topAnchor.constraint(equalTo: actions.topAnchor),
            divider.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
        ])

        rules.addChangeListener { [weak self] _ in self?.renderApplyStatus(); self?.reloadGroupTable() }
        rules.addContentListener { [weak self] in self?.loadDraftIntoEditors() }
        rules.addPortInUseListener { [weak self] in
            guard let self else { return }
            let proxyDirty = self.rules.draft.candidate.modeA.proxyPort != self.rules.appliedConfig.modeA.proxyPort
            let localDirty = self.rules.draft.candidate.modeB.localPort != self.rules.appliedConfig.modeB.localPort
            if proxyDirty {
                self.showSettings(for: .a, focusPort: true)
            } else if localDirty {
                self.showSettings(for: .b, focusPort: true)
            }
        }
        _ = modes.observe { [weak self] in self?.renderRuntime() }
        loadDraftIntoEditors()
        renderApplyStatus()
        reloadGroupTable()
        renderRuntime()
    }

    private func configureGroupTable() {
        let column = NSTableColumn(identifier: .init("group"))
        column.title = L10n.text("group.column")
        column.width = 120
        groupTable.addTableColumn(column)
        groupTable.headerView = nil
        groupTable.allowsEmptySelection = false
        groupTable.allowsMultipleSelection = false
        groupTable.rowHeight = 26
        groupTable.style = .plain
        groupTable.usesAlternatingRowBackgroundColors = false
        groupTable.focusRingType = .exterior
        groupTable.delegate = self
        groupTable.dataSource = self
        groupTable.target = self
        groupTable.doubleAction = #selector(renameGroup)
        groupTable.identifier = .init("RuleGroupTable")
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rules.draft.candidate.ruleGroups.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let groups = rules.draft.candidate.ruleGroups
        guard row >= 0, row < groups.count else { return nil }
        let group = groups[row]
        let cell = NSTableCellView()
        let dot = NSImageView()
        dot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        dot.symbolConfiguration = .init(pointSize: 6, weight: .regular)
        let applied = rules.appliedConfig.ruleGroups.first(where: { $0.id == group.id })?.enabled == true
        dot.contentTintColor = applied ? LPTheme.primary : LPTheme.line
        let name = NSTextField(labelWithString: group.name)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        let toggle = NSSwitch()
        toggle.controlSize = .mini
        toggle.state = group.enabled ? .on : .off
        toggle.identifier = .init("RuleGroupEnable.\(group.id)")
        toggle.target = self
        toggle.action = #selector(groupEnableChanged(_:))
        toggle.tag = row
        let rowView = NSStackView(views: [dot, name, NSView(), toggle])
        rowView.orientation = .horizontal
        rowView.alignment = .centerY
        rowView.spacing = 6
        rowView.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(rowView)
        NSLayoutConstraint.activate([
            rowView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            rowView.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            rowView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppressGroupSelection else { return }
        let row = groupTable.selectedRow
        let groups = rules.draft.candidate.ruleGroups
        guard row >= 0, row < groups.count else { return }
        rules.selectGroup(groups[row].id)
        loadDraftIntoEditors()
    }

    @objc private func groupEnableChanged(_ sender: NSSwitch) {
        let groups = rules.draft.candidate.ruleGroups
        guard sender.tag >= 0, sender.tag < groups.count else { return }
        rules.setGroupEnabled(groups[sender.tag].id, enabled: sender.state == .on)
    }

    private func reloadGroupTable() {
        suppressGroupSelection = true
        groupTable.reloadData()
        if let idx = rules.draft.candidate.indexOfGroup(id: rules.selectedGroupID) {
            groupTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        }
        suppressGroupSelection = false
        deleteGroupButton.isEnabled = rules.draft.candidate.ruleGroups.count > 1
    }

    private func renderApplyStatus() {
        var text = rules.isApplying ? L10n.text("rules.applying") : (!rules.message.isEmpty ? rules.message : (rules.draft.dirty ? L10n.text("rules.dirty") : L10n.text("rules.clean")))
        if !rules.isApplying && rules.message.isEmpty && rules.draft.dirty && rules.draft.portAffectedLines > 0 {
            text += String(format: L10n.text("rules.port_lines_updated"), rules.draft.portAffectedLines)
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
            let gid = rules.selectedGroupID
            editor.setDiagnostics(
                diagnostics.filter { $0.groupID == nil || $0.groupID == gid },
                preview: preview
            )
        }
    }

    func applyLocalization() {
        groupHeader.stringValue = L10n.text("group.title")
        addGroupButton.title = L10n.text("group.add")
        renameGroupButton.title = L10n.text("group.rename")
        deleteGroupButton.title = L10n.text("group.delete")
        applyButton.title = L10n.text("rules.apply")
        applyButton.toolTip = L10n.text("rules.apply_tooltip")
        reloadButton.title = L10n.text("rules.conflict")
        editor.setRuleAccessibilityLabel(L10n.text("rules.editor_a11y"))
        groupTable.tableColumns.first?.title = L10n.text("group.column")
        chipA.applyLocalization()
        chipB.applyLocalization()
        renderApplyStatus()
        renderRuntime()
    }

    func renderRuntime() {
        chipA.updateRuntime(phase: modes.phase(for: .a), enabled: modes.intent(for: .a),
                            pending: modes.isPending(.a), proxyState: modes.systemProxyA,
                            fault: modes.faultText(for: .a))
        chipB.updateRuntime(phase: modes.phase(for: .b), enabled: modes.intent(for: .b),
                            pending: modes.isPending(.b), fault: modes.faultText(for: .b))
    }

    private func loadDraftIntoEditors() {
        let draft = rules.draft
        let text = rules.selectedGroup?.rulesText ?? ""
        let gid = rules.selectedGroupID
        editor.setTextIfNeeded(text)
        editor.setDiagnostics(
            draft.diagnostics.filter { $0.groupID == nil || $0.groupID == gid },
            preview: draft.preview
        )
        reloadGroupTable()
        renderRuntime()
    }

    @objc private func applyRules() {
        _ = view.window?.makeFirstResponder(nil)
        Task { await rules.applyNow() }
    }

    @objc private func reloadRules() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("rules.conflict_title")
        alert.informativeText = L10n.text("rules.conflict_body")
        alert.addButton(withTitle: L10n.text("rules.keep_draft"))
        alert.addButton(withTitle: L10n.text("rules.discard_draft"))
        alert.addButton(withTitle: L10n.text("cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            Task { await self.rules.reloadAfterConflict(keepingEdits: response == .alertFirstButtonReturn) }
        }
    }

    @objc private func addGroup() {
        rules.addGroup()
        loadDraftIntoEditors()
    }

    @objc private func renameGroup() {
        guard let group = rules.selectedGroup, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("group.rename_prompt")
        alert.informativeText = L10n.text("group.rename_unique")
        alert.addButton(withTitle: L10n.text("confirm"))
        alert.addButton(withTitle: L10n.text("cancel"))
        let field = NSTextField(string: group.name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            if !self.rules.renameGroup(group.id, to: field.stringValue) {
                let fail = NSAlert()
                fail.messageText = L10n.text("group.rename_fail")
                fail.informativeText = L10n.text("group.rename_fail_body")
                fail.beginSheetModal(for: window)
            } else {
                self.reloadGroupTable()
            }
        }
    }

    @objc private func deleteGroup() {
        guard let group = rules.selectedGroup, let window = view.window else { return }
        guard rules.draft.candidate.ruleGroups.count > 1 else { return }
        let alert = NSAlert()
        alert.messageText = L10n.format("group.delete_confirm_title", group.name)
        alert.informativeText = L10n.text("group.delete_body")
        alert.addButton(withTitle: L10n.text("delete"))
        alert.addButton(withTitle: L10n.text("cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            _ = self.rules.deleteGroup(group.id)
            self.loadDraftIntoEditors()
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

    private func showSettings(for mode: ProxyMode, focusPort: Bool = false) {
        guard settingsSheet == nil, let parent = view.window else { return }
        let sheet = ModeSettingsSheetController(mode: mode, rules: rules, certificates: certificates)
        sheet.onDismiss = { [weak self] in
            self?.settingsSheet = nil
        }
        sheet.onOpenCertificate = { [weak self] in
            self?.showCertificate()
        }
        settingsSheet = sheet
        sheet.present(over: parent)
        if focusPort {
            DispatchQueue.main.async { _ = sheet.focusPort() }
        }
    }

    private func showCertificate() {
        guard certificateSheet == nil else { return }
        let parent = settingsSheet?.window?.sheetParent ?? view.window
        guard let parent else { return }
        let sheet = CertificateSheetController(model: certificates)
        sheet.onDismiss = { [weak self] in
            self?.certificateSheet = nil
        }
        certificateSheet = sheet
        sheet.present(over: parent)
    }

    var test_editor: EmbeddedRuleEditor { editor }
    var test_chipA: ModeToolbarChip { chipA }
    var test_chipB: ModeToolbarChip { chipB }
}
