// Reads finger positions on the Magic Mouse through MultitouchSupport (private framework,
// loaded at runtime).

import Foundation
import IOKit

private typealias MTContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private typealias MTCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTDeviceFn = @convention(c) (UnsafeMutableRawPointer) -> Void
private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
private typealias MTGetFamilyFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>) -> Int32
private typealias MTIsBuiltInFn = @convention(c) (UnsafeMutableRawPointer) -> Bool
private typealias MTRegisterFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void

private enum MT {
    static let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
    static let createList = sym("MTDeviceCreateList", MTCreateListFn.self)
    static let start = sym("MTDeviceStart", MTDeviceStartFn.self)
    static let stop = sym("MTDeviceStop", MTDeviceFn.self)
    static let family = sym("MTDeviceGetFamilyID", MTGetFamilyFn.self)
    static let isBuiltIn = sym("MTDeviceIsBuiltIn", MTIsBuiltInFn.self)
    static let register = sym("MTRegisterContactFrameCallback", MTRegisterFn.self)
    static let unregister = sym("MTUnregisterContactFrameCallback", MTRegisterFn.self)
}

// One touch record is 96 bytes (layout reverse-engineered by MiddleClick & co).
private let touchStride = 96
private let offPath = 16       // Int32: stable id while the finger stays down
private let offState = 20      // Int32: 3 = make touch, 4 = touching
private let offNormX = 32      // Float 0...1, left → right
private let offNormY = 36      // Float 0...1, back (palm) → front

struct Finger {
    var id: Int32
    var x: Double
    var y: Double
}

/// Written on the multitouch thread, read on the main thread.
final class TouchState {
    private var lock = os_unfair_lock()
    private var _fingers: [Finger] = []
    private var _time: CFAbsoluteTime = 0

    func update(_ f: [Finger]) {
        os_unfair_lock_lock(&lock); _fingers = f; _time = CFAbsoluteTimeGetCurrent(); os_unfair_lock_unlock(&lock)
    }
    /// Fingers on the mouse right now (empty if none, or if the data is stale).
    var fingers: [Finger] {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return CFAbsoluteTimeGetCurrent() - _time < 0.25 ? _fingers : []
    }
}

let touches = TouchState()

/// Turns one frame of raw touch records into fingers on the surface.
func parseTouchFrame(_ data: UnsafeMutableRawPointer?, _ count: Int) -> [Finger] {
    var out: [Finger] = []
    guard let data, count > 0 else { return out }
    for i in 0..<count {
        let t = data + i * touchStride
        let state = t.load(fromByteOffset: offState, as: Int32.self)
        guard state == 3 || state == 4 else { continue }
        out.append(Finger(id: t.load(fromByteOffset: offPath, as: Int32.self),
                          x: Double(t.load(fromByteOffset: offNormX, as: Float.self)),
                          y: Double(t.load(fromByteOffset: offNormY, as: Float.self))))
    }
    return out
}

/// Size of one raw touch record, for benchmarks that fake a frame.
let rawTouchStride = touchStride

private let contactCallback: MTContactCallback = { _, data, count, _, _ in
    touches.update(parseTouchFrame(data, Int(count)))
    return 0
}

final class MouseWatcher {
    private var devices: [UnsafeMutableRawPointer] = []
    private var list: CFArray?
    var mouseCount: Int { devices.count }

    // MARK: Connect / disconnect, from IOKit (no polling)

    private var notifyPort: IONotificationPortRef?
    private var pending: DispatchWorkItem?

    /// Restarts whenever a multitouch device appears or goes away (a Bluetooth mouse
    /// waking, reconnecting or switching off). Old device handles go stale then.
    func watchConnections() {
        guard notifyPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { ctx, iterator in
            MouseWatcher.drain(iterator)
            Unmanaged<MouseWatcher>.fromOpaque(ctx!).takeUnretainedValue().scheduleRestart()
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var it: io_iterator_t = 0
            if IOServiceAddMatchingNotification(port, type, IOServiceMatching("AppleMultitouchDevice"), callback, me, &it) == KERN_SUCCESS {
                MouseWatcher.drain(it)  // arms the notification; devices present now are handled by restart()
            }
        }
    }

    private static func drain(_ it: io_iterator_t) {
        while case let o = IOIteratorNext(it), o != 0 { IOObjectRelease(o) }
    }

    /// Devices come and go in bursts: wait for it to settle.
    private func scheduleRestart() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restart() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func restart() {
        for d in devices { MT.unregister?(d, contactCallback); MT.stop?(d) }
        devices = []
        guard let createList = MT.createList, let arr = createList()?.takeRetainedValue() else { return }
        list = arr  // keeps the device refs alive
        for i in 0..<CFArrayGetCount(arr) {
            guard let raw = CFArrayGetValueAtIndex(arr, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            var fam: Int32 = 0
            _ = MT.family?(d, &fam)
            // 112/113 = Magic Mouse. Skip trackpads.
            guard (112...113).contains(fam), MT.isBuiltIn?(d) != true else { continue }
            MT.register?(d, contactCallback)
            _ = MT.start?(d, 0)
            devices.append(d)
        }
    }
}
