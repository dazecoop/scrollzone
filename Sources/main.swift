// ScrollZone: ignore Magic Mouse scrolls that start in a dead zone of the touch surface.
// Runs in the background with no menu bar icon. Open the app again to show its window.

import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let watcher = MouseWatcher()
    private let blocker = ScrollBlocker()
    private var window: NSWindow!
    private var surfaceView: SurfaceView!
    private var frameTimer: Timer?

    private var enabledBox: NSButton!
    private var loginBox: NSButton!
    private var statsLabel: NSTextField!
    private var axBanner: NSView!
    private var mouseLabel: NSTextField!

    func applicationDidFinishLaunching(_ note: Notification) {
        let launchedAtLogin = Self.launchedAsLoginItem()

        watcher.restart()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.watcher.restart()
        }
        // Bluetooth mice come and go: rescan now and then while none is attached.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            if self?.watcher.mouseCount == 0 { self?.watcher.restart() }
        }

        buildMenu()
        buildWindow()

        // Dev aid: `ScrollZone --snapshot out.png` renders the window with fake fingers and quits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            touches.update([Finger(id: 1, x: 0.3, y: 0.7), Finger(id: 2, x: 0.72, y: 0.6)])
            surfaceView.tick()
            refreshControls()
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
            }
            exit(0)
        }

        if !blocker.start() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { return t.invalidate() }
                if self.blocker.start() { t.invalidate() }
                self.refreshControls()
            }
        }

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

    // MARK: Window

    private func showWindow() {
        refreshControls()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if frameTimer == nil {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
            RunLoop.main.add(t, forMode: .common)
            frameTimer = t
        }
    }

    func windowWillClose(_ notification: Notification) {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private var frameCount = 0
    private func frame() {
        surfaceView.tick()
        frameCount += 1
        if frameCount % 15 == 0 { refreshStatus() }
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "ScrollZone"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 700, height: 520)
        window.center()
        window.setFrameAutosaveName("ScrollZoneMain2")

        surfaceView = SurfaceView()
        surfaceView.blocker = blocker
        surfaceView.onZoneChange = { Settings.zone = $0 }

        enabledBox = NSButton(checkboxWithTitle: "Ignore scrolls that start in the red zone", target: self, action: #selector(toggleEnabled))
        loginBox = NSButton(checkboxWithTitle: "Start ScrollZone at login", target: self, action: #selector(toggleLogin))

        let hint = small("Touch the mouse to see your fingers. Drag the zone's edges to resize it, drag inside it to move it, or drag elsewhere on the mouse to draw a new one.")
        mouseLabel = small("")
        statsLabel = small("")

        let presets = NSStackView(views: [
            small("Presets:"),
            button("Left half", #selector(presetLeftHalf)),
            button("Left third", #selector(presetLeftThird)),
            button("Right half", #selector(presetRightHalf)),
        ])
        presets.spacing = 6

        // Accessibility banner (shown until access is granted).
        let axText = small("ScrollZone needs Accessibility access to ignore scrolls. Turn it on in System Settings. If ScrollZone is already listed and on, remove it with “–” and add it again (needed after each rebuild).")
        axText.textColor = .systemOrange
        let axButton = button("Open Accessibility Settings", #selector(openAccessibility))
        let ax = NSStackView(views: [axText, axButton])
        ax.orientation = .vertical
        ax.alignment = .leading
        axBanner = ax

        let footerText = small("ScrollZone keeps running in the background after you close this window. Open the app again to see this window.")
        let quit = button("Quit ScrollZone", #selector(quitApp))

        let title = NSTextField(labelWithString: "ScrollZone")
        title.font = .boldSystemFont(ofSize: 17)
        let column = NSStackView(views: [title, mouseLabel, enabledBox, statsLabel, hint, presets, ax, loginBox])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.setCustomSpacing(14, after: title)
        column.setCustomSpacing(18, after: statsLabel)
        column.setCustomSpacing(18, after: presets)
        column.setCustomSpacing(18, after: ax)
        let footer = NSStackView(views: [footerText, quit])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 8

        // Settings at the top, footer and Quit pinned to the bottom.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        let spacerColumn = NSStackView(views: [column, spacer, footer])
        spacerColumn.orientation = .vertical
        spacerColumn.alignment = .leading
        spacerColumn.distribution = .fill
        footer.widthAnchor.constraint(equalTo: spacerColumn.widthAnchor).isActive = true

        let row = NSStackView(views: [surfaceView, spacerColumn])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 16, left: 12, bottom: 20, right: 24)
        row.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(row)
        window.contentView = content
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            row.topAnchor.constraint(equalTo: content.topAnchor),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            surfaceView.topAnchor.constraint(equalTo: row.topAnchor),
            surfaceView.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            surfaceView.widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
            spacerColumn.topAnchor.constraint(equalTo: row.topAnchor, constant: 16),
            spacerColumn.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -20),
            spacerColumn.widthAnchor.constraint(equalToConstant: 360),
        ])
        for v in [hint, axText, mouseLabel!, statsLabel!] {
            v.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        footerText.widthAnchor.constraint(equalTo: footer.widthAnchor).isActive = true
        column.widthAnchor.constraint(equalTo: spacerColumn.widthAnchor).isActive = true
        surfaceView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        refreshControls()
    }

    /// A minimal main menu so ⌘W closes the window (it isn't shown: the app has no menu bar).
    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    private func small(_ s: String) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: s)
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        f.textColor = .secondaryLabelColor
        return f
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.controlSize = .small
        b.bezelStyle = .push
        return b
    }

    private func refreshControls() {
        enabledBox.state = Settings.enabled ? .on : .off
        loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        axBanner.isHidden = blocker.isRunning
        surfaceView.zone = Settings.zone
        refreshStatus()
    }

    private func refreshStatus() {
        let n = blocker.blockedGestures
        statsLabel.stringValue = blocker.isRunning
            ? "Ignored \(n) scroll\(n == 1 ? "" : "s") since ScrollZone started."
            : "Not blocking yet: waiting for Accessibility access."
        mouseLabel.stringValue = watcher.mouseCount == 0 ? "No Magic Mouse found. Is it connected?" : ""
        mouseLabel.isHidden = watcher.mouseCount > 0
    }

    // MARK: Actions

    @objc private func toggleEnabled() {
        Settings.enabled = enabledBox.state == .on
        surfaceView.needsDisplay = true
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("ScrollZone: start at login failed: \(error)")
            NSSound.beep()
        }
        refreshControls()
    }

    private func setZone(_ z: Zone) { Settings.zone = z; surfaceView.zone = z; window.invalidateCursorRects(for: surfaceView) }
    @objc private func presetLeftHalf() { setZone(.leftHalf) }
    @objc private func presetLeftThird() { setZone(.leftThird) }
    @objc private func presetRightHalf() { setZone(.rightHalf) }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func quitApp() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
