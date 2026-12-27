import AppKit
import ApplicationServices

/// Values are only retained in-process for detecting changes. Never send
/// editable contents, AX identifiers or secure labels to a model.
struct ControlIdentity: Equatable, Sendable {
    let pid: pid_t
    let role: String
    let label: String
    let frame: CGRect
    var identifier = ""
    var subrole = ""
    var enabled = true
    var canPress = false
    var canSetValue = false
    var state: String?

    var secure: Bool { [role, subrole].contains { $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password") } }
    var isField: Bool { ["AXTextField", "AXTextArea", "AXSearchField"].contains(role) }
    var isToggle: Bool { ["AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role) }
    /// The red button of a window. The app that owns the window asks about unsaved work by itself.
    var closesWindow: Bool { role == "AXButton" && subrole == kAXCloseButtonSubrole }
    var operable: Bool {
        guard enabled, !secure, !label.isEmpty, !frame.isEmpty else { return false }
        if isField { return canSetValue && state != nil }
        return canPress && (isToggle || ["AXButton", "AXTab", "AXLink", "AXDisclosureTriangle"].contains(role))
    }

    var publicName: String {
        guard !secure else { return "" }
        let title = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(title.prefix(120))
    }

    var publicLabel: String {
        guard !secure else { return "" }
        let status = isToggle ? (state == "1" ? " [on]" : state == "0" ? " [off]" : "") : ""
        return "\(role) \(publicName)\(status)"
    }

    func unchanged(_ now: Self, tolerance: CGFloat = 1) -> Bool {
        guard !secure, !now.secure, enabled, now.enabled, pid == now.pid,
            role == now.role, subrole == now.subrole, identifier == now.identifier,
            label == now.label, state == now.state, canPress == now.canPress, canSetValue == now.canSetValue,
            !frame.isEmpty, !now.frame.isEmpty
        else { return false }
        return abs(frame.minX - now.frame.minX) <= tolerance && abs(frame.minY - now.frame.minY) <= tolerance
            && abs(frame.width - now.frame.width) <= tolerance && abs(frame.height - now.frame.height) <= tolerance
    }

    /// A delivery receipt alone cannot establish what happened to a switch.
    func toggleReceipt(_ now: Self) -> String? {
        guard isToggle, let state, ["0", "1"].contains(state),
            let value = now.state, ["0", "1"].contains(value)
        else { return nil }
        var comparable = now
        comparable.state = state
        guard unchanged(comparable) else { return nil }
        let change = value == state ? "unchanged" : "changed"
        return "Control state read back as \(value == "1" ? "on" : "off") (\(change))."
    }
}

enum AXRead {
    static func attr(_ ref: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(ref, key as CFString, &value) == .success ? value : nil
    }
    static func node(_ ref: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attr(ref, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let child = value as! AXUIElement
        AXUIElementSetMessagingTimeout(child, 0.045)
        return child
    }
    static func string(_ ref: AXUIElement, _ key: String) -> String {
        (attr(ref, key) as? String) ?? ""
    }
    static func rect(_ ref: AXUIElement) -> CGRect? {
        guard let pos = attr(ref, kAXPositionAttribute), let sz = attr(ref, kAXSizeAttribute),
            CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(sz) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &point), AXValueGetValue(sz as! AXValue, .cgSize, &size),
            point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
            size.width > 0, size.height > 0
        else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func pid(_ ref: AXUIElement) -> pid_t? {
        var owner: pid_t = -1
        return AXUIElementGetPid(ref, &owner) == .success && owner > 0 ? owner : nil
    }
    /// A text view (TextEdit's page) has no such attribute: it is not disabled. No answer at all counts as disabled.
    static func enabled(_ answer: AXError, _ value: CFTypeRef?) -> Bool {
        value as? Bool ?? [.attributeUnsupported, .noValue].contains(answer)
    }
    /// Why there is no answer. A busy app is not one without a control there. `cannotComplete` is not always a late answer, but it never
    /// says what is there: asking again and comparing the picture is right for it too.
    enum Miss: Error {
        case slow, nothing
        init(_ error: AXError) { self = error == .cannotComplete ? .slow : .nothing }
    }
    static func read(_ ref: AXUIElement, forBackground: Bool = false) -> ControlIdentity? { try? look(ref, forBackground: forBackground).get() }

    /// The control, or why it cannot be read. One late answer is enough for `.slow`: a control without its name or its state would pass
    /// for another one.
    static func look(_ ref: AXUIElement, forBackground: Bool = false) -> Result<ControlIdentity, Miss> {
        AXUIElementSetMessagingTimeout(ref, 0.045)
        var late = false
        func attr(_ ref: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard !late else { return nil }
            let answer = AXUIElementCopyAttributeValue(ref, key as CFString, &value)
            late = answer == .cannotComplete
            return answer == .success ? value : nil
        }
        func string(_ ref: AXUIElement, _ key: String) -> String { (attr(ref, key) as? String) ?? "" }
        guard let owner = pid(ref) else { return .failure(.nothing) }
        let role = string(ref, kAXRoleAttribute)
        guard !role.isEmpty else { return .failure(late ? .slow : .nothing) }
        let subrole = string(ref, kAXSubroleAttribute)
        guard !late, let frame = rect(ref) else {
            _ = attr(ref, kAXPositionAttribute)  // `rect` does not say why it failed
            return .failure(late ? .slow : .nothing)
        }
        let sensitive = (role + subrole).lowercased()
        let secure = sensitive.contains("secure") || sensitive.contains("password")
        var label = ""
        if !secure {
            for attrName in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute] {
                label = string(ref, attrName).trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty { break }
            }
        }
        var on: CFTypeRef?
        let answer = AXUIElementCopyAttributeValue(ref, kAXEnabledAttribute as CFString, &on)
        let enabled = enabled(answer, on)
        var control = ControlIdentity(
            pid: owner, role: role, label: label, frame: frame,
            identifier: string(ref, kAXIdentifierAttribute), subrole: subrole, enabled: enabled)
        guard !secure else { return .success(control) }
        if control.isToggle {
            control.state = (attr(ref, kAXValueAttribute) as? NSNumber)?.stringValue
        }
        guard !late, answer != .cannotComplete else { return .failure(.slow) }
        guard forBackground else { return .success(control) }
        if control.isField {
            var settable = DarwinBoolean(false)
            control.canSetValue = AXUIElementIsAttributeSettable(ref, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
            control.state = attr(ref, kAXValueAttribute) as? String
        } else {
            var actions: CFArray?
            if AXUIElementCopyActionNames(ref, &actions) == .success {
                control.canPress = (actions as? [String])?.contains(kAXPressAction) == true
            }
        }
        return late ? .failure(.slow) : .success(control)
    }
}

/// A snapshot of the topmost control, not a search inside the formerly active app.
/// A different app can cover the old coordinates while a confirmation is open.
struct ClickWitness: @unchecked Sendable {
    let ref: AXUIElement
    let identity: ControlIdentity
    let point: CGPoint
    /// A safety rule needs to know this control right before the click (ControlSight.needsIdentity).
    var strict = true

    static func capture(_ point: CGPoint, pid: pid_t? = nil) -> Self? { try? look(point, pid: pid).get() }

    /// The control at a point, or why there is none. A busy app is asked `again` as many times. `walk`: seconds to climb to the control.
    static func look(_ point: CGPoint, pid: pid_t? = nil, again: Int = 0, walk: TimeInterval = 0.055) -> Result<Self, AXRead.Miss> {
        let seen = glance(point, pid: pid, walk: walk)
        guard again > 0, case .failure(.slow) = seen else { return seen }
        usleep(40_000)
        return look(point, pid: pid, again: again - 1, walk: walk * 2)
    }

    private static func glance(_ point: CGPoint, pid: pid_t?, walk: TimeInterval) -> Result<Self, AXRead.Miss> {
        if let pid {
            return AXTarget.hit(at: point, pid: pid).flatMap { element in
                guard element.pid == pid, element.actionable else { return .failure(.nothing) }
                return AXRead.look(element.ref, forBackground: true).flatMap { id in
                    id.pid == pid && id.frame.contains(point) ? .success(Self(ref: element.ref, identity: id, point: point)) : .failure(.nothing)
                }
            }
        }
        var hit: AXUIElement?
        let answer = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard answer == .success, var node = hit else { return .failure(.init(answer)) }
        let deadline = ProcessInfo.processInfo.systemUptime + walk
        for _ in 0..<5 {
            AXUIElementSetMessagingTimeout(node, 0.04)
            var value: CFTypeRef?
            let answer = AXUIElementCopyAttributeValue(node, kAXRoleAttribute as CFString, &value)
            guard answer != .cannotComplete else { return .failure(.slow) }
            let role = value as? String ?? ""
            if [
                "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXLink", "AXRadioButton",
                "AXCheckBox", "AXSwitch", "AXTab", "AXMenuItem", "AXPopUpButton", "AXDisclosureTriangle",
            ].contains(role) {
                return AXRead.look(node).flatMap { [node] identity in
                    guard identity.frame.contains(point), identity.pid != ProcessInfo.processInfo.processIdentifier else { return .failure(.nothing) }
                    return .success(Self(ref: node, identity: identity, point: point))
                }
            }
            guard !["AXApplication", "AXWindow", "AXWebArea"].contains(role) else { break }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return .failure(.slow) }
            var parent: CFTypeRef?
            let up = AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parent)
            guard up == .success, let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return .failure(.init(up)) }
            node = parent as! AXUIElement
        }
        return .failure(.nothing)
    }

    /// The control under the pointer right before the press. A busy app gets `ControlSight.patience` seconds in all.
    func sight(at actual: CGPoint, pid: pid_t? = nil) async -> (sight: ControlSight, asked: Int) {
        let start = ProcessInfo.processInfo.systemUptime
        var asked = 0
        while true {
            let walk = asked == 0 ? 0.055 : 0.2
            let seen = await Task.detached(priority: .userInitiated) { Self.glance(actual, pid: pid, walk: walk) }.value
            asked += 1
            switch seen {
            case .success(let now): return (CFEqual(ref, now.ref) && identity.unchanged(now.identity) ? .same : .different, asked)
            case .failure(.nothing): return (.gone, asked)
            case .failure(.slow):
                guard ProcessInfo.processInfo.systemUptime - start < ControlSight.patience, !Task.isCancelled else { return (.slow, asked) }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }

    /// Throws unless the click can go. `looksSame` compares the picture, for an app that does not answer. `told` gets what was seen.
    @MainActor func validate(
        at actual: CGPoint, looksSame: () -> Bool? = { nil }, told: (ControlSight, TaskLog.Metrics) -> Void = { _, _ in }
    ) async throws {
        guard hypot(point.x - actual.x, point.y - actual.y) <= 2 else { throw InputError("The pointer moved. Inspect the new screen.") }
        let start = ProcessInfo.processInfo.systemUptime
        let (sight, asked) = await sight(at: actual)
        try Task.checkCancellation()
        let same = sight == .slow && !strict ? looksSame() : nil
        let decision = sight.decision(looksSame: same, strict: strict)
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        told(sight, .init(ms: ms, attempts: asked, ok: decision == .click, matched: same))
        if case .refuse(let why) = decision { throw InputError(why) }
    }
}

/// Resolve and bind on the same frame the executor uses. A correction is valid
/// only if the destination still hits the exact element in the same app.
struct NativeClick: Sendable {
    let resolution: AXTarget.Resolution?
    let witness: ClickWitness?
    /// Where the click goes instead, on the frame's scale of 0 to 1000 but not rounded to it: to the control that was named, or to the middle
    /// of the one it already hits.
    private(set) var correction: (x: Double, y: Double)?
    let blocked: Bool
    /// The app did not answer in time.
    var slow = false
    /// The correction leaves the control under Holo's point alone and only goes to its middle.
    var centred = false

    /// The control that takes the click is the one Holo named.
    func names(_ label: String) -> Bool {
        if let kind = resolution?.kind, [.confirmed, .named, .snapped].contains(kind) { return true }
        guard let name = witness?.identity.label else { return false }
        return AXTarget.named(label, name, there: true) || ControlName.opens(label, name)
    }

    /// The app says what takes the click, and it is not what Holo named.
    func isOther(than label: String) -> Bool {
        guard !names(label) else { return false }
        return resolution?.kind == .mismatch || witness?.identity.label.isEmpty == false
            || resolution?.element.map { $0.actionable && !$0.name.isEmpty } == true
    }

    /// The same click at a place that a closer look found. It is no other control, only a better point.
    func going(to place: (x: Double, y: Double)) -> Self {
        var click = self
        (click.correction, click.centred) = (place, true)
        return click
    }

    /// The control at `point`, once it is this one. Chromium answers a hit test from the one before and only then looks, so the first answer
    /// after a move can still be the page behind a small button.
    private static func bind(_ element: AXUIElement, at point: CGPoint, pid: pid_t?) -> Result<ClickWitness, AXRead.Miss> {
        var seen = ClickWitness.look(point, pid: pid, again: 3)
        for _ in 0..<3 {
            if case .success(let now) = seen, CFEqual(now.ref, element) { break }
            if case .failure(.slow) = seen { break }
            usleep(30_000)
            seen = ClickWitness.look(point, pid: pid, again: 1)
        }
        return seen
    }

    /// The middle of the control that `bound` holds, when that is a better place for the click and still hits it. Nil: the point stays.
    private static func middle(of bound: ClickWitness, label: String, frame: Frame, pid: pid_t?) -> (place: (x: Double, y: Double), witness: ClickWitness)? {
        let id = bound.identity, centre = CGPoint(x: id.frame.midX, y: id.frame.midY)
        let isTiny = max(id.frame.width, id.frame.height) <= 28
        guard !id.secure, id.enabled, isTiny || !ControlName.part(label, of: id.label),
            ControlChoice.centres(id.role, id.frame.size, named: AXTarget.named(label, id.label, there: true) || ControlName.opens(label, id.label)),
            hypot(centre.x - bound.point.x, centre.y - bound.point.y) > 0.25, let place = frame.place(centre),
            case .success(let there) = bind(bound.ref, at: frame.point(place.x, place.y), pid: pid), CFEqual(there.ref, bound.ref),
            there.identity.unchanged(id)
        else { return nil }
        return (place, there)
    }

    /// `centre`: a click that already hits the control goes to its middle. Not one that was checked at its very place.
    static func prepare(at point: CGPoint, label: String, frame: Frame, pid: pid_t?, correct: Bool, centre: Bool = true) -> Self {
        let result = correct ? AXTarget.resolve(point: point, described: label, pid: pid) : nil
        let rejected = Self(resolution: result, witness: nil, correction: nil, blocked: true)
        if let element = result?.element, element.isSecure || !element.enabled && element.actionable { return rejected }
        if let result, result.kind == .snapped {
            guard let element = result.element, let grid = frame.place(element.center) else { return rejected }
            let destination = frame.point(grid.x, grid.y)
            let number = AXTarget.number(in: label), byNumber = number != nil && number == AXTarget.number(in: element.name)
            let seen = bind(element.ref, at: destination, pid: pid)
            guard case .success(let bound) = seen else {
                if case .failure(.slow) = seen { return Self(resolution: result, witness: nil, correction: nil, blocked: true, slow: true) }
                // A table cell is not one of the controls a witness follows: the hit test decides.
                guard byNumber, element.role == "AXCell", let there = AXTarget.element(at: destination, pid: pid), CFEqual(there.ref, element.ref)
                else { return rejected }
                return Self(resolution: result, witness: nil, correction: grid, blocked: false)
            }
            guard CFEqual(bound.ref, element.ref), bound.identity.pid == element.pid, !bound.identity.secure,
                bound.identity.enabled,
                byNumber || AXTarget.named(label, bound.identity.label, there: false) || ControlName.opens(label, bound.identity.label)
            else { return rejected }
            return Self(resolution: result, witness: bound, correction: grid, blocked: false)
        }
        let seen = ClickWitness.look(point, pid: pid, again: result?.kind == .slow ? 0 : 1)
        let bound = try? seen.get()
        if let result, result.kind == .confirmed, let element = result.element, let bound,
            !CFEqual(bound.ref, element.ref)
        {
            return rejected
        }
        if result?.kind == .ambiguous { return rejected }
        if bound?.conflicts(with: label) == true { return rejected }
        if correct, centre, let bound, let middle = middle(of: bound, label: label, frame: frame, pid: pid) {
            return Self(resolution: result, witness: middle.witness, correction: middle.place, blocked: false, centred: true)
        }
        var slow = false
        if case .failure(.slow) = seen { slow = true }
        return Self(resolution: result, witness: bound, correction: nil, blocked: false, slow: slow)
    }
}
