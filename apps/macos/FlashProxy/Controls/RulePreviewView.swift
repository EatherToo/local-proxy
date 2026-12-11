import AppKit

final class RulePreviewView: NSView {
    var onCompose: ((String, String, String) -> Void)?
    private let summary = NSTextField(wrappingLabelWithString: L10n.text("preview.draft"))
    private let pathField = NSTextField()
    private let queryField = NSTextField()
    private let result = NSTextField(wrappingLabelWithString: "")
    private var selectedRuleID: String?
    private var applied = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pathField.placeholderString = L10n.text("preview.path")
        queryField.placeholderString = L10n.text("preview.query")
        pathField.setAccessibilityLabel(L10n.text("preview.path"))
        queryField.setAccessibilityLabel(L10n.text("preview.query"))
        let button = NSButton(title: L10n.text("preview.compose"), target: self, action: #selector(compose))
        let row = NSStackView(views: [pathField, queryField, button])
        row.orientation = .horizontal
        let stack = NSStackView(views: [summary, row, result])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func render(preview: [RulePreview], applied: Bool) {
        self.applied = applied
        selectedRuleID = preview.first(where: \.effective)?.ruleID ?? preview.first?.ruleID
        if preview.isEmpty {
            summary.stringValue = L10n.text("preview.draft")
        } else {
            let lines = preview.map { item in
                let mark = item.effective ? L10n.text("preview.mark_effective") : L10n.text("preview.mark_overridden")
                return "\(item.sourceLine) \(item.mode) \(mark) \(item.entryURL) → \(item.backendURL)"
            }
            summary.stringValue = lines.joined(separator: "\n")
        }
        if !applied {
            result.stringValue = L10n.text("preview.draft")
        }
    }

    func show(outcome: ComposeOutcome) {
        if outcome.expired {
            result.stringValue = L10n.text("preview.draft")
            return
        }
        let note = outcome.available ? outcome.entryURL : "\(outcome.entryURL) \(L10n.text("preview.unavailable"))"
        result.stringValue = note
    }

    @objc private func compose() {
        guard applied, let selectedRuleID else { return }
        onCompose?(selectedRuleID, pathField.stringValue, queryField.stringValue)
    }
}
