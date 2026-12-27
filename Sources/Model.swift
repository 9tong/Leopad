import AppKit
import Observation
import SwiftUI

enum Category: Hashable, Identifiable {
    case all, recent
    var id: Self { self }
    var title: String { self == .all ? L("全部", "All") : L("最近使用", "Recents") }

    /// Kinds of apps, used only to name a new folder.
    private static let kinds: [(zh: String, en: String, types: [String])] = [
        ("效率", "Productivity", ["productivity", "business", "finance"]),
        ("开发", "Developer", ["developer-tools"]),
        ("创意", "Creativity", ["graphics-design", "photography", "video", "music"]),
        ("社交", "Social", ["social-networking"]),
        ("影音阅读", "Entertainment", ["entertainment", "news", "books", "sports", "magazines-and-newspapers"]),
        ("信息", "Information", ["reference", "education", "weather", "travel", "navigation", "medical", "healthcare-fitness", "lifestyle", "shopping", "food-and-drink"]),
        ("游戏", "Games", ["games"]),
        ("工具", "Utilities", ["utilities"]),
    ]
    static func sharedKind(_ a: AppInfo, _ b: AppInfo) -> String? {
        func fits(_ k: (zh: String, en: String, types: [String]), _ app: AppInfo) -> Bool {
            if k.en == "Utilities", app.isUtility { return true }
            guard let c = app.category else { return false }
            return k.types.contains(c) || (k.en == "Games" && c.hasSuffix("games"))
        }
        return kinds.first { fits($0, a) && fits($0, b) }.map { L($0.zh, $0.en) }
    }
}

enum SearchResult: Identifiable, Equatable {
    case app(String), calculation(String), file(FileSearch.Hit), web(String)
    var id: String {
        switch self {
        case .app(let p): "app:" + p
        case .calculation: "calc"
        case .file(let h): "file:" + h.id
        case .web: "web"
        }
    }
}

@Observable
final class Model {
    // Content
    private(set) var apps: [String: AppInfo] = [:]
    private(set) var layout = Layout()
    private(set) var newApps: Set<String> = []
    private(set) var loaded = false

    // Presentation
    var presented = false
    var size: CGSize = .zero
    var topInset: CGFloat = 0
    var page = 0
    var swipe: CGFloat = 0
    var folderPage = 0
    var folderSwipe: CGFloat = 0
    var category: Category = .all { didSet { page = 0; selection = nil; editing = false } }
    /// Closing a folder by any route gives the keyboard back to the search field.
    var openFolder: String? { didSet { if openFolder == nil, oldValue != nil { focusToken += 1 } } }
    var editing = false
    var selection: String?
    var pressed: String?
    var confirmDelete: String?
    var notice: String?
    var focusToken = 0

    // Search
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var results: [SearchResult] = []
    var resultIndex = 0

    // Drag
    struct Drag {
        var item: LaunchItem
        var point: CGPoint
        var offset: CGSize
        var folderID: String?       // reordering inside this folder
        var base: Layout            // arrangement without the dragged item
    }
    var drag: Drag?
    var folderTarget: String?

    @ObservationIgnored var hide: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var choosePhoto: () -> Void = {}
    @ObservationIgnored var refreshBackdrop: () -> Void = {}
    /// The background panel inside Leopad.
    var showLook = false
    private var usage: [String: Date] = [:]
    @ObservationIgnored private let settings = Settings.shared
    @ObservationIgnored private let dir = Settings.dataFolder

    private struct Saved: Codable { var layout: Layout; var newApps: Set<String>; var usage: [String: Date] }

    init() {
        let file = dir.appendingPathComponent("layout.json")
        guard let data = try? Data(contentsOf: file) else { return }
        if let s = try? JSONDecoder().decode(Saved.self, from: data) {
            layout = s.layout; newApps = s.newApps; usage = s.usage; loaded = true
        } else {
            // Never overwrite an arrangement that could not be read.
            try? FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("layout-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    func save() {
        guard loaded else { return }
        let data = try? JSONEncoder().encode(Saved(layout: layout, newApps: newApps, usage: usage))
        try? data?.write(to: dir.appendingPathComponent("layout.json"), options: .atomic)
    }

    // MARK: Apps

    func update(_ list: [AppInfo]) {
        guard !list.isEmpty else { return }
        apps = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        guard drag == nil else { return }
        if !loaded {
            layout = Self.fresh(list, capacity: settings.cols * settings.rows)
            loaded = true
        } else {
            layout.setCapacity(settings.cols * settings.rows)
            let added = layout.reconcile(installed: list.map(\.id))
            newApps.formUnion(added)
            newApps.formIntersection(apps.keys)
        }
        if let f = openFolder, layout.folder(f) == nil { openFolder = nil }
        clampPages()
        save()
        if !query.isEmpty { search() }
    }

    private static func fresh(_ list: [AppInfo], capacity: Int) -> Layout {
        Layout.initial(apps: list.filter { !$0.isUtility }.map(\.id), utilities: list.filter(\.isUtility).map(\.id),
                       folderName: L("其他", "Other"), capacity: capacity)
    }

    func resetLayout() {
        layout = Self.fresh(apps.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                            capacity: settings.cols * settings.rows)
        openFolder = nil; page = 0
        save()
    }

    func applyGrid() { layout.setCapacity(settings.cols * settings.rows); clampPages(); save() }

    func lastUsed(_ app: AppInfo) -> Date { max(usage[app.id] ?? .distantPast, app.lastUsed ?? .distantPast) }

    /// Counts apps opened from anywhere, not only from Leopad.
    func used(_ path: String) { if apps[path] != nil { usage[path] = Date() } }

    /// The tab Leopad opens on.
    var home: Category {
        guard settings.showCategories else { return .all }
        return settings.startTab == .recent && hasRecents ? .recent : .all
    }

    var hasRecents: Bool { apps.values.contains { lastUsed($0) > .distantPast } }

    // MARK: Pages

    var pages: [[LaunchItem]] {
        guard category != .all else { return layout.pages }
        let list = apps.values.filter { lastUsed($0) > .distantPast }.sorted { lastUsed($0) > lastUsed($1) }
        let cap = settings.cols * settings.rows
        return stride(from: 0, to: max(list.count, 1), by: cap).map { list[$0..<min($0 + cap, list.count)].map { .app($0.id) } }
    }

    /// One spare page while dragging, so an item can be moved to a new page.
    var pageCount: Int {
        let n = pages.count
        guard let drag, drag.folderID == nil, let last = layout.pages.last, last.contains(where: { $0.id != drag.item.id }) else { return n }
        return n + 1
    }

    private func clampPages() { page = min(max(page, 0), max(pages.count - 1, 0)) }

    func go(to p: Int) {
        withAnimation(.spring(duration: 0.38, bounce: 0.08)) {
            page = min(max(p, 0), pageCount - 1); swipe = 0
        }
        selection = nil
    }

    var grid: GridMetrics {
        let top = topInset + 74 + (settings.showCategories ? 48 : 0)
        let side = max(size.width * 0.07, 60)
        return GridMetrics(rect: CGRect(x: side, y: top, width: max(size.width - side * 2, 10), height: max(size.height - top - 84, 10)),
                           cols: settings.cols, rows: settings.rows)
    }

    // MARK: Folder geometry

    var openFolderValue: Folder? { openFolder.flatMap(layout.folder) }
    var folderPages: [[String]] {
        guard let f = openFolderValue else { return [] }
        let cap = folderGrid.capacity
        return stride(from: 0, to: max(f.apps.count, 1), by: cap).map { Array(f.apps[$0..<min($0 + cap, f.apps.count)]) }
    }
    var folderGrid: GridMetrics {
        let main = grid, count = openFolderValue?.apps.count ?? 0
        let cols = min(5, settings.cols), rows = min(max((count + cols - 1) / cols, 1), 3)
        let w = main.cell.width * CGFloat(cols), h = main.cell.height * CGFloat(rows)
        return GridMetrics(rect: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2 + 20, width: w, height: h), cols: cols, rows: rows)
    }
    var folderPanel: CGRect { folderGrid.rect.insetBy(dx: -28, dy: -26) }

    func goFolder(to p: Int) {
        withAnimation(.spring(duration: 0.35, bounce: 0.08)) {
            folderPage = min(max(p, 0), max(folderPages.count - 1, 0)); folderSwipe = 0
        }
        selection = nil
    }

    // MARK: Actions

    func launch(_ path: String) {
        guard let app = apps[path] else { return }
        usage[path] = Date()
        newApps.remove(path)
        save()
        hide()
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { NSAlert(error: error).runModal() } }
        }
    }

    func activate(_ item: LaunchItem) {
        switch item {
        case .app(let p): launch(p)
        case .folder(let f): open(folder: f.id)
        }
    }

    func open(folder id: String) {
        folderPage = 0; folderSwipe = 0; selection = nil
        withAnimation(.spring(duration: 0.38, bounce: 0.15)) { openFolder = id }
    }

    func closeFolder() {
        guard openFolder != nil else { return }
        selection = nil
        withAnimation(.spring(duration: 0.3, bounce: 0)) { openFolder = nil }
        save()
    }

    func renameFolder(_ id: String, _ name: String) { layout.updateFolder(id) { $0.name = name } }
    func dissolveFolder(_ id: String) {
        withAnimation(.spring(duration: 0.35)) { layout.dissolve(id) }
        openFolder = nil
        save()
    }

    // MARK: Tidy up

    @ObservationIgnored private var tidy: (before: Layout, after: Layout)?
    var canTidy: Bool { category == .all && layout.tidied().pages != layout.pages }
    /// Offered until the arrangement changes in another way or Leopad closes.
    var canUndoTidy: Bool { category == .all && tidy?.after.pages == layout.pages }

    func tidyUp() {
        guard drag == nil, canTidy else { return }
        let before = layout
        tidy = (before, before.tidied())
        apply(before.tidied())
    }

    func undoTidy() {
        guard drag == nil, canUndoTidy, let old = tidy?.before else { return }
        tidy = nil
        apply(old)
    }

    private func apply(_ l: Layout) {
        withAnimation(.spring(duration: 0.45, bounce: 0.1)) { layout = l; clampPages() }
        selection = nil
        save()
    }

    func endEditing() { editing = false; layout.dropEmptyPages(); clampPages(); save() }

    func reveal(_ path: String) {
        hide()
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func canDelete(_ item: LaunchItem) -> Bool {
        guard case .app(let p) = item else { return false }
        return apps[p]?.deletable ?? false
    }

    /// Moves the app to the Trash, which the user can undo from Finder.
    func performDelete() {
        guard let path = confirmDelete, let app = apps[path], app.deletable else { confirmDelete = nil; return }
        confirmDelete = nil
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle(path: path)?.bundleIdentifier ?? "-")
            .contains(where: { $0.bundleURL?.path == path }) {
            notice = L("“\(app.name)”正在运行，请先退出再删除。", "“\(app.name)” is open. Quit it first, then delete it.")
            return
        }
        NSWorkspace.shared.recycle([app.url]) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if FileManager.default.fileExists(atPath: path) {
                    self.notice = L("无法删除“\(app.name)”：\(error?.localizedDescription ?? "没有权限")\n可以右键选择“在访达中显示”，在访达里删除。",
                                    "Couldn’t delete “\(app.name)”: \(error?.localizedDescription ?? "no permission")\nRight-click it, choose Show in Finder, and delete it there.")
                    return
                }
                withAnimation(.spring(duration: 0.35)) {
                    self.apps[path] = nil
                    self.layout.reconcile(installed: Array(self.apps.keys).sorted())
                    self.layout.ghosts[path] = nil
                    self.clampPages()
                }
                if let f = self.openFolder, self.layout.folder(f) == nil { self.openFolder = nil }
                self.save()
            }
        }
    }

    func reset() {
        if drag != nil { drop() }
        query = ""; openFolder = nil; editing = false; selection = nil; confirmDelete = nil; notice = nil
        pressed = nil; swipe = 0; folderSwipe = 0
        showLook = false; tidy = nil
        if category != home { category = home }
        layout.dropEmptyPages(); clampPages()
    }

    // MARK: Search

    private func search() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        resultIndex = 0
        guard !q.isEmpty else { results = []; FileSearch.run("") { _ in }; return }
        openFolder = nil; editing = false; selection = nil
        var found: [SearchResult] = []
        if let v = Calculator.evaluate(q) { found.append(.calculation(Calculator.format(v))) }
        let ranked = apps.values.compactMap { a in a.keys.score(q).map { (a, $0) } }
            .sorted { ($0.1, lastUsed($0.0), $1.0.name) > ($1.1, lastUsed($1.0), $0.0.name) }
        found += ranked.prefix(settings.cols * 2).map { .app($0.0.id) }
        let old = results.filter { if case .file = $0 { true } else { false } }   // keep until new hits arrive, avoids flicker
        results = found + old + [.web(q)]
        FileSearch.run(q) { [weak self] hits in
            guard let self, self.query.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
            self.results = found + hits.map { .file($0) } + [.web(q)]
            self.resultIndex = min(self.resultIndex, self.results.count - 1)
        }
    }

    func activate(_ r: SearchResult, reveal wantsReveal: Bool = false) {
        switch r {
        case .app(let p): wantsReveal ? reveal(p) : launch(p)
        case .file(let h):
            if wantsReveal { reveal(h.id) } else { hide(); NSWorkspace.shared.open(URL(fileURLWithPath: h.id)) }
        case .calculation(let s):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
            hide()
        case .web(let q):
            hide()
            if let u = settings.engine.url(q) { NSWorkspace.shared.open(u) }
        }
    }

    // MARK: Keyboard selection

    enum Direction { case left, right, up, down }

    func moveSelection(_ d: Direction) {
        if !query.isEmpty { return moveResult(d) }
        let inFolder = openFolder != nil
        let g = inFolder ? folderGrid : grid
        let items = inFolder ? (folderPages[safe: folderPage] ?? []) : (pages[safe: page] ?? []).map(\.id)
        let count = inFolder ? folderPages.count : pages.count, current = inFolder ? folderPage : page
        func turn(_ p: Int, last: Bool) {
            inFolder ? goFolder(to: p) : go(to: p)
            let next = inFolder ? (folderPages[safe: p] ?? []) : (pages[safe: p] ?? []).map(\.id)
            selection = last ? next.last : next.first
        }
        guard let s = selection, let i = items.firstIndex(of: s) else { selection = items.first; return }
        switch d {
        case .left: if i > 0 { selection = items[i - 1] } else if current > 0 { turn(current - 1, last: true) }
        case .right: if i + 1 < items.count { selection = items[i + 1] } else if current + 1 < count { turn(current + 1, last: false) }
        case .up: if i >= g.cols { selection = items[i - g.cols] }
        case .down: if i + g.cols < items.count { selection = items[i + g.cols] } else if i / g.cols < (items.count - 1) / g.cols { selection = items.last }
        }
    }

    private func moveResult(_ d: Direction) {
        guard !results.isEmpty else { return }
        let cols = settings.cols
        let first = results.firstIndex { if case .app = $0 { true } else { false } } ?? 0
        let appCount = results.filter { if case .app = $0 { true } else { false } }.count
        let inApps = resultIndex >= first && resultIndex < first + appCount
        var i = resultIndex
        switch d {
        case .left: i -= 1
        case .right: i += 1
        case .down:
            if inApps { i = resultIndex + cols < first + appCount ? resultIndex + cols : first + appCount } else { i += 1 }
        case .up:
            if inApps { i = resultIndex - cols >= first ? resultIndex - cols : first - 1 } else { i -= 1 }
        }
        resultIndex = min(max(i, 0), results.count - 1)
    }

    func activateSelection(reveal wantsReveal: Bool = false) {
        if !query.isEmpty {
            if let r = results[safe: resultIndex] { activate(r, reveal: wantsReveal) }
        } else if let s = selection {
            if apps[s] != nil { wantsReveal ? reveal(s) : launch(s) }
            else if layout.folder(s) != nil { open(folder: s) }
        }
    }

    // MARK: Drag bookkeeping used by PointerController

    func setLayout(_ l: Layout) {
        guard l != layout else { return }
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) { layout = l }
    }

    func drop() {
        guard let d = drag else { return }
        if let t = folderTarget, case .app(let p) = d.item {
            withAnimation(.spring(duration: 0.3)) {
                layout = d.base.combining(app: p, into: t, folderName: folderName(for: p, t))
            }
        }
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
            drag = nil; folderTarget = nil
            layout.dropEmptyPages()
            clampPages()
        }
        save()
    }

    private func folderName(for a: String, _ b: String) -> String {
        if let x = apps[a], let y = apps[b], let kind = Category.sharedKind(x, y) { return kind }
        return L("未命名文件夹", "Untitled Folder")
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
