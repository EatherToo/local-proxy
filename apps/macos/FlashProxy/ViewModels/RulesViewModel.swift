import Foundation

@MainActor
public final class RulesViewModel {
    public private(set) var draft: DraftState
    public private(set) var isApplying = false
    public private(set) var needsReload = false
    public private(set) var message = ""
    public private(set) var selectedGroupID: String
    private var baseline: ConfigV2
    private var unconfirmed: (command: Command, generation: UInt64)?
    // The field can temporarily contain an incomplete number. It is not a
    // ConfigV2 value until editing ends or Apply takes its one draft snapshot.
    private var pendingPortText: String?
    private var pendingProxyPortText: String?
    public var portText: String { pendingPortText ?? String(draft.candidate.modeB.localPort) }
    public var proxyPortText: String { pendingProxyPortText ?? String(draft.candidate.modeA.proxyPort) }
    public var appliedConfig: ConfigV2 { baseline }
    public var selectedGroup: RuleGroup? {
        draft.candidate.ruleGroups.first(where: { $0.id == selectedGroupID })
    }
    public var appliedGroupEnabled: Bool {
        baseline.ruleGroups.first(where: { $0.id == selectedGroupID })?.enabled ?? false
    }
    private var invalidPort: Bool {
        if let pendingPortText, Self.port(from: pendingPortText) == nil { return true }
        if let pendingProxyPortText, Self.port(from: pendingProxyPortText) == nil { return true }
        return false
    }
    private var composing = false
    public var canApply: Bool { draft.dirty && !isApplying && !composing && !needsReload && !invalidPort }
    public var onChange: ((DraftState) -> Void)?
    // Only an explicit load or a local port rewrite changes text outside the text view.
    public var onContentChange: (() -> Void)?
    public var onPortInUse: (() -> Void)?
    private var changeListeners: [(DraftState) -> Void] = []
    private var contentListeners: [() -> Void] = []
    private var portInUseListeners: [() -> Void] = []

    public func addChangeListener(_ listener: @escaping (DraftState) -> Void) { changeListeners.append(listener) }
    public func addContentListener(_ listener: @escaping () -> Void) { contentListeners.append(listener) }
    public func addPortInUseListener(_ listener: @escaping () -> Void) { portInUseListeners.append(listener) }

    private func notifyChange() {
        onChange?(draft)
        for listener in changeListeners { listener(draft) }
    }

    private func notifyContent() {
        onContentChange?()
        for listener in contentListeners { listener() }
    }

    private func notifyPortInUse() {
        onPortInUse?()
        for listener in portInUseListeners { listener() }
    }

    public var validateHandler: ((ValidateBody) async -> ValidateResult?)?
    public var applyHandler: ((Command) async -> CommandOutcome)?
    public var reloadHandler: (() async -> ConfigV2?)?

    public init(config: ConfigV2) {
        baseline = config
        draft = DraftState(baseRevision: config.revision, candidate: config)
        selectedGroupID = config.ruleGroups.first?.id ?? "default"
    }

    public func selectGroup(_ id: String) {
        guard draft.candidate.ruleGroups.contains(where: { $0.id == id }) else { return }
        guard selectedGroupID != id else { return }
        selectedGroupID = id
        composing = false
        notifyContent()
        notifyChange()
    }

    public func editSelectedRules(_ text: String, composing: Bool) {
        self.composing = composing
        guard let idx = draft.candidate.indexOfGroup(id: selectedGroupID) else { return }
        draft.candidate.ruleGroups[idx].rulesText = text
        changed()
    }

    /// Compatibility shim for older call sites / tests that still pass ProxyMode.
    public func edit(mode: ProxyMode, text: String, composing: Bool) {
        _ = mode
        editSelectedRules(text, composing: composing)
    }

    public func setGroupEnabled(_ id: String, enabled: Bool) {
        guard let idx = draft.candidate.indexOfGroup(id: id) else { return }
        guard draft.candidate.ruleGroups[idx].enabled != enabled else { return }
        draft.candidate.ruleGroups[idx].enabled = enabled
        changed()
    }

    public func addGroup(name: String? = nil) {
        var n = 1
        var candidate = name ?? "Group \(n)"
        let existing = Set(draft.candidate.ruleGroups.map(\.name))
        while existing.contains(candidate) {
            n += 1
            candidate = name ?? "Group \(n)"
        }
        let group = RuleGroup(id: RuleGroup.newID(), name: candidate, enabled: true, rulesText: "")
        draft.candidate.ruleGroups.append(group)
        selectedGroupID = group.id
        changed()
        notifyContent()
    }

    @discardableResult
    public func renameGroup(_ id: String, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let idx = draft.candidate.indexOfGroup(id: id) else { return false }
        if draft.candidate.ruleGroups.contains(where: { $0.id != id && $0.name == trimmed }) {
            return false
        }
        guard draft.candidate.ruleGroups[idx].name != trimmed else { return true }
        draft.candidate.ruleGroups[idx].name = trimmed
        changed()
        notifyContent()
        return true
    }

    @discardableResult
    public func deleteGroup(_ id: String) -> Bool {
        guard draft.candidate.ruleGroups.count > 1 else { return false }
        guard let idx = draft.candidate.indexOfGroup(id: id) else { return false }
        draft.candidate.ruleGroups.remove(at: idx)
        if selectedGroupID == id {
            selectedGroupID = draft.candidate.ruleGroups[min(idx, draft.candidate.ruleGroups.count - 1)].id
        }
        changed()
        notifyContent()
        return true
    }

    // Let a port-only edit enable Apply immediately. Rewrite rule prefixes once,
    // when the field commits, rather than on every intermediate digit.
    func stagePort(_ text: String) {
        guard text != pendingPortText else { return }
        pendingPortText = text
        changed()
    }

    func stageProxyPort(_ text: String) {
        guard text != pendingProxyPortText else { return }
        pendingProxyPortText = text
        changed()
    }

    private static func port(from text: String) -> UInt16? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = UInt16(text), value >= 1024 else { return nil }
        return value
    }

    public func editPort(_ text: String, undoManager: UndoManager? = nil) {
        guard let value = Self.port(from: text) else { stagePort(text); return }
        let hadInput = pendingPortText != nil
        pendingPortText = nil
        let oldPort = draft.candidate.modeB.localPort
        guard value != oldPort else {
            if hadInput { changed(dirty: draft.candidate != baseline) }
            return
        }
        let snapshot = rewriteAllGroups(from: Int(oldPort), to: Int(value))
        setPort(value, groups: snapshot.groups, affected: snapshot.affected, undoManager: undoManager)
    }

    /// Mode A proxy port is a bind preference only — never rewrite rules text.
    public func editProxyPort(_ text: String, undoManager: UndoManager? = nil) {
        guard let value = Self.port(from: text) else { stageProxyPort(text); return }
        let hadInput = pendingProxyPortText != nil
        pendingProxyPortText = nil
        let old = draft.candidate.modeA.proxyPort
        guard value != old else {
            if hadInput { changed(dirty: draft.candidate != baseline) }
            return
        }
        setProxyPort(value, undoManager: undoManager)
    }

    private func rewriteAllGroups(from oldPort: Int, to newPort: Int) -> (groups: [RuleGroup], affected: Int) {
        var groups = draft.candidate.ruleGroups
        var affected = 0
        for i in groups.indices {
            let result = DiagnosticRange.replaceLoopbackPort(in: groups[i].rulesText, from: oldPort, to: newPort)
            groups[i].rulesText = result.text
            affected += result.affected
        }
        return (groups, affected)
    }

    private func setPort(_ value: UInt16, groups: [RuleGroup], affected: Int, undoManager: UndoManager?) {
        let oldPort = draft.candidate.modeB.localPort
        let oldGroups = draft.candidate.ruleGroups
        let previousCount = draft.portAffectedLines
        let restore: @MainActor @Sendable (RulesViewModel) -> Void = { [weak undoManager] model in
            guard model.draft.candidate.modeB.localPort == value,
                  model.draft.candidate.ruleGroups == groups else { return }
            model.setPort(oldPort, groups: oldGroups, affected: previousCount, undoManager: undoManager)
        }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { restore(model) }
        }
        pendingPortText = nil
        draft.candidate.ruleGroups = groups
        draft.candidate.modeB.localPort = value
        draft.portAffectedLines = affected
        changed(dirty: draft.candidate != baseline)
        notifyContent()
    }

    private func setProxyPort(_ value: UInt16, undoManager: UndoManager?) {
        let old = draft.candidate.modeA.proxyPort
        let restore: @MainActor @Sendable (RulesViewModel) -> Void = { [weak undoManager] model in
            guard model.draft.candidate.modeA.proxyPort == value else { return }
            model.setProxyPort(old, undoManager: undoManager)
        }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { restore(model) }
        }
        pendingProxyPortText = nil
        draft.candidate.modeA.proxyPort = value
        changed(dirty: draft.candidate != baseline)
        notifyContent()
    }

    /// Tray / external config apply: keep local dirty fields, sync revision + system_proxy_enabled.
    public func incorporateApplied(_ config: ConfigV2) {
        baseline = config
        draft.baseRevision = config.revision
        draft.candidate.revision = config.revision
        draft.candidate.modeA.systemProxyEnabled = config.modeA.systemProxyEnabled
        draft.dirty = draft.candidate != baseline
        needsReload = false
        unconfirmed = nil
        if !draft.dirty { message = "" }
        ensureSelection()
        notifyChange()
    }

    public func setCORS(mode: ProxyMode, enabled: Bool) {
        switch mode {
        case .a: draft.candidate.modeA.injectCORS = enabled
        case .b: draft.candidate.modeB.injectCORS = enabled
        }
        changed()
    }

    public func setSystemProxy(_ enabled: Bool) {
        draft.candidate.modeA.systemProxyEnabled = enabled
        changed()
    }

    private func changed(dirty: Bool = true) {
        draft.generation += 1
        draft.dirty = dirty
        draft.valid = nil
        draft.diagnostics = []
        draft.preview = []
        if !needsReload { message = invalidPort ? L10n.text("error.port_out_of_range") : "" }
        notifyChange()
    }

    public func noteModeIntent(_ mode: ProxyMode, enabled: Bool) {
        switch mode {
        case .a: draft.candidate.modeA.enabled = enabled
        case .b: draft.candidate.modeB.enabled = enabled
        }
    }

    private func ensureSelection() {
        if draft.candidate.ruleGroups.contains(where: { $0.id == selectedGroupID }) { return }
        selectedGroupID = draft.candidate.ruleGroups.first?.id ?? "default"
    }

    /// Connection can finish after the first keystroke. Keep those local fields,
    /// but take the real revision and untouched fields from the first snapshot.
    func loadKeepingEdits(_ config: ConfigV2) {
        guard draft.dirty else { acceptRemote(config); return }
        let placeholder = baseline
        let local = draft.candidate
        var merged = config
        if local.modeA.injectCORS != placeholder.modeA.injectCORS { merged.modeA.injectCORS = local.modeA.injectCORS }
        if local.modeB.injectCORS != placeholder.modeB.injectCORS { merged.modeB.injectCORS = local.modeB.injectCORS }
        if local.modeA.systemProxyEnabled != placeholder.modeA.systemProxyEnabled {
            merged.modeA.systemProxyEnabled = local.modeA.systemProxyEnabled
        }
        if local.modeA.proxyPort != placeholder.modeA.proxyPort { merged.modeA.proxyPort = local.modeA.proxyPort }
        let localPort = local.modeB.localPort
        if localPort != placeholder.modeB.localPort { merged.modeB.localPort = localPort }

        let groupsOnlyPortRewrite = rewriteGroups(
            placeholder.ruleGroups,
            from: Int(placeholder.modeB.localPort),
            to: Int(localPort)
        ).groups
        let keepLocalGroups = local.ruleGroups != groupsOnlyPortRewrite
        let sourceGroups = keepLocalGroups ? local.ruleGroups : config.ruleGroups
        let rewrite = rewriteGroups(sourceGroups, from: Int(keepLocalGroups ? localPort : config.modeB.localPort), to: Int(merged.modeB.localPort))
        merged.ruleGroups = rewrite.groups
        if Int(keepLocalGroups ? localPort : config.modeB.localPort) != Int(merged.modeB.localPort) {
            draft.portAffectedLines = rewrite.affected
        }
        draft.candidate = merged
        baseline = config
        draft.baseRevision = config.revision
        draft.generation += 1
        needsReload = false
        unconfirmed = nil
        message = invalidPort ? L10n.text("error.port_out_of_range") : ""
        ensureSelection()
        notifyContent()
        notifyChange()
    }

    private func rewriteGroups(_ groups: [RuleGroup], from oldPort: Int, to newPort: Int) -> (groups: [RuleGroup], affected: Int) {
        var next = groups
        var affected = 0
        for i in next.indices {
            let result = DiagnosticRange.replaceLoopbackPort(in: next[i].rulesText, from: oldPort, to: newPort)
            next[i].rulesText = result.text
            affected += result.affected
        }
        return (next, affected)
    }

    public func acceptRemote(_ config: ConfigV2) {
        baseline = config
        draft = DraftState(baseRevision: config.revision, candidate: config, generation: draft.generation + 1)
        pendingPortText = nil
        pendingProxyPortText = nil
        composing = false
        needsReload = false
        unconfirmed = nil
        message = ""
        ensureSelection()
        notifyContent()
        notifyChange()
    }

    public func reloadAfterConflict(keepingEdits: Bool) async {
        guard needsReload, !isApplying else { return }
        let generation = draft.generation
        if let latest = await reloadHandler?(), generation == draft.generation {
            if keepingEdits { loadKeepingEdits(latest) } else { acceptRemote(latest) }
        } else if generation == draft.generation {
            message = L10n.text("connection.unavailable")
            notifyChange()
        }
    }

    public func applyNow() async {
        guard canApply else { return }
        if let text = pendingProxyPortText {
            editProxyPort(text)
            guard canApply else { return }
        }
        if let text = pendingPortText {
            editPort(text)
            guard canApply else { return }
        }
        isApplying = true
        message = ""
        notifyChange()
        defer { isApplying = false; notifyChange() }
        if let pending = unconfirmed {
            guard case let .applyConfig(body) = pending.command.kind,
                  let latest = await reloadHandler?() else {
                message = L10n.text("rules.retry_unconfirmed")
                return
            }
            if latest.revision != body.baseRevision {
                if body.baseRevision != UInt64.max, latest.revision == body.baseRevision + 1,
                   latest == body.candidate.withRevision(latest.revision) {
                    acknowledge(latest, generation: pending.generation)
                } else {
                    unconfirmed = nil
                    needsReload = true
                    message = L10n.text("error.revision_conflict")
                }
                return
            }
            await submit(pending.command, generation: pending.generation)
            return
        }
        let generation = draft.generation
        let body = ValidateBody(baseRevision: draft.baseRevision, draftID: "ui:\(generation)", candidate: draft.candidate)
        guard let result = await validateHandler?(body) else {
            message = L10n.text("rules.validate_failed")
            return
        }
        guard generation == draft.generation, result.draftID == body.draftID else { return }
        if result.staleBase || result.currentRevision != body.baseRevision {
            needsReload = true
            message = L10n.text("error.revision_conflict")
            return
        }
        draft.diagnostics = result.diagnostics
        draft.preview = result.preview
        draft.valid = result.valid
        guard result.valid else {
            let d = result.diagnostics.first(where: { $0.severity == "error" })
            let whereText = [d?.mode?.uppercased(), d?.line.map { String(format: L10n.text("rules.line_n"), $0) }].compactMap { $0 }.joined(separator: " ")
            message = [whereText, d?.message ?? L10n.text("error.config_invalid")].filter { !$0.isEmpty }.joined(separator: "：")
            return
        }
        let submission = ApplyBody(baseRevision: body.baseRevision, candidate: body.candidate)
        guard let encoded = try? ControlJSON.encoder.encode(submission) else {
            message = L10n.text("connection.unavailable")
            return
        }
        await submit(Command(kind: .applyConfig(submission), bodyHash: SHA256Hex.of(encoded)), generation: generation)
    }

    private func submit(_ command: Command, generation: UInt64) async {
        guard let handler = applyHandler, case let .applyConfig(submission) = command.kind else {
            message = L10n.text("connection.unavailable")
            return
        }
        let outcome = await handler(command)
        unconfirmed = nil
        switch outcome {
        case let .succeeded(revision, _):
            acknowledge(submission.candidate.withRevision(revision), generation: generation)
        case let .conflict(code, _, _, detail):
            needsReload = code != "port_in_use"
            message = PhaseText.error(code: code, message: detail)
            if code == "port_in_use", generation == draft.generation { notifyPortInUse() }
        case let .pendingConfirmation(key, _):
            var retry = command
            retry.idempotencyKey = key
            unconfirmed = (retry, generation)
            message = L10n.text("rules.retry_unconfirmed")
        case let .failed(code, _, _, detail):
            message = PhaseText.error(code: code, message: detail)
        }
    }

    private func acknowledge(_ saved: ConfigV2, generation: UInt64) {
        baseline = saved
        unconfirmed = nil
        draft.baseRevision = saved.revision
        draft.candidate.revision = saved.revision
        draft.dirty = draft.generation != generation
        if !draft.dirty { message = "\(L10n.text("save.applied")) · v\(saved.revision)" }
    }
}
