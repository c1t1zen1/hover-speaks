import Foundation

/// A little scene the glass ball plays (`glassLook`), from a sheet of images made in Blender: `Resources/Acts`, named as here.
public enum OrbAct: String, CaseIterable, Sendable {
    /// While the user speaks.
    case headphones, horn, ears, dish, popcorn
    /// During a task.
    case gears, wheel, plasma, octopus, jackhammer

    public enum Kind: Sendable { case listening, working }
    public var kind: Kind {
        switch self {
        case .headphones, .horn, .ears, .dish, .popcorn: .listening
        case .gears, .wheel, .plasma, .octopus, .jackhammer: .working
        }
    }

    /// The images of a sheet: it comes in, goes round, and leaves. The first and the last show the ball alone.
    public static let rate = 60.0, enters = 54, loops = 144, leaves = 36
    public static let count = enters + loops + leaves
    /// How the images lie in the sheet, along the lines from the top.
    public static let columns = 18, side = 88
}

/// Which act the ball plays, and where it is in it. Between two acts the ball is itself for a moment.
public struct OrbStage {
    public private(set) var act: OrbAct?
    /// The image to show.
    public var image: Int { min(OrbAct.count - 1, Int(place)) }
    /// Counts the jumps in the images: each needs a short fade.
    public private(set) var cuts = 0

    /// Between two images, so that an uneven display frame neither skips one nor shows it twice.
    private static let start = 0.5
    private var place = start
    private var rounds = 0
    private var pause = 0.0
    private var asked: OrbAct.Kind?
    private var played: [OrbAct] = []

    /// Rounds before another act has its turn, and the seconds between them.
    static let turns = 4, rest = 3.0

    public init() {}

    /// What the next act would be: its sheet can be read ahead.
    public func next(_ kind: OrbAct.Kind) -> OrbAct {
        let all = OrbAct.allCases.filter { $0.kind == kind }
        // The one played longest ago, so that all of them are seen.
        return all.min { (played.lastIndex(of: $0) ?? -1) < (played.lastIndex(of: $1) ?? -1) } ?? all[0]
    }

    /// Starts from another act each time the app opens.
    public mutating func shuffle() { played = OrbAct.allCases.shuffled() }

    /// `wanted`: what the ball has to show, if anything. `hurried`: something else waits for its place.
    /// `isReady`: the images of an act can be shown.
    public mutating func tick(_ dt: Double, wanted: OrbAct.Kind?, hurried: Bool = false, isReady: (OrbAct) -> Bool) {
        if wanted != asked { asked = wanted; pause = 0 }
        guard let act else {
            pause -= dt
            guard let wanted, pause <= 0 else { return }
            let next = next(wanted)
            guard isReady(next) else { return }
            self.act = next
            played.removeAll { $0 == next }
            played.append(next)
            place = Self.start; rounds = 0; cuts += 1
            return
        }
        let end = Double(OrbAct.enters + OrbAct.loops), before = place
        place += dt * OrbAct.rate * (hurried && place >= end ? 1.6 : 1)
        if before < end {
            if wanted != act.kind {
                // Barely begun: the ball is still nearly alone.
                if before < Double(OrbAct.enters) / 3 { return leave() }
                place = end + Self.start; cuts += 1
            } else if place >= end {
                rounds += 1
                if rounds < Self.turns { place -= Double(OrbAct.loops) }
            }
        } else if place >= Double(OrbAct.count) {
            leave()
        }
    }

    /// Leaves at once.
    public mutating func leave() {
        guard let last = act else { return }
        // Another kind of act does not wait.
        act = nil; pause = asked == last.kind ? Self.rest : 0; cuts += 1
    }
}
