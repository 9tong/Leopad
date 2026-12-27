import AppKit
import os

/// macOS shows the desktop on the same spread that closes Leopad, and no permission-free way exists to keep that
/// gesture from the Dock. If the user agrees, Leopad switches the Dock's gesture off while it is open and back on
/// afterwards, through the same call System Settings uses. A note in the defaults survives a crash, so the next
/// launch can still put it back.
final class ShowDesktopPause {
    static let shared = ShowDesktopPause()
    private static let key = "showDesktopGestureEnabled", note = "showDesktopPaused"
    private let log = Logger(subsystem: "app.leopad.Leopad", category: "gesture")
    private var id = 0

    // Replaceable, so the self-test never changes the real setting.
    var read: () -> Bool = {
        typealias Copy = @convention(c) (CFArray, UnsafeMutablePointer<Unmanaged<CFDictionary>?>) -> Int32
        guard let f = ShowDesktopPause.symbol("CoreDockCopyPreferences") else { return false }
        var out: Unmanaged<CFDictionary>?
        guard unsafeBitCast(f, to: Copy.self)([key] as CFArray, &out) == 0, let d = out?.takeRetainedValue() as? [String: Any] else { return false }
        return (d[key] as? NSNumber)?.boolValue ?? false
    }
    var write: (Bool) -> Bool = { on in
        typealias Set = @convention(c) (CFDictionary) -> Int32
        guard let f = ShowDesktopPause.symbol("CoreDockSetPreferences") else { return false }
        return unsafeBitCast(f, to: Set.self)([key: on] as CFDictionary) == 0
    }
    var fingers: () -> Int = { TrackpadPinch.shared.fingers }
    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) }

    var paused: Bool { Settings.shared.store.bool(forKey: Self.note) }

    func begin() {
        id += 1
        guard Settings.shared.pauseShowDesktop, !paused, read() else { return }
        Settings.shared.store.set(true, forKey: Self.note)
        Settings.shared.store.synchronize()
        let ok = write(false)
        log.notice("show desktop paused \(ok)")
        if !ok { Settings.shared.store.removeObject(forKey: Self.note) }
    }

    /// Waits for the fingers to lift; the rest of the closing spread would otherwise still show the desktop.
    func end() {
        id += 1
        guard paused else { return }
        wait(id, since: Date())
    }

    private func wait(_ mine: Int, since start: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
            guard mine == id else { return }
            if fingers() > 0, Date().timeIntervalSince(start) < 5 { return wait(mine, since: start) }
            restore()
        }
    }

    func restore() {
        guard paused else { return }
        let ok = write(true)
        log.notice("show desktop restored \(ok)")
        if ok { Settings.shared.store.removeObject(forKey: Self.note) }
    }
}
