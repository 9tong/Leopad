import AppKit
import os
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = Model()
    private let scanner = AppScanner()
    private let hotKeys = HotKeyCenter()
    private let corner = HotCornerWatcher()
    private lazy var overlay = OverlayController(model: model)
    private var status: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)

    func applicationDidFinishLaunching(_ n: Notification) {
        installMenus()
        ShowDesktopPause.shared.restore()          // left over from a crash
        // A plain kill skips applicationWillTerminate.
        signal(SIGTERM, SIG_IGN)
        terminate.setEventHandler { NSApp.terminate(nil) }
        terminate.resume()
        scanner.onChange = { [weak self] in self?.model.update($0) }
        scanner.start()
        hotKeys.action = { [weak self] in self?.overlay.toggle() }
        corner.action = { [weak self] in self?.overlay.toggle() }
        TrackpadPinch.shared.action = { [weak self] e, onDesktop in
            guard let self else { return }
            let mode = Settings.shared.pinch
            Logger(subsystem: "app.leopad.Leopad", category: "pinch").notice("\(String(describing: e), privacy: .public), mode \(mode.rawValue, privacy: .public), system gesture \(TrackpadPinch.systemPinchEnabled), desktop shown \(onDesktop)")
            guard mode == .always || (mode == .auto && !TrackpadPinch.systemPinchEnabled) else { return }
            // This pinch only brings the windows back, if macOS is set to do that.
            if e == .pinchIn, onDesktop, ShowDesktopPause.shared.read() { return }
            e == .pinchIn ? self.overlay.show() : self.overlay.hide()
        }
        _ = applyTriggers()
        model.openSettings = { [weak self] in self?.showSettings() }
        model.choosePhoto = { [weak self] in self?.choosePhoto() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular, let path = app.bundleURL?.path else { return }
            self?.model.used(path)
        }
        // Trackpads are re-enumerated after sleep.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            TrackpadPinch.shared.stop()
            _ = self?.applyTriggers()
        }
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["LEOPAD_SELFTEST"] {
            let test = SelfTest(model: model, overlay: overlay, status: status, openSettings: { self.showSettings() }, settings: { self.settingsWindow }, out: URL(fileURLWithPath: dir))
            Task { @MainActor in await test.run() }
            return
        }
        #endif
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { overlay.show() }
    }

    private func applyTriggers() -> Bool {
        corner.update(Settings.shared.corner)
        // Runs even with the pinch off: it also tells three-finger drags from real clicks.
        TrackpadPinch.shared.start()
        return hotKeys.register(Settings.shared.hotKey)
    }

    /// Clicking the Dock icon, or opening the app again.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        overlay.reopen()
        return false
    }

    /// leopad://toggle, show, hide: for gesture tools such as BetterTouchTool.
    func application(_ application: NSApplication, open urls: [URL]) {
        switch urls.first?.host() {
        case "show": overlay.show()
        case "hide": overlay.hide()
        case "settings": showSettings()
        default: overlay.toggle()
        }
    }

    func applicationWillTerminate(_ n: Notification) { ShowDesktopPause.shared.restore(); model.save(); TrackpadPinch.shared.stop() }

    private func logStatusItem() {
        let w = status?.button?.window
        let seen = w?.occlusionState.contains(.visible) == true
        Logger(subsystem: "app.leopad.Leopad", category: "menubar").notice("item visible \(self.status?.isVisible == true), drawn \(seen), frame \(String(describing: w?.frame), privacy: .public), screen \(String(describing: w?.screen?.frame), privacy: .public), right area \(String(describing: w?.screen?.auxiliaryTopRightArea), privacy: .public)")
    }

    private func installMenus() {
        // A new item otherwise lands leftmost, where the notch or a full menu bar hides it. The user can still ⌘-drag it.
        let name = "LeopadMenu", key = "NSStatusItem Preferred Position \(name)"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(200, forKey: key) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = name
        item.isVisible = true
        item.button?.toolTip = "Leopad"
        item.button?.image = MenuGlyph.image()
        let menu = NSMenu()
        menu.addItem(ActionItem(title: L("打开 Leopad", "Open Leopad")) { [weak self] in self?.overlay.show() })
        menu.addItem(ActionItem(title: L("设置…", "Settings…")) { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionItem(title: L("退出 Leopad", "Quit Leopad")) { NSApp.terminate(nil) })
        item.menu = menu
        status = item
        for delay in [2.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.logStatusItem() }
        }

        // Never shown for a menu-bar app, but text fields need it for copy and paste.
        let main = NSMenu(), edit = NSMenuItem(), editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.submenu = editMenu
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    private func choosePhoto() {
        let fromOverlay = overlay.isVisible
        overlay.hide()
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.message = L("选择一张照片作为 Leopad 的背景", "Choose a photo for Leopad’s background")
        open.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        NSApp.activate()
        open.begin { [weak self] answer in
            guard let self else { return }
            if answer == .OK, let url = open.url {
                if BackgroundPhoto.shared.use(url) { Settings.shared.background = .photo } else {
                    let a = NSAlert(); a.messageText = L("无法读取这张照片", "Couldn’t read this photo"); a.runModal()
                }
            }
            // Back to where the button was, with the result visible.
            if fromOverlay { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.overlay.show(); self.model.showLook = true } }
        }
    }

    private func showSettings() {
        overlay.hide()
        if settingsWindow == nil {
            let view = SettingsView(model: model, applyTriggers: { [weak self] in self?.applyTriggers() ?? false },
                                    pauseHotKey: { [weak self] in self?.hotKeys.unregister() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        settingsWindow?.title = L("Leopad 设置", "Leopad Settings")
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { settingsWindow = nil }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
