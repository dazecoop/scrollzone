// Live drawing of the Magic Mouse's touch surface: fingers, clicks, scrolls, and the
// dead zone, which can be dragged to change it.

import AppKit

/// Two layers, so a moving finger costs little: this view's layer holds everything
/// that only changes on an edit (mouse, zone, handles, labels), rendered once into a
/// bitmap; `FingerOverlay` on top redraws just the fingers and clicks each frame.
final class SurfaceView: NSView {
    weak var blocker: ScrollBlocker?
    var onZoneChange: ((Zone) -> Void)?
    var zone = Settings.zone { didSet { needsDisplay = true; overlay.needsDisplay = true } }
    private lazy var overlay = FingerOverlay(surface: self)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        overlay.autoresizingMask = [.width, .height]
        overlay.frame = bounds
        addSubview(overlay)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contentsGravity = .resize
        layer?.contents = cachedBackground()
    }
    /// Snapshots (cacheDisplay) come through here.
    override func draw(_ dirty: NSRect) { cachedBackground().draw(in: bounds) }

    /// Redraw both layers (on/off state changed).
    func refreshAll() { needsDisplay = true; overlay.needsDisplay = true }

    // Magic Mouse touch area is about 51.5 × 90.6 mm.
    private let aspect = 51.52 / 90.56
    private var trails: [Int32: [(x: Double, y: Double)]] = [:]

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Geometry

    /// The mouse surface inside the view (front of the mouse at the top).
    private var surface: NSRect {
        // Room above for the status chip and "front", below for "back (palm)".
        let top: CGFloat = 92, bottom: CGFloat = 52
        let avail = NSRect(x: bounds.minX + 36, y: bounds.minY + bottom, width: bounds.width - 72, height: bounds.height - top - bottom)
        var h = avail.height, w = h * aspect
        if w > avail.width { w = avail.width; h = w / aspect }
        return NSRect(x: avail.midX - w / 2, y: avail.midY - h / 2, width: w, height: h)
    }
    private var mouseShape: NSBezierPath {
        let r = surface
        return NSBezierPath(roundedRect: r, xRadius: r.width * 0.48, yRadius: r.height * 0.24)
    }
    private func point(_ x: Double, _ y: Double) -> NSPoint {
        let r = surface
        return NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
    }
    private func norm(_ p: NSPoint) -> (x: Double, y: Double) {
        let r = surface
        return ((p.x - r.minX) / r.width, (p.y - r.minY) / r.height)
    }
    private var zoneRect: NSRect {
        let a = point(zone.x0, zone.y0), b = point(zone.x1, zone.y1)
        return NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    // MARK: Drawing

    /// Fingers as of the last tick; what the overlay shows.
    fileprivate var shownFingers: [Finger] = []
    private var overlayHadClicks = false

    /// Called every display frame while the window is open. Redraws the overlay only
    /// when a finger moved or a click is animating.
    func tick() {
        let fs = touches.fingers
        var changed = fs.count != shownFingers.count
        var next: [Int32: [(x: Double, y: Double)]] = [:]
        for f in fs {
            let old = trails[f.id]
            let t = Array(((old ?? []) + [(f.x, f.y)]).suffix(24))
            next[f.id] = t
            // New finger, moved, or its trail is still shrinking toward it.
            if old?.last?.x != f.x || old?.last?.y != f.y || t.first!.x != f.x || t.first!.y != f.y { changed = true }
        }
        trails = next
        shownFingers = fs
        let now = CFAbsoluteTimeGetCurrent()
        let clicksAnimating = blocker?.clicks.contains { now - $0.time < 1.25 } ?? false
        if changed || clicksAnimating || overlayHadClicks { overlay.needsDisplay = true }
        overlayHadClicks = clicksAnimating
    }

    // Everything but fingers and clicks, rendered once per size, appearance, zone,
    // hover and on/off state, then shown as the layer's contents.
    private var bgCache: (key: String, image: NSImage)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAll()
    }

    /// Drop the cached artwork (window closed).
    func purge() {
        bgCache = nil
        layer?.contents = nil
        trails = [:]
        shownFingers = []
    }

    private func cachedBackground() -> NSImage {
        let scale = window?.backingScaleFactor ?? 2
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let h = hover.map { "\($0.left)\($0.right)\($0.bottom)\($0.top)" } ?? "-"
        let key = "\(bounds.size)@\(scale) \(dark) \(zone) \(h) \(Settings.enabled)"
        if let c = bgCache, c.key == key { return c.image }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: max(1, Int(bounds.width * scale)), pixelsHigh: max(1, Int(bounds.height * scale)),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        effectiveAppearance.performAsCurrentDrawingAppearance { drawBackground() }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        bgCache = (key, image)
        return image
    }

    private func drawBackground() {
        let shape = mouseShape
        drawMouseBody(shape)

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()

        // Dead zone.
        let zr = zoneRect
        let on = Settings.enabled
        (on ? NSColor.systemRed.withAlphaComponent(0.22) : NSColor.systemGray.withAlphaComponent(0.18)).setFill()
        zr.fill()
        let border = NSBezierPath(rect: zr.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.5
        border.setLineDash([6, 4], count: 2, phase: 0)
        (on ? NSColor.systemRed : NSColor.systemGray).withAlphaComponent(0.8).setStroke()
        border.stroke()

        // Centre line for reference.
        let mid = NSBezierPath()
        mid.move(to: point(0.5, 0)); mid.line(to: point(0.5, 1))
        mid.setLineDash([2, 4], count: 2, phase: 0)
        NSColor.separatorColor.setStroke()
        mid.stroke()
        NSGraphicsContext.restoreGraphicsState()

        drawHandles()
        let r = surface
        label("front", at: NSPoint(x: r.midX, y: r.maxY + 20), color: .secondaryLabelColor)
        label("back (palm)", at: NSPoint(x: r.midX, y: r.minY - 22), color: .secondaryLabelColor)
    }

    /// Fingers and clicks, drawn by the overlay whenever they change.
    fileprivate func drawLive() {
        let now = CFAbsoluteTimeGetCurrent()
        let on = Settings.enabled

        // Clicks: rings that grow and fade.
        for c in blocker?.clicks ?? [] {
            let age = now - c.time
            guard age < 1.2 else { continue }
            let k = age / 1.2
            for f in c.fingers {
                let p = point(f.x, f.y), r = 14 + 26 * k
                let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                ring.lineWidth = 3
                (c.right ? NSColor.systemPurple : NSColor.systemBlue).withAlphaComponent(1 - k).setStroke()
                ring.stroke()
            }
            if let f = c.fingers.first {
                let p = point(f.x, f.y)
                label(c.right ? "right click" : "click", at: NSPoint(x: p.x, y: p.y + 30),
                      color: (c.right ? NSColor.systemPurple : .systemBlue).withAlphaComponent(1 - k))
            }
        }

        // Finger trails and dots.
        for f in shownFingers {
            let color: NSColor = zone.contains(f) && on ? .systemRed : .systemGreen
            if let t = trails[f.id], t.count > 1 {
                let path = NSBezierPath()
                path.move(to: point(t[0].x, t[0].y))
                for q in t.dropFirst() { path.line(to: point(q.x, q.y)) }
                path.lineWidth = 3
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                color.withAlphaComponent(0.35).setStroke()
                path.stroke()
            }
            let p = point(f.x, f.y)
            let dot = NSBezierPath(ovalIn: NSRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22))
            color.withAlphaComponent(0.85).setFill()
            dot.fill()
            NSColor.white.setStroke()
            dot.lineWidth = 2
            dot.stroke()
        }
    }

    /// A Magic Mouse seen from above: a thin base rim, a curved glossy shell, soft
    /// falloff toward the edges and a specular highlight. White in light mode, black in dark.
    private func drawMouseBody(_ shape: NSBezierPath) {
        let r = surface
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Drop shadow, cast by the base.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.22)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        NSColor(white: dark ? 0.3 : 0.78, alpha: 1).setFill()
        shape.fill()  // solid fill casts the shadow; a gradient draw is clipped and wouldn't
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(white: dark ? 0.42 : 0.86, alpha: 1), ending: NSColor(white: dark ? 0.24 : 0.70, alpha: 1))?
            .draw(in: shape, angle: -90)

        // The shell, inset so a sliver of base shows around it.
        let inset: CGFloat = 3
        let sr = r.insetBy(dx: inset, dy: inset)
        let shell = NSBezierPath(roundedRect: sr, xRadius: sr.width * 0.48, yRadius: sr.height * 0.24)
        let shellColors: [NSColor] = dark
            ? [NSColor(white: 0.24, alpha: 1), NSColor(white: 0.15, alpha: 1), NSColor(white: 0.08, alpha: 1)]
            : [NSColor(white: 1.0, alpha: 1), NSColor(white: 0.965, alpha: 1), NSColor(white: 0.88, alpha: 1)]
        NSGradient(colors: shellColors, atLocations: [0, 0.55, 1], colorSpace: .deviceGray)?
            .draw(in: shell, relativeCenterPosition: NSPoint(x: -0.1, y: 0.3))

        NSGraphicsContext.saveGraphicsState()
        shell.addClip()
        // Curvature: darken smoothly toward the edges (many faint strokes add up to a soft falloff).
        let steps = 16
        for i in 1...steps {
            let edge = shell.copy() as! NSBezierPath
            edge.lineWidth = sr.width * 0.36 * CGFloat(i) / CGFloat(steps)
            NSColor.black.withAlphaComponent(dark ? 0.018 : 0.006).setStroke()
            edge.stroke()
        }
        // Specular highlight, upper left.
        let hl = NSRect(x: sr.midX - sr.width * 0.42, y: sr.maxY - sr.height * 0.50, width: sr.width * 0.55, height: sr.height * 0.42)
        NSGradient(starting: NSColor.white.withAlphaComponent(dark ? 0.16 : 0.75), ending: NSColor.white.withAlphaComponent(0))?
            .draw(in: NSBezierPath(ovalIn: hl), relativeCenterPosition: NSPoint(x: -0.1, y: 0.2))
        // A faint second sheen toward the back.
        let hl2 = NSRect(x: sr.midX - sr.width * 0.25, y: sr.minY + sr.height * 0.08, width: sr.width * 0.5, height: sr.height * 0.2)
        NSGradient(starting: NSColor.white.withAlphaComponent(dark ? 0.05 : 0.35), ending: NSColor.white.withAlphaComponent(0))?
            .draw(in: NSBezierPath(ovalIn: hl2), relativeCenterPosition: .zero)
        NSGraphicsContext.restoreGraphicsState()

        // Crisp rim light on the shell, and a fine outline around the base.
        shell.lineWidth = 1
        NSColor.white.withAlphaComponent(dark ? 0.14 : 0.8).setStroke()
        shell.stroke()
        shape.lineWidth = 1
        NSColor.black.withAlphaComponent(dark ? 0.5 : 0.14).setStroke()
        shape.stroke()
    }

    private func label(_ s: String, at p: NSPoint, color: NSColor, bold: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? NSFont.boldSystemFont(ofSize: 13) : NSFont.systemFont(ofSize: 12),
            .foregroundColor: color,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        let size = str.size()
        str.draw(at: NSPoint(x: p.x - size.width / 2, y: p.y - size.height / 2))
    }

    // MARK: Editing the zone

    private enum Drag { case none, move(Zone, NSPoint), edges(left: Bool, right: Bool, bottom: Bool, top: Bool), draw(Double, Double) }
    private var drag = Drag.none

    private let slop: CGFloat = 14

    /// Which zone edges a point grabs: near an edge line, an edge handle, or a corner.
    private func hitEdges(_ p: NSPoint) -> (left: Bool, right: Bool, bottom: Bool, top: Bool) {
        let zr = zoneRect
        let inY = p.y > zr.minY - slop && p.y < zr.maxY + slop
        let inX = p.x > zr.minX - slop && p.x < zr.maxX + slop
        return (inY && abs(p.x - zr.minX) < slop, inY && abs(p.x - zr.maxX) < slop,
                inX && abs(p.y - zr.minY) < slop, inX && abs(p.y - zr.maxY) < slop)
    }

    private var hover: (left: Bool, right: Bool, bottom: Bool, top: Bool)? {
        didSet {
            let a = oldValue ?? (false, false, false, false), b = hover ?? (false, false, false, false)
            if a != b { needsDisplay = true }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseMoved(with e: NSEvent) { hover = hitEdges(convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { hover = nil }

    /// Grab handles on each edge (drawn outside the mouse clip so they stay visible).
    func drawHandles() {
        let zr = zoneRect
        let h = hover ?? (false, false, false, false)
        let red = Settings.enabled ? NSColor.systemRed : NSColor.systemGray
        func pill(_ c: NSPoint, vertical: Bool, active: Bool) {
            let long: CGFloat = active ? 40 : 30, short: CGFloat = active ? 12 : 10
            let r = vertical ? NSRect(x: c.x - short / 2, y: c.y - long / 2, width: short, height: long)
                             : NSRect(x: c.x - long / 2, y: c.y - short / 2, width: long, height: short)
            let path = NSBezierPath(roundedRect: r, xRadius: short / 2, yRadius: short / 2)
            (active ? red : NSColor.white).setFill()
            path.fill()
            red.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        func line(_ a: NSPoint, _ b: NSPoint) {
            let path = NSBezierPath()
            path.move(to: a); path.line(to: b)
            path.lineWidth = 3
            red.setStroke()
            path.stroke()
        }
        if h.left { line(NSPoint(x: zr.minX, y: zr.minY), NSPoint(x: zr.minX, y: zr.maxY)) }
        if h.right { line(NSPoint(x: zr.maxX, y: zr.minY), NSPoint(x: zr.maxX, y: zr.maxY)) }
        if h.bottom { line(NSPoint(x: zr.minX, y: zr.minY), NSPoint(x: zr.maxX, y: zr.minY)) }
        if h.top { line(NSPoint(x: zr.minX, y: zr.maxY), NSPoint(x: zr.maxX, y: zr.maxY)) }
        pill(NSPoint(x: zr.minX, y: zr.midY), vertical: true, active: h.left)
        pill(NSPoint(x: zr.maxX, y: zr.midY), vertical: true, active: h.right)
        pill(NSPoint(x: zr.midX, y: zr.minY), vertical: false, active: h.bottom)
        pill(NSPoint(x: zr.midX, y: zr.maxY), vertical: false, active: h.top)
    }

    override func resetCursorRects() {
        let zr = zoneRect, s = slop
        addCursorRect(surface.insetBy(dx: -20, dy: -20), cursor: .crosshair)
        addCursorRect(zr.insetBy(dx: s, dy: s), cursor: .openHand)
        addCursorRect(NSRect(x: zr.minX - s, y: zr.minY + s, width: s * 2, height: max(zr.height - s * 2, 0)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: zr.maxX - s, y: zr.minY + s, width: s * 2, height: max(zr.height - s * 2, 0)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: zr.minX + s, y: zr.minY - s, width: max(zr.width - s * 2, 0), height: s * 2), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: zr.minX + s, y: zr.maxY - s, width: max(zr.width - s * 2, 0), height: s * 2), cursor: .resizeUpDown)
        for (x, y) in [(zr.minX, zr.minY), (zr.maxX, zr.minY), (zr.minX, zr.maxY), (zr.maxX, zr.maxY)] {
            addCursorRect(NSRect(x: x - s, y: y - s, width: s * 2, height: s * 2), cursor: .crosshair)
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let h = hitEdges(p)
        if h.left || h.right || h.bottom || h.top {
            drag = .edges(left: h.left, right: h.right, bottom: h.bottom, top: h.top)
            hover = h
        } else if zoneRect.contains(p) {
            drag = .move(zone, p)
            NSCursor.closedHand.set()
        } else if surface.insetBy(dx: -24, dy: -24).contains(p) {
            let n = norm(p)
            drag = .draw(snap(n.x), snap(n.y))
        } else {
            drag = .none
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let n = norm(p)
        let minSize = 0.05
        var z = zone
        switch drag {
        case .none: return
        case let .move(start, from):
            let a = norm(from)
            let dx = n.x - a.x, dy = n.y - a.y
            let w = start.x1 - start.x0, h = start.y1 - start.y0
            z.x0 = min(max(start.x0 + dx, 0), 1 - w); z.x1 = z.x0 + w
            z.y0 = min(max(start.y0 + dy, 0), 1 - h); z.y1 = z.y0 + h
        case let .edges(l, r, b, t):
            if l { z.x0 = min(snap(n.x), z.x1 - minSize) }
            if r { z.x1 = max(snap(n.x), z.x0 + minSize) }
            if b { z.y0 = min(snap(n.y), z.y1 - minSize) }
            if t { z.y1 = max(snap(n.y), z.y0 + minSize) }
        case let .draw(sx, sy):
            let ex = snap(n.x), ey = snap(n.y)
            z = Zone(x0: min(sx, ex), x1: max(sx, ex), y0: min(sy, ey), y1: max(sy, ey))
            if z.x1 - z.x0 < minSize || z.y1 - z.y0 < minSize { return }
        }
        zone = z
        onZoneChange?(z)
    }

    override func mouseUp(with e: NSEvent) {
        drag = .none
        hover = hitEdges(convert(e.locationInWindow, from: nil))
        window?.invalidateCursorRects(for: self)
    }

    private func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    /// Clamp, and snap to the edges, thirds and middle when close.
    private func snap(_ v: Double) -> Double {
        let c = clamp(v)
        return [0, 1.0 / 3, 0.5, 2.0 / 3, 1].first { abs($0 - c) < 0.025 } ?? c
    }
}

/// Transparent layer above the surface: fingers, trails and click rings.
final class FingerOverlay: NSView {
    private unowned let surface: SurfaceView
    init(surface: SurfaceView) {
        self.surface = surface
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }  // clicks go to the surface
    override func draw(_ dirty: NSRect) { surface.drawLive() }
}
