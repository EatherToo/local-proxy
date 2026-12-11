import AppKit

@MainActor
final class RuntimeViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let runtime: RuntimeViewModel
    private let modes: ModeViewModel
    private let store: AppStore?
    private let kernelValue = NSTextField(labelWithString: "")
    private let modeAValue = NSTextField(labelWithString: "")
    private let modeBValue = NSTextField(labelWithString: "")
    private let countersValue = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private let emptyRequests = NSTextField(labelWithString: "尚无请求 · 经过代理的请求会显示在这里")

    init(runtime: RuntimeViewModel, modes: ModeViewModel, store: AppStore? = nil) {
        self.runtime = runtime
        self.modes = modes
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = LPTheme.bg.cgColor
        view.identifier = NSUserInterfaceItemIdentifier("RuntimePage")

        let statusCard = LPCardView()
        let statusTitle = NSTextField(labelWithString: "服务状态")
        statusTitle.font = LPTheme.cardTitle
        let statusBox = NSView()
        statusBox.wantsLayer = true
        statusBox.layer?.backgroundColor = LPTheme.sidebar.cgColor
        statusBox.layer?.cornerRadius = 8
        statusBox.layer?.borderWidth = 1
        statusBox.layer?.borderColor = LPTheme.line.cgColor

        func row(_ title: String, value: NSTextField) -> NSStackView {
            let t = NSTextField(labelWithString: title)
            t.font = LPTheme.body
            t.textColor = LPTheme.text
            value.font = LPTheme.bodyBold
            value.alignment = .right
            let spacer = NSView()
            let s = NSStackView(views: [t, spacer, value])
            s.orientation = .horizontal
            return s
        }

        let lines = NSStackView(views: [
            row("本机内核", value: kernelValue),
            row("域名转发", value: modeAValue),
            row("本地服务转发", value: modeBValue),
            row("活动连接 / 总请求", value: countersValue),
        ])
        lines.orientation = .vertical
        lines.spacing = 6
        lines.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        lines.translatesAutoresizingMaskIntoConstraints = false
        for row in lines.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: lines.widthAnchor, constant: -24).isActive = true
        }
        statusBox.addSubview(lines)
        NSLayoutConstraint.activate([
            lines.leadingAnchor.constraint(equalTo: statusBox.leadingAnchor),
            lines.trailingAnchor.constraint(equalTo: statusBox.trailingAnchor),
            lines.topAnchor.constraint(equalTo: statusBox.topAnchor),
            lines.bottomAnchor.constraint(equalTo: statusBox.bottomAnchor),
        ])

        let statusStack = NSStackView(views: [statusTitle, statusBox])
        statusStack.orientation = .vertical
        statusStack.alignment = .leading
        statusStack.spacing = 12
        statusStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        statusCard.addSubview(statusStack)
        NSLayoutConstraint.activate([
            statusStack.leadingAnchor.constraint(equalTo: statusCard.leadingAnchor),
            statusStack.trailingAnchor.constraint(equalTo: statusCard.trailingAnchor),
            statusStack.topAnchor.constraint(equalTo: statusCard.topAnchor),
            statusStack.bottomAnchor.constraint(equalTo: statusCard.bottomAnchor),
            statusBox.widthAnchor.constraint(equalTo: statusStack.widthAnchor, constant: -32),
        ])

        let reqCard = LPCardView()
        let reqTitle = NSTextField(labelWithString: "最近请求")
        reqTitle.font = LPTheme.cardTitle
        for (id, title, width) in [
            ("time", "时间", 80.0),
            ("mode", "模式", 65.0),
            ("request", "请求", 250.0),
            ("backend", "后端", 125.0),
            ("status", "状态", 90.0),
        ] as [(String, String, CGFloat)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.headerView?.needsDisplay = true
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 28
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.gridStyleMask = []
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true

        let reqStack = NSStackView(views: [reqTitle, scroll])
        reqStack.orientation = .vertical
        reqStack.alignment = .leading
        reqStack.spacing = 12
        reqStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        reqStack.translatesAutoresizingMaskIntoConstraints = false
        reqCard.addSubview(reqStack)
        emptyRequests.textColor = LPTheme.sub
        emptyRequests.font = LPTheme.note
        emptyRequests.translatesAutoresizingMaskIntoConstraints = false
        reqCard.addSubview(emptyRequests)
        NSLayoutConstraint.activate([
            reqStack.leadingAnchor.constraint(equalTo: reqCard.leadingAnchor),
            reqStack.trailingAnchor.constraint(equalTo: reqCard.trailingAnchor),
            reqStack.topAnchor.constraint(equalTo: reqCard.topAnchor),
            reqStack.bottomAnchor.constraint(equalTo: reqCard.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: reqStack.widthAnchor, constant: -32),
            emptyRequests.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyRequests.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])

        let heading = WorkspaceHeading("运行状态", subtitle: "查看当前监听地址、活动连接和最近请求。")
        let document = NSStackView(views: [heading, statusCard, reqCard])
        document.orientation = .vertical
        document.alignment = .leading
        document.spacing = 14
        document.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 16, right: 22)
        document.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(document)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            document.topAnchor.constraint(equalTo: view.topAnchor),
            document.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusCard.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -44),
            reqCard.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -44),
        ])

        runtime.onChange = { [weak self] in self?.render() }
        _ = modes.observe { [weak self] in self?.render() }
        _ = store?.observe { [weak self] _ in self?.render() }
        render()
    }

    func render() {
        switch store?.state.connection {
        case .ready:
            kernelValue.stringValue = "● 运行中"
            kernelValue.textColor = LPTheme.green
        case .reconnecting, .discovering, .connecting:
            kernelValue.stringValue = "● 连接中"
            kernelValue.textColor = LPTheme.amber
        case .unavailable, .incompatible, .none:
            kernelValue.stringValue = "● 未连接"
            kernelValue.textColor = LPTheme.red
        }

        modeAValue.stringValue = modeLine(phase: runtime.phaseA, listen: runtime.listenA, proxy: runtime.systemProxyA, isA: true)
        modeAValue.textColor = color(for: runtime.phaseA)
        modeBValue.stringValue = modeLine(phase: runtime.phaseB, listen: runtime.listenB, proxy: nil, isA: false)
        modeBValue.textColor = color(for: runtime.phaseB)
        countersValue.stringValue = "\(runtime.activeConnections) / \(runtime.totalRequests)"
        countersValue.font = LPTheme.mono
        countersValue.textColor = LPTheme.text
        emptyRequests.isHidden = !runtime.requests.isEmpty
        table.reloadData()
    }

    private func modeLine(phase: RuntimePhase, listen: String?, proxy: SystemProxyState?, isA: Bool) -> String {
        switch phase {
        case .running:
            if isA {
                if proxy == .on, let listen {
                    return "运行中 · 系统代理 \(listen)"
                }
                if proxy == .off {
                    return "运行中 · 系统代理未开启"
                }
                return listen.map { "运行中 · \($0)" } ?? "运行中"
            }
            return listen.map { "运行中 · http://\($0)" } ?? "运行中"
        case .stopped: return "已停止"
        case .starting: return "启动中"
        case .stopping: return "停止中"
        case .error: return "错误"
        case .recoveryRequired: return "需要恢复系统代理"
        case .unknown: return "状态待确认"
        }
    }

    private func color(for phase: RuntimePhase) -> NSColor {
        switch phase {
        case .running: return LPTheme.green
        case .error, .recoveryRequired: return LPTheme.red
        case .starting, .stopping, .unknown: return LPTheme.amber
        case .stopped: return LPTheme.sub
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { runtime.requests.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = runtime.requests[row]
        let field = NSTextField(labelWithString: "")
        field.font = LPTheme.monoSmall
        switch tableColumn?.identifier.rawValue {
        case "time":
            field.stringValue = shortTime(item.time)
        case "mode":
            switch item.mode.lowercased() {
            case "a", "1", "mode_a": field.stringValue = "域名"
            case "b", "2", "mode_b": field.stringValue = "本地"
            default: field.stringValue = "—"
            }
        case "request":
            field.stringValue = "\(item.method) \(item.pathDisplay)"
        case "backend":
            field.stringValue = item.backendHost ?? "—（直接 204）"
        default:
            let code = item.status.map(String.init) ?? item.phase
            field.stringValue = item.streaming ? "\(code) · SSE" : code
            if let s = item.status, (200..<300).contains(s) {
                field.textColor = LPTheme.green
            }
        }
        return field
    }

    private func shortTime(_ iso: String) -> String {
        if iso.count >= 19, let i = iso.firstIndex(of: "T") {
            let t = iso[iso.index(after: i)...]
            return String(t.prefix(8))
        }
        return iso
    }
}
