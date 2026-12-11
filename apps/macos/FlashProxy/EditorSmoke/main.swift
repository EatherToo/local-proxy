import AppKit
import FlashProxyKit

MainActor.assumeIsolated {
    exit(EditorSmokeRunner.run { window, scrolls, host, stage in
        let image = try EditorPixelProbe.snapshot(window)
        try EditorPixelProbe.save(image, name: "\(host)-\(stage)")
        var errors: [String] = []
        for (index, scroll) in scrolls.enumerated() {
            let clip = scroll.contentView
            // Measured in the body viewport, not in document coordinates (which
            // could themselves be wrong). Neither ruler, border nor scroller is in it.
            @MainActor func ink(_ rect: CGRect, in view: NSView) throws -> Int {
                try EditorPixelProbe.darkPixels(EditorPixelProbe.crop(image, view: view, rect: rect))
            }
            let body = clip.bounds
            let top = body.minY
            let rulerEdge = scroll.verticalRulerView.map { clip.convert($0.bounds, from: $0).maxX } ?? body.minX
            let left = max(body.minX, rulerEdge) + 8
            let cjk = try ink(CGRect(x: left, y: top + 8, width: 120, height: 15), in: clip)
            let ascii = try ink(CGRect(x: left, y: top + 25, width: 330, height: 16), in: clip)
            let tag = "\(host)-\(stage)-\(index == 0 ? "A" : "B")"
            if stage == "wrap" || stage == "scroll" {
                guard let tv = scroll.documentView as? NSTextView, let ruler = scroll.verticalRulerView,
                      let manager = tv.layoutManager, let container = tv.textContainer else {
                    errors.append("\(tag): missing glyph layout or ruler")
                    continue
                }
                if stage == "scroll" && body.minY < 50 { errors.append("\(tag): did not scroll") }
                let origin = tv.textContainerOrigin
                let visible = tv.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
                let glyphs = manager.glyphRange(forBoundingRect: visible, in: container)
                var rows: [(NSRect, Bool)] = []
                let string = tv.string as NSString
                manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
                    let offset = manager.characterIndexForGlyph(at: range.location)
                    let first = string.lineRange(for: NSRange(location: offset, length: 0)).location == offset
                    let row = clip.convert(fragment.offsetBy(dx: origin.x, dy: origin.y), from: tv)
                    if row.minY >= body.minY + 1 && row.maxY <= body.maxY - 1 { rows.append((row, first)) }
                }
                if !rows.contains(where: { $0.1 }) || !rows.contains(where: { !$0.1 }) {
                    errors.append("\(tag): expected both numbered rows and continuation rows")
                }
                for (row, first) in rows {
                    let line = CGRect(x: left, y: row.minY + 2, width: 120, height: row.height - 4)
                    var box = ruler.convert(line, from: clip)
                    box.origin.x = 2
                    box.size.width = ruler.bounds.width - 6
                    let marks = try ink(box, in: ruler)
                    if (try ink(line, in: clip)) < 80 || (marks > 2) != first {
                        errors.append("\(tag): ink or line number misaligned at \(row.minY)")
                    }
                }
                print("\(tag): verified \(rows.count) wrapped/numbered rows")
                continue
            }
            print("\(tag): cjk=\(cjk) ascii=\(ascii)")
            if stage == "seed", let text = scroll.documentView as? NSTextView {
                let lm = text.layoutManager
                let glyphBounds = text.textContainer.map { lm?.usedRect(for: $0) ?? .zero } ?? .zero
                print("\(tag): scroll=\(scroll.bounds) clip=\(clip.frame) body=\(body) text=\(text.frame) origin=\(text.textContainerOrigin) used=\(glyphBounds) ruler=\(String(describing: scroll.verticalRulerView?.frame))")
            }
            if stage == "empty" {
                if cjk > 0 || ascii > 0 { errors.append("\(tag): blank body contains ink") }
            } else {
                if cjk < 80 || ascii < 80 { errors.append("\(tag): missing glyph ink at expected rows") }
                if let ruler = scroll.verticalRulerView {
                    // Convert the expected first-line rectangle into ruler coordinates
                    // rather than presupposing which direction NSRulerView uses.
                    var box = ruler.convert(CGRect(x: 0, y: top + 8, width: 1, height: 15), from: clip)
                    box.origin.x = 2
                    box.size.width = ruler.bounds.width - 6
                    let marks = try ink(box, in: ruler)
                    print("\(tag): first line ruler=\(marks) flipped=\(ruler.isFlipped)")
                    if marks < 2 { errors.append("\(tag): line number missing from first text row") }
                }
            }
        }
        return errors
    })
}
