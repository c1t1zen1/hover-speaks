import Foundation

/// What Accessibility says of the chosen control right before its click, and whether the click goes.
///
/// A busy app that does not answer in time is not a button that changed. Taking one for the other refused good clicks, and Holo, told
/// that the button had gone, looked for another one. So a slow app is asked again, then the picture decides: the target must look as
/// it did when Holo chose it. Where a safety rule rests on knowing the control (send, delete, pay…), a picture is not enough.
enum ControlSight: String, CaseIterable, Sendable {
    /// The same control, as it was.
    case same
    /// Another control is there, or this one was renamed, moved, switched or turned off.
    case different
    /// The app answered: no control is there.
    case gone
    /// No answer in time.
    case slow

    /// Seconds a click waits for a slow app, in all.
    static let patience = 0.6

    enum Decision: Equatable, Sendable { case click, refuse(String) }

    static let changed = "Control changed or disappeared. Nothing clicked. Check the current screen."
    static let unchecked = "The app is busy: it did not say in time what is there now. Nothing clicked. Wait a second, look, then click again."
    static let unlike = "The app is busy, and the screen changed at the target. Nothing clicked. Look at the new screen."

    /// `looksSame`: the picture around the target is the one Holo chose from. Nil: there is no picture to compare.
    /// `strict`: a safety rule needs to know the control (`needsIdentity`).
    func decision(looksSame: Bool?, strict: Bool) -> Decision {
        switch self {
        case .same: return .click
        case .different, .gone: return .refuse(Self.changed)
        case .slow:
            guard !strict, let looksSame else { return .refuse(Self.unchecked) }
            return looksSame ? .click : .refuse(Self.unlike)
        }
    }

    /// Whether a click must know its control. `risky`: by one of its names it sends, deletes, orders, books or pastes. `mayMatter`: it
    /// can have an effect (ActionGate). `judgedHarmless`: Holo looked at it and found none.
    static func needsIdentity(risky: Bool, mayMatter: Bool, judgedHarmless: Bool) -> Bool { risky || mayMatter && !judgedHarmless }

    /// The metrics log keeps event names only: one for each answer.
    var event: String { "control" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}
