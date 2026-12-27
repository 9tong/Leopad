import XCTest

final class CoreTests: XCTestCase {
    private func layout(_ n: Int, cap: Int) -> Layout {
        Layout.initial(apps: (0..<n).map { "a\($0)" }, utilities: [], folderName: "x", capacity: cap)
    }

    func testInitialPagination() {
        let l = Layout.initial(apps: ["a", "b", "c"], utilities: ["u", "v"], folderName: "Other", capacity: 3)
        XCTAssertEqual(l.pages.map(\.count), [3, 1])
        XCTAssertEqual(l.allApps, ["a", "b", "c", "u", "v"])
    }

    func testInsertCascadesAndLosesNothing() {
        let l = layout(6, cap: 3)
        let moved = l.removing("a5").inserting(.app("a5"), page: 0, index: 1)
        XCTAssertEqual(moved.pages.map { $0.map(\.id) }, [["a0", "a5", "a1"], ["a2", "a3", "a4"]])
        XCTAssertEqual(Set(moved.allApps), Set(l.allApps))
    }

    func testMoveToNewPage() {
        var l = layout(2, cap: 3).removing("a0").inserting(.app("a0"), page: 1, index: 0)
        l.dropEmptyPages()
        XCTAssertEqual(l.pages.map { $0.map(\.id) }, [["a1"], ["a0"]])
    }

    func testFolderLifecycle() throws {
        var l = layout(3, cap: 5).combining(app: "a0", into: "a1", folderName: "F")
        let id = l.pages[0][0].id
        XCTAssertEqual(l.folder(id)?.apps, ["a1", "a0"])
        l = l.combining(app: "a2", into: id, folderName: "F")
        XCTAssertEqual(l.folder(id)?.apps.count, 3)
        l = l.extracting(app: "a2", from: id)
        XCTAssertEqual(l.folder(id)?.apps.count, 2)
        l = l.extracting(app: "a1", from: id)
        XCTAssertEqual(l.pages, [[.app("a0")]])
    }

    func testReconcileAddsRemovesAndRestoresPlace() {
        var l = layout(4, cap: 10)
        XCTAssertEqual(l.reconcile(installed: ["a0", "a2", "a3", "new"]), ["new"])
        XCTAssertEqual(l.allApps, ["a0", "a2", "a3", "new"])
        XCTAssertEqual(l.reconcile(installed: ["a0", "a1", "a2", "a3", "new"]), [])
        XCTAssertEqual(l.allApps, ["a0", "a1", "a2", "a3", "new"])
    }

    func testTidyFillsGapsInOrder() {
        let f = LaunchItem.folder(Folder(id: "F", name: "x", apps: ["p", "q"]))
        var l = Layout(capacity: 3)
        l.pages = [[.app("a")], [.app("b"), f], [], [.app("c"), .app("d")]]
        let t = l.tidied()
        XCTAssertEqual(t.pages, [[.app("a"), .app("b"), f], [.app("c"), .app("d")]])
        XCTAssertEqual(t.tidied(), t)
        XCTAssertEqual(Layout(capacity: 3).tidied().pages, [[]])
    }

    func testCapacityChangeKeepsOrder() {
        var l = layout(7, cap: 3)
        l.setCapacity(5)
        XCTAssertEqual(l.pages.map(\.count), [5, 2])
        XCTAssertEqual(l.allApps, (0..<7).map { "a\($0)" })
    }

    func testLayoutCodable() throws {
        let l = layout(3, cap: 5).combining(app: "a0", into: "a1", folderName: "F")
        XCTAssertEqual(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(l)), l)
    }

    func testSearch() {
        let wechat = SearchKeys(names: ["微信", "WeChat"])
        for q in ["微", "weixin", "wx", "wechat", "WeC", "wc"] { XCTAssertNotNil(wechat.score(q), q) }
        XCTAssertNil(wechat.score("safari"))
        let code = SearchKeys(names: ["Visual Studio Code"])
        XCTAssertNotNil(code.score("vsc"))
        XCTAssertGreaterThan(code.score("visual")!, code.score("vsc")!)
        XCTAssertNil(code.score("  "))
    }

    func testCalculator() {
        XCTAssertEqual(Calculator.evaluate("1+2*3"), 7)
        XCTAssertEqual(Calculator.evaluate("(1+2)×3="), 9)
        XCTAssertEqual(Calculator.evaluate("2^3^2"), 512)
        XCTAssertEqual(Calculator.evaluate("-2^2"), -4)
        XCTAssertEqual(Calculator.evaluate("200*15%"), 30)
        for bad in ["1/0", "1+", "2024", "a-b", "(1+2", "1..2+3", "+", ""] { XCTAssertNil(Calculator.evaluate(bad), bad) }
    }

    func testLightPinchAndSpread() {
        func hand(_ r: CGFloat, _ dx: CGFloat = 0) -> [CGPoint] { (0..<5).map { let a = CGFloat($0) * 2 * .pi / 5; return CGPoint(x: 0.5 + dx + r * cos(a), y: 0.5 + r * sin(a)) } }
        func run(_ to: CGFloat, travel: CGFloat = 0) -> [PinchRecognizer.Event] {
            var r = PinchRecognizer()
            return (0...20).compactMap { i in let t = CGFloat(i) / 20; return r.feed(hand(0.2 * (1 + (to - 1) * t), travel * t)) }
        }
        // Sizes recorded from real use.
        XCTAssertEqual(run(1.23), [.spreadOut]); XCTAssertEqual(run(1.29), [.spreadOut])
        XCTAssertEqual(run(0.80), [.pinchIn]); XCTAssertEqual(run(1.08), []); XCTAssertEqual(run(0.92), [])
        // Fingers drifting together during a swipe.
        XCTAssertEqual(run(0.81, travel: 0.9), []); XCTAssertEqual(run(1.2, travel: 0.9), [])
        XCTAssertEqual(run(0.6, travel: 0.3), [.pinchIn])
    }

    func testPinchSurvivesFingerChanges() {
        func hand(_ r: CGFloat, _ n: Int) -> [CGPoint] { (0..<n).map { let a = CGFloat($0) * 2 * .pi / CGFloat(n); return CGPoint(x: 0.5 + r * cos(a), y: 0.5 + r * sin(a)) } }
        var r = PinchRecognizer()
        // 5 fingers, one drops out for a frame, then only 4 stay; no single stretch is enough alone.
        let frames = [hand(0.30, 5), hand(0.27, 5), hand(0.27, 3), hand(0.27, 5), hand(0.26, 5), hand(0.26, 4), hand(0.22, 4)]
        XCTAssertEqual(frames.compactMap { r.feed($0) }, [.pinchIn])
        // Resting or swiping four fingers must not fire.
        var s = PinchRecognizer()
        XCTAssertTrue((0..<20).compactMap { i in s.feed(hand(0.25 - CGFloat(i % 3) * 0.01, 4).map { CGPoint(x: $0.x + CGFloat(i) * 0.02, y: $0.y) }) }.isEmpty)
    }

    func testPinch() {
        func hand(_ r: CGFloat, _ n: Int = 4) -> [CGPoint] {
            (0..<n).map { let a = CGFloat($0) / CGFloat(n) * 2 * .pi; return CGPoint(x: 0.5 + cos(a) * r, y: 0.5 + sin(a) * r) }
        }
        var r = PinchRecognizer()
        var events = stride(from: 0.3, through: 0.1, by: -0.02).compactMap { r.feed(hand(CGFloat($0))) }
        XCTAssertEqual(events, [.pinchIn])
        XCTAssertNil(r.feed(hand(0.3, 3)))           // still touching: not re-armed
        XCTAssertNil(r.feed(hand(0.1))); XCTAssertNil(r.feed(hand(0.3)))
        XCTAssertNil(r.feed([]))
        events = stride(from: 0.1, through: 0.3, by: 0.02).compactMap { r.feed(hand(CGFloat($0))) }
        XCTAssertEqual(events, [.spreadOut])
        _ = r.feed([])
        // Four-finger swipe: constant spread, no event.
        XCTAssertTrue((0..<20).compactMap { i in r.feed(hand(0.2).map { CGPoint(x: $0.x + CGFloat(i) * 0.02, y: $0.y) }) }.isEmpty)
    }

    func testGridHitMatchesFrames() {
        let g = GridMetrics(rect: CGRect(x: 100, y: 50, width: 1400, height: 750), cols: 7, rows: 5)
        for i in 0..<35 {
            let f = g.iconFrame(i)
            let h = g.hit(CGPoint(x: f.midX, y: f.midY))
            XCTAssertEqual(h?.index, i); XCTAssertEqual(h?.onIcon, true); XCTAssertEqual(h?.onBadge, false)
            XCTAssertTrue(g.frame(i).contains(f))
        }
        XCTAssertNil(g.hit(CGPoint(x: 10, y: 10)))
    }
}
