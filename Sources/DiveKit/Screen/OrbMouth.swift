import Foundation
import simd

/// The mouth of the octopus (`glassLook`), as in the icon (`scripts/icon/mouth.swift`) but a little lower, off the eyes. It moves with
/// Hover's voice; else it says what the octopus feels. Drawn as its eyes are: on the ball of its head, whose radius is 1, y up.
public struct OrbMouth: Sendable {
    public enum Mood: Sendable { case rest, asleep, asks, happy, sad }

    /// 0 closed, 1 as open as in the icon.
    private var open: Float = 0
    /// Its corners: 1 up, −1 down. And how wide it is when closed.
    private var smile: Float = 1, wide: Float = 0.2
    /// Around it: the upper lip, then the lower one.
    private var outline: [SIMD2<Float>] = []
    private var deep: Float = 0, thick: Float = 0
    private static let middle: Float = -0.46, ink = SIMD3<Float>(9, 2, 4), tongue = SIMD3<Float>(255, 98, 118)

    public init() { shape() }

    /// `voice`: how far it is open for what Hover says; nil: Hover says nothing.
    public mutating func tick(_ dt: Double, _ mood: Mood, voice: Float?, still: Bool = false) {
        var open: Float = 0, smile: Float = 1, wide: Float = 0.2
        switch mood {
        case .rest: break
        case .asleep: (smile, wide) = (0.5, 0.1)
        case .asks: open = 0.35
        case .happy: open = 1
        case .sad: (smile, wide) = (-0.7, 0.17)
        }
        if let voice { (open, smile, wide) = (still ? 0.45 : voice, 1, 0.2) }
        func near(_ now: inout Float, _ to: Float, _ time: Double) { now += (to - now) * (still ? 1 : Float(1 - exp(-dt / time))) }
        // It opens faster than it closes, or short words would hardly show.
        near(&self.open, open, voice == nil ? 0.09 : open > self.open ? 0.022 : 0.05)
        near(&self.smile, smile, 0.09); near(&self.wide, wide, 0.09)
        shape()
    }

    /// Closed, both lips are one arc. As it opens, the lower one drops into a bowl.
    private mutating func shape() {
        func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * open }
        let count = 14
        thick = mix(0.04, 0.036); deep = 0.31 * open
        let w = mix(wide, 0.225) - thick, arc = 0.1 * smile, sag = mix(arc, 0.045), top = mix(0.075 * max(0, smile), 0.13)
        let lip = (0...count).map { i -> SIMD2<Float> in
            let x = -1 + 2 * Float(i) / Float(count)
            return [x * w, top - sag * (1 - x * x) - 0.2 * thick * open]
        }
        let bowl = (1..<count).map { i -> SIMD2<Float> in
            let a = Float(i) / Float(count) * .pi
            return [w * cos(a), top - mix(arc * sin(a) * sin(a), (0.31 - thick) * pow(sin(a), 0.82))]
        }
        outline = lip + bowl
    }

    /// How far the face turns when the eyes look there (−1…1): less when they look down, where the arms are.
    public static func look(_ x: Float, _ y: Float) -> SIMD2<Float> { [x * 0.2, y * (y < 0 ? 0.12 : 0.2)] }

    /// The colour of the mouth at this place of the head (red, green, blue, 0…255), and how much it covers. `look`: how far the face turned.
    /// `blur`: the size of a pixel.
    public func cover(_ px: Float, _ py: Float, look: SIMD2<Float>, blur: Float) -> (color: SIMD3<Float>, ink: Float) {
        let x = px - look.x, y = py - look.y - Self.middle
        guard abs(x) < 0.32, abs(y) < 0.28 else { return (.zero, 0) }
        // On the ball: what is away from the middle gets thinner.
        let tall = max(0.4, 1 - (Self.middle + look.y) * (Self.middle + look.y)).squareRoot()
        let p = SIMD2(x / max(0.4, 1 - px * px).squareRoot(), y / tall)
        var far = Float.infinity, inside = false, b = outline[outline.count - 1]
        for a in outline {
            let way = b - a, along = simd_dot(p - a, way) / max(1e-9, simd_length_squared(way))
            far = min(far, simd_distance_squared(p, a + way * min(1, max(0, along))))
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            b = a
        }
        far = (inside ? -far.squareRoot() : far.squareRoot()) - thick
        let ink = min(1, max(0, 0.5 - far / blur))
        guard ink > 0, open > 0.25 else { return (Self.ink, ink) }
        // The tongue lies in its lower half, with a thin dark line around it.
        let high = 0.5 * deep + 0.02, q = p - [0, 0.13 - deep - 0.02], k = hypot(q.x / 0.165, q.y / high)
        let edge = k < 0.001 ? -high : k * (k - 1) / hypot(q.x / (0.165 * 0.165), q.y / (high * high))
        let lick = min(1, max(0, 0.5 - max(edge, far + 0.02) / blur)) * min(1, (open - 0.25) / 0.15)
        return (simd_mix(Self.ink, Self.tongue, .init(repeating: lick)), ink)
    }
}
