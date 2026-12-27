import AppKit
import Carbon.HIToolbox
import Observation

enum PinchMode: String, CaseIterable { case auto, always, off }
enum HotCorner: String, CaseIterable { case none, topLeft, topRight, bottomLeft, bottomRight }
enum AppLanguage: String, CaseIterable { case system, zh, en }
enum BackgroundKind: String, CaseIterable { case desktop, photo }
enum StartTab: String, CaseIterable { case recent, all }
enum GlassStyle: String, CaseIterable { case regular, clear }
enum WebEngine: String, CaseIterable {
    case google, bing, baidu
    var title: String { switch self { case .google: "Google"; case .bing: "Bing"; case .baidu: L("百度", "Baidu") } }
    func url(_ q: String) -> URL? {
        let base = switch self {
        case .google: ("https://www.google.com/search", "q")
        case .bing: ("https://www.bing.com/search", "q")
        case .baidu: ("https://www.baidu.com/s", "wd")
        }
        var c = URLComponents(string: base.0)
        c?.queryItems = [URLQueryItem(name: base.1, value: q)]
        return c?.url
    }
}

@Observable
final class Settings {
    static let shared = Settings()
    /// The self-test sets LEOPAD_DATA_DIR and must not touch the user's own settings.
    private static let testFolder = ProcessInfo.processInfo.environment["LEOPAD_DATA_DIR"].map { URL(fileURLWithPath: $0) }
    static let dataFolder: URL = {
        let base = testFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Leopad")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    @ObservationIgnored private let d: UserDefaults = {
        guard testFolder != nil, let t = UserDefaults(suiteName: "app.leopad.selftest") else { return .standard }
        t.removePersistentDomain(forName: "app.leopad.selftest")
        return t
    }()

    var cols: Int { didSet { d.set(cols, forKey: "cols") } }
    var rows: Int { didSet { d.set(rows, forKey: "rows") } }
    var hotKey: HotKey { didSet { d.set(try? JSONEncoder().encode(hotKey), forKey: "hotKey") } }
    var pinch: PinchMode { didSet { d.set(pinch.rawValue, forKey: "pinch") } }
    var corner: HotCorner { didSet { d.set(corner.rawValue, forKey: "corner") } }
    var language: AppLanguage { didSet { d.set(language.rawValue, forKey: "language") } }
    var glass: GlassStyle { didSet { d.set(glass.rawValue, forKey: "glass") } }
    var engine: WebEngine { didSet { d.set(engine.rawValue, forKey: "engine") } }
    var showCategories: Bool { didSet { d.set(showCategories, forKey: "showCategories") } }
    var showDock: Bool { didSet { d.set(showDock, forKey: "showDock") } }

    /// For small notes that are not settings.
    var store: UserDefaults { d }
    var pauseShowDesktop: Bool { didSet { d.set(pauseShowDesktop, forKey: "pauseShowDesktop") } }
    var startTab: StartTab { didSet { d.set(startTab.rawValue, forKey: "startTab") } }
    var background: BackgroundKind { didSet { d.set(background.rawValue, forKey: "background") } }
    var blur: Double { didSet { d.set(blur, forKey: "blur") } }
    var dim: Double { didSet { d.set(dim, forKey: "dim") } }
    var photoClear: Double { didSet { d.set(photoClear, forKey: "photoClear") } }
    var glassTint: Double { didSet { d.set(glassTint, forKey: "glassTint") } }

    private static let look = (blur: 0.2, dim: 0.1, photoClear: 0.0, glassTint: 0.1)
    func resetLook() {
        background = .desktop; glass = .regular
        blur = Self.look.blur; dim = Self.look.dim; photoClear = Self.look.photoClear; glassTint = Self.look.glassTint
    }

    private init() {
        let d = d
        func read<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            d.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        d.register(defaults: ["cols": 7, "rows": 5, "showCategories": true, "blur": Self.look.blur, "dim": Self.look.dim, "photoClear": Self.look.photoClear, "glassTint": Self.look.glassTint])
        cols = min(max(d.integer(forKey: "cols"), 4), 12)
        rows = min(max(d.integer(forKey: "rows"), 3), 8)
        hotKey = d.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(HotKey.self, from: $0) } ?? .standard
        pinch = read("pinch", .auto)
        corner = read("corner", .none)
        language = read("language", .system)
        glass = read("glass", .regular)
        pauseShowDesktop = d.bool(forKey: "pauseShowDesktop")
        startTab = read("startTab", .recent)
        background = read("background", .desktop)
        blur = min(max(d.double(forKey: "blur"), 0), 1)
        dim = min(max(d.double(forKey: "dim"), 0), 0.8)
        photoClear = min(max(d.double(forKey: "photoClear"), 0), 0.9)
        glassTint = min(max(d.double(forKey: "glassTint"), 0), 1)
        engine = read("engine", .google)
        showCategories = d.bool(forKey: "showCategories")
        showDock = d.bool(forKey: "showDock")
    }

    var isChinese: Bool {
        switch language {
        case .zh: true
        case .en: false
        case .system: Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        }
    }
}

func L(_ zh: String, _ en: String) -> String { Settings.shared.isChinese ? zh : en }

struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon flags
    var label: String

    static let standard = HotKey(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥L")

    /// Needs a modifier, except for function keys.
    init?(event: NSEvent) {
        let m = event.modifierFlags
        var flags = 0, text = ""
        if m.contains(.control) { flags |= controlKey; text += "⌃" }
        if m.contains(.option) { flags |= optionKey; text += "⌥" }
        if m.contains(.shift) { flags |= shiftKey; text += "⇧" }
        if m.contains(.command) { flags |= cmdKey; text += "⌘" }
        let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        let code = Int(event.keyCode)
        if let f = fKeys.firstIndex(of: code) { text += "F\(f + 1)" }
        else if flags & (controlKey | optionKey | cmdKey) == 0 { return nil }
        else if code == kVK_Space { text += "Space" }
        else if let c = event.charactersIgnoringModifiers?.uppercased(), let u = c.unicodeScalars.first, u.value > 32, u.value < 0xF700 { text += c }
        else { return nil }
        keyCode = UInt32(code); modifiers = UInt32(flags); label = text
    }

    init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.label = label
    }
}
