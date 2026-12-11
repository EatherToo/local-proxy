import AppKit

/// Menu-bar template glyphs matching the Flash Proxy brand (bidirectional arrows).
enum TrayIconImage {
    static func normal() -> NSImage {
        make(fault: false)
    }

    static func fault() -> NSImage {
        make(fault: true)
    }

    private static func make(fault: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let ink = NSColor.black
            ink.set()

            // Two opposing arrows (left→center, right→center), brand mark in silhouette.
            let midY = rect.midY
            let shaftH: CGFloat = 2.2
            let headW: CGFloat = 4.2
            let headH: CGFloat = 7.0
            let gap: CGFloat = 1.4
            let inset: CGFloat = 1.5

            let leftTipX = rect.midX - gap / 2
            let rightTipX = rect.midX + gap / 2

            let left = NSBezierPath()
            left.move(to: NSPoint(x: inset, y: midY))
            left.line(to: NSPoint(x: leftTipX - headW, y: midY))
            left.lineWidth = shaftH
            left.lineCapStyle = .round
            left.stroke()
            let leftHead = NSBezierPath()
            leftHead.move(to: NSPoint(x: leftTipX, y: midY))
            leftHead.line(to: NSPoint(x: leftTipX - headW, y: midY - headH / 2))
            leftHead.line(to: NSPoint(x: leftTipX - headW, y: midY + headH / 2))
            leftHead.close()
            leftHead.fill()

            let right = NSBezierPath()
            right.move(to: NSPoint(x: rect.maxX - inset, y: midY))
            right.line(to: NSPoint(x: rightTipX + headW, y: midY))
            right.lineWidth = shaftH
            right.lineCapStyle = .round
            right.stroke()
            let rightHead = NSBezierPath()
            rightHead.move(to: NSPoint(x: rightTipX, y: midY))
            rightHead.line(to: NSPoint(x: rightTipX + headW, y: midY - headH / 2))
            rightHead.line(to: NSPoint(x: rightTipX + headW, y: midY + headH / 2))
            rightHead.close()
            rightHead.fill()

            if fault {
                // Template-safe alert triangle (black silhouette only).
                let tri = NSBezierPath()
                tri.move(to: NSPoint(x: rect.maxX - 1.2, y: rect.maxY - 1.2))
                tri.line(to: NSPoint(x: rect.maxX - 7.4, y: rect.maxY - 1.2))
                tri.line(to: NSPoint(x: rect.maxX - 4.3, y: rect.maxY - 6.8))
                tri.close()
                tri.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
