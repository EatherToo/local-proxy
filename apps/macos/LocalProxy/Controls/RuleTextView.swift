import AppKit

final class RuleTextView: NSTextView {
    var onTextChange: ((String, Bool) -> Void)?
    private var diagnostics: [DiagnosticDTO] = []

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        font = LPTheme.mono
        textColor = LPTheme.text
        alignment = .left
        isEditable = true
        isSelectable = true
        allowsUndo = true
        usesFindBar = false
        textContainerInset = NSSize(width: 8, height: 8)
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isHorizontallyResizable = false
        isVerticallyResizable = true
        autoresizingMask = [.width]
        textContainer?.widthTracksTextView = true
        drawsBackground = true
        backgroundColor = .white
        insertionPointColor = LPTheme.text
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setDiagnostics(_ items: [DiagnosticDTO]) {
        guard diagnostics != items, let manager = layoutManager else { return }
        let text = string
        if !diagnostics.isEmpty {
            let all = NSRange(location: 0, length: (text as NSString).length)
            manager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: all)
            manager.removeTemporaryAttribute(.underlineColor, forCharacterRange: all)
        }
        diagnostics = items
        guard !items.isEmpty else { return }
        let lookup = DiagnosticRange.lookup(in: text)
        for item in items {
            guard let line = item.line, let column = item.column, let end = item.endColumn else { continue }
            let range = lookup(line, column, end).nsRange
            guard range.length > 0 else { continue }
            manager.addTemporaryAttributes([
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: item.severity == "error" ? LPTheme.red : LPTheme.amber,
            ], forCharacterRange: range)
        }
    }

    func reveal(_ range: NSRange) {
        let limit = (string as NSString).length
        guard range.location >= 0, range.location <= limit else { return }
        let length = min(range.length, limit - range.location)
        let bounded = NSRange(location: range.location, length: length)
        setSelectedRange(bounded)
        scrollRangeToVisible(bounded)
    }

    override func didChangeText() {
        super.didChangeText()
        setDiagnostics([])
        onTextChange?(string, hasMarkedText())
    }
}
