#!/usr/bin/env swift
import AppKit
import Foundation

/// Pre-masked macOS icon: inset squircle + smooth navy + crisp mark (no glow banding).
let size = 1024
let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "/Users/Eather/Codes/demos/flash-proxy/packaging/macos/AppIcon-1024.png"

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { fatalError("colorspace") }
let bytesPerRow = size * 4
var data = [UInt8](repeating: 0, count: size * bytesPerRow)
guard let ctx = CGContext(
    data: &data,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("context") }

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

// ~12% margin so Dock tile matches peer app icon optical size.
let margin = CGFloat(size) * 0.12
let card = CGRect(x: margin, y: margin, width: CGFloat(size) - margin * 2, height: CGFloat(size) - margin * 2)
let radius = card.width * 0.2237
let squircle = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// One smooth vertical gradient only — no sheen / stroke / shadow layers.
let bg = [
    CGColor(srgbRed: 0.10, green: 0.18, blue: 0.30, alpha: 1),
    CGColor(srgbRed: 0.06, green: 0.11, blue: 0.20, alpha: 1),
] as CFArray
guard let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bg, locations: [0, 1]) else {
    fatalError("bg")
}
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: card.midX, y: card.maxY),
    end: CGPoint(x: card.midX, y: card.minY),
    options: []
)

func arrow(pointingRight: Bool, tipX: CGFloat, midY: CGFloat, headW: CGFloat, headH: CGFloat, shaftLen: CGFloat, shaftH: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let dir: CGFloat = pointingRight ? 1 : -1
    let headBaseX = tipX - dir * headW
    let shaftEndX = tipX - dir * headW
    let shaftStartX = tipX - dir * (headW + shaftLen)
    path.addRoundedRect(
        in: CGRect(
            x: min(shaftStartX, shaftEndX),
            y: midY - shaftH / 2,
            width: abs(shaftEndX - shaftStartX),
            height: shaftH
        ),
        cornerWidth: shaftH / 2,
        cornerHeight: shaftH / 2
    )
    let head = CGMutablePath()
    head.move(to: CGPoint(x: tipX, y: midY))
    head.addLine(to: CGPoint(x: headBaseX, y: midY - headH / 2))
    head.addLine(to: CGPoint(x: headBaseX, y: midY + headH / 2))
    head.closeSubpath()
    path.addPath(head)
    return path
}

let scale = card.width / 1024
let gap = 40 * scale
let headW = 124 * scale
let headH = 220 * scale
let shaftLen = 210 * scale
let shaftH = 74 * scale
let left = arrow(pointingRight: true, tipX: card.midX - gap / 2, midY: card.midY, headW: headW, headH: headH, shaftLen: shaftLen, shaftH: shaftH)
let right = arrow(pointingRight: false, tipX: card.midX + gap / 2, midY: card.midY, headW: headW, headH: headH, shaftLen: shaftLen, shaftH: shaftH)

ctx.setFillColor(CGColor(srgbRed: 0.29, green: 0.56, blue: 0.99, alpha: 1))
ctx.addPath(left)
ctx.addPath(right)
ctx.fillPath()
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else { fatalError("image") }
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png") }
try png.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
