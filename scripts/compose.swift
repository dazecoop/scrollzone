// Builds the docs images from scripts/capture.sh's screenshots.
// Run from the repo root: swift scripts/compose.swift
// Writes docs/social-preview.png, docs/preview-light-dark.png, docs/icon64.png, docs/icon256.png.

import AppKit

let W = 2560, H = 1280  // 1280 × 640 at 2x: GitHub's social preview size

func canvas(_ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func save(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print(path)
}

func background(_ top: NSColor, _ bottom: NSColor) {
    NSGradient(starting: bottom, ending: top)!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
}

/// A window screenshot (transparent corners) with a soft drop shadow.
func window(_ image: NSImage, in r: NSRect, shadow: CGFloat = 0.28) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowColor = NSColor.black.withAlphaComponent(shadow)
    s.shadowBlurRadius = 60
    s.shadowOffset = NSSize(width: 0, height: -24)
    s.set()
    image.draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
}

func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, at p: NSPoint, width: CGFloat) {
    let para = NSMutableParagraphStyle()
    para.lineSpacing = size * 0.18
    let str = NSAttributedString(string: s, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para,
        .kern: weight == .bold ? -size * 0.02 : 0,
    ])
    let h = str.boundingRect(with: NSSize(width: width, height: 2000), options: [.usesLineFragmentOrigin]).height
    str.draw(with: NSRect(x: p.x, y: p.y - h, width: width, height: h), options: [.usesLineFragmentOrigin])
}

let light = NSImage(contentsOfFile: "build/shots/light.png")!
let dark = NSImage(contentsOfFile: "build/shots/dark.png")!
let icon = NSImage(contentsOfFile: "Resources/AppIcon.png")!
let aspect = light.size.height / light.size.width

// Social preview: icon, name and one line on the left, the window on the right.
save(canvas {
    background(NSColor(srgbRed: 0.96, green: 0.96, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.89, green: 0.90, blue: 0.94, alpha: 1))
    icon.draw(in: NSRect(x: 150, y: 760, width: 240, height: 240))
    text("ScrollZone", size: 120, weight: .bold, color: NSColor(white: 0.08, alpha: 1), at: NSPoint(x: 160, y: 720), width: 1100)
    text("Ignore Magic Mouse scrolls that start in part of its surface.", size: 52, weight: .regular,
         color: NSColor(white: 0.3, alpha: 1), at: NSPoint(x: 164, y: 545), width: 1000)
    text("Free and open source · macOS", size: 38, weight: .medium,
         color: NSColor(white: 0.45, alpha: 1), at: NSPoint(x: 164, y: 330), width: 1000)
    let w: CGFloat = 1240
    window(light, in: NSRect(x: 1230, y: (CGFloat(H) - w * aspect) / 2 - 10, width: w, height: w * aspect))
}, "docs/social-preview.png")

// Light and dark, side by side.
save(canvas {
    background(NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1), NSColor(srgbRed: 0.80, green: 0.82, blue: 0.87, alpha: 1))
    let w: CGFloat = 1150, h = w * aspect
    window(light, in: NSRect(x: 80, y: (CGFloat(H) - h) / 2, width: w, height: h))
    window(dark, in: NSRect(x: CGFloat(W) - 80 - w, y: (CGFloat(H) - h) / 2, width: w, height: h), shadow: 0.4)
}, "docs/preview-light-dark.png")

// Favicons for the docs page.
for size in [64, 256] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    save(rep, "docs/icon\(size).png")
}
