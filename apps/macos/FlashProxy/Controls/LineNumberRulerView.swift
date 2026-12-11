import AppKit

final class LineNumberRulerView: NSRulerView {
    private var byLine: [Int: String] = [:] // "ok" | "warn" | "err"
    private var lineStarts = [0] // UTF-16 offsets; extended only up to the visible lines.

    init(scrollView: NSScrollView, textView: NSTextView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = GutterMetrics.thickness
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refresh(diagnostics: [DiagnosticDTO], preview: [RulePreview] = []) {
        var marks: [Int: String] = [:]
        // Effective preview rows are successes; diagnostics overlay warn/err.
        for item in preview where item.effective && item.sourceLine > 0 {
            marks[item.sourceLine] = "ok"
        }
        for d in diagnostics {
            guard let line = d.line, line > 0 else { continue }
            let sev = d.severity.lowercased()
            if sev == "error" {
                marks[line] = "err"
            } else if sev == "warning", marks[line] != "err" {
                marks[line] = "warn"
            } else if sev == "info", marks[line] == nil {
                marks[line] = "ok"
            }
        }
        guard marks != byLine else { return }
        byLine = marks
        needsDisplay = true
    }

    func textChanged() {
        lineStarts = [0]
        needsDisplay = true
    }

    /// Only the first visual fragment of a logical line gets a number. The
    /// layout manager gives glyph indices, not UTF-16 offsets (emoji, ligatures).
    private func number(at offset: Int, in text: NSString) -> Int? {
        while let last = lineStarts.last, last < offset, last < text.length {
            var end = 0, contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd,
                              for: NSRange(location: last, length: 0))
            guard contentsEnd < end else { break }
            lineStarts.append(end)
        }
        var low = 0, high = lineStarts.count
        while low < high {
            let mid = low + (high - low) / 2
            if lineStarts[mid] < offset { low = mid + 1 } else { high = mid }
        }
        return low < lineStarts.count && lineStarts[low] == offset ? low + 1 : nil
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        // On macOS 14 AppKit passes a damage rect extending over the clip view,
        // without clipping the graphics context to the ruler.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let dirty = bounds.intersection(rect)
        guard !dirty.isEmpty else { return }
        NSBezierPath(rect: dirty).addClip()
        NSColor(calibratedRed: 0.980, green: 0.984, blue: 0.988, alpha: 1).setFill()
        dirty.fill()
        let edge = NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height)
        LPTheme.line.setFill()
        edge.fill()

        guard let textView = clientView as? NSTextView,
              let layout = textView.layoutManager,
              let container = textView.textContainer else { return }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layout.glyphRange(forBoundingRect: visible, in: container)
        let text = textView.string as NSString
        let numberAttrs: [NSAttributedString.Key: Any] = [
            .font: GutterMetrics.font,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        func drawLabel(for offset: Int, fragment: NSRect) {
            guard let lineNumber = number(at: offset, in: text) else { return }
            let row = convert(fragment.offsetBy(dx: origin.x, dy: origin.y), from: textView)
            let number = "\(lineNumber)" as NSString
            let numberSize = number.size(withAttributes: numberAttrs)
            let numberX = GutterMetrics.numberX(thickness: ruleThickness, numberWidth: numberSize.width)
            number.draw(
                at: NSPoint(x: numberX, y: row.midY - numberSize.height / 2),
                withAttributes: numberAttrs
            )
            guard let mark = self.byLine[lineNumber] else { return }
            let (glyph, color): (String, NSColor) = switch mark {
            case "ok": ("✓", LPTheme.green)
            case "warn": ("⚠", LPTheme.amber)
            case "err": ("✕", LPTheme.red)
            default: ("", NSColor.clear)
            }
            guard !glyph.isEmpty else { return }
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .font: GutterMetrics.font,
                .foregroundColor: color,
            ]
            let status = glyph as NSString
            let statusSize = status.size(withAttributes: statusAttrs)
            status.draw(
                at: NSPoint(x: GutterMetrics.statusX, y: row.midY - statusSize.height / 2),
                withAttributes: statusAttrs
            )
        }
        layout.enumerateLineFragments(forGlyphRange: glyphRange) { fragment, _, _, range, _ in
            drawLabel(for: layout.characterIndexForGlyph(at: range.location), fragment: fragment)
        }
        if layout.extraLineFragmentTextContainer === container, layout.extraLineFragmentRect.intersects(visible) {
            drawLabel(for: text.length, fragment: layout.extraLineFragmentRect)
        }
    }
}

enum GutterMetrics {
    static let thickness: CGFloat = 56
    static let statusX: CGFloat = 4
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    /// Right edge of every line number is thickness-6, so the digits stay in one column.
    static func numberX(thickness: CGFloat, numberWidth: CGFloat) -> CGFloat {
        thickness - numberWidth - 6
    }
}
