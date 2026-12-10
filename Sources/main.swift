// ScrollZone: ignore Magic Mouse scrolls that start in a dead zone of the touch surface.
// Runs in the background with no menu bar icon. Open the app again to show its window.

import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let watcher = MouseWatcher()
    private let blocker = ScrollBlocker()
    private let model = Model()
    private let surfaceView = SurfaceView()
    private var window: NSWindow!
    private var frameTimer: Timer?
    private var frameCount = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        let launchedAtLogin = Self.launchedAsLoginItem()

        // Dev aid: `open -n ScrollZone.app --args --ax-status out.txt` reports what macOS grants it.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--ax-status"), i + 1 < args.count {
            let report = "AXIsProcessTrusted=\(AXIsProcessTrusted()) tap=\(blocker.start()) listen=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess())\n"
            try? report.write(toFile: args[i + 1], atomically: true, encoding: .utf8)
            exit(0)
        }

        watcher.restart()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.watcher.restart()
        }
        // Bluetooth mice come and go: rescan now and then while none is attached.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            if self?.watcher.mouseCount == 0 { self?.watcher.restart() }
        }

        wireModel()
        buildMenu()
        buildWindow()

        if CommandLine.arguments.contains("--snapshot") { return snapshot() }

        if !blocker.start() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { return t.invalidate() }
                if self.blocker.start() { t.invalidate() }
                self.refreshSlow()
            }
        }
        refreshSlow()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refreshSlow() }

        if !launchedAtLogin || !blocker.isRunning { showWindow() }
    }

    /// Opening the app again while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    private static func launchedAsLoginItem() -> Bool {
        if let e = NSAppleEventManager.shared().currentAppleEvent,
           e.eventID == kAEOpenApplication,
           e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            return true
        }
        // Login items started by launchd don't always carry that flag; early after boot is a good hint.
        return ProcessInfo.processInfo.systemUptime < 180
    }

    // MARK: Model

    private func wireModel() {
        surfaceView.blocker = blocker
        surfaceView.onZoneChange = { [weak self] z in Settings.zone = z; self?.model.zone = z }
        model.onEnabledChange = { [weak self] in self?.surfaceView.needsDisplay = true }
        model.setZone = { [weak self] z in
            guard let self else { return }
            Settings.zone = z
            model.zone = z
            surfaceView.zone = z
            window.invalidateCursorRects(for: surfaceView)
        }
        model.toggleLogin = { [weak self] in
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch {
                NSLog("ScrollZone: start at login failed: \(error)")
                NSSound.beep()
            }
            self?.refreshSlow()
        }
        model.openAccessibility = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
        model.quit = { NSApp.terminate(nil) }
    }

    /// Battery, login item and permission: cheap, but no need to check every frame.
    private func refreshSlow() {
        model.set(\.trusted, blocker.isRunning)
        model.set(\.startAtLogin, SMAppService.mainApp.status == .enabled)
        model.set(\.battery, Battery.read())
    }

    // Status chip pacing, so it can be read: hold each state a moment, and change the
    // numbers at most a few times a second, in 5% steps.
    private var lastPos: (x: Int, y: Int, inZone: Bool)?
    private var lastPosTime: CFAbsoluteTime = 0
    private var lastTouchTime: CFAbsoluteTime = 0

    private func refreshLive() {
        model.set(\.blocked, blocker.blockedGestures)
        let now = CFAbsoluteTimeGetCurrent()
        let fingers = touches.fingers

        if let f = fingers.first {
            lastTouchTime = now
            if lastPos == nil || now - lastPosTime > 0.3 {
                let q = { (v: Double) in Int((v * 20).rounded()) * 5 }
                lastPos = (q(f.x), q(f.y), fingers.allSatisfy(Settings.zone.contains))
                lastPosTime = now
            }
        }

        let status: LiveStatus
        if let p = lastPos, now - blocker.lastScroll.time < 1.0 {
            status = blocker.lastScroll.blocked ? .ignored(x: p.x, y: p.y) : .scrolling(x: p.x, y: p.y)
        } else if let p = lastPos, now - lastTouchTime < 1.5 {
            status = .touching(x: p.x, y: p.y, inZone: p.inZone)
        } else {
            lastPos = nil
            status = watcher.mouseCount == 0 ? .noMouse : .idle
        }
        model.set(\.status, status)
    }

    // MARK: Window

    private func showWindow() {
        refreshSlow()
        // Dock icon (and menu bar) only while the window is open.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
        if frameTimer == nil {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
            RunLoop.main.add(t, forMode: .common)
            frameTimer = t
        }
    }

    func windowWillClose(_ notification: Notification) {
        frameTimer?.invalidate()
        frameTimer = nil
        // Back to the background: no Dock icon. Blocking keeps running.
        NSApp.setActivationPolicy(.accessory)
    }

    private func frame() {
        surfaceView.tick()
        frameCount += 1
        if frameCount % 3 == 0 { refreshLive() }
        if frameCount % 600 == 0 { refreshSlow() }
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 700),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "ScrollZone"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Fixed size: no resizing, no zoom, no full screen.
        window.collectionBehavior.insert(.fullScreenNone)
        let hosting = NSHostingView(rootView: ContentView(model: model, surface: surfaceView))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.setContentSize(NSSize(width: 840, height: 700))
        window.center()
        window.setFrameAutosaveName("ScrollZoneWindow")
        window.setContentSize(NSSize(width: 840, height: 700))  // a saved frame keeps its spot, not its size
    }

    /// Dev aid: `ScrollZone --snapshot out.png` renders the window with fake fingers and quits.
    private func snapshot() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { exit(1) }
        touches.update([Finger(id: 1, x: 0.3, y: 0.7), Finger(id: 2, x: 0.72, y: 0.6)])
        surfaceView.tick()
        refreshSlow()
        refreshLive()
        window.setContentSize(NSSize(width: 840, height: 700))
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))  // render offscreen
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            touches.update([Finger(id: 1, x: 0.3, y: 0.7), Finger(id: 2, x: 0.72, y: 0.6)])
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
            }
            exit(0)
        }
    }

    /// The menu bar while the window is open.
    private func buildMenu() {
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item("About ScrollZone", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Hide ScrollZone", #selector(NSApplication.hide(_:)), "h"))
        appMenu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        appMenu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit ScrollZone", #selector(NSApplication.terminate(_:)), "q"))
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
