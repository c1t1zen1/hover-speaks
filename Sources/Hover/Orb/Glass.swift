import AppKit
import simd

/// The glass look (`glassLook`): a ball of glass with light turning inside, and two eyes. The state changes how the light moves,
/// and its look. Its glass is worked out once; each frame only paints the light and the eyes.
struct GlassBall {
    /// A pixel of the ball.
    private struct Lens {
        /// Its place in the image, and on the ball seen from the front: x to the right, y up.
        var index: Int, x: Float, y: Float
        var cover: Float
        /// The shade of the glass, the light its edge catches, and what it reflects.
        var shade: Float, edge: Float, shine: Float
    }
    /// The light inside is soft: it is worked out on a coarse grid.
    private static let grid = 32

    private var side = 0
    private var lenses: [Lens] = []
    private var state = Sphere.State.waiting, old = Sphere.State.waiting
    private var eyes = Eyes()

    mutating func tick(_ sphere: Sphere, _ dt: Double) {
        if sphere.state != state { old = state; state = sphere.state }
        eyes.tick(sphere, dt)
    }

    /// Blue, green, red, already multiplied by the opacity, in a square of `side` pixels.
    mutating func paint(_ sphere: Sphere, side: Int, radius: Double) -> [SIMD4<Float>] {
        if side != self.side { self.side = side; lenses = Self.grind(side: side, radius: Float(radius)) }
        func ink(_ c: SIMD3<Double>) -> SIMD4<Float> { SIMD4(Float(c.z), Float(c.y), Float(c.x), 1) }
        let white = SIMD4<Float>(repeating: 1), glow = ink(sphere.glow), dark = ink(sphere.dark)
        func deep(_ k: Float) -> SIMD4<Float> { SIMD4(dark.x * k, dark.y * k, dark.z * k, 1) }
        let tones = [deep(0.4), deep(0.8), simd_mix(dark, glow, .init(repeating: 0.5)), glow, simd_mix(glow, white, .init(repeating: 0.4))]
        let light = light(sphere), last = Float(Self.grid - 1), black = deep(0.07)
        var out = [SIMD4<Float>](repeating: .zero, count: side * side)
        for lens in lenses {
            let u = min(last - 0.001, max(0, (lens.x + 1) / 2 * last)), v = min(last - 0.001, max(0, (lens.y + 1) / 2 * last))
            let column = Int(u), row = Int(v), i = row * Self.grid + column, right = u - Float(column), up = v - Float(row)
            let below = light[i] + (light[i + 1] - light[i]) * right
            let above = light[i + Self.grid] + (light[i + Self.grid + 1] - light[i + Self.grid]) * right
            let level = min(3.999, max(0, (below + (above - below) * up) * 4)), tone = Int(level)
            var color = simd_mix(tones[tone], tones[tone + 1], .init(repeating: level - Float(tone))) * lens.shade
            color = simd_mix(color, glow, .init(repeating: lens.edge))
            let eye = eyes.cover(lens.x, lens.y, blur: Float(1 / radius))
            if eye.ink > 0 { color = simd_mix(color, simd_mix(black, white, .init(repeating: eye.shine)), .init(repeating: eye.ink)) }
            color = simd_mix(color, white, .init(repeating: lens.shine * (1 - 0.75 * eye.ink)))
            color = simd_min(color, white)
            color.w = 1
            out[lens.index] = color * lens.cover
        }
        return out
    }

    // MARK: glass

    private static func grind(side: Int, radius: Float) -> [Lens] {
        let middle = Float(side) / 2
        func smooth(_ x: Float, _ a: Float, _ b: Float) -> Float { simd_smoothstep(a, b, x) }
        /// A long lamp along the edge, its middle at `angle`.
        func lamp(_ x: Float, _ y: Float, at angle: Float, long: Float, from r: Float, wide: Float) -> Float {
            var turn = atan2(y, x) - angle
            if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
            let end = 1 - (turn / long) * (turn / long)
            guard end > 0 else { return 0 }
            let half = wide * end.squareRoot()
            return smooth(half - abs(hypot(x, y) - r), -0.6 / radius, 0.9 / radius)
        }
        var out: [Lens] = []
        for row in 0..<side {
            for column in 0..<side {
                let x = (Float(column) + 0.5 - middle) / radius, y = (middle - Float(row) - 0.5) / radius, r = hypot(x, y)
                let cover = min(1, max(0, (1 - r) * radius + 0.5))
                guard cover > 0 else { continue }
                let z = max(0, 1 - r * r).squareRoot()
                // A window, bent by the ball.
                let u = x / (1 + z), v = y / (1 + z)
                let pane = smooth(u, 0.22, 0.27) * smooth(-u, -0.52, -0.46) * smooth(v, -0.12, -0.02) * smooth(-v, -0.4 - 0.2 * (u - 0.35), -0.36)
                let bar = 1 - 0.55 * exp(-pow((u - 0.37) / 0.018, 2))
                let spark = exp(-pow(hypot(x + 0.44, y - 0.52) / 0.075, 2))
                let lamps = max(
                    lamp(x, y, at: 0.5, long: 0.56, from: 0.885, wide: 0.05), 0.75 * lamp(x, y, at: 3.42, long: 0.5, from: 0.925, wide: 0.03))
                out.append(
                    Lens(
                        index: row * side + column, x: x, y: y, cover: cover,
                        shade: (0.6 + 0.48 * smooth(y, -0.95, 0.3)) * (0.72 + 0.28 * smooth(z, 0, 0.6)),
                        edge: 0.6 * smooth(r, 0.93, 1), shine: min(1, max(lamps * 0.95, spark * 0.85) + 0.24 * pane * bar)))
            }
        }
        return out
    }

    // MARK: light

    /// How bright the inside is, 0…1, over the square around the ball, from the bottom up.
    private func light(_ sphere: Sphere) -> [Float] {
        let t = Float(sphere.time), n = Self.grid, spin = Float(sphere.turn) * 0.7, turn = (cos: cos(spin), sin: sin(spin))
        let change = Motion.still ? 1 : Float(min(1, sphere.age / 0.35)), drift = t * 0.16
        var out = [Float](repeating: 0, count: n * n)
        for row in 0..<n {
            for column in 0..<n {
                let x = Float(column) / Float(n - 1) * 2 - 1, y = Float(row) / Float(n - 1) * 2 - 1, r = x * x + y * y
                guard r < 1.25 else { continue }
                let z = max(0, 1 - r).squareRoot()
                // The cloud turns with the ball, and folds on itself.
                let p = SIMD3(x * turn.cos + z * turn.sin, y, z * turn.cos - x * turn.sin) * 1.25 + SIMD3(0, drift, 40)
                let fold = SIMD3(Self.noise(p + SIMD3(7, 0, drift)), Self.noise(p + SIMD3(0, 19, 3)), 0) * 1.7
                let cloud = 0.7 * Self.noise(p + fold) + 0.3 * Self.noise((p + fold) * 2.1)
                var glow = Self.glow(state, x, y, z, t, level: Float(sphere.level))
                if change < 1 { glow = simd_mix(Self.glow(old, x, y, z, t, level: Float(sphere.level)), glow, change) }
                out[row * n + column] = 0.42 + (cloud - 0.5) * 1.35 + glow
            }
        }
        return out
    }

    /// What the state adds to the light.
    private static func glow(_ state: Sphere.State, _ x: Float, _ y: Float, _ z: Float, _ t: Float, level: Float) -> Float {
        func bell(_ d: Float, _ width: Float) -> Float { exp(-(d / width) * (d / width)) }
        switch state {
        case .waiting, .asking: return 0.03 * sin(t * 1.5)
        case .done: return 0.12
        case .failed: return -0.06
        case .listening: return -0.05 + (0.1 + 0.5 * level) * max(0, sin(t * 7 - hypot(x, y) * 6))
        case .thinking: return -0.12 + 0.6 * pow(max(0, 0.78 * (x * cos(t * 2.2) + y * sin(t * 2.2)) + 0.5 * z), 2)
        case .planning: return -0.08 + 0.4 * bell(y - [0.55, 0, -0.55][Int(t * 2) % 3], 0.26)
        case .searching: return -0.1 + 0.5 * bell(y - 0.85 * sin(t * 2.4), 0.22)
        case .reading:
            let way = (t * 0.9).truncatingRemainder(dividingBy: 1), line = Int(t * 0.9) % 3
            return -0.08 + 0.5 * bell(y - 0.5 + 0.5 * Float(line), 0.24) * bell(x + 1.2 - 2.4 * way, 0.45)
        case .working: return -0.1 + 0.4 * max(0, sin(atan2(y, x) * 2 + t * 4.5 + hypot(x, y) * 3))
        case .writing: return -0.1 + 0.45 * bell(y - 0.35 * sin(x * 4 - t * 5), 0.2)
        case .saving:
            let filled = (t * 0.5).truncatingRemainder(dividingBy: 1.3) * 2 - 1
            return (y < filled ? 0.16 : -0.14) + 0.35 * bell(y - filled, 0.12)
        }
    }

    /// Smooth random values, 0…1, one for each whole point of space.
    private static func noise(_ p: SIMD3<Float>) -> Float {
        let floor = p.rounded(.down), f = p - floor, k = f * f * (3 - 2 * f)
        let x = Int(floor.x), y = Int(floor.y), z = Int(floor.z)
        func at(_ a: Int, _ b: Int, _ c: Int) -> Float { random[(random2[(random2[(x + a) & 255] + y + b) & 255] + z + c) & 255] }
        func line(_ b: Int, _ c: Int) -> Float { at(0, b, c) + (at(1, b, c) - at(0, b, c)) * k.x }
        let near = line(0, 0) + (line(1, 0) - line(0, 0)) * k.y, far = line(0, 1) + (line(1, 1) - line(0, 1)) * k.y
        return near + (far - near) * k.z
    }
    private static let random2: [Int] = {
        var seed: UInt32 = 7, out = Array(0..<256)
        for i in (1..<256).reversed() { seed = seed &* 1_664_525 &+ 1_013_904_223; out.swapAt(i, Int(seed >> 8) % (i + 1)) }
        return out
    }()
    private static let random = random2.map { Float($0) / 255 }
}

/// The two eyes of the glass ball. They glide, and close to change shape.
private struct Eyes {
    enum Shape { case round, happy, crossed }

    private var shape = Shape.round
    /// Where they look, and their size: 1 open.
    private var x: Float = 0, y: Float = 0, tall: Float = 1, wide: Float = 1
    private var closed: Float = 0

    mutating func tick(_ sphere: Sphere, _ dt: Double) {
        let still = Motion.still, t = sphere.time, age = sphere.age
        func every(_ seconds: Double, for long: Double) -> Bool { !still && t.truncatingRemainder(dividingBy: seconds) < long }
        func sweep(_ speed: Double) -> Double { still ? 0 : sin(t * speed) }
        /// Along a line, then back to its start.
        func line(_ speed: Double) -> Double { still ? 0 : min(1, (t * speed).truncatingRemainder(dividingBy: 1) * 1.25) * 2 - 1 }
        var look = SIMD2<Double>.zero, tall = 1.0, wide = 1.0, next = Shape.round, shut = false
        if let gaze = sphere.gaze {
            let far = simd_length(gaze)
            if far > 0.01 { look = gaze / far * min(1, far / 1.8) }
        }
        switch sphere.state {
        case .waiting: shut = every(3.8, for: 0.13)
        case .listening: tall = 1.12; wide = 1.08; shut = every(4.3, for: 0.13)
        case .thinking: look = [still || Int(t * 0.6) % 2 == 0 ? 0.7 : -0.7, 0.95]; tall = 0.8
        case .planning: look = [-0.7, 0.6]; tall = 0.8
        case .searching: look = [sweep(2.6), 0]; tall = 1.12; wide = 1.08
        case .reading: look = [0.8 * line(0.9), still ? 0 : 0.5 - 0.5 * Double(Int(t * 0.9) % 3)]; tall = 0.8
        case .working: tall = 0.85
        case .writing: look = [0.8 * line(1.1), -0.6]; tall = 0.8
        case .saving: look = .zero; tall = 0.12; wide = 1.15
        case .asking: look = [0, every(1.8, for: 0.25) ? 0.35 : 0]; tall = 1.15; wide = 1.1
        case .done: next = .happy; look = [0, still || age > 0.7 ? 0 : 0.6 * abs(sin(age * 9))]
        case .failed: next = .crossed; look = [still ? 0 : 0.5 * exp(-age * 5) * sin(age * 46), 0]
        }
        func near(_ now: inout Float, _ to: Double, _ time: Double) { now += (Float(to) - now) * (still ? 1 : Float(1 - exp(-dt / time))) }
        near(&x, look.x, 0.06); near(&y, look.y, 0.06); near(&self.tall, tall, 0.07); near(&self.wide, wide, 0.07)
        near(&closed, shut || next != shape ? 1 : 0, 0.028)
        if closed > 0.85, next != shape { shape = next }
        if still { closed = 0 }
    }

    /// How much of the eyes covers this place of the ball, and how much they shine there. `blur`: the size of a pixel.
    func cover(_ px: Float, _ py: Float, blur: Float) -> (ink: Float, shine: Float) {
        guard abs(py) < 0.75 else { return (0, 0) }
        for side: Float in [-1, 1] {
            // On the ball: the eye turned away gets thinner.
            let cx = side * 0.265 + x * 0.25, cy = 0.05 + y * 0.24, flat = max(0.4, 1 - cx * cx).squareRoot()
            let u = (px - cx) / flat, v = py - cy
            guard abs(u) < 0.3, abs(v) < 0.4 else { continue }
            let far: Float
            switch shape {
            case .round:
                let a = 0.135 * wide, b = max(0.045, 0.235 * tall * (1 - closed)), k = hypot(u / a, v / b)
                // The distance to an ellipse, near enough at its edge.
                far = k < 0.001 ? -min(a, b) : k * (k - 1) / hypot(u / (a * a), v / (b * b))
            case .happy:
                // An arc in short strokes: it flattens without getting thinner.
                let high = 0.15 * (1 - closed), p = SIMD2(abs(u), v + 0.07)
                var near = Float.infinity, from = SIMD2<Float>(0, high)
                for step in 1...6 {
                    let a = Float(step) / 6 * .pi / 2, to = SIMD2(0.145 * sin(a), high * cos(a)), way = to - from
                    near = min(near, simd_distance(p, from + way * min(1, max(0, simd_dot(p - from, way) / simd_length_squared(way)))))
                    from = to
                }
                far = near - 0.055
            case .crossed:
                let k: Float = 0.12 * (1 - 0.8 * closed), p = SIMD2(abs(u), abs(v)), along = min(k, max(0, (p.x + p.y) / 2))
                far = simd_distance(p, SIMD2(along, along)) - 0.052
            }
            let ink = min(1, max(0, 0.5 - far / blur))
            guard ink > 0 else { continue }
            // The window again, small, on their upper left.
            let shine = shape == .round && tall > 0.6 && closed < 0.5 ? 0.9 * exp(-pow(hypot((u + 0.035) / 0.036, (v - 0.115 * tall) / 0.05), 2)) : 0
            return (ink, shine)
        }
        return (0, 0)
    }
}
