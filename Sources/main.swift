// ScrollZone: ignore Magic Mouse scrolls that start in a dead zone of the touch surface.
//
// How: MultitouchSupport (private framework) reports where fingers are on the mouse.
// A CGEvent tap drops scroll gestures (and their momentum) that begin while every
// finger on the mouse is inside the dead zone.

import AppKit
import ApplicationServices

// MARK: - MultitouchSupport (loaded at runtime; private API)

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

// Layout of one touch record (96 bytes) as reverse-engineered by MiddleClick & co.
private let touchStride = 96
private let offState = 20      // Int32: 3 = make touch, 4 = touching
private let offNormX = 32      // Float 0...1, left → right

// MARK: - Shared state (touch thread writes, event tap on main thread reads)

final class TouchState {
    private var lock = os_unfair_lock()
    private var _xs: [Float] = []
    private var _time: CFAbsoluteTime = 0

    func update(_ xs: [Float]) {
        os_unfair_lock_lock(&lock); _xs = xs; _time = CFAbsoluteTimeGetCurrent(); os_unfair_lock_unlock(&lock)
    }
    /// Finger x positions on the mouse right now (empty if none / stale).
    var fingers: [Float] {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return CFAbsoluteTimeGetCurrent() - _time < 0.25 ? _xs : []
    }
}

let touches = TouchState()

private let contactCallback: MTContactCallback = { _, data, count, _, _ in
    var xs: [Float] = []
    if let data, count > 0 {
        for i in 0..<Int(count) {
            let t = data + i * touchStride
            let state = t.load(fromByteOffset: offState, as: Int32.self)
            guard state == 3 || state == 4 else { continue }
            xs.append(t.load(fromByteOffset: offNormX, as: Float.self))
        }
    }
    touches.update(xs)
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
        list = arr  // keep device refs alive
        for i in 0..<CFArrayGetCount(arr) {
            guard let raw = CFArrayGetValueAtIndex(arr, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            var fam: Int32 = 0
            _ = MT.family?(d, &fam)
            // 112/113 = Magic Mouse families. Skip trackpads.
            guard (112...113).contains(fam), MT.isBuiltIn?(d) != true else { continue }
            MT.register?(d, contactCallback)
            _ = MT.start?(d, 0)
            devices.append(d)
        }
    }
}

// MARK: - Settings

enum Zone: String, CaseIterable {
    case leftThird, leftHalf, leftTwoThirds, rightThird, rightHalf
    var title: String {
        switch self {
        case .leftThird: "Left third"
        case .leftHalf: "Left half"
        case .leftTwoThirds: "Left two-thirds"
        case .rightThird: "Right third"
        case .rightHalf: "Right half"
        }
    }
    func contains(_ x: Float) -> Bool {
        switch self {
        case .leftThird: x < 1/3
        case .leftHalf: x < 0.5
        case .leftTwoThirds: x < 2/3
        case .rightThird: x > 2/3
        case .rightHalf: x > 0.5
        }
    }
}

final class Settings {
    static let d = UserDefaults.standard
    static var enabled: Bool {
        get { d.object(forKey: "enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "enabled") }
    }
    static var zone: Zone {
        get { Zone(rawValue: d.string(forKey: "zone") ?? "") ?? .leftHalf }
        set { d.set(newValue.rawValue, forKey: "zone") }
    }
}

// MARK: - Scroll blocker (event tap)

final class ScrollBlocker {
    private var tap: CFMachPort?
    private var gestureBlocked = false
    private(set) var blockedGestures = 0

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, ctx in
            let me = Unmanaged<ScrollBlocker>.fromOpaque(ctx!).takeUnretainedValue()
            return me.handle(type, event)
        }, userInfo: me) else { return false }
        self.tap = tap
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Should a scroll starting now be dropped? Only if fingers are on the mouse and all are in the zone.
    private func shouldBlockNow() -> Bool {
        let xs = touches.fingers
        let zone = Settings.zone
        return !xs.isEmpty && xs.allSatisfy { zone.contains($0) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard Settings.enabled, type == .scrollWheel,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0  // wheel mice untouched
        else { return Unmanaged.passUnretained(event) }

        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)

        // Decide once per gesture (128 = may begin, 1 = began), then apply to the
        // rest of it, including momentum after the finger lifts.
        if phase == 128 || phase == 1 {
            let block = shouldBlockNow()
            if block && !gestureBlocked { blockedGestures += 1 }
            gestureBlocked = block
        } else if phase == 0 && momentum == 0 {
            gestureBlocked = shouldBlockNow()  // phaseless continuous scroll: decide per event
        }
        return gestureBlocked ? nil : Unmanaged.passUnretained(event)
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let watcher = MouseWatcher()
    private let blocker = ScrollBlocker()
    private let menu = NSMenu()
    private var liveTimer: Timer?
    private var retryTimer: Timer?
    private let liveItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let statsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        watcher.restart()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.watcher.restart()
        }
        // Bluetooth mice come and go; rescan now and then if none is attached.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            if self?.watcher.mouseCount == 0 { self?.watcher.restart() }
        }

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !blocker.start() {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                if self?.blocker.start() == true { t.invalidate(); self?.refreshIcon() }
            }
        }

        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()
    }

    private func refreshIcon() {
        let name = !blocker.isRunning ? "exclamationmark.triangle"
            : Settings.enabled ? "computermouse.fill" : "computermouse"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "ScrollZone")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggle = NSMenuItem(title: "Block scrolls in dead zone", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.state = Settings.enabled ? .on : .off
        toggle.target = self
        menu.addItem(toggle)

        menu.addItem(.separator())
        let header = NSMenuItem(title: "Dead zone", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for z in Zone.allCases {
            let item = NSMenuItem(title: z.title, action: #selector(pickZone(_:)), keyEquivalent: "")
            item.representedObject = z.rawValue
            item.state = Settings.zone == z ? .on : .off
            item.target = self
            item.indentationLevel = 1
            menu.addItem(item)
        }

        menu.addItem(.separator())
        liveItem.isEnabled = false
        statsItem.isEnabled = false
        menu.addItem(liveItem)
        menu.addItem(statsItem)
        updateLive()

        if !blocker.isRunning {
            let ax = NSMenuItem(title: "Grant Accessibility access…", action: #selector(openAccessibility), keyEquivalent: "")
            ax.target = self
            menu.addItem(ax)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit ScrollZone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) {
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.updateLive() }
        RunLoop.main.add(t, forMode: .common)
        liveTimer = t
    }

    func menuDidClose(_ menu: NSMenu) { liveTimer?.invalidate(); liveTimer = nil }

    private func updateLive() {
        if watcher.mouseCount == 0 {
            liveItem.title = "No Magic Mouse found"
        } else {
            let xs = touches.fingers
            if xs.isEmpty {
                liveItem.title = "Touch the mouse to test…"
            } else {
                let zone = Settings.zone
                let blocked = xs.allSatisfy { zone.contains($0) }
                let pos = xs.map { String(format: "%.0f%%", $0 * 100) }.joined(separator: ", ")
                liveItem.title = "Finger at \(pos) from left → \(blocked ? "scroll ignored" : "scroll OK")"
            }
        }
        statsItem.title = blocker.isRunning
            ? "Ignored \(blocker.blockedGestures) scroll gesture\(blocker.blockedGestures == 1 ? "" : "s")"
            : "Needs Accessibility access to block scrolls"
    }

    @objc private func toggleEnabled() { Settings.enabled.toggle(); refreshIcon() }
    @objc private func pickZone(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let z = Zone(rawValue: raw) { Settings.zone = z }
    }
    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
