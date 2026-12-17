import Foundation

private final class Fixture: SplitWindow {
    var fullScreenState: Bool? = false
    let closed = false
    var frame: CGRect?
    var hasMenu = true
    var enabled = true
    var thumbnailRect: CGRect?
    var actions = [String]()

    init(_ rect: CGRect) { frame = rect }

    func hasTileCommand(side: Int) -> Bool { hasMenu }
    func focusForTiling() -> Bool { actions.append("focus"); return true }
    func pressTile(side: Int) throws {
        guard hasMenu, enabled else { throw Problem("Menu unavailable.") }
        actions.append("tile \(side)")
    }
    func splitPreview() -> SplitPreview? { SplitPreview(frame: frame!, records: [(1, frame!)]) }
    func thumbnail(for preview: SplitPreview, beside tile: CGRect, first: Int) -> CGRect? { thumbnailRect }
    func select(_ preview: SplitPreview, at rect: CGRect) -> Bool { actions.append("select"); return true }
    func exitFullScreen() throws {
        if fullScreenState == true { actions.append("exit"); fullScreenState = false }
    }
}

func verifySplitTransitions() {
    let screen = CGRect(x: 995, y: -1050, width: 1920, height: 1050)
    let frames = Layout(screen, fraction: 0.5).frames
    var time = 0.0
    let split = NativeSplit(now: { time })
    let pair = frames.map(Fixture.init)
    func tick(_ seconds: Double, dragging: Bool = false) -> Bool {
        time += seconds
        return split.handles(pair, on: screen, dragging: dragging)
    }

    // A normal pair never takes over a manual full-screen request.
    assert(!tick(0))
    pair[0].fullScreenState = true
    assert(tick(0.1) && tick(4))
    split.stop(pair)
    assert(pair[0].actions.isEmpty && pair[1].actions.isEmpty && pair[0].fullScreenState == true)
    pair[0].fullScreenState = false
    assert(!tick(1.2))

    for i in [0, 1] {
        let host = pair[i], partner = pair[1 - i]
        host.hasMenu = true
        partner.hasMenu = false
        split.start(pair)
        assert(split.awaitingResult && host.actions == ["focus"])
        assert(tick(0.30) && host.actions == ["focus", "tile \(i)"] && partner.actions.isEmpty)
        host.fullScreenState = true
        partner.thumbnailRect = frames[1 - i].insetBy(dx: 200, dy: 200)
        assert(tick(0.7, dragging: true) && tick(0.07))
        partner.thumbnailRect = partner.thumbnailRect?.offsetBy(dx: 4, dy: 0)
        assert(tick(0.07) && partner.actions.isEmpty)
        assert(tick(0.07) && partner.actions == ["select"])
        // Verification must survive a Space switch after the preview click.
        if i == 1 {
            partner.frame = nil
            partner.fullScreenState = nil
            assert(split.awaitingResult && tick(4.5) && !split.awaitingResult)
            assert(split.status.contains("unconfirmed") && host.actions.last != "exit")
        }
        pair[0].frame = CGRect(x: 995, y: -1080, width: 954, height: 1080)
        pair[1].frame = CGRect(x: 1961, y: -1080, width: 954, height: 1080)
        partner.fullScreenState = i == 0
        assert(tick(0.25) && split.status == "Native Split View" && !split.awaitingResult)
        // A Dock click can momentarily hide one window from Accessibility.
        partner.fullScreenState = nil
        assert(tick(0.25) && tick(2) && split.status == "Native Split View")
        partner.fullScreenState = false
        assert(tick(0.25) && tick(2) && split.status == "Native Split View")
        host.fullScreenState = false
        assert(tick(0.25) && tick(2) && split.status == "Native Split View")
        host.fullScreenState = true
        partner.fullScreenState = true
        assert(tick(0.25) && host.actions.last != "exit")
        partner.fullScreenState = false
        host.frame = screen
        assert(tick(0.25) && tick(0.5) && host.actions.last != "exit")
        assert(tick(0.6) && host.actions.last == "exit")
        assert(!tick(1.2) && !split.managing)
        for j in pair.indices { pair[j].actions = []; pair[j].frame = frames[j] }
    }

    // If focus does not enable the first menu, try the other side once.
    pair[0].hasMenu = true
    pair[0].enabled = false
    split.start(pair)
    assert(tick(0.4) && tick(1.7) && tick(0.4))
    assert(pair[0].actions == ["focus"] && pair[1].actions == ["focus", "tile 1"])
    pair[1].fullScreenState = true
    pair[0].thumbnailRect = nil
    assert(tick(0.7) && tick(6) && split.awaitingResult && !tick(1.2))
    assert(pair[0].actions == ["focus"] && pair[1].fullScreenState == false && split.status.contains("unavailable"))

    for w in pair { w.actions = []; w.hasMenu = false }
    split.start(pair)
    assert(tick(0.4) && tick(2) && !tick(1.2))
    assert(!split.awaitingResult && split.status.contains("Menu unavailable."))
    print("Simulated Split View transitions passed")
}
