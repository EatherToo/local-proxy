#!/usr/bin/env swift
import AppKit
import Foundation

/// Fill near-white margins so macOS Dock mask is full-bleed navy.
let srcPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/FlashProxy-raw.png"
let dstPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "/tmp/FlashProxy-1024.png"

guard let srcImage = NSImage(contentsOf: URL(fileURLWithPath: srcPath)),
      var proposed = CGRect(origin: .zero, size: srcImage.size) as CGRect?,
      let cg = srcImage.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
    fputs("failed to load \(srcPath)\n", stderr)
    exit(1)
}

let w = cg.width
let h = cg.height
let bytesPerPixel = 4
let bytesPerRow = bytesPerPixel * w
var data = [UInt8](repeating: 0, count: h * bytesPerRow)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: &data,
    width: w,
    height: h,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("failed to create context\n", stderr)
    exit(1)
}
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

for i in stride(from: 0, to: data.count, by: 4) {
    let r = data[i], g = data[i + 1], b = data[i + 2]
    if r > 230 && g > 230 && b > 230 {
        data[i] = 11
        data[i + 1] = 21
        data[i + 2] = 36
        data[i + 3] = 255
    }
}

guard let outCG = ctx.makeImage() else {
    fputs("failed to make image\n", stderr)
    exit(1)
}
let out = NSBitmapImageRep(cgImage: outCG)
guard let png = out.representation(using: .png, properties: [:]) else {
    fputs("failed to encode png\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: dstPath))
print("wrote \(dstPath) \(w)x\(h) bytes=\(png.count)")
