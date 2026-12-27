import AppKit
import CoreServices

struct AppInfo: Identifiable {
    let id: String            // bundle path
    let name: String
    let keys: SearchKeys
    let category: String?     // LSApplicationCategoryType without the prefix
    let isUtility: Bool
    let lastUsed: Date?
    let icon: CGImage?
    var url: URL { URL(fileURLWithPath: id) }
    /// Built-in apps live on the sealed system volume and cannot be removed.
    let deletable: Bool
}

final class AppScanner {
    private let queue = DispatchQueue(label: "scan", qos: .userInitiated)
    private var iconCache: [String: (Date, CGImage)] = [:]
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    var onChange: ([AppInfo]) -> Void = { _ in }

    static var roots: [String] {
        ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
    }

    func start() {
        scan()
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            Unmanaged<AppScanner>.fromOpaque(info!).takeUnretainedValue().scheduleScan()
        }, &ctx, Self.roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, 0)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    private func scheduleScan() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.scan() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    func scan() {
        queue.async { [weak self] in
            guard let self else { return }
            var seen = Set<String>()
            var paths: [String] = []
            for root in Self.roots { Self.collect(root, depth: 0, into: &paths, seen: &seen) }
            let apps = paths.compactMap { path in autoreleasepool { self.info(path) } }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async { self.onChange(apps) }
        }
    }

    private static func collect(_ dir: String, depth: Int, into out: inout [String], seen: inout Set<String>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in names where !name.hasPrefix(".") {
            let path = dir + "/" + name
            if name.hasSuffix(".app") {
                let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                if path != Bundle.main.bundlePath, seen.insert(real).inserted { out.append(path) }
            } else if depth < 3 {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                   (name as NSString).pathExtension.isEmpty || name.hasSuffix(".localized") {
                    collect(path, depth: depth + 1, into: &out, seen: &seen)
                }
            }
        }
    }

    private func info(_ path: String) -> AppInfo? {
        let url = URL(fileURLWithPath: path)
        guard let bundle = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                ?? NSDictionary(contentsOf: url.appendingPathComponent("Wrapper/iTunesMetadata.plist")) else { return nil }
        if (bundle["LSBackgroundOnly"] as? NSNumber)?.boolValue == true || (bundle["LSBackgroundOnly"] as? String) == "1" { return nil }

        var display = FileManager.default.displayName(atPath: path)
        if display.hasSuffix(".app") { display.removeLast(4) }
        let file = String(url.lastPathComponent.dropLast(4))
        let extra = [file, bundle["CFBundleName"] as? String, bundle["CFBundleDisplayName"] as? String].compactMap { $0 }
        var names = [display]
        for n in extra where !names.contains(n) { names.append(n) }

        let item = MDItemCreate(nil, path as CFString)
        let used = item.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date
        let cat = (bundle["LSApplicationCategoryType"] as? String)?.replacingOccurrences(of: "public.app-category.", with: "").lowercased()

        return AppInfo(id: path, name: display, keys: SearchKeys(names: names), category: cat,
                       isUtility: path.hasPrefix("/System/Applications/Utilities/") || path.hasPrefix("/Applications/Utilities/"),
                       lastUsed: used, icon: icon(path),
                       deletable: !path.hasPrefix("/System/") && !Self.isSystemFile(path))
    }

    private static func isSystemFile(_ path: String) -> Bool {
        var s = stat()
        return stat(path, &s) == 0 && s.st_flags & UInt32(SF_RESTRICTED) != 0
    }

    private func icon(_ path: String) -> CGImage? {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
        if let c = iconCache[path], c.0 == mtime { return c.1 }
        let image = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)   // Safari is a link; avoid its alias arrow
        var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Decode now, off the main thread, so the first swipe does not stutter.
        ctx.interpolationQuality = .high
        ctx.draw(source, in: rect)
        guard let out = ctx.makeImage() else { return source }
        iconCache[path] = (mtime, out)
        return out
    }
}

/// File search through the Spotlight index.
enum FileSearch {
    struct Hit: Identifiable, Equatable {
        let id: String
        var name: String { FileManager.default.displayName(atPath: id) }
        var folder: String { ((id as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
    }

    private static let queue = DispatchQueue(label: "files", qos: .userInitiated)
    private static let lock = NSLock()
    private static var latest = 0

    static func run(_ text: String, completion: @escaping ([Hit]) -> Void) {
        lock.lock(); latest += 1; let mine = latest; lock.unlock()
        let isCurrent = { lock.lock(); defer { lock.unlock() }; return mine == latest }
        queue.asyncAfter(deadline: .now() + 0.15) {
            guard isCurrent() else { return }
            let q = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
            // The file name also works while Spotlight indexing is off; the other attributes need the index.
            var hits = query("kMDItemFSName == \"*\(q)*\"cd || kMDItemDisplayName == \"*\(q)*\"cd")
            if hits.count < 6, text.count > 1, isCurrent() {
                let more = query("kMDItemTextContent == \"\(q)*\"cd")
                hits += more.filter { h in !hits.contains(h) }
            }
            let key = SearchKeys.fold(text)
            hits = hits.enumerated().map { i, h in
                let n = SearchKeys.fold((h.id as NSString).lastPathComponent)
                return (h, n.hasPrefix(key) ? 0 : n.contains(key) ? 1 : 2, i)
            }.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
            let result = Array(hits.prefix(8))
            DispatchQueue.main.async { if isCurrent() { completion(result) } }
        }
    }

    private static func query(_ s: String) -> [Hit] {
        guard let q = MDQueryCreate(nil, s as CFString, nil, [kMDItemLastUsedDate] as CFArray) else { return [] }
        MDQuerySetSearchScope(q, [NSHomeDirectory()] as CFArray, 0)
        MDQuerySetSortOptionFlagsForAttribute(q, kMDItemLastUsedDate, UInt32(kMDQueryReverseSortOrderFlag.rawValue))
        MDQuerySetMaxCount(q, 400)
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let library = NSHomeDirectory() + "/Library/"
        return (0..<MDQueryGetResultCount(q)).compactMap { i in
            guard let raw = MDQueryGetResultAtIndex(q, i) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            if path.hasPrefix(library), !path.hasPrefix(library + "Mobile Documents/") { return nil }
            // Apps have their own results; hidden and dependency folders are noise.
            if path.contains("/.") || path.contains("/node_modules/") || path.contains(".app/") || path.hasSuffix(".app") { return nil }
            return Hit(id: path)
        }
    }
}
