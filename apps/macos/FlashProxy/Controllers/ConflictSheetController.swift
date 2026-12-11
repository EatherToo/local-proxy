import AppKit

struct ConflictChoice: Equatable {
    enum Action: Equatable {
        case loadRemote
        case reapply
    }
    var action: Action
}

@MainActor
final class ConflictSheetController: NSWindowController {
    private let baseRevision: UInt64
    private let localSummary: String
    private let remoteSummary: String
    private let completion: (ConflictChoice) -> Void

    init(base: UInt64, local: String, remote: String, completion: @escaping (ConflictChoice) -> Void) {
        baseRevision = base
        localSummary = local
        remoteSummary = remote
        self.completion = completion
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.text("conflict.title")
        super.init(window: window)
        let localLabel = NSTextField(wrappingLabelWithString: "\(L10n.text("conflict.local"))\n\(local)")
        let remoteLabel = NSTextField(wrappingLabelWithString: "\(L10n.text("conflict.remote"))  revision \(base)\n\(remote)")
        let load = NSButton(title: L10n.text("conflict.load_remote"), target: self, action: #selector(loadRemote))
        let edit = NSButton(title: L10n.text("conflict.reapply"), target: self, action: #selector(reapply))
        let stack = NSStackView(views: [localLabel, remoteLabel, load, edit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        window.contentView = content
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func present(over parent: NSWindow) {
        parent.beginSheet(window!) { _ in }
    }

    @objc private func loadRemote() {
        close(ConflictChoice(action: .loadRemote))
    }

    @objc private func reapply() {
        close(ConflictChoice(action: .reapply))
    }

    private func close(_ choice: ConflictChoice) {
        window?.sheetParent?.endSheet(window!)
        completion(choice)
    }
}
