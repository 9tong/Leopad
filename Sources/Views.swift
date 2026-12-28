import SwiftUI

private var glass: Glass {
    let s = Settings.shared, base: Glass = s.glass == .clear ? .clear : .regular
    return s.glassTint > 0 ? base.tint(.white.opacity(s.glassTint * 0.5)) : base
}

/// Solid button for use on top of glass; stacking glass on glass is discouraged and hurts legibility.
struct FilledCapsule: ButtonStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12).padding(.vertical, 2)
            .contentShape(.capsule)
            .background(tint, in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct RootView: View {
    @Bindable var model: Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let searching = !model.query.isEmpty, folder = model.openFolder != nil
        ZStack(alignment: .topLeading) {
            // Fades out fully behind an open folder. Kept faint and blurred there, it was blurred again for every
            // frame the folder's icons jiggled, which made them stutter.
            Pager(model: model)
                .opacity(searching || folder ? 0 : 1)
                .scaleEffect(folder ? 0.96 : 1)
                .animation(.easeOut(duration: 0.18), value: searching)

            if let f = model.openFolderValue { FolderPanel(model: model, folder: f).transition(.scale(scale: 0.6).combined(with: .opacity)) }

            PointerLayer(model: model).allowsHitTesting(!searching)

            if let f = model.openFolderValue { FolderTitle(model: model, folder: f) }
            if searching { ResultsView(model: model) }

            Chrome(model: model)
                .opacity(folder ? 0 : 1)
                .allowsHitTesting(!folder)

            if model.showLook {
                LookPanel(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, model.topInset + 74).offset(x: Chrome.lookButton)
                    .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
            }

            if let d = model.drag { FloatingIcon(model: model, drag: d) }
            if let p = model.confirmDelete, let app = model.apps[p] { DeleteDialog(model: model, app: app) }
            if let n = model.notice { NoticeDialog(model: model, text: n) }
        }
        .frame(width: model.size.width, height: model.size.height)
        .scaleEffect(model.presented || reduceMotion ? 1 : 1.12)
        .background { BackgroundView(model: model) }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

// MARK: Search field, categories, page dots

/// One row on top: tabs, search, buttons. The search field stays in the middle of the screen whatever is shown beside it.
struct Chrome: View {
    @Bindable var model: Model
    @FocusState private var focused: Bool
    @Namespace private var ns
    private let settings = Settings.shared
    static let fieldWidth: CGFloat = 340, gap: CGFloat = 12
    /// Middle of the background button, measured from the middle of the screen.
    static let lookButton = fieldWidth / 2 + gap + 20

    var body: some View {
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: Self.gap) {
                    HStack { if settings.showCategories, model.query.isEmpty { categories } }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    field
                    buttons.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer()
            if model.query.isEmpty { PageDots(model: model) }
        }
        .padding(.top, model.topInset + 22)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity)
        .onChange(of: model.focusToken, initial: true) {
            focused = false
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: model.query) { focused = true }
    }

    private var field: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).opacity(0.8)
            TextField("", text: $model.query, prompt: Text(L("搜索 App、文件、网页或计算", "Search apps, files, web, or calculate")).foregroundStyle(.white.opacity(0.75)))
                .accessibilityLabel(L("搜索", "Search"))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($focused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").opacity(0.7) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("清除", "Clear"))
            }
        }
        .padding(.horizontal, 15)
        .frame(width: Self.fieldWidth, height: 40)
        .glassEffect(glass.interactive(), in: .capsule)
    }

    private var buttons: some View {
        HStack(spacing: Self.gap) {
            round("slider.horizontal.3", L("背景与玻璃", "Background and glass")) {
                withAnimation(.spring(duration: 0.28, bounce: 0.1)) { model.showLook.toggle() }
            }
            round("gearshape", L("设置", "Settings")) { model.openSettings() }
            // Last, so that the others stay put when it is not there.
            if model.category == .all, model.query.isEmpty {
                let undo = model.canUndoTidy
                round(undo ? "arrow.uturn.backward" : "square.grid.3x3.topleft.filled",
                      undo ? L("撤销整理", "Undo tidy up") : L("整理：把后面的图标往前补满空位", "Tidy up: move later icons forward to fill the gaps"),
                      enabled: undo || model.canTidy) { undo ? model.undoTidy() : model.tidyUp() }
            }
            if model.editing {
                Button { model.endEditing() } label: { Text(L("完成", "Done")).fontWeight(.semibold).frame(height: 26) }
                    .buttonStyle(FilledCapsule(tint: .accentColor))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.editing)
    }

    private func round(_ symbol: String, _ name: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15)).opacity(enabled ? 1 : 0.4).frame(width: 40, height: 40).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(glass.interactive(), in: .circle)
        .disabled(!enabled)
        .accessibilityLabel(name)
        .help(name)
    }

    private var categories: some View {
        let list: [Category] = [.all] + (model.hasRecents ? [.recent] : [])
        return HStack(spacing: 2) {
            ForEach(list) { c in
                let on = model.category == c
                Button { withAnimation(.spring(duration: 0.32, bounce: 0.2)) { model.category = c } } label: {
                    Text(c.title)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .padding(.horizontal, 14).frame(height: 32)
                        .background { if on { Capsule().fill(.white.opacity(0.22)).matchedGeometryEffect(id: "on", in: ns) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(glass, in: .capsule)
    }
}

/// The current page's dot is a longer bar that follows the fingers during a swipe.
private struct PageDots: View {
    let model: Model
    var body: some View {
        let n = model.pageCount
        let at = min(max(CGFloat(model.page) - model.swipe / max(model.size.width, 1), 0), CGFloat(max(n - 1, 0)))
        HStack(spacing: 0) {
            ForEach(0..<n, id: \.self) { i in
                let near = max(0, 1 - abs(at - CGFloat(i)))
                Button { model.go(to: i) } label: {
                    Capsule().fill(.white.opacity(0.45 + 0.55 * near))
                        // A thin dark edge keeps the dots visible on a white background without glass around them.
                        .background { Capsule().fill(.black.opacity(0.22)).padding(-1) }
                        .frame(width: 7 + 15 * near, height: 7)
                        .padding(.horizontal, 5).frame(height: 26).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("第 \(i + 1) 页", "Page \(i + 1)"))
                .accessibilityAddTraits(i == model.page ? .isSelected : [])
            }
        }
        .opacity(n > 1 ? 1 : 0)
    }
}

// MARK: Pages

struct Pager: View {
    let model: Model
    var body: some View {
        let pages = model.pages
        ZStack(alignment: .topLeading) {
            ForEach(pages.indices, id: \.self) { p in
                PageView(model: model, items: pages[p], grid: model.grid, active: abs(p - model.page) <= 1 && model.openFolder == nil)
                    .modifier(PageOffset(model: model, index: p))
                    .accessibilityHidden(p != model.page || model.openFolder != nil || !model.query.isEmpty)
            }
            if !model.loaded { ProgressView().controlSize(.large).position(x: model.size.width / 2, y: model.size.height / 2) }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
    }
}

/// Only this modifier reads the swipe distance, so a swipe does not rebuild the icons.
private struct PageOffset: ViewModifier {
    let model: Model
    let index: Int
    func body(content: Content) -> some View {
        content.offset(x: CGFloat(index - model.page) * model.size.width + model.swipe)
    }
}

struct PageView: View {
    let model: Model
    let items: [LaunchItem]
    let grid: GridMetrics
    let active: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let f = grid.frame(i)
                IconCell(model: model, item: item, size: grid.iconSize, labelWidth: f.width - 8, active: active)
                    .frame(width: f.width, height: f.height)
                    .position(x: f.midX, y: f.midY)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
    }
}

struct IconCell: View {
    let model: Model
    let item: LaunchItem
    let size: CGFloat
    var labelWidth: CGFloat = 120
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String {
        switch item {
        case .app(let p): model.apps[p]?.name ?? ""
        case .folder(let f): f.name
        }
    }

    var body: some View {
        let selected = model.selection == item.id, target = model.folderTarget == item.id
        let jiggling = model.editing && active && !reduceMotion
        VStack(spacing: 6) {
            Group {
                if jiggling {
                    let phase = Double(abs(item.id.hashValue % 100)) / 100 * 2 * .pi
                    TimelineView(.animation) { t in
                        icon(flat: true).rotationEffect(.degrees(sin(t.date.timeIntervalSinceReferenceDate * 2 * .pi * 3.4 + phase) * 1.8))
                    }
                } else { icon(flat: false) }
            }
            .frame(width: size, height: size)
            .background {
                if target {
                    Color.clear.glassEffect(glass, in: .rect(cornerRadius: size * 0.27)).padding(-12)
                } else if selected {
                    RoundedRectangle(cornerRadius: size * 0.25).fill(.white.opacity(0.18)).padding(-9)
                }
            }
            .scaleEffect(target ? 1.08 : 1)
            .brightness(model.pressed == item.id ? -0.25 : 0)

            HStack(spacing: 4) {
                if model.newApps.contains(item.id) { Circle().fill(.blue).frame(width: 7, height: 7) }
                NameLabel(text: name, maxWidth: max(labelWidth - (model.newApps.contains(item.id) ? 11 : 0), 20))
            }
            .frame(height: 18)
            .padding(.horizontal, 4)
        }
        .opacity(model.drag?.item.id == item.id ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.activate(item) }
        .accessibilityAction(named: L("移到废纸篓", "Move to Trash")) { if model.canDelete(item) { model.confirmDelete = item.id } }
    }

    private func icon(flat: Bool) -> some View {
        ItemIcon(model: model, item: item, size: size, flat: flat)
            .overlay(alignment: .topLeading) {
                if model.editing, model.canDelete(item) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        // Plain fill on purpose: dozens of moving glass shapes are expensive, and Apple advises using glass sparingly.
                        .background { Circle().fill(Color(white: 0.32).opacity(0.94)).overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75) } }
                        .offset(x: -8, y: -8)
                        .transition(.scale)
                }
            }
    }
}

struct ItemIcon: View {
    let model: Model
    let item: LaunchItem
    let size: CGFloat
    /// Draws a folder as one picture, so that it turns exactly as an app icon does.
    var flat = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        switch item {
        case .app(let p): AppIcon(image: model.apps[p]?.icon, size: size)
        case .folder(let f):
            let m = FolderTile(size: size)
            if flat, let image = FolderImage.image(f.apps.prefix(9).map { model.apps[$0] }, size: size, scale: max(scale, 1)) {
                AppIcon(image: image, size: size)
            } else {
                VStack(alignment: .leading, spacing: m.gap) {
                    ForEach(0..<3, id: \.self) { r in
                        HStack(spacing: m.gap) {
                            ForEach(0..<3, id: \.self) { c in
                                AppIcon(image: f.apps[safe: r * 3 + c].flatMap { model.apps[$0]?.icon }, size: m.mini)
                            }
                        }
                    }
                }
                .frame(width: m.tile, height: m.tile)
                .background { Color.clear.glassEffect(glass, in: .rect(cornerRadius: m.radius)) }
                .frame(width: size, height: size)
            }
        }
    }
}

struct AppIcon: View {
    let image: CGImage?
    let size: CGFloat
    var body: some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size, height: size)
        } else { Color.clear.frame(width: size, height: size) }
    }
}

struct FloatingIcon: View {
    let model: Model
    let drag: Model.Drag
    var body: some View {
        ItemIcon(model: model, item: drag.item, size: model.grid.iconSize)
            .scaleEffect(model.folderTarget == nil ? 1.1 : 0.75)
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            .position(x: drag.point.x + drag.offset.width, y: drag.point.y + drag.offset.height)
            .allowsHitTesting(false)
            .animation(.spring(duration: 0.2), value: model.folderTarget)
    }
}

// MARK: Folder

struct FolderPanel: View {
    let model: Model
    let folder: Folder
    var body: some View {
        let panel = model.folderPanel, g = model.folderGrid, pages = model.folderPages
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: panel.width, height: panel.height)
                .glassEffect(glass, in: .rect(cornerRadius: 40))
                .position(x: panel.midX, y: panel.midY)
            ZStack(alignment: .topLeading) {
                ForEach(pages.indices, id: \.self) { p in
                    PageView(model: model, items: pages[p].map { .app($0) }, grid: g, active: p == model.folderPage)
                        .offset(x: CGFloat(p - model.folderPage) * panel.width + model.folderSwipe)
                        .accessibilityHidden(p != model.folderPage)
                }
            }
            .mask { RoundedRectangle(cornerRadius: 40).frame(width: panel.width, height: panel.height).position(x: panel.midX, y: panel.midY) }
            if pages.count > 1 {
                HStack(spacing: 9) {
                    ForEach(pages.indices, id: \.self) { i in Circle().fill(.white.opacity(i == model.folderPage ? 1 : 0.4)).frame(width: 7, height: 7) }
                }
                .position(x: panel.midX, y: panel.maxY - 13)
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
    }
}

struct FolderTitle: View {
    let model: Model
    let folder: Folder
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(L("文件夹名称", "Folder name"), text: $name)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.system(size: 28, weight: .semibold))
            .focused($focused)
            .padding(.horizontal, 18)
            .frame(width: 420, height: 48)
            .background { if focused { Capsule().fill(.white.opacity(0.15)) } }
            .position(x: model.folderPanel.midX, y: model.folderPanel.minY - 42)
            .onAppear { name = folder.name; DispatchQueue.main.async { focused = false } }
            .onChange(of: name) { let t = name.trimmingCharacters(in: .whitespaces); if !t.isEmpty { model.renameFolder(folder.id, t) } }
            .onChange(of: focused) { if !focused { name = model.layout.folder(folder.id)?.name ?? name; model.save() } }
    }
}

// MARK: Search results

struct ResultsView: View {
    let model: Model
    private let settings = Settings.shared

    var body: some View {
        let g = model.grid
        let indexed = Array(model.results.enumerated())
        let apps = indexed.filter { if case .app = $0.element { true } else { false } }
        let rows = indexed.filter { if case .app = $0.element { false } else { true } }
        let calc = rows.filter { $0.element.id == "calc" }, others = rows.filter { $0.element.id != "calc" }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 22) {
                    ForEach(calc, id: \.element.id) { i, r in row(i, r).padding(6).background { Color.clear.glassEffect(glass, in: .rect(cornerRadius: 22)) } }
                    if !apps.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(g.cell.width), spacing: 0), count: settings.cols), spacing: 0) {
                            ForEach(apps, id: \.element.id) { i, r in
                                if case .app(let p) = r {
                                    Button { model.activate(r) } label: {
                                        IconCell(model: model, item: .app(p), size: g.iconSize, labelWidth: g.cell.width - 8)
                                            .background { if i == model.resultIndex { RoundedRectangle(cornerRadius: 26).fill(.white.opacity(0.16)).padding(-10) } }
                                            .frame(width: g.cell.width, height: g.iconSize + 56)
                                            .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain).id(r.id)
                                }
                            }
                        }
                    }
                    VStack(spacing: 0) { ForEach(others, id: \.element.id) { i, r in row(i, r) } }
                        .padding(6)
                        .background { Color.clear.glassEffect(glass, in: .rect(cornerRadius: 22)) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .frame(minHeight: model.size.height - model.topInset - 110, alignment: .top)
                .contentShape(.rect)
                .onTapGesture { model.hide() }
            }
            .scrollIndicators(.never)
            .onChange(of: model.resultIndex) { if let r = model.results[safe: model.resultIndex] { proxy.scrollTo(r.id) } }
        }
        .padding(.top, model.topInset + 84)
        .frame(width: model.size.width, height: model.size.height)
    }

    private func row(_ i: Int, _ r: SearchResult) -> some View {
        Button { model.activate(r) } label: {
            HStack(spacing: 12) {
                switch r {
                case .file(let h):
                    Image(nsImage: NSWorkspace.shared.icon(forFile: h.id)).resizable().frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(h.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Text(h.folder).font(.system(size: 11)).opacity(0.65).lineLimit(1).truncationMode(.middle)
                    }
                case .calculation(let s):
                    Image(systemName: "equal.circle.fill").font(.system(size: 24)).frame(width: 30)
                    Text(s).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                case .web(let q):
                    Image(systemName: "globe").font(.system(size: 20)).frame(width: 30, height: 30)
                    Text(L("在 \(settings.engine.title) 中搜索“\(q)”", "Search \(settings.engine.title) for “\(q)”")).font(.system(size: 14)).lineLimit(1)
                case .app: EmptyView()
                }
                Spacer(minLength: 8)
                if i == model.resultIndex {
                    Text(r.id == "calc" ? L("回车拷贝", "Return to copy") : "↩").font(.system(size: 12)).opacity(0.7)
                }
            }
            .padding(.horizontal, 12).frame(width: 620, height: 48)
            .background { if i == model.resultIndex { RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.18)) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).id(r.id)
    }
}

// MARK: Dialogs

private struct Dialog<Content: View>: View {
    let dismiss: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(.rect).onTapGesture(perform: dismiss)
            VStack(spacing: 14) { content }
                .padding(24).frame(width: 340)
                // Glass goes behind the content: inside it, button colours would be turned into vibrant white.
                .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 32)) }
        }
    }
}

struct DeleteDialog: View {
    let model: Model
    let app: AppInfo
    var body: some View {
        Dialog { model.confirmDelete = nil } content: {
            AppIcon(image: app.icon, size: 72)
            Text(L("要删除“\(app.name)”吗？", "Delete “\(app.name)”?")).font(.headline).multilineTextAlignment(.center)
            Text(L("App 会移到废纸篓，可以从废纸篓恢复。", "The app moves to the Trash, where you can restore it."))
                .font(.system(size: 13)).opacity(0.8).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { model.confirmDelete = nil } label: { Text(L("取消", "Cancel")).frame(maxWidth: .infinity, minHeight: 26) }.buttonStyle(FilledCapsule(tint: .white.opacity(0.18)))
                Button { model.performDelete() } label: { Text(L("删除", "Delete")).frame(maxWidth: .infinity, minHeight: 26) }
                    .buttonStyle(FilledCapsule(tint: .red))
            }
        }
    }
}

struct NoticeDialog: View {
    let model: Model
    let text: String
    var body: some View {
        Dialog { model.notice = nil } content: {
            Text(text).font(.system(size: 14)).multilineTextAlignment(.center)
            Button { model.notice = nil } label: { Text(L("好", "OK")).frame(maxWidth: .infinity, minHeight: 26) }.buttonStyle(FilledCapsule(tint: .accentColor))
        }
    }
}
