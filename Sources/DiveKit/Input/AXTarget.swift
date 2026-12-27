import AppKit
import ApplicationServices

/// The control under a click, read through Accessibility.
///
/// A label can suggest a correction within a single window. The caller must bind
/// the destination and check it again after pointer travel or user confirmation.
public struct AXElement: @unchecked Sendable, CustomStringConvertible {
    public let ref: AXUIElement
    public let role: String
    public let subrole: String
    /// What the control is called (title, description, value of a label, placeholder…).
    public let name: String
    /// Global points, top-left origin (Accessibility's own space, the same as CGEvent's).
    public let frame: CGRect
    public let pid: pid_t
    public let enabled: Bool
    public let actions: [String]

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    public var isText: Bool { AXTarget.textRoles.contains(role) }
    public var isSecure: Bool {
        [role, subrole].contains { $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password") }
    }
    public var pressable: Bool { actions.contains(kAXPressAction as String) }
    /// A control: a button, link, field… or anything a page made clickable (a list row is often a group that
    /// can be pressed).
    public var actionable: Bool { AXTarget.actionRoles.contains(role) || isText || (pressable && AXTarget.clickableRoles.contains(role)) }
    /// "button “Start New Game”", for logs and for Holo.
    public var description: String {
        let kind = AXTarget.kind(role: role, subrole: subrole)
        return name.isEmpty ? kind : "\(kind) “\(name.count > 60 ? String(name.prefix(60)) + "…" : name)”"
    }
}

public enum AXTarget {
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
    static let actionRoles: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton",
        "AXDisclosureTriangle", "AXTab", "AXCell", "AXRow", "AXSlider", "AXIncrementor", "AXColorWell", "AXDockItem",
        "AXSwitch", "AXToggle",
    ]
    /// Containers that count as controls when they can be pressed (web rows and cards with a click handler).
    static let clickableRoles: Set<String> = ["AXGroup", "AXStaticText", "AXImage", "AXListItem", "AXGenericElement"]
    /// Seconds an app may take to answer one Accessibility request while walking a tree.
    static let timeout: Float = 0.12
    /// The hit test under a click can cross processes (a web page's content runs apart): a busy Mac gets longer.
    static let hitTimeout: Float = 0.3

    static func kind(role: String, subrole: String) -> String {
        if subrole == "AXSwitch" || role == "AXSwitch" { return "switch" }
        if subrole == "AXTabButton" { return "tab" }
        if subrole == "AXSearchField" { return "search field" }
        switch role {
        case "AXButton", "AXMenuButton", "AXPopUpButton": return "button"
        case "AXLink": return "link"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "option"
        case "AXMenuItem", "AXMenuBarItem": return "menu item"
        case "AXTextField", "AXComboBox": return "field"
        case "AXTextArea": return "text area"
        case "AXSearchField": return "search field"
        case "AXCell", "AXRow": return "row"
        case "AXStaticText": return "text"
        case "AXImage": return "image"
        case "AXDockItem": return "Dock item"
        default: return role.hasPrefix("AX") ? String(role.dropFirst(2)).lowercased() : role
        }
    }

    // MARK: reading

    /// The element at a global point: the app's own answer when `pid` is given (it answers even when another
    /// window covers the point), else whatever is on top there. Raised to the control it belongs to (the
    /// label inside a button is the button).
    public static func element(at p: CGPoint, pid: pid_t? = nil) -> AXElement? { try? hit(at: p, pid: pid).get() }

    /// `element`, or why there is none: a busy app that did not answer in time is not an empty place.
    static func hit(at p: CGPoint, pid: pid_t? = nil) -> Result<AXElement, AXRead.Miss> {
        let root = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, hitTimeout)
        var hit: AXUIElement?
        let answer = AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit)
        guard answer == .success, let hit else { return .failure(.init(answer)) }
        AXUIElementSetMessagingTimeout(hit, hitTimeout)
        var owner: pid_t = 0
        AXUIElementGetPid(hit, &owner)
        // Hover's own overlays (the orb, the companion) are not what Holo aims at: the app beneath them answers.
        if pid == nil, owner == ProcessInfo.processInfo.processIdentifier {
            guard let below = appBelow(p) else { return .failure(.nothing) }
            return self.hit(at: p, pid: below)
        }
        if let element = control(from: hit) { return .success(element) }
        var role: CFTypeRef?
        return .failure(.init(AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role)))
    }

    /// The process whose control is at a point.
    static func owner(at p: CGPoint) -> pid_t? {
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, hitTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit) == .success, let hit else { return nil }
        return AXRead.pid(hit)
    }

    /// The app that owns the topmost window at a point, other than Hover.
    static func appBelow(_ p: CGPoint) -> pid_t? { below(p)?.app }

    /// The topmost window at a point, other than Hover's.
    static func windowBelow(_ p: CGPoint) -> CGWindowID? { below(p)?.window }

    private static func below(_ p: CGPoint) -> (app: pid_t, window: CGWindowID)? {
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard let owner = w[kCGWindowOwnerPID as String] as? Int32, owner != own,
                (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05, let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(p)
            else { continue }
            return (owner, w[kCGWindowNumber as String] as? CGWindowID ?? 0)
        }
        return nil
    }

    /// `e` or the nearest ancestor that is a control (at most 5 levels up); `e` itself when none is.
    static func control(from e: AXUIElement) -> AXElement? {
        guard let first = read(e) else { return nil }
        if first.actionable { return first }
        var node = e
        for _ in 0..<5 {
            guard let parent: AXUIElement = attribute(node, kAXParentAttribute) else { break }
            guard let r = read(parent) else { break }
            if ["AXWindow", "AXApplication", "AXWebArea", "AXScrollArea"].contains(r.role) { break }
            if r.actionable { return r.name.isEmpty && !first.name.isEmpty ? r.renamed(first.name) : r }
            node = parent
        }
        return first
    }

    /// One read of what matters, in a single round trip to the app.
    static func read(_ e: AXUIElement) -> AXElement? {
        let names =
            [
                kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                kAXPlaceholderValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute,
            ] as [CFString]
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
            let list = values as? [Any], list.count == names.count
        else { return nil }
        func string(_ i: Int) -> String {
            guard let s = list[i] as? String else { return "" }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let role = string(0)
        guard !role.isEmpty else { return nil }
        let subrole = string(1)
        var point = CGPoint.zero, size = CGSize.zero
        if CFGetTypeID(list[6] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(list[6] as! AXValue, .cgPoint, &point) }
        if CFGetTypeID(list[7] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(list[7] as! AXValue, .cgSize, &size) }
        let enabled = (list[8] as? Bool) ?? true
        // A field's value is what was typed in it, not its name; a password is never read.
        let isField = textRoles.contains(role)
        var name = [string(2), string(3)].first { !$0.isEmpty } ?? ""
        if name.isEmpty, !isField, subrole != "AXSecureTextField" { name = string(4) }
        if name.isEmpty { name = string(5) }
        var actions: CFArray?
        AXUIElementCopyActionNames(e, &actions)
        let canPress = ((actions as? [String]) ?? []).contains(kAXPressAction as String)
        if name.isEmpty, actionRoles.contains(role) || (canPress && clickableRoles.contains(role)) { name = childText(e) }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        if (role + subrole).range(of: "secure|password", options: [.regularExpression, .caseInsensitive]) != nil { name = "" }
        return AXElement(
            ref: e, role: role, subrole: subrole, name: String(name.prefix(200)), frame: CGRect(origin: point, size: size),
            pid: pid, enabled: enabled, actions: (actions as? [String]) ?? [])
    }

    /// The text inside a control without a name of its own (a web link, a cell): its first few labels.
    static func childText(_ e: AXUIElement, depth: Int = 2) -> String {
        guard depth > 0, let children: [AXUIElement] = attribute(e, kAXChildrenAttribute) else { return "" }
        var parts: [String] = []
        for c in children.prefix(6) {
            AXUIElementSetMessagingTimeout(c, timeout)
            let role: String = attribute(c, kAXRoleAttribute) ?? ""
            if role == "AXStaticText", let v: String = attribute(c, kAXValueAttribute) {
                parts.append(v)
            } else if let t: String = attribute(c, kAXTitleAttribute), !t.isEmpty {
                parts.append(t)
            } else if let d: String = attribute(c, kAXDescriptionAttribute), !d.isEmpty {
                parts.append(d)
            } else {
                let inner = childText(c, depth: depth - 1); if !inner.isEmpty { parts.append(inner) }
            }
            if parts.joined(separator: " ").count > 80 { break }
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attribute<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v else { return nil }
        return v as? T
    }

    /// The window an element sits in.
    static func window(of e: AXUIElement) -> AXUIElement? { attribute(e, kAXWindowAttribute) ?? attribute(e, kAXTopLevelUIElementAttribute) }

    /// Every named control of a window (or of the app's windows), closest to `near` first, within a node and
    /// time budget so a huge page cannot hold the click up. `nearOnly`: what is further than `radius` is left out, with all it holds.
    public static func controls(
        pid: pid_t, around near: CGPoint, within radius: CGFloat = 320,
        maxNodes: Int = 3000, budget: TimeInterval = 0.08, inWindow: AXUIElement? = nil, nearOnly: Bool = false
    ) -> [AXElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var roots: [AXUIElement] = []
        if let inWindow { roots = [inWindow] } else if let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) { roots = windows }
        if roots.isEmpty, let w: AXUIElement = attribute(app, kAXFocusedWindowAttribute) { roots = [w] }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var stack = roots.reversed() as [AXUIElement]
        var found: [AXElement] = []
        var seen = 0
        while let node = stack.popLast(), seen < maxNodes, ProcessInfo.processInfo.systemUptime < deadline {
            seen += 1
            AXUIElementSetMessagingTimeout(node, timeout)
            // One short request: most rows of a long list end here.
            if nearOnly, let frame = place(node), !frame.insetBy(dx: -radius, dy: -radius).contains(near) { continue }
            guard let r = read(node) else { continue }
            if r.isSecure { continue }
            // Off this area: a container whose frame is known and far away is not walked.
            let far = r.frame.width > 0 && r.frame.height > 0 && !r.frame.insetBy(dx: -radius, dy: -radius).contains(near)
            if inWindow == nil && far && r.role != "AXWindow" { continue }
            if r.actionable, !r.name.isEmpty || r.isText, r.frame.width > 1, r.frame.height > 1 { found.append(r) }
            // A long table knows which of its rows are on the screen.
            let rows: [AXUIElement]? = nearOnly && ["AXTable", "AXOutline"].contains(r.role) ? attribute(node, kAXVisibleRowsAttribute) : nil
            if let rows, !rows.isEmpty {
                stack.append(contentsOf: rows.reversed())
            } else if let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) {
                stack.append(contentsOf: children.reversed())
            }
        }
        // A truncated search cannot prove that a nearby name is unique.
        if inWindow != nil, !stack.isEmpty { return [] }
        return found.sorted { hypot($0.center.x - near.x, $0.center.y - near.y) < hypot($1.center.x - near.x, $1.center.y - near.y) }
    }

    /// The smallest container around `e` that holds everything within `radius` of a point, or its window.
    static func surroundings(of e: AXUIElement, at p: CGPoint, within radius: CGFloat, window: AXUIElement) -> AXUIElement {
        let around = CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)
        let area = place(window).map { around.intersection($0) } ?? around
        guard !area.isEmpty else { return window }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.04
        var node = e
        while ProcessInfo.processInfo.systemUptime < deadline, let parent: AXUIElement = attribute(node, kAXParentAttribute), !CFEqual(parent, window) {
            AXUIElementSetMessagingTimeout(parent, timeout)
            if place(parent)?.contains(area) == true { return parent }
            node = parent
        }
        return window
    }

    /// Where an element is, in one request. Nil when it does not say, or has no size.
    private static func place(_ e: AXUIElement) -> CGRect? {
        var values: CFArray?
        let names = [kAXPositionAttribute, kAXSizeAttribute] as [CFString]
        guard AXUIElementCopyMultipleAttributeValues(e, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
            let list = values as? [Any], list.count == 2, list.allSatisfy({ CFGetTypeID($0 as CFTypeRef) == AXValueGetTypeID() })
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(list[0] as! AXValue, .cgPoint, &point), AXValueGetValue(list[1] as! AXValue, .cgSize, &size), size.width > 0, size.height > 0
        else { return nil }
        return CGRect(origin: point, size: size)
    }

    // MARK: matching

    static let filler: Set<String> = [
        "the", "a", "an", "of", "in", "on", "at", "to", "for", "and", "or", "with", "by", "from", "this", "that", "its", "button",
        "link", "icon", "field", "tab", "menu", "item", "option", "checkbox", "toggle", "switch", "label",
        "text", "row", "cell", "element", "control", "area", "zone", "top", "bottom", "left", "right", "corner", "page",
        "window", "dialog", "panel", "bar", "toolbar", "sidebar", "next", "near", "blue", "red", "green", "grey", "gray", "white",
        "black", "purple", "primary", "secondary", "main", "small", "large", "big", "first", "second", "upper", "lower", "header",
    ]

    static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 || Int($0) != nil }
    }

    /// How well a control's name fits Holo's description of its target, 0…1: the share of the name's words
    /// the description uses ("Start New Game" in "Start New Game button in the dialog" is 1; "Cancel" is 0).
    public static func match(description: String, name: String) -> Double {
        let named = words(name).filter { !filler.contains($0) }
        guard !named.isEmpty else { return 0 }
        let said = Set(words(description))
        return Double(named.filter { said.contains($0) }.count) / Double(named.count)
    }

    // MARK: the click

    public struct Resolution: Sendable {
        public enum Kind: String, Sendable { case confirmed, named, snapped, ambiguous, mismatch, unnamed, none, slow }
        public var kind: Kind
        /// The control that takes the click (the one at the point, or the one snapped to).
        public var element: AXElement?
        /// What was at Holo's point, when it was not the control that takes the click.
        public var under: AXElement?
        /// Where the controls with the right name are, the nearest first, when none of them can be chosen.
        var others: [CGPoint] = []
        public var ms: Double
    }

    /// The control a click at `p` should land on, given Holo's description of it.
    public static func resolve(point p: CGPoint, described: String, pid: pid_t? = nil) -> Resolution {
        let t0 = ProcessInfo.processInfo.systemUptime
        func ms() -> Double { (ProcessInfo.processInfo.systemUptime - t0) * 1000 }
        // Right after a page changed, WebKit rebuilds its tree and a hit test can fail once.
        var first = self.hit(at: p, pid: pid)
        if case .failure(let miss) = first, pid != nil || miss == .slow { usleep(40_000); first = self.hit(at: p, pid: pid) }
        guard case .success(let hit) = first else {
            if case .failure(.slow) = first { return Resolution(kind: .slow, ms: ms()) }
            return Resolution(kind: .none, ms: ms())
        }
        func matters(_ name: String) -> Bool { ActionGate.mayMatter(name) || ControlChoice.closes(name) }
        if hit.actionable {
            if exactLabel(described, hit.name) { return Resolution(kind: .confirmed, element: hit, ms: ms()) }
            // Called so in more words: no other control is looked for. What has an effect needs its plain name, for another one may have that.
            if named(described, hit.name, there: true) || ControlName.opens(described, hit.name) && !matters(hit.name) {
                return Resolution(kind: .named, element: hit, ms: ms())
            }
            // A control without a name (an icon button): Holo aimed at it, pixels decide.
            if hit.name.isEmpty { return Resolution(kind: .unnamed, element: hit, ms: ms()) }
        }
        // A correction must stay in the same window and be unambiguous (ControlChoice). Word overlap cannot
        // distinguish "Next" from "Previous".
        if !hit.isSecure, pid == nil || pid == hit.pid, !described.isEmpty,
            let window = hit.role == "AXWindow" ? hit.ref : window(of: hit.ref)
        {
            let area = AXRead.rect(window) ?? .zero
            /// Those with the plain name. None: those that Holo's longer words can mean, unless the one under the point shares some of them.
            func meant(_ found: [AXElement]) -> [AXElement] {
                let own = found.filter { $0.pid == hit.pid && !$0.isSecure }
                let hits = own.filter { exactLabel(described, $0.name) }
                guard hits.isEmpty, !hit.actionable || match(description: described, name: hit.name) == 0 else { return hits }
                return own.filter { named(described, $0.name, there: false) && !ControlName.misplaced(described, $0.frame, in: area) }
            }
            func choose(_ found: [AXElement], all: Bool, harmless: Bool? = nil) -> AXElement? {
                let harmless = harmless ?? (!matters(described) && !found.contains { matters($0.name) })
                guard let index = ControlChoice.pick(found.map(\.frame), at: p, harmless: harmless, all: all) else { return nil }
                let best = found[index]
                guard best.enabled, hypot(best.center.x - p.x, best.center.y - p.y) <= ControlChoice.reach, !hit.actionable || best.role == hit.role,
                    let owner = self.window(of: best.ref), CFEqual(owner, window), !CFEqual(hit.ref, best.ref)
                else { return nil }
                return best
            }
            /// Named at the start of a longer description ("Save button - the small square next to…"): only right beside the point, only what
            /// has no effect of its own, and the longest such name.
            func beside(_ found: [AXElement]) -> AXElement? {
                let own = found.filter {
                    $0.pid == hit.pid && !$0.isSecure && !matters($0.name) && ControlName.opens(described, $0.name)
                        && !ControlName.misplaced(described, $0.frame, in: area)
                }
                let longest = own.map { ControlName.words($0.name).count }.max()
                return choose(own.filter { ControlName.words($0.name).count == longest }, all: false, harmless: true)
            }
            // Around the point first: a window can be too large to be searched as a whole.
            let around = controls(
                pid: hit.pid, around: p, within: ControlChoice.reach, budget: 0.12,
                inWindow: surroundings(of: hit.ref, at: p, within: ControlChoice.reach, window: window), nearOnly: true)
            let close = matters(described) ? [] : meant(around)
            if let best = choose(close, all: false) ?? beside(around) { return Resolution(kind: .snapped, element: best, under: hit, ms: ms()) }
            let everywhere = meant(controls(pid: hit.pid, around: p, within: ControlChoice.reach, inWindow: window))
            if let best = choose(everywhere, all: true) { return Resolution(kind: .snapped, element: best, under: hit, ms: ms()) }
            let same = (everywhere.isEmpty ? close : everywhere).filter { exactLabel(described, $0.name) }
            // Of a window too large to be searched, one control with that name is no reason to refuse.
            if !everywhere.isEmpty && !same.isEmpty || same.count > 1 {
                let frames = same.map(\.frame)
                let others = ControlChoice.targets(frames).sorted { ControlChoice.distance(frames[$0], p) < ControlChoice.distance(frames[$1], p) }
                return Resolution(kind: .ambiguous, element: hit, others: others.map { same[$0].center }, ms: ms())
            }
        }
        if let best = numbered(near: hit, at: p, described: described) { return Resolution(kind: .snapped, element: best, under: hit, ms: ms()) }
        return Resolution(kind: hit.actionable ? .mismatch : .unnamed, element: hit, ms: ms())
    }

    // MARK: other displays

    /// The one other display with a control that both Holo's description and the user's request name, when several displays are in use and
    /// the target is not where Holo looks. Nil when no display has it, or more than one. Windows hidden from Holo are left out. The apps are
    /// asked side by side: a large window of one must not use up the time of the others.
    static func elsewhere(_ described: String, request: String, than shown: CGDirectDisplayID, budget: TimeInterval = 0.5) -> (
        display: CGDirectDisplayID, name: String
    )? {
        let displays = Displays.all(), asked = ControlName.words(request)
        guard displays.count > 1, !Set(ControlName.words(described)).subtracting(filler).isDisjoint(with: asked) else { return nil }
        let end = ProcessInfo.processInfo.systemUptime + budget, own = ProcessInfo.processInfo.processIdentifier, look = HiddenWindows.look()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var owners: [pid_t] = [], hidden: Set<pid_t> = Set(look.hidden.values)
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int ?? 1) == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                !owners.contains(pid), !hidden.contains(pid), let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                let display = Displays.display(
                    for: CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0), among: displays), display != shown
            else { continue }
            if HiddenApps.hides(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier) { hidden.insert(pid) } else { owners.append(pid) }
        }
        let apps = Array(owners.prefix(12)), lock = NSLock()
        nonisolated(unsafe) var found: [CGDirectDisplayID: String] = [:]
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let app = AXUIElementCreateApplication(apps[i])
            AXUIElementSetMessagingTimeout(app, timeout)
            for window in (attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
                let left = end - ProcessInfo.processInfo.systemUptime
                guard left > 0 else { return }
                guard let frame = AXRead.rect(window), let display = Displays.display(for: frame, among: displays), display != shown else { continue }
                let controls = controls(pid: apps[i], around: CGPoint(x: frame.midX, y: frame.midY), budget: min(left, 0.25), inWindow: window)
                if let hit = controls.first(where: { isMeant($0, described, asked) }), isInSight(hit, in: window) {
                    lock.withLock { found[display] = hit.name }
                }
            }
        }
        return found.count == 1 ? found.first.map { ($0.key, $0.value) } : nil
    }

    /// Holo would find it there: not under another window, nor in one that is minimized or hidden from it.
    private static func isInSight(_ control: AXElement, in window: AXUIElement) -> Bool {
        guard attribute(window, kAXMinimizedAttribute) as Bool? != true, !HiddenWindows.hides(window) else { return false }
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, hitTimeout)
        var top: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(control.center.x), Float(control.center.y), &top) == .success, let top,
            AXRead.pid(top) == control.pid, let its = self.window(of: top)
        else { return false }
        return CFEqual(its, window)
    }

    private static func isMeant(_ control: AXElement, _ described: String, _ asked: [String]) -> Bool {
        let name = ControlName.words(control.name)
        guard !control.isSecure, !name.isEmpty, name.count <= asked.count, exactLabel(described, control.name) || ControlName.opens(described, control.name)
        else { return false }
        return (0...(asked.count - name.count)).contains { Array(asked[$0..<($0 + name.count)]) == name }
    }

    // MARK: small numbers

    static let cell: CGFloat = 64, reach: CGFloat = 70

    /// A day of a small calendar or a page number is about 24 points wide, and Holo can land on the one next to it. When its
    /// description has one number and the control at `p` has another, the click goes to the only neighbour with that number.
    /// A control that has the number, or none, keeps the click.
    static func numbered(near hit: AXElement, at p: CGPoint, described: String) -> AXElement? {
        guard let n = number(in: described), let other = number(in: hit.name), other != n, !hit.isSecure else { return nil }
        // The grid around the point: the first element that holds a few cells each way.
        let around = CGRect(x: p.x - cell, y: p.y - cell / 2, width: 2 * cell, height: cell)
        var grid = hit.ref
        for _ in 0..<8 {
            guard let parent: AXUIElement = attribute(grid, kAXParentAttribute), let r = read(parent), !["AXWindow", "AXApplication"].contains(r.role)
            else { break }
            grid = parent
            if r.frame.contains(around) { break }
        }
        var stack = [grid], found: [AXElement] = [], seen = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 0.08
        while let node = stack.popLast() {
            seen += 1
            // A search cut short cannot prove that the number is the only one.
            guard seen < 500, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(node, timeout)
            guard let r = read(node), r.pid == hit.pid else { continue }
            if !r.frame.isEmpty, !r.frame.insetBy(dx: -reach, dy: -reach).contains(p) { continue }
            if r.actionable { found.append(r) }
            if let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) { stack.append(contentsOf: children) }
        }
        return pick(n, among: found, at: p)
    }

    /// The only small control within reach that is called by the number `n`: the button rather than the table cell around it.
    static func pick(_ n: Int, among controls: [AXElement], at p: CGPoint) -> AXElement? {
        let named = controls.filter {
            !$0.isSecure && !$0.isText && $0.frame.width > 1 && $0.frame.height > 1 && $0.frame.width <= cell && $0.frame.height <= cell
                && hypot($0.center.x - p.x, $0.center.y - p.y) <= reach && number(in: $0.name) == n
        }
        let inner = named.filter { outer in !named.contains { $0.frame != outer.frame && outer.frame.contains($0.frame) } }
        guard let first = inner.first, inner.allSatisfy({ $0.frame == first.frame }) else { return nil }
        let best = inner.first { $0.role == "AXButton" } ?? first
        return best.enabled ? best : nil
    }

    /// The day or page number in a name ("17", "17, Thursday", "Day 17 in the mini calendar"). Nil when it has none, several, only
    /// a time, a price or a year, or a number that stands for another place ("the day after 16").
    static func number(in text: String) -> Int? {
        let digits = #"(?<![\p{L}\d€$£])(?<!\d[:.,/-])(\d{1,2})(?:st|nd|rd|th|er|e|ème)?(?![\p{L}\d]|[:.,/-]\d|\s?[%€$£]|\s?[aApP]\.?[mM]\b)"#
        guard text.range(of: #"(?i)\b(after|before|next to|beside|below|above|under)\s+(the\s+)?(day\s+|number\s+)?\d"#, options: .regularExpression) == nil,
            let regex = try? NSRegularExpression(pattern: digits)
        else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let found = matches.compactMap { Range($0.range(at: 1), in: text).flatMap { Int(text[$0]) } }
        return Set(found).count == 1 ? found.first : nil
    }

    /// The share of Holo's words (other than "button", "the"…) that the name holds.
    public static func covers(description: String, name: String) -> Double {
        let said = Set(words(description).filter { !filler.contains($0) })
        guard !said.isEmpty else { return 0 }
        let named = Set(words(name))
        return Double(said.filter { named.contains($0) }.count) / Double(said.count)
    }

    /// The same control in the words of a person (ControlName). What may have an effect is known by its plain name alone.
    static func named(_ description: String, _ name: String, there: Bool) -> Bool {
        exactLabel(description, name)
            || !ActionGate.mayMatter(name) && !ActionGate.mayMatter(description) && ControlName.fits(description, name, there: there)
    }

    static func exactLabel(_ description: String, _ name: String) -> Bool {
        func clean(_ text: String) -> String {
            text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let said = clean(description), label = clean(name)
        guard label.count >= 2 else { return false }
        if said == label { return true }
        return ["button", "checkbox", "field", "tab", "link"].contains {
            said == "\($0) \(label)" || said == "\(label) \($0)"
        }
    }

    // MARK: acting without the pointer

    /// Presses a button, link, checkbox… through Accessibility. False when the app refuses.
    @discardableResult
    public static func press(_ e: AXElement) -> Bool {
        guard e.enabled, e.pressable else { return false }
        return AXUIElementPerformAction(e.ref, kAXPressAction as CFString) == .success
    }

    /// Puts the keyboard focus in a field (never a password field).
    @discardableResult
    public static func focus(_ e: AXElement) -> Bool {
        guard e.isText, !e.isSecure else { return false }
        return AXUIElementSetAttributeValue(e.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
    }

    /// Web views build their Accessibility tree on the first request, and it is empty for about a second: asked
    /// once when a task starts (off the critical path), so the tree is there by the first click.
    public static func warm(_ pid: pid_t) {
        expose(pid)
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, timeout)
            var stack: [(AXUIElement, Int)] = ((attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? []).map { ($0, 0) }
            var seen = 0
            while let (node, depth) = stack.popLast(), seen < 400 {
                seen += 1
                AXUIElementSetMessagingTimeout(node, timeout)
                guard depth < 8, let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) else { continue }
                stack.append(contentsOf: children.prefix(20).map { ($0, depth + 1) })
            }
        }
    }

    /// Chrome and Electron apps expose their pages to Accessibility only when asked; asked once per process.
    /// Electron has an attribute for it. Chrome refuses that one and starts when the application's role is read: the
    /// basic mode, unlike AXEnhancedUserInterface, which turns on full screen reader support (`chromePages`). An app with
    /// Chromium inside (Spotify) knows only that last one.
    struct Exposure {
        let at = ProcessInfo.processInfo.systemUptime
        var enhanced = false
        /// Each request and its AXError code, for the log: "manual=-25205 role=0".
        var codes = ""
        /// Until then an unreadable page may only be late.
        var ready: TimeInterval { at + (enhanced ? 3.5 : 1.5) }
    }
    nonisolated(unsafe) private static var exposed: [pid_t: Exposure] = [:]
    private static let exposedLock = NSLock()
    static func exposure(_ pid: pid_t) -> Exposure? { exposedLock.withLock { exposed[pid] } }

    public static func expose(_ pid: pid_t) {
        let first = exposedLock.withLock { () -> Bool in
            guard exposed[pid] == nil else { return false }
            exposed[pid] = Exposure()
            return true
        }
        guard first else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var codes = "manual=\(manual.rawValue)", enhanced = false
        let how = Preferences.chromePages
        let running = NSRunningApplication(processIdentifier: pid), browser = running?.localizedName.map(Browser.isBrowser) ?? false
        if how == "enhanced" && browser || how != "off" && !browser && WebShell.of(running) == .embedded {
            enhanced = true
            codes += " enhanced=\(AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue).rawValue)"
        } else if how != "off" {
            var role: CFTypeRef?
            codes += " role=\(AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role).rawValue)"
        }
        exposedLock.withLock {
            exposed[pid]?.codes = codes; exposed[pid]?.enhanced = enhanced
        }
    }
}

extension AXElement {
    func renamed(_ name: String) -> AXElement {
        AXElement(ref: ref, role: role, subrole: subrole, name: name, frame: frame, pid: pid, enabled: enabled, actions: actions)
    }
}
