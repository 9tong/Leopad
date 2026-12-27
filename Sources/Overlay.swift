import AppKit
import os
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private var ignoring = false

    /// Three-finger drags do nothing in Leopad. They arrive as ordinary mouse events, so drop the whole press.
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown: ignoring = TrackpadPinch.shared.manyFingers
        case .leftMouseDragged: break
        case .leftMouseUp: if ignoring { ignoring = false; return }
        default: return super.sendEvent(e)
        }
        if !ignoring { super.sendEvent(e) }
    }
}

/// Owns the full-screen window and translates keyboard and trackpad events.
final class OverlayController: NSObject, NSWindowDelegate {
    let model: Model
    private var panel: OverlayPanel
    private let log = Logger(subsystem: "app.leopad.Leopad", category: "window")
    private var monitor: Any?
    private var lastHide = Date.distantPast
    private var optionTimer: DispatchWorkItem?
    private var optionEditing = false
    /// Keeps the window up while another of our own windows has focus.
    var pinned = false

    init(model: Model) {
        self.model = model
        panel = Self.makePanel(model)
        super.init()
        panel.delegate = self
        model.refreshBackdrop = { [weak self] in self?.applyBlur() }
        model.hide = { [weak self] in self?.hide() }
    }

    private static func makePanel(_ model: Model) -> OverlayPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.title = "Leopad"
        panel.acceptsMouseMovedEvents = true

        // Empty pixels would otherwise let clicks through to other apps.
        panel.ignoresMouseEvents = false
        let blur: NSView
        if BackdropBlur.available { blur = NSView() } else {
            let v = NSVisualEffectView()
            v.material = .fullScreenUI; v.blendingMode = .behindWindow; v.state = .active
            blur = v
        }
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        panel.contentView = blur
        return panel
    }

    private func applyBlur() {
        let s = Settings.shared
        let covered = s.background == .photo && s.photoClear == 0 && BackgroundPhoto.shared.image != nil
        BackdropBlur.set(covered ? 0 : Int((s.blur * 90).rounded()), for: panel)
    }

    var isVisible: Bool { model.presented }
    var window: NSWindow { panel }

    func toggle() {
        if isVisible {
            // Trust the window server, not our own flag: a window that never appeared must open, not close.
            if isOnScreen { hide() } else { rebuild() }
        }
        // Clicking the Dock icon first takes focus away, which already closed the window.
        else if Date().timeIntervalSince(lastHide) > 0.35 { show() }
    }

    /// Opening the app again. An impatient second click must not close what the first one just opened.
    func reopen() {
        if isVisible, isOnScreen, Date().timeIntervalSince(shownAt) < 1 { return }
        toggle()
    }

    var isOnScreen: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowNumber as String] as? Int) == panel.windowNumber }
    }

    /// Replaces a window that macOS refuses to put on screen.
    private func rebuild() {
        log.error("window not on screen; rebuilding (appHidden \(NSApp.isHidden), activeSpace \(self.panel.isOnActiveSpace), visible \(self.panel.isVisible))")
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel.delegate = nil
        panel.orderOut(nil)
        panel = Self.makePanel(model)
        panel.delegate = self
        rebuilds += 1
        model.presented = false
        show()
    }
    private(set) var rebuilds = 0

    private var showID = 0
    private var shownAt = Date.distantPast
    private var refocus = 0

    func show() {
        guard !isVisible else { if !isOnScreen { rebuild() }; return }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        // Just below the Dock, or above everything including the menu bar.
        let dock = Int(CGWindowLevelForKey(.dockWindow))
        panel.level = Settings.shared.showDock ? .init(dock - 1) : .init(Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.setFrame(screen.frame, display: false)
        panel.contentView?.subviews.first?.frame = CGRect(origin: .zero, size: screen.frame.size)
        model.size = screen.frame.size
        model.topInset = max(screen.safeAreaInsets.top, Settings.shared.showDock ? screen.frame.maxY - screen.visibleFrame.maxY : 0)
        model.reset()
        panel.alphaValue = 0
        shownAt = Date(); refocus = 0
        log.notice("show")
        panel.makeKeyAndOrderFront(nil)
        applyBlur()
        ShowDesktopPause.shared.begin()
        installMonitor()
        model.focusToken += 1
        withAnimation(.spring(duration: 0.38, bounce: 0.05)) { model.presented = true }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
        showID += 1
        let id = showID, before = rebuilds
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.isVisible, self.showID == id, !self.isOnScreen else { return }
            if before < 3 { self.rebuild() }
        }
    }

    func hide() {
        guard isVisible else { return }
        ShowDesktopPause.shared.end()
        lastHide = Date()
        log.notice("hide")
        optionTimer?.cancel(); optionEditing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        // The opening motion in reverse: it settles inward on a pinch and grows outward on a spread.
        withAnimation(.easeInOut(duration: 0.3)) { model.presented = false }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.24; panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, !self.isVisible else { return }
            self.panel.orderOut(nil)
            self.model.reset()
            self.model.save()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !pinned else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.panel.isKeyWindow, !self.pinned else { return }
            // Focus can bounce back to the previous app while we are opening. Only a click means "go away" that early.
            let age = Date().timeIntervalSince(self.shownAt)
            self.log.notice("lost focus \(age, format: .fixed(precision: 2)) s after opening, front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none", privacy: .public)")
            if age < 0.8, NSEvent.pressedMouseButtons == 0, self.refocus < 3 {
                self.refocus += 1
                self.panel.makeKeyAndOrderFront(nil)
                return
            }
            self.hide()
        }
    }

    // MARK: Events

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel, .magnify]) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            switch e.type {
            case .keyDown: return self.key(e) ? nil : e
            case .flagsChanged: self.flags(e); return e
            case .scrollWheel: return self.scroll(e) ? nil : e
            case .magnify: self.magnify(e); return nil
            default: return e
            }
        }
    }

    private func key(_ e: NSEvent) -> Bool {
        let text = panel.firstResponder as? NSTextView
        // Let the input method (pinyin etc.) have every key while it is composing.
        if text?.hasMarkedText() == true { return false }
        optionTimer?.cancel()
        let cmd = e.modifierFlags.contains(.command), code = Int(e.keyCode)
        let esc = 53, ret = 36, enter = 76, left = 123, right = 124, down = 125, up = 126, pgUp = 116, pgDn = 121

        if model.notice != nil { if [esc, ret, enter].contains(code) { model.notice = nil }; return true }
        if model.confirmDelete != nil {
            if code == esc { model.confirmDelete = nil } else if code == ret || code == enter { model.performDelete() }
            return true
        }
        // Renaming a folder: the text field keeps its keys.
        if model.openFolder != nil, text != nil {
            if [esc, ret, enter].contains(code) { panel.makeFirstResponder(nil); return true }
            return false
        }
        switch code {
        case esc:
            if model.openFolder != nil { model.closeFolder() }
            else if !model.query.isEmpty { model.query = "" }
            else if model.editing { model.endEditing() }
            else if model.showLook { model.showLook = false }
            else if model.category != model.home { model.category = model.home }
            else { hide() }
        case ret, enter: model.activateSelection(reveal: cmd)
        case left where cmd: turn(-1)
        case right where cmd: turn(1)
        case pgUp: turn(-1)
        case pgDn: turn(1)
        case left where model.query.isEmpty: model.moveSelection(.left)
        case right where model.query.isEmpty: model.moveSelection(.right)
        case up: model.moveSelection(.up)
        case down: model.moveSelection(.down)
        default:
            if cmd, e.charactersIgnoringModifiers == "," { model.openSettings(); return true }
            if cmd, let n = Int(e.charactersIgnoringModifiers ?? ""), (1...9).contains(n), n <= model.pages.count, model.query.isEmpty {
                model.closeFolder(); model.go(to: n - 1); return true
            }
            return false
        }
        return true
    }

    private func turn(_ step: Int) {
        guard model.query.isEmpty else { return }
        if model.openFolder != nil { model.goFolder(to: model.folderPage + step) } else { model.go(to: model.page + step) }
    }

    /// Holding Option jiggles the icons, as in the classic Launchpad.
    private func flags(_ e: NSEvent) {
        let only = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .option
        optionTimer?.cancel()
        if only, !model.editing, model.query.isEmpty {
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.isVisible, self.model.query.isEmpty else { return }
                self.optionEditing = true
                self.model.editing = true
            }
            optionTimer = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        } else if !only, optionEditing {
            optionEditing = false
            if model.confirmDelete == nil, model.drag == nil { model.endEditing() }
        }
    }

    // MARK: Two-finger swipe

    private var tracking = false
    private var vertical = false
    private var travelled: CGFloat = 0
    private var velocity: CGFloat = 0
    private var intent = CGSize.zero
    /// The page moves further than the fingers, so a short swipe is enough.
    private static let gain: CGFloat = 1.6
    private var wheelReady = Date.distantPast
    private var wheelSum: CGFloat = 0

    func scroll(_ e: NSEvent) -> Bool {
        guard model.query.isEmpty else { return false }       // results scroll normally
        guard model.confirmDelete == nil, model.notice == nil, model.drag == nil else { return true }
        let inFolder = model.openFolder != nil
        let page = inFolder ? model.folderPage : model.page
        let count = inFolder ? model.folderPages.count : model.pageCount

        if e.phase.isEmpty && e.momentumPhase.isEmpty {        // plain mouse wheel
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            guard d != 0, Date() > wheelReady else { return true }
            wheelSum += d
            if abs(wheelSum) >= (e.hasPreciseScrollingDeltas ? 20 : 1) {
                turn(wheelSum < 0 ? 1 : -1)
                wheelSum = 0
                wheelReady = Date().addingTimeInterval(0.3)
            }
            return true
        }
        if e.phase.contains(.began) { tracking = true; vertical = false; travelled = 0; velocity = 0; intent = .zero }
        guard tracking else { return true }                    // momentum after a finished swipe
        if e.phase.contains(.changed) || e.phase.contains(.began) {
            // Judge the direction over a short distance; the very first movement is often slightly slanted.
            if hypot(intent.width, intent.height) < 10 {
                intent.width += abs(e.scrollingDeltaX); intent.height += abs(e.scrollingDeltaY)
                if hypot(intent.width, intent.height) >= 10, intent.height > intent.width * 1.5 { vertical = true }
            }
            guard !vertical else { if inFolder { model.folderSwipe = 0 } else { model.swipe = 0 }; return true }
            travelled += e.scrollingDeltaX * Self.gain
            velocity = velocity * 0.6 + e.scrollingDeltaX * Self.gain * 0.4
            let atEdge = (page == 0 && travelled > 0) || (page == count - 1 && travelled < 0)
            let shown = atEdge ? travelled * 0.3 : travelled
            if inFolder { model.folderSwipe = shown } else { model.swipe = shown }
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            tracking = false
            guard !vertical else { return true }
            let projected = travelled + velocity * 12
            let step = e.phase.contains(.cancelled) || abs(projected) < model.size.width * 0.09 ? 0 : (projected < 0 ? 1 : -1)
            turn(step)
        }
        return true
    }

    private var magnified: CGFloat = 0
    /// Spreading two fingers closes the window.
    private func magnify(_ e: NSEvent) {
        if e.phase == .began { magnified = 0 }
        magnified += e.magnification
        if magnified > 0.25 { magnified = -100; hide() }
    }
}
