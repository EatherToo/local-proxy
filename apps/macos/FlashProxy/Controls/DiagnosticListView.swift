import AppKit

final class DiagnosticListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var diagnostics: [DiagnosticDTO] = [] {
        didSet { table.reloadData() }
    }
    var onSelect: ((DiagnosticDTO) -> Void)?
    private let table = NSTableView()
    private let scroll = NSScrollView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("diagnostic"))
        column.title = L10n.text("save.invalid")
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelection)
        table.setAccessibilityLabel(L10n.text("save.invalid"))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func numberOfRows(in tableView: NSTableView) -> Int { diagnostics.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = diagnostics[row]
        let field = NSTextField(labelWithString: "\(item.severity)  \(item.message)")
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel("\(item.severity) \(item.message)")
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0, row < diagnostics.count else { return }
        onSelect?(diagnostics[row])
    }

    @objc private func openSelection() {
        let row = table.selectedRow
        guard row >= 0, row < diagnostics.count else { return }
        onSelect?(diagnostics[row])
    }
}
