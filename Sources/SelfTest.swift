#if DEBUG
import AppKit
import SwiftUI

/// Drives the real window with events posted to this process only. Debug builds, and only when
/// LEOPAD_SELFTEST names an output folder. LEOPAD_DUMMY is the path of a throwaway app used for the delete check.
@MainActor
final class SelfTest {
    let model: Model, overlay: OverlayController, out: URL
    let status: NSStatusItem?, openSettings: () -> Void, settings: () -> NSWindow?
    private var log: [String] = []
    init(model: Model, overlay: OverlayController, status: NSStatusItem?, openSettings: @escaping () -> Void, settings: @escaping () -> NSWindow?, out: URL) {
        self.model = model; self.overlay = overlay; self.status = status; self.openSettings = openSettings; self.settings = settings; self.out = out
    }

    private var panel: NSWindow { overlay.window }
    private func check(_ name: String, _ ok: Bool, _ detail: String = "") { log.append("\(ok ? "PASS" : "FAIL") \(name) \(detail)") }
    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    private func snap(_ name: String) {
        guard let v = panel.contentView?.subviews.first, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        log.append("INFO \(name): layers \(count(v.layer)), subviews \(v.subviews.count), alpha \(panel.alphaValue)")
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }

    private func count(_ l: CALayer?) -> Int { 1 + (l?.sublayers ?? []).map { count($0) }.reduce(0, +) }

    private func mouse(_ t: NSEvent.EventType, _ p: CGPoint) {
        let e = NSEvent.mouseEvent(with: t, location: CGPoint(x: p.x, y: model.size.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        NSApp.postEvent(e, atStart: false)
    }
    private func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await wait(0.05); mouse(.leftMouseUp, p); await wait(0.5) }
    private func drag(_ a: CGPoint, _ b: CGPoint, hold: Double) async {
        mouse(.leftMouseDown, a); await wait(0.05)
        for i in 1...10 { let f = CGFloat(i) / 10; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)); await wait(0.015) }
        await wait(hold); mouse(.leftMouseUp, b); await wait(0.5)
    }
    private func key(_ code: UInt16, _ s: String = "", _ m: NSEvent.ModifierFlags = []) async {
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.postEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!, atStart: false)
        }
        await wait(0.08)
    }
    private func swipe(_ total: Double, slant: Int32 = 0) async {
        for i in 0...10 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: i == 1 ? slant : 0, wheel2: Int32(total / 10), wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == 10 ? 4 : 2)
            if let n = NSEvent(cgEvent: e) { _ = overlay.scroll(n) }
            await wait(0.012)
        }
        await wait(0.6)
    }
    private func center(_ i: Int) -> CGPoint { let f = model.grid.iconFrame(i); return CGPoint(x: f.midX, y: f.midY) }

    /// The composited picture as it appears on screen. The backdrop is ours and covers everything, and macOS
    /// leaves other apps' windows out for a process without Screen Recording permission.
    private var stage: NSWindow?
    private func showStage(_ image: NSImage?) {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        let w = stage ?? NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.level = .floating; w.ignoresMouseEvents = true
        w.setFrame(screen.frame, display: false)
        w.contentView = NSHostingView(rootView: ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else { Color.white }
            VStack(alignment: .leading) { ForEach(0..<30, id: \.self) { i in Text("Document line \(i): the quick brown fox jumps over the lazy dog").foregroundStyle(.black) } }
                .padding(24).background(.white).offset(x: -260)
        }.frame(width: screen.frame.width, height: screen.frame.height).clipped())
        w.orderFrontRegardless(); stage = w
    }
    private func shot(_ name: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let i = unsafeBitCast(f, to: Capture.self)(CGRect(origin: .zero, size: model.size), 1, 0, 0x10)?.takeRetainedValue() else { log.append("INFO no shot \(name)"); return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }

    private func lookTest() async {
        let s = Settings.shared
        guard let path = ProcessInfo.processInfo.environment["LEOPAD_PHOTO"], let photo = NSImage(contentsOfFile: path) else { return }
        showStage(photo)
        s.startTab = .recent; model.used(model.apps.keys.sorted()[3]); model.used(model.apps.keys.sorted()[9])
        overlay.show(); await wait(0.9)
        check("opens on recents", model.category == .recent && model.pages[0].first?.id == model.apps.keys.sorted()[9])
        shot("L1-desktop")
        model.category = .all; await key(53, "\u{1b}"); check("esc returns to recents", model.category == .recent && model.presented)
        model.category = .all; model.showLook = true; await wait(0.6); shot("L2-panel")
        await key(53, "\u{1b}"); check("esc closes background panel", !model.showLook && model.presented)
        showStage(nil); await wait(0.4); shot("L3-white")
        check("photo imports", BackgroundPhoto.shared.use(URL(fileURLWithPath: path)))
        check("bad photo refused", !BackgroundPhoto.shared.use(URL(fileURLWithPath: "/etc/hosts")) && BackgroundPhoto.shared.exists)
        s.background = .photo; model.showLook = true; s.blur = 0; await wait(0.8); shot("L4-photo")
        model.showLook = false; s.blur = 0.5; s.photoClear = 0.4; s.glassTint = 0.5; await wait(0.8); shot("L5-photo-blur")
        overlay.hide(); await wait(0.4)
        s.resetLook(); s.startTab = .all; model.category = .all
        stage?.orderOut(nil)
    }

    /// Frame pacing of page swipes and of opening and closing, with Leo-like settings. LEOPAD_PERF=1.
    private var link: CADisplayLink?, stamps: [Double] = []
    @objc private func tick(_ l: CADisplayLink) { stamps.append(l.timestamp) }
    private func measure(_ name: String, _ body: () async -> Void) async {
        stamps = []
        let l = panel.contentView!.displayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l
        var u0 = rusage(); getrusage(RUSAGE_SELF, &u0); let t0 = CACurrentMediaTime()
        await body()
        var u1 = rusage(); getrusage(RUSAGE_SELF, &u1); let t = CACurrentMediaTime() - t0
        l.invalidate()
        let d = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }.sorted()
        let cpu = Double(u1.ru_utime.tv_sec - u0.ru_utime.tv_sec + u1.ru_stime.tv_sec - u0.ru_stime.tv_sec) + Double(u1.ru_utime.tv_usec - u0.ru_utime.tv_usec + u1.ru_stime.tv_usec - u0.ru_stime.tv_usec) / 1e6
        guard !d.isEmpty else { return }
        func f(_ x: Double) -> String { String(format: "%.1f", x) }
        log.append("PERF \(name): main \(f(Double(d.count) / t)) fps, p95 \(f(d[d.count * 95 / 100])) ms, worst \(f(d.last!)) ms, cpu \(f(cpu / t * 100))%")
    }
    /// Finger movement at 120 Hz, then the page settling.
    private func fluidSwipe(_ total: Double) async {
        for i in 0...24 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(total / 24), wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == 24 ? 4 : 2)
            if let n = NSEvent(cgEvent: e) { _ = overlay.scroll(n) }
            await wait(0.0083)
        }
        await wait(0.45)
    }
    private func perf() async {
        if let path = ProcessInfo.processInfo.environment["LEOPAD_PHOTO"] { showStage(NSImage(contentsOfFile: path)) }
        overlay.show(); await wait(1.5)
        for tab in ProcessInfo.processInfo.environment["LEOPAD_PERF"] == "oc" ? [] : [Category.all, .recent] {
            model.category = tab; await wait(0.8)
            await measure("swipe \(tab)") { for i in 0..<12 { await fluidSwipe(i % 4 < 2 ? -300 : 300) } }
        }
        overlay.hide(); await wait(0.6)
        await measure("open/close") { for _ in 0..<(ProcessInfo.processInfo.environment["LEOPAD_PERF"] == "oc" ? 14 : 8) { overlay.show(); await wait(0.45); overlay.hide(); await wait(0.35) } }
        stage?.orderOut(nil)
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    func run() async {
        if ProcessInfo.processInfo.environment["LEOPAD_PERF"] != nil {
            for _ in 0..<100 where !model.loaded { await wait(0.1) }
            overlay.pinned = true
            return await perf()
        }
        Settings.shared.startTab = .all
        for _ in 0..<100 where !model.loaded { await wait(0.1) }
        overlay.pinned = true
        overlay.show()
        await wait(1)
        let total = model.layout.allApps.count
        check("window on screen and key", overlay.isOnScreen && panel.isKeyWindow, "visible \(panel.isVisible) key \(panel.isKeyWindow) front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        check("covers screen", panel.frame == panel.screen?.frame, "\(panel.frame.size)")
        check("apps loaded", total == model.apps.count, "\(total) apps, \(model.pages.count) pages")
        check("all icons present", model.apps.values.allSatisfy { $0.icon != nil })
        snap("1-main")

        await swipe(-500); check("swipe left -> page 2", model.page == 1, "page \(model.page)")
        await swipe(500); check("swipe right -> page 1", model.page == 0)
        await swipe(-20); check("tiny swipe stays", model.page == 0)
        await swipe(-110); check("short swipe turns", model.page == 1, "page \(model.page)")
        await swipe(110, slant: 12); check("slanted start still turns", model.page == 0, "page \(model.page)")
        TrackpadPinch.shared.fakeFingers(3)
        await drag(CGPoint(x: 1000, y: model.size.height - 60), CGPoint(x: 500, y: model.size.height - 60), hold: 0.1)
        check("three-finger drag does not turn pages", model.page == 0 && model.presented)
        let before = model.layout
        TrackpadPinch.shared.fakeFingers(3); await drag(center(0), center(2), hold: 0.5)
        check("three-finger drag does not move icons", model.layout == before && model.drag == nil && model.presented)
        await wait(0.2)
        await key(124, "", .command); await wait(0.4); check("cmd-right", model.page == 1)
        await key(123, "", .command); await wait(0.4); check("cmd-left", model.page == 0)
        await key(124); await key(124); check("arrow selection", model.selection == model.pages[0][1].id)

        // Reorder: first icon to after the third.
        let a = model.pages[0][0].id, c = model.pages[0][2].id
        await drag(center(0), CGPoint(x: center(2).x + model.grid.cell.width * 0.42, y: center(2).y), hold: 0.4)
        check("drag reorder", model.pages[0].firstIndex { $0.id == a } == 2 && model.pages[0][1].id == c)

        // Make a folder, open it, take the app out again.
        let x = model.pages[0][0].id, y = model.pages[0][1].id
        await drag(center(0), center(1), hold: 0.7)
        let folder = model.pages[0].first { if case .folder(let f) = $0 { f.apps == [y, x] } else { false } }
        check("drop on app makes folder", folder != nil)
        if let folder, let i = model.pages[0].firstIndex(of: folder) {
            await click(center(i)); check("folder opens", model.openFolder == folder.id); snap("2-folder")
            let f = model.folderGrid.iconFrame(0)
            await drag(CGPoint(x: f.midX, y: f.midY), CGPoint(x: model.size.width / 2, y: model.size.height - 60), hold: 0.7)
            check("drag out of folder", model.openFolder == nil && model.layout.folder(folder.id) == nil)
        }
        // Leave gaps on the first page, then tidy up with the real button and undo.
        for _ in 0..<3 { let l = model.layout, item = l.pages[0][0]; model.setLayout(l.removing(item.id).inserting(item, page: l.pages.count - 1, index: .max)) }
        let gaps = model.layout.pages, flat = gaps.joined().map(\.id), button = CGPoint(x: model.size.width / 2 + Chrome.lookButton + 2 * (40 + Chrome.gap), y: model.topInset + 22 + 20)
        await wait(0.4); shot("T1-gaps"); await click(button); await wait(0.3); shot("T2-tidy")
        check("tidy fills the pages in order", model.layout.pages.dropLast().allSatisfy { $0.count == model.layout.capacity } && model.layout.pages.joined().map(\.id) == flat && model.canUndoTidy)
        await click(button); check("tidy can be undone", model.layout.pages == gaps && model.canTidy && model.presented)
        model.tidyUp(); await wait(0.5)
        check("no app lost while dragging", Set(model.layout.allApps) == Set(model.apps.keys) && model.layout.allApps.count == total)

        // Search through the real text field.
        for ch in "calc" { await key(UInt16(0xFF), String(ch)) }
        await wait(0.8)
        check("typing reaches search field", model.query == "calc", "'\(model.query)'")
        check("search finds app", { if case .app(let p)? = model.results.first { p.contains("Calculator") } else { false } }())
        snap("3-search")
        await key(53, "\u{1b}"); check("esc clears search", model.query.isEmpty && model.presented)
        snap("3b-after-search")
        model.query = "12*(3+4)"; await wait(0.8)
        check("calculator", model.results.first == .calculation("84")); model.query = ""
        await wait(0.3)

        snap("3c-before-press")
        // Long press, then delete the throwaway app only.
        mouse(.leftMouseDown, center(0)); await wait(0.7); mouse(.leftMouseUp, center(0)); await wait(0.3)
        check("long press jiggles", model.editing); snap("4-jiggle")
        if let dummy = ProcessInfo.processInfo.environment["LEOPAD_DUMMY"], model.apps[dummy] != nil, let pos = model.layout.position(of: dummy) {
            model.go(to: pos.page); await wait(0.5)
            let b = model.grid.badgeFrame(pos.index)
            await click(CGPoint(x: b.midX, y: b.midY))
            check("badge asks first", model.confirmDelete == dummy && FileManager.default.fileExists(atPath: dummy)); snap("5-confirm")
            if model.confirmDelete == dummy {
                await key(36, "\r"); await wait(1.5)
                check("dummy moved to trash", !FileManager.default.fileExists(atPath: dummy) && model.apps[dummy] == nil, model.notice ?? "")
            }
        } else { check("dummy app found", false) }
        check("system apps protected", model.apps.values.filter { $0.id.hasPrefix("/System/") }.allSatisfy { !model.canDelete(.app($0.id)) })
        await key(53, "\u{1b}"); check("esc ends jiggle", !model.editing && model.presented); await wait(0.5); snap("5b-after-jiggle")

        model.used(model.apps.keys.sorted()[5])
        withAnimation { model.category = .recent }; await wait(0.6)
        check("recents tab", model.pages[0].first?.id == model.apps.keys.sorted()[5]); snap("6-category")
        await key(53, "\u{1b}"); check("esc leaves category", model.category == .all)
        await key(53, "\u{1b}"); await wait(0.5); check("esc closes", !panel.isVisible)
        overlay.show(); await wait(0.6)
        await click(CGPoint(x: 12, y: model.size.height / 2)); check("click on empty space closes", !panel.isVisible)
        overlay.pinned = false
        // Open and close repeatedly, with fast reversals, as a user in a hurry would. Ask the window server each time.
        var missing = 0
        for i in 0..<14 {
            overlay.show(); await wait(0.3); if !overlay.isOnScreen { missing += 1 }
            overlay.hide()
            if i % 3 == 0 { await wait(0.05); overlay.show(); await wait(0.3); if !overlay.isOnScreen { missing += 1 }; overlay.hide() }
            await wait(0.25)
        }
        check("really on screen in every cycle", missing == 0, "missing \(missing), rebuilds \(overlay.rebuilds)")
        // A pinch while the desktop is shown belongs to macOS; the next one opens Leopad.
        typealias Send = @convention(c) (CFString, Int32) -> Void
        if let f = dlsym(dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW), "CoreDockSendNotification") {
            func toggleDesktop() { unsafeBitCast(f, to: Send.self)("com.apple.showdesktop.awake" as CFString, 0) }
            func pinch() async {
                for g in [0.1, 0.1, 0.095, 0.085, 0.075, 0.07] { TrackpadPinch.shared.fakeFingers(5, gap: g); await wait(0.02) }
                TrackpadPinch.shared.fakeFingers(0); await wait(0.5)
            }
            check("desktop not shown", !TrackpadPinch.desktopShown)
            toggleDesktop(); await wait(0.8); check("desktop shown is detected", TrackpadPinch.desktopShown)
            await pinch(); check("pinch on shown desktop leaves Leopad closed", !panel.isVisible)
            toggleDesktop(); await wait(0.8); check("desktop left is detected", !TrackpadPinch.desktopShown)
            await pinch(); check("next pinch opens Leopad", overlay.isOnScreen)
            overlay.hide(); await wait(0.6)
        }
        // The Show Desktop pause, against a stand-in for the system setting.
        let pause = ShowDesktopPause.shared
        var system = true, writes: [Bool] = [], down = 0
        pause.read = { system }; pause.write = { system = $0; writes.append($0); return true }; pause.fingers = { down }
        overlay.show(); await wait(0.4); check("system gesture untouched by default", writes.isEmpty); overlay.hide(); await wait(0.6)
        Settings.shared.pauseShowDesktop = true
        overlay.show(); await wait(0.4); check("paused while open", !system && pause.paused)
        down = 5; overlay.hide(); await wait(0.8); check("stays paused until fingers lift", !system)
        down = 0; await wait(0.5); check("restored after closing", system && !pause.paused)
        overlay.show(); await wait(0.3); overlay.hide(); await wait(0.1); overlay.show(); await wait(0.6)
        check("quick reopen keeps the pause", !system); pause.restore(); check("restored on quit or next launch", system && !pause.paused)
        overlay.hide(); await wait(0.5)
        system = false; writes = []; overlay.show(); await wait(0.3); overlay.hide(); await wait(0.6)
        check("a gesture the user turned off stays off", !system && writes.isEmpty)
        Settings.shared.pauseShowDesktop = false
        // Something takes focus while the window is still opening.
        overlay.show(); await wait(0.2); overlay.window.orderOut(nil); await wait(0.6)
        check("survives losing focus while opening", overlay.isOnScreen && overlay.window.isKeyWindow)
        overlay.reopen(); await wait(0.4); overlay.hide(); await wait(0.4)
        overlay.show(); await wait(0.2); overlay.reopen(); await wait(0.4)
        check("double open does not close", overlay.isOnScreen); overlay.hide(); await wait(0.4)
        // Simulate the reported failure: our flag says open, the window is gone.
        overlay.show(); await wait(1.0); overlay.window.orderOut(nil); await wait(0.5); model.presented = true
        overlay.toggle(); await wait(0.5)
        check("recovers from a lost window", overlay.isOnScreen && overlay.window.isKeyWindow, "rebuilds \(overlay.rebuilds)")
        openSettings(); await wait(0.8)
        check("settings window opens", settings()?.isVisible == true && !overlay.isOnScreen)
        if let v = settings()?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("7-settings.png"))
        }
        settings()?.close(); await wait(0.3)
        overlay.toggle(); await wait(0.5); check("opens after settings", overlay.isOnScreen); overlay.hide(); await wait(0.4)
        let f = status?.button?.window?.frame ?? .zero
        let right = NSScreen.screens.first?.auxiliaryTopRightArea ?? .infinite
        check("menu bar icon in view", status?.isVisible == true && f.width > 0 && f.minX >= right.minX && f.maxX <= right.maxX, "\(f)")
        check("trackpad access", TrackpadPinch.shared.available)

        // The query needs up to a few seconds on a Mac without a Spotlight index.
        var files = -1
        FileSearch.run("launch") { files = $0.count }
        for _ in 0..<60 where files < 0 { await wait(0.1) }
        check("file search", files > 0, "\(files) hits")

        overlay.pinned = true; await lookTest(); overlay.pinned = false

        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
