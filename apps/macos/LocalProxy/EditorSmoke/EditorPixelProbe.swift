import AppKit

// Capture the window server's composite (not NSTextView.cacheDisplay, which can
// paint glyphs even when a sibling layer hides them on screen).
@MainActor
enum EditorPixelProbe {
    static func snapshot(_ window: NSWindow) throws -> CGImage {
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
        guard let image = CGWindowListCreateImage(
            .null, .optionIncludingWindow, CGWindowID(window.windowNumber),
            [.boundsIgnoreFraming, .nominalResolution]
        ) else { throw Failure("window server returned no window image") }
        return image
    }

    static func crop(_ image: CGImage, view: NSView, rect: NSRect) throws -> CGImage {
        guard let window = view.window else { throw Failure("detached view") }
        let frame = window.frame
        let screen = window.convertToScreen(view.convert(rect, to: nil))
        let sx = CGFloat(image.width) / frame.width, sy = CGFloat(image.height) / frame.height
        let region = CGRect(x: (screen.minX - frame.minX) * sx, y: (frame.maxY - screen.maxY) * sy,
                            width: screen.width * sx, height: screen.height * sy).integral
        guard let sub = image.cropping(to: region) else { throw Failure("empty pixel region \(region)") }
        return sub
    }

    static func darkPixels(_ image: CGImage) throws -> Int {
        var pixels = [UInt8](repeating: 255, count: image.width * image.height)
        try pixels.withUnsafeMutableBytes { raw in
            guard let bitmap = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                         bitsPerComponent: 8, bytesPerRow: image.width,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { throw Failure("cannot allocate grayscale bitmap") }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels.filter { $0 < 175 }.count
    }

    static func save(_ image: CGImage, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["EDITOR_SMOKE_OUTPUT"] else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw Failure("cannot encode \(name)") }
        try data.write(to: url.appendingPathComponent(name + ".png"))
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
