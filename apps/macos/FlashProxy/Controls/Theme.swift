import AppKit

enum LPTheme {
    static let bg = NSColor(srgbRed: 0.952, green: 0.961, blue: 0.974, alpha: 1)
    static let rail = NSColor(srgbRed: 0.084, green: 0.131, blue: 0.187, alpha: 1)
    static let railSecondary = NSColor(srgbRed: 0.67, green: 0.74, blue: 0.81, alpha: 1)
    static let railSelected = NSColor(srgbRed: 0.16, green: 0.26, blue: 0.36, alpha: 1)
    static let card = NSColor.white
    static let sidebar = NSColor(calibratedRed: 0.980, green: 0.984, blue: 0.988, alpha: 1) // #fafbfc
    static let line = NSColor(calibratedRed: 0.898, green: 0.906, blue: 0.922, alpha: 1) // #e5e7eb
    static let text = NSColor(calibratedRed: 0.122, green: 0.137, blue: 0.161, alpha: 1) // #1f2329
    static let sub = NSColor(calibratedRed: 0.420, green: 0.447, blue: 0.502, alpha: 1) // #6b7280
    static let primary = NSColor(calibratedRed: 0.145, green: 0.388, blue: 0.922, alpha: 1) // #2563eb
    static let primarySoft = NSColor(calibratedRed: 0.937, green: 0.965, blue: 1.0, alpha: 1) // #eff6ff
    static let green = NSColor(calibratedRed: 0.086, green: 0.639, blue: 0.290, alpha: 1) // #16a34a
    static let greenSoft = NSColor(calibratedRed: 0.925, green: 0.992, blue: 0.961, alpha: 1) // #ecfdf5
    static let amber = NSColor(calibratedRed: 0.851, green: 0.467, blue: 0.024, alpha: 1)
    static let amberSoft = NSColor(calibratedRed: 1.0, green: 0.984, blue: 0.922, alpha: 1)
    static let red = NSColor(calibratedRed: 0.863, green: 0.149, blue: 0.149, alpha: 1)
    static let logBG = NSColor(calibratedRed: 0.059, green: 0.090, blue: 0.165, alpha: 1) // #0f172a
    static let logText = NSColor(calibratedRed: 0.820, green: 0.898, blue: 1.0, alpha: 1)
    static let logGreen = NSColor(calibratedRed: 0.290, green: 0.871, blue: 0.502, alpha: 1) // #4ade80
    static let logYellow = NSColor(calibratedRed: 0.980, green: 0.800, blue: 0.082, alpha: 1) // #facc15

    static let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let monoSmall = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let body = NSFont.systemFont(ofSize: 14)
    static let bodyBold = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let cardTitle = NSFont.systemFont(ofSize: 16, weight: .semibold)
    static let note = NSFont.systemFont(ofSize: 12)
    static let nav = NSFont.systemFont(ofSize: 14)
    static let navActive = NSFont.systemFont(ofSize: 14, weight: .semibold)

    static func hairline() -> CALayer {
        let l = CALayer()
        l.backgroundColor = line.cgColor
        return l
    }
}

/// Shared hierarchy for the three workspace pages. No custom drawing of text.
final class WorkspaceHeading: NSStackView {
    private let heading: NSTextField
    private let detail: NSTextField

    init(_ title: String, subtitle: String) {
        heading = NSTextField(labelWithString: title)
        detail = NSTextField(labelWithString: subtitle)
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 3
        heading.font = .systemFont(ofSize: 23, weight: .bold)
        heading.textColor = LPTheme.text
        heading.setAccessibilityRole(.init(rawValue: "AXHeading"))
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = LPTheme.sub
        addArrangedSubview(heading)
        addArrangedSubview(detail)
    }

    required init?(coder: NSCoder) { nil }

    func setTexts(title: String, subtitle: String) {
        heading.stringValue = title
        detail.stringValue = subtitle
    }
}

class LPCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = LPTheme.card.cgColor
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = LPTheme.line.cgColor
    }

    required init?(coder: NSCoder) { nil }
}

final class StatusTagView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        set(text: L10n.text("phase.tag.stopped"), style: .off)
    }

    required init?(coder: NSCoder) { nil }

    enum Style { case on, off, warn, error }

    func set(text: String, style: Style) {
        label.stringValue = text
        switch style {
        case .on:
            layer?.backgroundColor = LPTheme.greenSoft.cgColor
            label.textColor = LPTheme.green
        case .off:
            layer?.backgroundColor = NSColor(calibratedWhite: 0.953, alpha: 1).cgColor
            label.textColor = LPTheme.sub
        case .warn:
            layer?.backgroundColor = LPTheme.amberSoft.cgColor
            label.textColor = LPTheme.amber
        case .error:
            layer?.backgroundColor = NSColor(calibratedRed: 0.996, green: 0.949, blue: 0.949, alpha: 1).cgColor
            label.textColor = LPTheme.red
        }
    }
}
