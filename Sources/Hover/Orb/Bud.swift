import AppKit
import DiveKit

/// Where a reply grows from: a bead inside an answer, by its lower edge. The edge swells under the pointer with the word in it;
/// a press lets it fall as the drop the user types in.
final class Bud: HotView {
    /// Between the edge of the drop and its words, the same once it has fallen.
    static let inset: CGFloat = 18

    /// The user can go on from the answer.
    var offered = false
    private let label = Bud.label(Phrases.shown("Reply"))
    private let bead = CALayer()
    /// Its width once swollen.
    let wide: CGFloat

    /// From the left edge and the lower edge of the answer to its left edge and its middle.
    private let x = Spring(16, 0.35, 0.9), out = Spring(-12, 0.37, 0.62)
    private let width = Spring(20, 0.37, 0.72), height = Spring(10, 0.31, 0.6), shows = Spring(0, 0.3, 1), says = Spring(0, 0.28, 1)
    private var answer = CGRect.zero

    init() {
        wide = ceil(label.fittingSize.width) + 2 * Self.inset - 4
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(label)
        bead.backgroundColor = H.iris200.cgColor; bead.cornerRadius = 3
        layer?.addSublayer(bead)
        describe(Phrases.shown("Reply to Hover"))
        toolTip = Phrases.shown("Reply to Hover") + "  ⌃⌘H"
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    static func label(_ words: String) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        label.font = H.sans(14, 500); label.textColor = H.paper
        label.setAccessibilityElement(false)
        return label
    }

    /// In the orb's world.
    var place: CGRect {
        CGRect(x: answer.minX + x.x, y: answer.maxY + out.x - height.x / 2, width: max(8, width.x), height: max(4, height.x))
    }
    var isOut: Bool { offered && place.maxY > answer.maxY - 2 }
    /// The word is in it: a drop that hangs up makes room for it.
    var isSwollen: Bool { offered && says.to == 1 }

    /// The pointer is close enough for the word to come. A little further once it is there, as the edge moves under it.
    func isNear(_ p: CGPoint) -> Bool {
        guard offered else { return false }
        let slack: CGFloat = isSwollen ? 8 : 2
        return (answer.minX...answer.minX + reach.maxX + 14).contains(p.x) && (answer.maxY - 20...max(answer.maxY, place.maxY) + slack).contains(p.y)
    }
    /// 0: nobody is there; 1: the word is wanted.
    func call(_ p: CGPoint?) -> CGFloat { p.map { isNear($0) ? 1 : answer.contains($0) ? 0.45 : 0 } ?? 0 }

    /// Swollen, relative to the left edge of the answer. A short answer has it in its middle.
    private var reach: (minX: CGFloat, maxX: CGFloat) {
        let left = min(24, max(4, (answer.width - wide) / 2))
        return (left, left + wide)
    }

    func tick(_ dt: CGFloat, on answer: CGRect, point: CGPoint?) -> Bool {
        self.answer = answer
        let k = offered ? call(point) : 0
        x.to = mix(min(18, reach.minX), reach.minX, k)
        out.to = mix(-12, 4, k); height.to = mix(10, 28, k); width.to = mix(20, wide, k)
        says.to = k == 1 ? 1 : 0; shows.to = offered ? 1 : 0
        if !offered { for spring in [x, out, width, height, says, shows] { spring.end() } }
        return Motion.step([x, out, width, height, says, shows], dt)
    }

    func arrange() {
        // All of where a press counts.
        frame = CGRect(x: answer.minX, y: answer.maxY - 20, width: reach.maxX + 14, height: 20 + max(2, place.maxY - answer.maxY))
        let place = place.offsetBy(dx: -frame.minX, dy: -frame.minY), word = says.x.clamped(0, 1)
        alphaValue = shows.x.clamped(0, 1); isHidden = alphaValue < 0.02
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: place.minX + Self.inset - 2, y: place.midY - label.frame.height / 2))
        label.alphaValue = word
        bead.frame = CGRect(x: place.minX + 7, y: mix(10, place.midY - 3, ramp(out.x, -12, 4)), width: 6, height: 6)
        bead.opacity = Float((1 - word * 1.3).clamped(0, 1))
    }
}

extension Outline {
    /// The skin of water between an answer and what comes out of its lower edge: one shape while they touch, then a thread that
    /// thins and breaks. It stays just inside both of them, so it only shows where it joins them.
    static func web(_ a: CGRect, _ b: CGRect, radius: CGFloat) -> CGPath? {
        let gap = max(0, b.minY - a.maxY), near = 1 - gap / 9.5
        guard near > 0, b.midY > a.minY, b.maxY > a.maxY - 2 else { return nil }
        let soft = mix(18, 30, min(1, gap / 4)) * near, thread = 8 * (1 - gap / 9), at = b.minX + min(26, b.width / 2)
        func far(_ p: CGPoint) -> CGFloat {
            var d = blend(distance(p, a, radius), distance(p, b, radius), soft)
            if gap > 0, thread > 0.5 {
                d = blend(d, distance(p, CGRect(x: at - thread, y: a.maxY - 8, width: 2 * thread, height: gap + 16), thread), 10)
            }
            return d + 0.15
        }
        return contour(CGRect(x: b.minX - 36, y: a.maxY - 20, width: b.width + 72, height: b.maxY - a.maxY + 24), far)
    }

    /// From a point to the edge of a box with round corners, negative inside.
    private static func distance(_ p: CGPoint, _ r: CGRect, _ radius: CGFloat) -> CGFloat {
        let c = min(radius, r.height / 2, r.width / 2)
        let x = abs(p.x - r.midX) - r.width / 2 + c, y = abs(p.y - r.midY) - r.height / 2 + c
        return hypot(max(x, 0), max(y, 0)) + min(max(x, y), 0) - c
    }

    /// The nearest of two edges, rounded where they meet.
    private static func blend(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat {
        guard k > 0.01 else { return min(a, b) }
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k / 4
    }

    /// The line where `far` is 0, inside `room` (marching squares).
    private static func contour(_ room: CGRect, _ far: (CGPoint) -> CGFloat) -> CGPath {
        let step: CGFloat = 2, w = Int((room.width / step).rounded(.up)) + 1, h = Int((room.height / step).rounded(.up)) + 1
        func point(_ i: Int, _ j: Int) -> CGPoint { CGPoint(x: room.minX + CGFloat(i) * step, y: room.minY + CGFloat(j) * step) }
        var d = [CGFloat](repeating: 1, count: w * h)
        // Its border is outside, for the line to close.
        for j in 1..<h - 1 { for i in 1..<w - 1 { d[j * w + i] = far(point(i, j)) } }
        /// A side of a cell is named by its first corner, and by whether it goes across or down.
        var next: [Int: Int] = [:]
        func across(_ i: Int, _ j: Int) -> Int { (j * w + i) * 2 }
        func down(_ i: Int, _ j: Int) -> Int { (j * w + i) * 2 + 1 }
        for j in 0..<h - 1 {
            for i in 0..<w - 1 {
                let n = j * w + i, top = across(i, j), right = down(i + 1, j), bottom = across(i, j + 1), left = down(i, j)
                let corners = (d[n] < 0 ? 1 : 0) | (d[n + 1] < 0 ? 2 : 0) | (d[n + w + 1] < 0 ? 4 : 0) | (d[n + w] < 0 ? 8 : 0)
                switch corners {
                case 1: next[left] = top
                case 2: next[top] = right
                case 3: next[left] = right
                case 4: next[right] = bottom
                case 5: next[left] = top; next[right] = bottom
                case 6: next[top] = bottom
                case 7: next[left] = bottom
                case 8: next[bottom] = left
                case 9: next[bottom] = top
                case 10: next[top] = right; next[bottom] = left
                case 11: next[bottom] = right
                case 12: next[right] = left
                case 13: next[right] = top
                case 14: next[top] = left
                default: break
                }
            }
        }
        func cross(_ side: Int) -> CGPoint {
            let n = side / 2, to = side % 2 == 0 ? n + 1 : n + w, k = d[n] / (d[n] - d[to]) * step, p = point(n % w, n / w)
            return side % 2 == 0 ? CGPoint(x: p.x + k, y: p.y) : CGPoint(x: p.x, y: p.y + k)
        }
        let path = CGMutablePath()
        while let first = next.keys.first {
            var line: [CGPoint] = [], side = first
            while let to = next.removeValue(forKey: side) { line.append(cross(side)); side = to }
            if line.count > 3 { path.addLines(between: line); path.closeSubpath() }
        }
        return path
    }
}
