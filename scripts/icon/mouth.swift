// Draws the mouth of the Hover Speaks icon and writes Resources/HoverIcon.png and mintlify/favicon.png.
//   swift scripts/icon/mouth.swift
//
// octopus.png is the icon without its mouth: H's octopus and eyes (hcompai/hover, pull request 44, MIT), the eyes a little
// higher, on a butter tile. The mouth is drawn as H's code draws the eyes (`Eyes.cover`): on the ball, in units of the head's
// radius, y up. So the app can draw it too.

import Foundation
import ImageIO
import simd

struct Mouth {
    /// Its middle, below the middle of the head, and how far it is open: 1 as in the icon.
    var y: Float = -0.405
    var open: Float = 1

    static let ink = SIMD3<Float>(9, 2, 4), tongue = SIMD3<Float>(255, 98, 118), light = SIMD3<Float>(222, 170, 255)

    /// The colour of the mouth at this place of the ball, and how much it covers. `blur`: the size of a pixel.
    func cover(_ px: Float, _ py: Float, blur: Float) -> (color: SIMD3<Float>, ink: Float) {
        let flat = max(0.4, 1 - y * y).squareRoot(), deep = 0.31 * open
        let p = SIMD2(px / max(0.4, 1 - px * px).squareRoot(), (py - y) / flat)
        guard abs(p.x) < 0.5, abs(p.y) < 0.45 else { return (.zero, 0) }
        func over(_ far: Float) -> Float { min(1, max(0, 0.5 - far / blur)) }
        let far = Self.bowl(p - [0, 0.13], wide: 0.225, sag: 0.045, deep: deep, round: 0.036)
        // The tongue: an ellipse low in the mouth, a thin dark line around it, and a gloss.
        let q = p - [0, 0.13 - deep - 0.02], k = hypot(q.x / 0.165, q.y / 0.175)
        let lick = k < 0.001 ? -0.165 : k * (k - 1) / hypot(q.x / (0.165 * 0.165), q.y / (0.175 * 0.175))
        let gloss = 0.6 * exp(-pow(hypot((p.x + 0.045) / 0.042, (p.y - 0.13 + deep - 0.105) / 0.015), 2))
        let tongue = simd_mix(Self.tongue, .init(repeating: 255), .init(repeating: gloss))
        return (simd_mix(Self.ink, tongue, .init(repeating: over(max(lick, far + 0.02)))), over(far))
    }

    /// The light on the jelly under the lower lip: the mouth is pressed into it.
    func rim(_ px: Float, _ py: Float) -> Float {
        0.42 * max(0, cover(px, py + 0.016, blur: 0.02).ink - cover(px, py, blur: 0.02).ink)
    }

    /// The distance to an open smile: an upper lip that sags, a bowl under it, round corners.
    private static func bowl(_ p: SIMD2<Float>, wide: Float, sag: Float, deep: Float, round: Float) -> Float {
        let w = wide - round, count = 28
        let lip = (0...count).map { i -> SIMD2<Float> in
            let x = -1 + 2 * Float(i) / Float(count)
            return [x * w, -sag * (1 - x * x) - round * 0.2]
        }
        let bottom = (1..<count).map { i -> SIMD2<Float> in
            let a = Float(i) / Float(count) * .pi
            return [w * cos(a), -(deep - round) * pow(sin(a), 0.82)]
        }
        let points = lip + bottom
        var far = Float.infinity, inside = false, b = points[points.count - 1]
        for a in points {
            let way = b - a, along = simd_dot(p - a, way) / max(1e-6, simd_length_squared(way))
            far = min(far, simd_distance(p, a + way * min(1, max(0, along))))
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            b = a
        }
        return (inside ? -far : far) - round
    }
}

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let root = here.deletingLastPathComponent().deletingLastPathComponent()
guard let source = CGImageSourceCreateWithURL(here.appendingPathComponent("octopus.png") as CFURL, nil),
    let octopus = CGImageSourceCreateImageAtIndex(source, 0, nil), let space = CGColorSpace(name: CGColorSpace.sRGB),
    let page = CGContext(
        data: nil, width: octopus.width, height: octopus.height, bitsPerComponent: 8, bytesPerRow: 4 * octopus.width, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
    let bytes = page.data?.bindMemory(to: UInt8.self, capacity: 4 * octopus.width * octopus.height)
else { fatalError("octopus.png cannot be read") }
page.draw(octopus, in: CGRect(x: 0, y: 0, width: octopus.width, height: octopus.height))

// How the icon is framed: the middle of the head and its radius, in pixels.
let middle = SIMD2<Float>(510, 514), radius: Float = 318.5, mouth = Mouth()
for row in 560..<740 {
    for column in 400..<620 {
        let x = (Float(column) + 0.5 - middle.x) / radius, y = (middle.y - Float(row) - 0.5) / radius
        let lips = mouth.cover(x, y, blur: 1 / radius), rim = mouth.rim(x, y), at = 4 * (row * octopus.width + column)
        var color = SIMD3(Float(bytes[at]), Float(bytes[at + 1]), Float(bytes[at + 2]))
        color = simd_mix(color, Mouth.light, .init(repeating: rim))
        color = simd_mix(color, lips.color, .init(repeating: lips.ink))
        for k in 0..<3 { bytes[at + k] = UInt8(min(255, max(0, color[k] + 0.5))) }
    }
}

for path in ["Resources/HoverIcon.png", "mintlify/favicon.png"] {
    guard let image = page.makeImage(),
        let file = CGImageDestinationCreateWithURL(root.appendingPathComponent(path) as CFURL, "public.png" as CFString, 1, nil)
    else { fatalError("\(path) cannot be written") }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("\(path) cannot be written") }
}
