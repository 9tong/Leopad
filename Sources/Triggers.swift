import AppKit
import Carbon.HIToolbox
import os

/// System-wide shortcut through the public Carbon API. Needs no permission.
final class HotKeyCenter {
    var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    @discardableResult
    func register(_ key: HotKey) -> Bool {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
                Unmanaged<HotKeyCenter>.fromOpaque(ctx!).takeUnretainedValue().action()
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        unregister()
        let id = EventHotKeyID(signature: 0x4E4C_5044, id: 1)
        return RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

/// Opens the launcher when the pointer rests in a screen corner.
final class HotCornerWatcher {
    var action: () -> Void = {}
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var armed = true

    func update(_ corner: HotCorner) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard corner != .none else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.moved(corner) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] e in self?.moved(corner); return e }) { monitors.append(m) }
    }

    private func isInside(_ corner: HotCorner) -> Bool {
        let p = NSEvent.mouseLocation
        guard let f = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) })?.frame else { return false }
        let left = p.x <= f.minX + 2, right = p.x >= f.maxX - 2, top = p.y >= f.maxY - 2, bottom = p.y <= f.minY + 2
        return switch corner {
        case .none: false
        case .topLeft: top && left
        case .topRight: top && right
        case .bottomLeft: bottom && left
        case .bottomRight: bottom && right
        }
    }

    private func moved(_ corner: HotCorner) {
        guard isInside(corner) else { armed = true; pending?.cancel(); pending = nil; return }
        guard armed, pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pending = nil
            if isInside(corner) { armed = false; action() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}

/// Four or five finger pinch anywhere on the system.
///
/// macOS has no public API for system-wide trackpad gestures. This reads raw touches from the private
/// MultitouchSupport framework, loaded at run time: if a macOS update changes it, the app still works
/// and only this trigger is lost. An App Store build would have to remove this class.
final class TrackpadPinch {
    static let shared = TrackpadPinch()
    /// The flag tells whether the desktop was being shown when the fingers came down.
    var action: (PinchRecognizer.Event, Bool) -> Void = { _, _ in }
    private(set) var available = false

    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private var devices: CFArray?
    private var stopFn: Stop?
    private var unregisterFn: Register?
    private var recognizer = PinchRecognizer()
    private let lock = NSLock()
    private let log = Logger(subsystem: "app.leopad.Leopad", category: "pinch")

    /// Layout of the private MTTouch record: 96 bytes, state at 20, normalized x/y at 32 and 36.
    private static let stride = 96
    private static let callback: Callback = { _, touches, count, _, _ in
        var points: [CGPoint] = []
        if let touches, count > 0, count <= 20 {
            for i in 0..<Int(count) {
                let t = touches + i * TrackpadPinch.stride
                let state = t.loadUnaligned(fromByteOffset: 20, as: Int32.self)
                guard state == 3 || state == 4 else { continue }
                let x = t.loadUnaligned(fromByteOffset: 32, as: Float.self)
                let y = t.loadUnaligned(fromByteOffset: 36, as: Float.self)
                guard (-0.1...1.1).contains(x), (-0.1...1.1).contains(y) else { return 0 }
                points.append(CGPoint(x: CGFloat(x) * 1.6, y: CGFloat(y)))
            }
        }
        TrackpadPinch.shared.handle(points)
        return 0
    }

    private var threeOrMore = -1.0
    private var down = 0
    private var onDesktop = false
    /// Fingers on the trackpad right now.
    var fingers: Int { lock.lock(); defer { lock.unlock() }; return down }
    /// Three or more fingers are down, or were a moment ago. With "three finger drag" on, macOS turns them into mouse drags.
    var manyFingers: Bool {
        lock.lock(); defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - threeOrMore < 0.12
    }
    #if DEBUG
    func fakeFingers(_ n: Int, gap: Double = 0.1) { handle((0..<n).map { CGPoint(x: 0.5 + (Double($0) - Double(n - 1) / 2) * gap, y: 0.5) }) }
    #endif

    private func handle(_ points: [CGPoint]) {
        lock.lock()
        down = points.count
        if points.count >= 3 { threeOrMore = ProcessInfo.processInfo.systemUptime }
        let last = recognizer
        let event = recognizer.feed(points)
        let began = last.maxFingers == 0 && recognizer.maxFingers > 0
        lock.unlock()
        // Read before the fingers move: macOS leaves Show Desktop during the same pinch.
        if began { onDesktop = Self.desktopShown }
        let desktop = onDesktop
        if points.count <= 1, last.maxFingers > 0 {
            log.notice("touch: \(last.maxFingers) fingers, ratio \(last.minRatio, format: .fixed(precision: 2))...\(last.maxRatio, format: .fixed(precision: 2)), travel \(last.maxTravel, format: .fixed(precision: 2))")
        }
        if let event { DispatchQueue.main.async { self.action(event, desktop) } }
    }

    func start() {
        guard devices == nil,
              let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let create = dlsym(lib, "MTDeviceCreateList"),
              let register = dlsym(lib, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(lib, "MTUnregisterContactFrameCallback"),
              let start = dlsym(lib, "MTDeviceStart"), let stop = dlsym(lib, "MTDeviceStop"),
              let list = unsafeBitCast(create, to: CreateList.self)()?.takeRetainedValue() else { return }
        stopFn = unsafeBitCast(stop, to: Stop.self)
        unregisterFn = unsafeBitCast(unregister, to: Register.self)
        devices = list
        for d in Self.pointers(list) {
            unsafeBitCast(register, to: Register.self)(d, Self.callback)
            _ = unsafeBitCast(start, to: Start.self)(d, 0)
        }
        available = CFArrayGetCount(list) > 0
    }

    func stop() {
        guard let list = devices else { return }
        for d in Self.pointers(list) { unregisterFn?(d, Self.callback); _ = stopFn?(d) }
        devices = nil
        available = false
    }

    private static func pointers(_ list: CFArray) -> [UnsafeMutableRawPointer] {
        (0..<CFArrayGetCount(list)).compactMap { CFArrayGetValueAtIndex(list, $0).map(UnsafeMutableRawPointer.init(mutating:)) }
    }

    /// Whether Show Desktop is active, however it was started. macOS covers the screen with a WindowManager window
    /// on layer 18 for exactly that long; Mission Control uses other layers. Seen on macOS 27.2. If an update
    /// changes it, this stays false and a pinch simply opens Leopad.
    static var desktopShown: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains {
            guard $0[kCGWindowLayer as String] as? Int == 18, $0[kCGWindowOwnerName as String] as? String == "WindowManager",
                  let b = $0[kCGWindowBounds as String] as? [String: Any], let w = b["Width"] as? Double, let h = b["Height"] as? Double else { return false }
            return w >= 800 && h >= 500
        }
    }

    /// Whether macOS itself still opens Apps on the pinch. If so, "auto" stays out of the way.
    static var systemPinchEnabled: Bool {
        func value(_ key: String, _ domain: String) -> Int? {
            CFPreferencesAppSynchronize(domain as CFString)
            return (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber)?.intValue
        }
        // Where macOS 27 keeps the "Apps" switch under Trackpad > More Gestures.
        if let v = value("trackpadAppBrowseEnabled", "com.apple.Spotlight") { return v != 0 }
        // Older systems. The finger settings below also serve "Show Desktop", so they only matter if this is unset.
        if let v = value("showLaunchpadGestureEnabled", "com.apple.dock") { return v != 0 }
        return ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].contains { domain in
            ["TrackpadFourFingerPinchGesture", "TrackpadFiveFingerPinchGesture"].contains { (value($0, domain) ?? 0) != 0 }
        }
    }
}
