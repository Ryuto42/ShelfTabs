import AppKit
import SwiftUI

@MainActor
public final class ShelfTabsFeature: NSObject, NSWindowDelegate {
    private let controller = ShelfController()
    private let inputMonitor = InputMonitor()
    private var settingsWindow: NSWindow?
    private var monitorRetryTimer: Timer?
    private var started = false
    // Only the standalone app sets this; it also shows the login item setting.
    package var updateSection: AnyView?

    public override init() {
        super.init()
    }

    // Brings back windows a previous run hid behind tabs, without starting the feature (for a host's safe mode).
    public static func recoverParkedWindows() {
        let journal = ParkedJournal()
        journal.recover()
        journal.flush()
    }

    public func start() {
        guard !started else { return }
        started = true
        AppSettings.registerDefaults()
        StyleCenter.start()
        setUpInput()
        controller.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(applicationActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )

        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            startMonitorRetry()
        } else if !inputMonitor.start() {
            if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
            startMonitorRetry()
        }
    }

    public func stop() {
        guard started else { return }
        started = false
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
        monitorRetryTimer?.invalidate()
        monitorRetryTimer = nil
        inputMonitor.stop()
        controller.restoreAll()
        controller.stop()
        settingsWindow?.close()
    }

    public func menuItems() -> [NSMenuItem] {
        let settings = NSMenuItem(title: loc("設定…"), action: #selector(openSettings), keyEquivalent: ",")
        let restore = NSMenuItem(title: loc("すべてのウィンドウを復元"), action: #selector(restoreAllWindows), keyEquivalent: "")
        settings.target = self
        restore.target = self
        return [settings, restore]
    }

    // 統合アプリでは、自分のウィンドウではなくホストの設定ウィンドウを開く
    public var presentSettings: (() -> Void)?

    // Called once per drag when the window is held or pushed at the very top of a screen; snapping stays off until the mouse is released.
    // originalFrame is the window's frame (CG coordinates) when the drag began.
    public var onRequestMissionControl: ((_ pid: pid_t, _ windowID: CGWindowID, _ originalFrame: CGRect) -> Void)? {
        get { controller.onRequestMissionControl }
        set { controller.onRequestMissionControl = newValue }
    }

    // Called after a half or third snap (drag or shortcut) leaves the rest of the screen open. emptyRect uses CG coordinates (top-left origin).
    public var onSnapPlaced: ((_ emptyRect: CGRect, _ placedWindowID: CGWindowID, _ placedPID: pid_t) -> Void)? {
        get { controller.onSnapPlaced }
        set { controller.onSnapPlaced = newValue }
    }

    // Moves and resizes a window into rect (CG coordinates), animated like a snap, and focuses it.
    public func place(pid: pid_t, windowID: CGWindowID, in rect: CGRect) {
        controller.place(pid: pid, windowID: windowID, in: rect)
    }

    // Moves a snapped window back to its frame from before the snap. Returns that frame (CG coordinates), or nil if it was not snapped.
    public func restoreSnapped(pid: pid_t, windowID: CGWindowID) -> CGRect? {
        controller.restoreSnapped(pid: pid, windowID: windowID)
    }

    // Windows that still sit where a snap put them.
    public func snappedWindowIDs() -> Set<CGWindowID> {
        controller.snappedWindowIDs()
    }

    // True while the window is minimized only to keep it out of a native tab merge.
    public func isMinimizedForMerge(_ windowID: CGWindowID) -> Bool {
        controller.nativeMergeMinimized.contains(windowID)
    }

    public var openDockSettings: (() -> Void)? {
        get { SettingsHost.openDockSettings }
        set { SettingsHost.openDockSettings = newValue }
    }

    public func settingsPages() -> [ShelfTabsSettingsPage] { makeSettingsPages() }

    @objc public func openSettings() {
        if let presentSettings { return presentSettings() }
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(updateSection: updateSection)))
            window.title = loc("ShelfTabs 設定")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        settingsWindow?.delegate = nil
        DispatchQueue.main.async { [weak self] in self?.settingsWindow = nil }
    }

    private func setUpInput() {
        inputMonitor.onMouseDown = { [controller] point in controller.mouseDown(at: point) }
        inputMonitor.onMouseDragged = { [controller] point, flags, deltaY in controller.mouseDragged(at: point, flags: flags, deltaY: deltaY) }
        inputMonitor.onMouseUp = { [controller] flags in controller.mouseUp(flags: flags) }
        inputMonitor.onFlagsChanged = { [controller] flags in controller.flagsChanged(flags) }
        inputMonitor.onShortcut = { [controller] action in controller.handleShortcut(action) }
        controller.onShelfPIDsChanged = { [inputMonitor] pids in inputMonitor.update(shelfPIDs: pids) }
    }

    private func startMonitorRetry() {
        guard monitorRetryTimer == nil else { return }
        monitorRetryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted(), self.inputMonitor.start() else { return }
                timer.invalidate()
                self.monitorRetryTimer = nil
                self.controller.accessibilityGranted()
            }
        }
        monitorRetryTimer?.tolerance = 1
    }

    @objc private func applicationActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        inputMonitor.update(frontmostPID: app?.processIdentifier ?? 0)
        // A revoked permission leaves a tap that can no longer act; stop it until permission returns.
        if inputMonitor.isRunning, !AXIsProcessTrusted() {
            inputMonitor.stop()
            startMonitorRetry()
        }
    }

    @objc private func restoreAllWindows() {
        controller.restoreAll()
    }
}
