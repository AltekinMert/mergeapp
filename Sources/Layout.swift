import CoreGraphics
import Foundation

enum SplitAxis {
    case sideBySide, stacked

    // Transposition is its own inverse. The same geometry handles both directions.
    func orient(_ rect: CGRect) -> CGRect {
        self == .sideBySide ? rect : CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width)
    }
}

struct Layout {
    static func display(for rect: CGRect, among displays: [CGRect]) -> CGRect? {
        func area(_ screen: CGRect) -> CGFloat {
            let overlap = screen.intersection(rect)
            return overlap.width * overlap.height
        }
        func distance(_ screen: CGRect) -> CGFloat {
            let dx = max(0, screen.minX - rect.midX, rect.midX - screen.maxX)
            let dy = max(0, screen.minY - rect.midY, rect.midY - screen.maxY)
            return dx * dx + dy * dy
        }
        return displays.max { a, b in
            let first = area(a), second = area(b)
            return first == second ? distance(a) > distance(b) : first < second
        }
    }

    var bounds: CGRect
    var split: CGFloat
    var overlap: CGFloat = 0
    var priority: Int?

    var fraction: CGFloat {
        // Count shared space toward the window whose edge the user chose.
        if priority == 0 { return split / bounds.width }
        if priority == 1 { return (split - overlap) / bounds.width }
        return split / (bounds.width + overlap)
    }

    init(_ bounds: CGRect, fraction: CGFloat, priority: Int? = nil) {
        self.bounds = bounds
        split = (bounds.width * fraction).rounded()
        self.priority = priority
    }

    var frames: [CGRect] {
        [CGRect(x: bounds.minX, y: bounds.minY, width: split, height: bounds.height),
         CGRect(x: bounds.minX + split - overlap, y: bounds.minY,
                width: bounds.width - split + overlap, height: bounds.height)]
    }

    // Keep the geometry macOS actually granted, including shared display insets.
    static func accepted(_ frames: [CGRect], on screen: CGRect, allowedOverlap: CGFloat = 0) -> Layout? {
        let left = frames[0], right = frames[1]
        let area = left.union(right)
        let shared = max(0, left.maxX - right.minX)
        guard screen.contains(area), left.minX <= right.minX, left.maxX <= right.maxX,
              shared <= allowedOverlap else { return nil }
        var layout = Layout(area, fraction: left.width / (left.width + right.width))
        if shared > 0 {
            layout.split = left.width
            layout.overlap = shared
        }
        return layout
    }

    func adjusted(for actual: [CGRect], on screen: CGRect, minimum: inout [CGSize]) -> Layout {
        let targets = frames
        var next = self
        for i in 0...1 {
            if actual[i].width > targets[i].width {
                minimum[i].width = actual[i].width
            }
            if actual[i].height > targets[i].height {
                minimum[i].height = actual[i].height
            }
        }
        // A width cap or a resize increment can leave unused space for the other window.
        if actual[0].width < targets[0].width && actual[1].width < targets[1].width {
            next.bounds.size.width = actual[0].width + actual[1].width
            next.split = actual[0].width
        } else if actual[0].width < targets[0].width {
            next.split = actual[0].width
        } else if actual[1].width < targets[1].width {
            next.split = bounds.width - actual[1].width
        }
        let top = max(bounds.minY, actual[0].minY, actual[1].minY)
        let bottom = min(bounds.maxY, actual[0].maxY, actual[1].maxY)
        if bottom > top {
            next.bounds.origin.y = top
            next.bounds.size.height = bottom - top
        }
        return next.fitted(to: screen, minimum: minimum)
    }

    // An inner edge changes the split. An outer edge changes the whole group.
    func editing(_ index: Int, from old: CGRect, to new: CGRect) -> Layout {
        var result = self
        let dx = new.minX - old.minX
        let dy = new.minY - old.minY
        if old.size == new.size {
            result.bounds = bounds.offsetBy(dx: dx, dy: dy)
            return result
        }
        result.bounds.origin.y += dy
        if new.height != old.height { result.bounds.size.height = new.height }
        let outer = index == 0 ? dx : new.maxX - old.maxX
        if abs(outer) > 1 {
            if index == 0 { result.bounds.origin.x += dx }
            result.bounds.size.width += index == 0 ? -outer : outer
            result.split = (result.bounds.width * fraction).rounded()
            result.overlap = 0
        } else if new.width != old.width {
            result.priority = index
            result.split = index == 0 ? new.width : bounds.width - new.width
            result.overlap = 0
        }
        return result
    }

    func fitted(to screen: CGRect, minimum: [CGSize]) -> Layout {
        let first = min(screen.width, minimum[0].width)
        let second = min(screen.width, minimum[1].width)
        let height = max(minimum[0].height, minimum[1].height)
        var next = self
        let required = priority == nil ? first + second : max(first, second)
        next.bounds.size.width = min(max(bounds.width, required), screen.width)
        next.bounds.size.height = min(max(bounds.height, height), screen.height)
        next.bounds.origin.x = max(screen.minX, min(bounds.minX, screen.maxX - next.bounds.width))
        next.bounds.origin.y = max(screen.minY, min(bounds.minY, screen.maxY - next.bounds.height))
        let width = next.bounds.width
        if let priority {
            // Preserve the chosen edge. Pin the other window to the opposite side.
            let requested = priority == 0 ? split : bounds.width - split + overlap
            let size = min(width, max(requested, minimum[priority].width))
            let other = max(width - size, priority == 0 ? second : first)
            next.split = priority == 0 ? size : other
            next.overlap = size + other - width
        } else {
            next.overlap = max(0, first + second - width)
            next.split = max(first, min(split, width - second))
        }
        return next
    }
}
