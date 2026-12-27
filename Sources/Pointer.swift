import AppKit
import SwiftUI

/// Handles every press on the icon area in one AppKit view. A SwiftUI gesture on each icon would be cancelled
/// when the icon moves to another page or out of a folder in the middle of a drag; this view always stays.
struct PointerLayer: NSViewRepresentable {
    let model: Model
    func makeNSView(context: Context) -> PointerView { PointerView(model: model) }
    func updateNSView(_ v: PointerView, context: Context) {}
}

final class PointerView: NSView {
    private let model: Model
    private enum Target { case item(LaunchItem, index: Int), badge(LaunchItem), empty }
    private struct Press { var start: CGPoint; var target: Target; var longPressed = false; var swiping = false }
    private enum Proposal: Equatable { case reorder(page: Int, index: Int), folderIndex(Int), combine(String), leaveFolder, turn(Int) }

    private var press: Press?
    private var longPress: DispatchWorkItem?
    private var proposal: Proposal?
    private var proposalWork: DispatchWorkItem?

    init(model: Model) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func target(at p: CGPoint) -> Target {
        let items: [LaunchItem], g: GridMetrics
        if model.openFolder != nil {
            items = (model.folderPages[safe: model.folderPage] ?? []).map { .app($0) }; g = model.folderGrid
        } else {
            items = model.pages[safe: model.page] ?? []; g = model.grid
        }
        guard let h = g.hit(p), let item = items[safe: h.index] else { return .empty }
        if model.editing, h.onBadge, model.canDelete(item) { return .badge(item) }
        return h.onIcon ? .item(item, index: h.index) : .empty
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        // Commits a folder rename. Otherwise the search field keeps focus, so typing always searches.
        if model.openFolder != nil { window?.makeFirstResponder(nil) }
        if model.showLook { model.showLook = false; return }
        let p = point(event), t = target(at: p)
        press = Press(start: p, target: t)
        model.selection = nil
        guard case .item(let item, _) = t else { return }
        model.pressed = item.id
        let work = DispatchWorkItem { [weak self] in
            guard let self, press != nil, model.drag == nil else { return }
            press?.longPressed = true
            model.pressed = nil
            model.editing = true
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        longPress = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var pr = press else { return }
        let p = point(event)
        if model.drag != nil { return moveDrag(p) }
        if !pr.swiping {
            guard hypot(p.x - pr.start.x, p.y - pr.start.y) > 5 else { return }
            longPress?.cancel()
            model.pressed = nil
            if case .item(let item, let index) = pr.target, model.openFolder != nil || model.category == .all {
                return beginDrag(item, index: index, at: p, from: pr.start)
            }
            pr.swiping = true
            press = pr
        }
        let dx = p.x - pr.start.x
        if model.openFolder != nil { model.folderSwipe = rubber(dx, page: model.folderPage, count: model.folderPages.count) }
        else { model.swipe = rubber(dx, page: model.page, count: model.pageCount) }
    }

    override func mouseUp(with event: NSEvent) {
        longPress?.cancel()
        model.pressed = nil
        defer { press = nil }
        if model.drag != nil { model.drop(); cancelProposal(); return }   // drop reads the folder target first
        guard let pr = press else { return }
        if pr.swiping { return finishSwipe(point(event).x - pr.start.x) }
        switch pr.target {
        case .badge(let item):
            model.confirmDelete = item.id
        case .item(let item, _):
            if pr.longPressed { return }
            if case .folder(let f) = item { model.open(folder: f.id) }
            else if !model.editing { model.activate(item) }
        case .empty:
            if model.openFolder != nil {
                if !model.folderPanel.contains(pr.start) { model.closeFolder() }
            } else if model.editing { model.endEditing() }
            else { model.hide() }
        }
    }

    func rubber(_ dx: CGFloat, page: Int, count: Int) -> CGFloat {
        (page == 0 && dx > 0) || (page == count - 1 && dx < 0) ? dx * 0.3 : dx
    }

    private func finishSwipe(_ dx: CGFloat) {
        let step = abs(dx) > 90 ? (dx < 0 ? 1 : -1) : 0
        if model.openFolder != nil { model.goFolder(to: model.folderPage + step) } else { model.go(to: model.page + step) }
    }

    // MARK: Drag

    private func beginDrag(_ item: LaunchItem, index: Int, at p: CGPoint, from start: CGPoint) {
        let g = model.openFolder != nil ? model.folderGrid : model.grid
        let c = g.iconFrame(index)
        model.drag = .init(item: item, point: p, offset: CGSize(width: c.midX - start.x, height: c.midY - start.y),
                           folderID: model.openFolder, base: model.openFolder == nil ? model.layout.removing(item.id) : model.layout)
        moveDrag(p)
    }

    private func moveDrag(_ p: CGPoint) {
        model.drag?.point = p
        guard let d = model.drag else { return }
        if let fid = d.folderID {
            if !model.folderPanel.contains(p) { return propose(.leaveFolder, after: 0.35) }
            guard let h = model.folderGrid.hit(p) else { return cancelProposal() }
            _ = fid
            return propose(.folderIndex(model.folderPage * model.folderGrid.capacity + h.index), after: 0.12)
        }
        if p.x < 44, model.page > 0 { return propose(.turn(model.page - 1), after: 0.55) }
        if p.x > bounds.width - 44, model.page < model.pageCount - 1 { return propose(.turn(model.page + 1), after: 0.55) }
        guard let h = model.grid.hit(p) else { return cancelProposal() }
        let shown = model.pages[safe: model.page] ?? []
        guard let over = shown[safe: h.index] else {
            return propose(.reorder(page: model.page, index: shown.filter { $0.id != d.item.id }.count), after: 0.12)
        }
        if over.id == d.item.id { return cancelProposal() }
        if case .app = d.item, h.onIcon, abs(h.fraction - 0.5) < 0.2 {
            return propose(.combine(over.id), after: 0.35)
        }
        let rest = shown.filter { $0.id != d.item.id }
        let i = (rest.firstIndex { $0.id == over.id } ?? rest.count) + (h.fraction > 0.5 ? 1 : 0)
        propose(.reorder(page: model.page, index: i), after: 0.12)
    }

    private func cancelProposal() {
        proposalWork?.cancel(); proposalWork = nil; proposal = nil
        if model.folderTarget != nil { withAnimation(.spring(duration: 0.2)) { model.folderTarget = nil } }
    }

    private func propose(_ new: Proposal, after delay: TimeInterval) {
        guard new != proposal else { return }
        cancelProposal()
        proposal = new
        let work = DispatchWorkItem { [weak self] in self?.apply(new) }
        proposalWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func apply(_ pr: Proposal) {
        guard let d = model.drag else { return }
        switch pr {
        case .reorder(let page, let index):
            model.setLayout(d.base.inserting(d.item, page: page, index: index))
        case .combine(let id):
            withAnimation(.spring(duration: 0.25, bounce: 0.3)) { model.folderTarget = id }
        case .turn(let p):
            model.go(to: p)
            proposal = nil            // keep turning while the pointer stays at the edge
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, let d = model.drag, proposal == nil else { return }
                moveDrag(d.point)
            }
        case .folderIndex(let i):
            guard let fid = d.folderID, case .app(let path) = d.item else { return }
            var l = model.layout
            l.updateFolder(fid) { f in
                guard let from = f.apps.firstIndex(of: path) else { return }
                f.apps.remove(at: from)
                f.apps.insert(path, at: min(i, f.apps.count))
            }
            model.setLayout(l)
        case .leaveFolder:
            guard let fid = d.folderID, case .app(let path) = d.item else { return }
            let base = model.layout.extracting(app: path, from: fid)
            model.drag?.base = base
            model.drag?.folderID = nil
            model.layoutAfterLeavingFolder(base.inserting(d.item, page: model.page, index: .max))
            proposal = nil
        }
    }

    // MARK: Context menu

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
            let i = ActionItem(title: title, run: run)
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(i)
        }
        let model = self.model
        switch target(at: point(event)) {
        case .item(let item, _), .badge(let item):
            add(L("打开", "Open"), "arrow.up.forward.app") { model.activate(item) }
            switch item {
            case .app(let p):
                add(L("在访达中显示", "Show in Finder"), "folder") { model.reveal(p) }
                if model.canDelete(item) {
                    menu.addItem(.separator())
                    add(L("移到废纸篓…", "Move to Trash…"), "trash") { model.confirmDelete = p }
                }
            case .folder(let f):
                add(L("解散文件夹", "Ungroup Folder"), "folder.badge.minus") { model.dissolveFolder(f.id) }
            }
        case .empty:
            if model.openFolder == nil {
                add(model.editing ? L("完成编辑", "Done Editing") : L("编辑图标", "Edit Icons"), "square.grid.3x3") {
                    model.editing ? model.endEditing() : (model.editing = true)
                }
                if model.canUndoTidy { add(L("撤销整理", "Undo Tidy Up"), "arrow.uturn.backward") { model.undoTidy() } }
                else if model.canTidy { add(L("整理页面", "Tidy Up Pages"), "square.grid.3x3.topleft.filled") { model.tidyUp() } }
                add(L("设置…", "Settings…"), "gearshape") { model.openSettings() }
            }
        }
        if !menu.items.isEmpty { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

extension Model {
    func layoutAfterLeavingFolder(_ l: Layout) {
        withAnimation(.spring(duration: 0.3)) { openFolder = nil }
        setLayout(l)
    }
}
