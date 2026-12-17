import CoreGraphics
import Foundation

@main
struct Test {
    static func main() throws {
        let a = try Selection(["-Exam.app", "-Two", "--40:60"])
        assert(a.left == "Exam" && a.right == "Two" && a.fraction == 0.4)
        let stacked = try Selection(["--horizontal", "A", "B", "--40:60"])
        let trailing = try Selection(["A", "B", "--60:40", "--horizontal"])
        assert(a.axis == .sideBySide && stacked.axis == .stacked && stacked.fraction == 0.4)
        assert(trailing.axis == .stacked && trailing.fraction == 0.6)
        let direct = try Selection(["-cha", "-freem", "-f"])
        assert(!a.fullScreen && direct.fullScreen && direct.left == "cha" && direct.right == "freem")
        let fallback = try Selection(["--fullscreen", "--horizontal", "A", "B", "--40:60"])
        assert(fallback.fullScreen && fallback.axis == .stacked && fallback.fraction == 0.4)
        assert((try? Selection(["-f", "A", "B", "--fullscreen"])) == nil)
        assert((try? Selection(["A", "-f"])) == nil)
        verifySplitTransitions()
        for bad in [["--horizontal", "A", "B", "--horizontal"], ["A"], ["-", "B"], ["A", "B", "--0:100"], ["A", "B", "--50:40"], ["A", "B", "--50:50:"]] {
            assert((try? Selection(bad)) == nil)
        }
        let apps = [AppChoice(name: "App", pid: 10, bundle: "one"), AppChoice(name: "App Plus", pid: 20, bundle: "two")]
        assert((try? AppChoice.find("ap", in: apps)) == nil)
        assert((try? AppChoice.find("APP", in: apps)) == 10)
        assert((try? AppChoice.find("#20", in: apps)) == 20)
        assert((try? AppChoice.find("app p", in: apps)) == 20)
        let screen = CGRect(x: -1728, y: -200, width: 1728, height: 1000)
        let initial = Layout(screen, fraction: 0.5)
        let partner = initial.frames[1]
        let thumbnail = CGRect(x: -420, y: 685, width: 220, height: 110)
        let preview = SplitPreview(frame: partner, records: [(5, partner), (7, screen)])!
        assert(SplitPreview(frame: partner, records: [(5, partner), (7, partner)]) == nil)
        assert(preview.thumbnail(in: [(5, thumbnail)], beside: initial.frames[0], on: screen, first: 0) == thumbnail)
        assert(preview.thumbnail(in: [(7, thumbnail)], beside: initial.frames[0], on: screen, first: 0) == nil)
        assert(preview.thumbnail(in: [(5, partner)], beside: initial.frames[0], on: screen, first: 0) == nil)
        assert(preview.thumbnail(in: [(5, thumbnail)], beside: initial.frames[1], on: screen, first: 1) == nil)
        let leftPreview = thumbnail.offsetBy(dx: -900, dy: 0)
        assert(preview.thumbnail(in: [(5, leftPreview)], beside: partner, on: screen, first: 1) == leftPreview)
        assert(preview.thumbnail(in: [(5, thumbnail.offsetBy(dx: 0, dy: 30))],
                                 beside: initial.frames[0], on: screen, first: 0) == nil)
        let limits = [CGSize(width: 500, height: 500), CGSize(width: 960, height: 600)]
        let fitted = initial.fitted(to: screen, minimum: limits)
        assert(fitted.split == 768 && fitted.frames[1].width == 960)
        let cramped = initial.fitted(to: screen, minimum: [CGSize(width: 800, height: 600), CGSize(width: 960, height: 660)])
        assert(cramped.overlap == 32 && cramped.frames[0].width == 800 && cramped.frames[1].width == 960)
        assert(cramped.frames[0].minX == screen.minX && cramped.frames[1].maxX == screen.maxX)
        let accepted = Layout.accepted(cramped.frames, on: screen, allowedOverlap: 32)
        assert(accepted?.frames == cramped.frames)
        var wider = fitted.frames[0]
        wider.size.width += 120
        let manual = fitted.editing(0, from: fitted.frames[0], to: wider).fitted(to: screen, minimum: limits)
        assert(manual.frames == [wider, fitted.frames[1]] && manual.overlap == 120)
        assert(manual.fraction == wider.width / screen.width)
        let restored = manual.editing(0, from: wider, to: fitted.frames[0]).fitted(to: screen, minimum: limits)
        assert(restored.frames == fitted.frames && restored.overlap == 0)
        let crampedLimits = [CGSize(width: 800, height: 600), limits[1]]
        var biggerRight = cramped.frames[1]
        biggerRight.origin.x -= 80
        biggerRight.size.width += 80
        let expanded = cramped.editing(1, from: cramped.frames[1], to: biggerRight)
            .fitted(to: screen, minimum: crampedLimits)
        assert(expanded.frames == [cramped.frames[0], biggerRight] && expanded.overlap == 112)
        assert(expanded.fraction == (screen.width - biggerRight.width) / screen.width)
        assert(expanded.fitted(to: screen, minimum: crampedLimits).frames == expanded.frames)
        let inset = screen.insetBy(dx: 100, dy: 20)
        let partial = Layout(inset, fraction: 0.7, priority: 0).fitted(to: screen, minimum: limits)
        assert(partial.bounds == inset && partial.frames[1].maxX == inset.maxX)
        assert(partial.overlap == partial.split + limits[1].width - inset.width)
        let translated = partial.editing(1, from: partial.frames[1], to: partial.frames[1].offsetBy(dx: 30, dy: 10))
            .fitted(to: screen, minimum: limits)
        assert(translated.frames == partial.frames.map { $0.offsetBy(dx: 30, dy: 10) })
        let reverse = initial.fitted(to: screen, minimum: [limits[1], limits[1]])
        assert(reverse.overlap == 192 && reverse.frames[0].intersection(reverse.frames[1]).width == 192)
        let axis = SplitAxis.stacked
        let vertical = Layout(axis.orient(screen), fraction: 0.5).fitted(to: axis.orient(screen), minimum: [
            CGSize(width: 600, height: 800), CGSize(width: 660, height: 960)])
        let actual = vertical.frames.map(axis.orient)
        assert(actual[0].intersection(actual[1]).height == 260 && actual[1].maxY == screen.maxY)
        let tooLarge = initial.fitted(to: screen, minimum: [CGSize(width: 2200, height: 1200), limits[1]])
        assert(tooLarge.frames[0] == screen && tooLarge.frames[1].maxX == screen.maxX)
        let left = initial.frames[0], right = initial.frames[1]
        let moved = initial.editing(0, from: left, to: left.offsetBy(dx: 120, dy: 32))
        assert(moved.frames[1] == right.offsetBy(dx: 120, dy: 32))
        var resized = right
        resized.origin.x -= 100
        resized.size.width += 100
        let split = initial.editing(1, from: right, to: resized)
        assert(split.split == 764 && split.bounds == screen)
        let outer = initial.editing(0, from: left, to: CGRect(x: left.minX + 200, y: left.minY, width: left.width - 200, height: left.height - 20))
        assert(outer.frames[1].maxX == screen.maxX && outer.split == 764 && outer.bounds.height == 980)
        let external = CGRect(x: 995, y: -1080, width: 1920, height: 1080)
        let usable = CGRect(x: 995, y: -1050, width: 1920, height: 1050)
        let granted = Layout(usable, fraction: 0.5)
        assert(Layout.accepted(granted.frames, on: external)?.bounds == usable)
        let overlap = granted.frames[1].offsetBy(dx: -20, dy: 0)
        assert(Layout.accepted([granted.frames[0], overlap], on: external) == nil)
        assert(Layout.accepted(granted.frames, on: screen) == nil)
        var limited = granted.frames
        limited[0].size.height -= 70
        limited[0].size.width -= 62
        assert(Layout.accepted(limited, on: external) != nil)
        let monitors = (0..<10).map { CGRect(x: ($0 - 5) * 8000, y: -4000, width: 7680, height: 4320) }
        for display in monitors {
            assert(Layout.display(for: display.insetBy(dx: 100, dy: 100), among: monitors) == display)
        }
        assert(Layout.display(for: CGRect(x: 50000, y: 0, width: 200, height: 200), among: monitors) == monitors.last)
        for area in [CGRect(x: -700, y: 0, width: 700, height: 420), CGRect(x: 300, y: -2200, width: 1080, height: 2200)] {
            let axis = SplitAxis.stacked
            let stacked = Layout(axis.orient(area), fraction: 0.4)
            let physical = stacked.frames.map(axis.orient)
            assert(physical[0].maxY == physical[1].minY && physical[0].union(physical[1]) == area)
            var top = physical[0]
            top.size.height += 12
            let changed = stacked.editing(0, from: stacked.frames[0], to: axis.orient(top))
            assert(axis.orient(changed.frames[1]).minY == top.maxY)
        }
        print("Argument and layout tests passed")
    }
}
