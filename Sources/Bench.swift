// `ScrollZone --bench`: times the hot paths, for the README's performance numbers.

import AppKit

enum Bench {
    static func time(_ n: Int, _ body: () -> Void) -> Double {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<n { body() }
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(n)
    }

    static func run(surface: SurfaceView, blocker: ScrollBlocker) {
        // 1. Parsing one raw multitouch frame with two fingers (runs ~90×/s while touched).
        let raw = UnsafeMutableRawPointer.allocate(byteCount: rawTouchStride * 2, alignment: 8)
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: rawTouchStride * 2)
        for i in 0..<2 {
            (raw + i * rawTouchStride).storeBytes(of: Int32(i), toByteOffset: 16, as: Int32.self)
            (raw + i * rawTouchStride).storeBytes(of: Int32(4), toByteOffset: 20, as: Int32.self)
            (raw + i * rawTouchStride).storeBytes(of: Float(0.3 + 0.4 * Float(i)), toByteOffset: 32, as: Float.self)
            (raw + i * rawTouchStride).storeBytes(of: Float(0.6), toByteOffset: 36, as: Float.self)
        }
        var sink = 0
        let parse = time(1_000_000) { sink &+= parseTouchFrame(raw, 2).count }
        let frame = time(1_000_000) { touches.update(parseTouchFrame(raw, 2)) }

        // 2. The decision made for each scroll event in the event tap.
        touches.update([Finger(id: 1, x: 0.7, y: 0.5)])
        let decide = time(1_000_000) { sink &+= blocker.shouldBlockNow() ? 1 : 0 }

        // 3. Drawing the live view (only while the window is open).
        surface.frame = NSRect(x: 0, y: 0, width: 420, height: 658)
        let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
        let fingersA = [Finger(id: 1, x: 0.7, y: 0.5)], fingersB = [Finger(id: 1, x: 0.72, y: 0.52)]
        var flip = false
        let draw = time(300) {
            flip.toggle()
            touches.update(flip ? fingersA : fingersB)
            surface.tick()
            surface.cacheDisplay(in: surface.bounds, to: rep)
        }

        print(String(format: "parse touch frame:   %7.0f ns", parse))
        print(String(format: "touch callback work: %7.0f ns", frame))
        print(String(format: "scroll decision:     %7.0f ns", decide))
        print(String(format: "draw live view:      %7.2f ms/frame (420×658 pt)", draw / 1e6))
        _ = sink
        exit(0)
    }
}
