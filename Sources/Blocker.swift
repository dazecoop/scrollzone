// Event tap: drops Magic Mouse scroll gestures that start in the dead zone, and notes
// clicks and scrolls so the window can show them.

import AppKit

/// The dead zone, in normalized mouse-surface coordinates (x: left → right, y: back → front).
struct Zone: Equatable {
    var x0, x1, y0, y1: Double

    static let leftHalf = Zone(x0: 0, x1: 0.5, y0: 0, y1: 1)
    static let leftThird = Zone(x0: 0, x1: 1.0 / 3, y0: 0, y1: 1)
    static let rightHalf = Zone(x0: 0.5, x1: 1, y0: 0, y1: 1)

    func contains(_ f: Finger) -> Bool { f.x >= x0 && f.x <= x1 && f.y >= y0 && f.y <= y1 }
}

enum Settings {
    // Read once and kept in memory: the event tap asks on every scroll event.
    // Main thread only (the tap runs on the main run loop).
    static let d = UserDefaults.standard
    static var enabled: Bool = d.object(forKey: "enabled") as? Bool ?? true {
        didSet { d.set(enabled, forKey: "enabled") }
    }
    static var zone: Zone = {
        guard let a = d.array(forKey: "zoneRect") as? [Double], a.count == 4 else { return .rightHalf }
        return Zone(x0: a[0], x1: a[1], y0: a[2], y1: a[3])
    }() {
        didSet { d.set([zone.x0, zone.x1, zone.y0, zone.y1], forKey: "zoneRect") }
    }
}

struct Click {
    let time: CFAbsoluteTime
    let fingers: [Finger]
    let right: Bool
}

final class ScrollBlocker {
    private var tap: CFMachPort?
    private var gestureBlocked = false
    private(set) var blockedGestures = 0
    /// For the live view (main thread only).
    private(set) var lastScroll: (time: CFAbsoluteTime, blocked: Bool) = (0, false)
    private(set) var clicks: [Click] = []

    var isRunning: Bool { tap != nil }

    /// The blocking tap sees scroll events only: clicks never pass through ScrollZone
    /// unless the window is open (see `watchClicks`).
    func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, ctx in
            Unmanaged<ScrollBlocker>.fromOpaque(ctx!).takeUnretainedValue().handle(type, event)
        }, userInfo: me) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// `--noop-tap`: pass everything straight through (to compare latency with a tap doing nothing).
    static let noop = CommandLine.arguments.contains("--noop-tap")

    private var clickTap: CFMachPort?
    private var clickSource: CFRunLoopSource?

    /// While the window is open, a listen-only tap notes clicks for the live view.
    /// Listen-only: it can't delay or change them.
    func watchClicks(_ on: Bool) {
        if on, clickTap == nil {
            let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue) | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
            let me = Unmanaged.passUnretained(self).toOpaque()
            guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                            eventsOfInterest: mask, callback: { _, type, event, ctx in
                Unmanaged<ScrollBlocker>.fromOpaque(ctx!).takeUnretainedValue().handle(type, event)
            }, userInfo: me) else { return }
            clickTap = t
            clickSource = CFMachPortCreateRunLoopSource(nil, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), clickSource, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
        } else if !on, let t = clickTap {
            CGEvent.tapEnable(tap: t, enable: false)
            if let src = clickSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            CFMachPortInvalidate(t)
            clickTap = nil
            clickSource = nil
            clicks = []
        }
    }

    /// Drop a scroll starting now? Only if fingers are on the mouse and all are in the zone.
    func shouldBlockNow() -> Bool {
        let fs = touches.fingers
        let zone = Settings.zone
        return !fs.isEmpty && fs.allSatisfy(zone.contains)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let start = TapStats.now()
        if type == .scrollWheel { LatencyProbe.shared.noteHead(event, at: start) }
        if let age = TapStats.age(ofEventAt: event.timestamp) {
            if type == .scrollWheel { tapStats.scrollDelay.add(age) }
            if type == .leftMouseDown || type == .rightMouseDown { tapStats.clickDelay.add(age) }
        }
        defer { if type == .scrollWheel { tapStats.scrollWork.add(TapStats.now() - start) } }
        let pass = Unmanaged.passUnretained(event)
        if ScrollBlocker.noop { return pass }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if let clickTap { CGEvent.tapEnable(tap: clickTap, enable: true) }
            return pass
        case .leftMouseDown, .rightMouseDown:
            let fs = touches.fingers
            if !fs.isEmpty {
                let now = CFAbsoluteTimeGetCurrent()
                clicks = clicks.filter { now - $0.time < 2 } + [Click(time: now, fingers: fs, right: type == .rightMouseDown)]
            }
            return pass
        case .scrollWheel:
            break
        default:
            return pass
        }

        // Wheel mice send non-continuous scrolls: leave them alone.
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return pass }

        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)

        // Decide once per gesture (128 = may begin, 1 = began), then apply that to the
        // rest of it, including momentum after the finger lifts.
        if phase == 128 || phase == 1 {
            let block = Settings.enabled && shouldBlockNow()
            if block && phase == 1 { blockedGestures += 1 }
            gestureBlocked = block
        } else if phase == 0 && momentum == 0 {
            gestureBlocked = Settings.enabled && shouldBlockNow()  // phaseless scroll: per event
        }
        // Only report scrolls while the mouse is touched (not trackpad or momentum).
        if !touches.fingers.isEmpty { lastScroll = (CFAbsoluteTimeGetCurrent(), gestureBlocked) }
        return gestureBlocked ? nil : pass
    }
}
