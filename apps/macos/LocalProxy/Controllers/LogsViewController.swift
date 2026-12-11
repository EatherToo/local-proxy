import AppKit

@MainActor
final class LogsViewController: NSViewController {
    private let logs: LogsViewModel
    private let textView = NSTextView()
    private let clearButton = NSButton(title: "清空", target: nil, action: nil)

    init(logs: LogsViewModel) {
        self.logs = logs
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = LPTheme.bg.cgColor
        view.identifier = NSUserInterfaceItemIdentifier("LogsPage")

        let card = LPCardView()
        let heading = WorkspaceHeading("连接日志", subtitle: "按时间查看内核事件与错误信息。")
        heading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(heading)
        let title = NSTextField(labelWithString: "事件记录")
        title.font = LPTheme.cardTitle
        let spacer = NSView()
        clearButton.bezelStyle = .rounded
        clearButton.controlSize = .regular
        clearButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        clearButton.imagePosition = .imageLeading
        clearButton.target = self
        clearButton.action = #selector(clearRequested)
        clearButton.setAccessibilityLabel("清空")
        let head = NSStackView(views: [title, spacer, clearButton])
        head.orientation = .horizontal

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = LPTheme.logText
        textView.font = LPTheme.monoSmall
        textView.textContainerInset = NSSize(width: 14, height: 12)

        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.backgroundColor = LPTheme.logBG.cgColor
        scroll.layer?.cornerRadius = 8
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        let stack = NSStackView(views: [head, scroll])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            head.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])

        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            card.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
            card.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 14),
            card.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
        ])

        logs.onChange = { [weak self] in self?.render() }
        render()
    }

    func render() {
        let attr = NSMutableAttributedString()
        for item in logs.records {
            let time = shortTime(item.time)
            let line = "[\(time)] \(item.message)\n"
            let color: NSColor
            switch item.level.lowercased() {
            case "warn", "warning": color = LPTheme.logYellow
            case "error": color = LPTheme.red
            default: color = LPTheme.logGreen
            }
            attr.append(NSAttributedString(string: line, attributes: [
                .font: LPTheme.monoSmall,
                .foregroundColor: color,
            ]))
        }
        if logs.records.isEmpty {
            attr.append(NSAttributedString(string: "暂无日志，新的内核事件会显示在这里。\n", attributes: [
                .font: LPTheme.monoSmall,
                .foregroundColor: LPTheme.logText,
            ]))
        }
        textView.textStorage?.setAttributedString(attr)
        if logs.following, !logs.records.isEmpty {
            textView.scrollToEndOfDocument(nil)
        }
    }

    private func shortTime(_ iso: String) -> String {
        if let i = iso.firstIndex(of: "T") {
            return String(iso[iso.index(after: i)...].prefix(8))
        }
        return iso
    }

    @objc func clearRequested() {
        Task { await logs.clear() }
    }
}
