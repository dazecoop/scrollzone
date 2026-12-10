// Reads finger positions on the Magic Mouse through MultitouchSupport (private framework,
// loaded at runtime).

import Foundation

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

private let contactCallback: MTContactCallback = { _, data, count, _, _ in
    var out: [Finger] = []
    if let data, count > 0 {
        for i in 0..<Int(count) {
            let t = data + i * touchStride
            let state = t.load(fromByteOffset: offState, as: Int32.self)
            guard state == 3 || state == 4 else { continue }
            out.append(Finger(id: t.load(fromByteOffset: offPath, as: Int32.self),
                              x: Double(t.load(fromByteOffset: offNormX, as: Float.self)),
                              y: Double(t.load(fromByteOffset: offNormY, as: Float.self))))
        }
    }
    touches.update(out)
    return 0
}

final class MouseWatcher {
    private var devices: [UnsafeMutableRawPointer] = []
    private var list: CFArray?
    var mouseCount: Int { devices.count }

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
