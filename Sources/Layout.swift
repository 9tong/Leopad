import Foundation

struct Folder: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var apps: [String]
}

/// One slot on a page. Apps are identified by their bundle path.
enum LaunchItem: Codable, Equatable, Identifiable {
    case app(String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let path): return path
        case .folder(let f): return f.id
        }
    }
}

/// Pure value type holding the arrangement. All edits go through here so they can be unit tested.
struct Layout: Codable, Equatable {
    struct Ghost: Codable, Equatable {
        var page: Int
        var index: Int
        var folderID: String?
    }

    var pages: [[LaunchItem]] = []
    var capacity: Int = 35
    /// Where vanished apps used to be, so an app that is briefly missing during an update returns to its place.
    var ghosts: [String: Ghost] = [:]

    var allApps: [String] {
        pages.joined().flatMap { item -> [String] in
            switch item {
            case .app(let p): return [p]
            case .folder(let f): return f.apps
            }
        }
    }

    func position(of id: String) -> (page: Int, index: Int)? {
        for (p, items) in pages.enumerated() {
            if let i = items.firstIndex(where: { $0.id == id }) { return (p, i) }
        }
        return nil
    }

    func folder(_ id: String) -> Folder? {
        guard let pos = position(of: id), case .folder(let f) = pages[pos.page][pos.index] else { return nil }
        return f
    }

    // MARK: Editing

    func removing(_ id: String) -> Layout {
        var copy = self
        if let pos = position(of: id) { copy.pages[pos.page].remove(at: pos.index) }
        return copy
    }

    /// Inserts and pushes overflow onto the following pages.
    func inserting(_ item: LaunchItem, page: Int, index: Int) -> Layout {
        var copy = self
        while copy.pages.count <= page { copy.pages.append([]) }
        copy.pages[page].insert(item, at: min(max(index, 0), copy.pages[page].count))
        copy.cascade(from: page)
        return copy
    }

    private mutating func cascade(from start: Int) {
        var p = start
        while p < pages.count, pages[p].count > capacity {
            let extra = Array(pages[p][capacity...])
            pages[p].removeLast(extra.count)
            if p + 1 == pages.count { pages.append([]) }
            pages[p + 1].insert(contentsOf: extra, at: 0)
            p += 1
        }
    }

    /// Drops an app on another app (makes a folder) or on a folder (adds to it).
    func combining(app: String, into targetID: String, folderName: String) -> Layout {
        guard app != targetID else { return self }
        var copy = removing(app)
        guard let pos = copy.position(of: targetID) else { return self }
        switch copy.pages[pos.page][pos.index] {
        case .app(let other):
            copy.pages[pos.page][pos.index] = .folder(Folder(name: folderName, apps: [other, app]))
        case .folder(var f):
            if !f.apps.contains(app) { f.apps.append(app) }
            copy.pages[pos.page][pos.index] = .folder(f)
        }
        return copy
    }

    /// Takes an app out of a folder. A folder left with one app turns back into that app.
    func extracting(app: String, from folderID: String) -> Layout {
        guard let pos = position(of: folderID), var f = folder(folderID) else { return self }
        var copy = self
        f.apps.removeAll { $0 == app }
        switch f.apps.count {
        case 0: copy.pages[pos.page].remove(at: pos.index)
        case 1: copy.pages[pos.page][pos.index] = .app(f.apps[0])
        default: copy.pages[pos.page][pos.index] = .folder(f)
        }
        return copy
    }

    mutating func updateFolder(_ id: String, _ change: (inout Folder) -> Void) {
        guard let pos = position(of: id), case .folder(var f) = pages[pos.page][pos.index] else { return }
        change(&f)
        pages[pos.page][pos.index] = .folder(f)
    }

    mutating func dissolve(_ id: String) {
        guard let pos = position(of: id), let f = folder(id) else { return }
        pages[pos.page].replaceSubrange(pos.index...pos.index, with: f.apps.map { .app($0) })
        cascade(from: pos.page)
    }

    mutating func dropEmptyPages() {
        pages.removeAll { $0.isEmpty }
        if pages.isEmpty { pages = [[]] }
    }

    /// Closes the gaps: later items move forward to fill earlier pages. Order and folders stay as they are.
    func tidied() -> Layout {
        var copy = self
        copy.repaginate(Array(pages.joined()))
        return copy
    }

    mutating func setCapacity(_ new: Int) {
        guard new != capacity, new > 0 else { return }
        capacity = new
        repaginate(Array(pages.joined()))
    }

    private mutating func repaginate(_ flat: [LaunchItem]) {
        pages = stride(from: 0, to: flat.count, by: capacity).map { Array(flat[$0..<min($0 + capacity, flat.count)]) }
        if pages.isEmpty { pages = [[]] }
    }

    // MARK: Sync with disk

    /// Removes apps that no longer exist and appends apps not seen before. Returns the genuinely new ones.
    @discardableResult
    mutating func reconcile(installed: [String]) -> [String] {
        let present = Set(installed)
        let known = allApps

        for path in known where !present.contains(path) {
            if let pos = position(of: path) {
                ghosts[path] = Ghost(page: pos.page, index: pos.index, folderID: nil)
                pages[pos.page].remove(at: pos.index)
            } else if let (pos, f) = folderContaining(path) {
                ghosts[path] = Ghost(page: pos.page, index: pos.index, folderID: f.id)
                self = extracting(app: path, from: f.id)
            }
        }

        let knownSet = Set(known)
        var added: [String] = []
        for path in installed where !knownSet.contains(path) {
            if let g = ghosts.removeValue(forKey: path) {
                if let fid = g.folderID, folder(fid) != nil {
                    updateFolder(fid) { $0.apps.append(path) }
                } else {
                    self = inserting(.app(path), page: min(g.page, max(pages.count - 1, 0)), index: g.index)
                }
                continue
            }
            added.append(path)
            if pages.isEmpty || pages[pages.count - 1].count >= capacity { pages.append([]) }
            pages[pages.count - 1].append(.app(path))
        }
        dropEmptyPages()
        return added
    }

    private func folderContaining(_ app: String) -> ((page: Int, index: Int), Folder)? {
        for (p, items) in pages.enumerated() {
            for (i, item) in items.enumerated() {
                if case .folder(let f) = item, f.apps.contains(app) { return ((p, i), f) }
            }
        }
        return nil
    }

    /// First-run arrangement: apps in the given order, utilities grouped like the classic Launchpad.
    static func initial(apps: [String], utilities: [String], folderName: String, capacity: Int) -> Layout {
        var layout = Layout(capacity: capacity)
        var items: [LaunchItem] = apps.map { .app($0) }
        if utilities.count > 1 {
            items.append(.folder(Folder(name: folderName, apps: utilities)))
        } else {
            items += utilities.map { .app($0) }
        }
        layout.repaginate(items)
        return layout
    }
}
