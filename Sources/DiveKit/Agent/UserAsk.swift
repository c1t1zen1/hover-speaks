import CoreGraphics
import Foundation

/// The question that holds one action until the user answers it. No countdown and no default: the action waits as long as it takes, and
/// nobody to answer is a no.
@MainActor public final class UserAsk {
    public struct Question: Equatable, Sendable {
        /// "Send this email to Camille?"
        public let text: String
        /// "Click on “Send” in Mail".
        public let detail: String
        /// Where it will happen, in desktop points. Nil: nowhere the user can see, or it is not known.
        public let point: CGPoint?
        public let french: Bool
        /// What it would do; nil when nobody could tell.
        public let effect: ActionGate.Effect?
    }
    enum Answer: Equatable, Sendable {
        case yes, no
        /// The user said something else: a correction.
        case words
        /// Nothing shows the question.
        case nobody
    }

    public private(set) var question: Question?
    /// When it was shown: a yes that began before is for something else.
    private(set) var askedAt: TimeInterval = 0
    /// Shows the question, then takes it away (nil).
    public var onChange: ((Question?) -> Void)?
    /// Answers in place of the user. Only for the self-tests and the benches: the app never sets it.
    public var standIn: ((Question) -> Bool)?
    private var continuation: CheckedContinuation<Answer, Never>?

    func ask(_ question: Question) async -> Answer {
        settle(.no)
        if let standIn { return standIn(question) ? .yes : .no }
        guard onChange != nil, !Task.isCancelled else { return .nobody }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                guard !Task.isCancelled else { c.resume(returning: .no); return }
                continuation = c
                self.question = question
                askedAt = ProcessInfo.processInfo.systemUptime
                onChange?(question)
            }
        } onCancel: {
            Task { @MainActor in if self.question == question { self.settle(.no) } }
        }
    }

    /// The buttons, and the words that answer.
    public func answer(_ yes: Bool) { settle(yes ? .yes : .no) }
    /// The user's words change the task: the action they were asked about is off.
    func overtaken() { settle(.words) }

    private func settle(_ answer: Answer) {
        guard let waiting = continuation else { return }
        continuation = nil
        question = nil
        onChange?(nil)
        waiting.resume(returning: answer)
    }

    // MARK: words

    /// True for a plain yes, false for a plain no, nil for anything else ("yes, but to Paul" is a correction). "Send it" is a yes to a
    /// question about sending only. A purchase needs a yes as plain as an order's (OrderGate).
    static func reads(_ words: String, to effect: ActionGate.Effect? = nil, question: String = "") -> Bool? {
        let words = withoutName(words)
        let said = ActionGate.fold(words).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let line = said.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        if no.contains(line) { return false }
        guard !PlainYes.marked(words).contains("?") else { return nil }
        if !PlainYes.languages(words).isEmpty { return PlainYes.answers(words, to: question) ? true : nil }
        if effect == .buy { return OrderGate.approves(words) ? true : nil }
        return yes.contains(line) || effect.flatMap { verbs[$0] }?.contains(line) == true || OrderGate.approves(words) ? true : nil
    }

    private static let yes: Set<String> = [
        "yes", "yes please", "yes do it", "do it", "confirm", "confirmed", "oui", "oui vas y", "je confirme",
        "claro", "adelante", "pode", "certo", "va bene", "genau", "mach das", "doe maar", "jo", "응",  // the others: PlainYes
    ].reduce(into: []) { $0.insert(ActionGate.fold($1)) }
    /// "Delete it" agrees to deleting only.
    private static let verbs: [ActionGate.Effect: Set<String>] = [
        .send: [
            "send it", "yes send it", "send", "yes send", "envoie", "oui envoie", "envoie le", "oui envoie le", "envoyez", "oui envoyez",
        ],
        .delete: [
            "delete it", "yes delete it", "delete them", "yes delete them", "yes delete", "supprime", "oui supprime", "supprime le", "oui supprime le",
            "supprime les", "oui supprime les",
        ],
        .publish: ["post it", "yes post it", "publish it", "yes publish it", "publie", "oui publie", "publie le", "oui publie le"],
    ]
    private static let no: Set<String> = [
        "no", "nope", "no thanks", "no thank you", "don t", "do not", "don t do it", "don t send it", "cancel", "cancel it", "cancel that", "no cancel",
        "not now",
        "no no", "nah", "no stop", "no cancel it", "don t buy it", "no don t buy it", "don t delete it", "no don t delete it", "no don t send it",
        "non non", "non arrete", "non pas ca",
        "never mind", "nevermind", "wait no", "no don t", "non", "non merci", "surtout pas", "annule", "annuler", "non annule", "pas maintenant",
        "laisse tomber", "ne fais pas ca", "annule ca", "annule cela",
        "n envoie pas", "ne l envoie pas", "no gracias", "cancela", "cancelar", "nao", "nao obrigado", "no grazie", "annulla", "nein", "nein danke",
        "abbrechen", "nee", "nee bedankt",
        "annuleer", "nie", "nie dziekuje", "anuluj", "nej", "nej tack", "avbryt", "nei", "nei takk", "nej tak", "annuller", "いいえ", "いや", "だめ", "やめて", "キャンセル",
        "아니요", "아니", "취소",
        "لا", "الغاء", "नही", "नहीं", "मत करो",
    ].reduce(into: []) { $0.insert(ActionGate.fold($1)) }

    private static let name = #"\b(?:hover|holo|holoprime)\b[,.!:]?\s*"#

    /// "Hover, yes": said to Hover, whoever else is in the room.
    static func names(_ words: String) -> Bool { words.range(of: name, options: [.regularExpression, .caseInsensitive]) != nil }

    static func withoutName(_ words: String) -> String {
        words.replacingOccurrences(of: name, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// The name at the start of an answer, as speech recognition may write it instead.
    private static let misheard =
        #"^\W*(?:(?:ok|okay|hey)\W+)?(?:(?:hoover|hovers|over)\b|ホーバー|ホバー|호버|होवर|हॉवर|हूवर|هوفر)[,.!:、。،]?\s*"#

    /// The words of an answer that names Hover, without the name. Nil: it does not.
    static func called(_ words: String) -> String? {
        // "Hey Hover, sí": the greeting is no part of the answer. "Okay, Hover" is one.
        if names(words) {
            return withoutName(words).replacingOccurrences(of: #"^\W*(?:hey|ok|okay)\W+(?=\w)"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        // It gives the words without their marks, and "yes?" is no yes.
        if let rest = Agent.addressed(words) { return PlainYes.marked(words).contains("?") ? rest + "?" : rest }
        guard let name = words.range(of: misheard, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(words[name.upperBound...])
    }

    /// How long after the shortcut that opens the microphone the words are the answer it was pressed for (s).
    static let answerWindow: TimeInterval = 10

    /// Whether a yes that the microphone heard is surely the user's own. An open microphone hears the whole room: a video, a call, somebody
    /// else. So the yes names Hover, or the user holds the shortcut (`held`), or pressed it to answer (`openedAt`, after the question).
    static func isOwn(_ words: String, held: Bool, openedAt: TimeInterval?, saidAt: TimeInterval, askedAt: TimeInterval) -> Bool {
        held || called(words) != nil || openedAt.map { $0 >= askedAt && saidAt - $0 < answerWindow } ?? false
    }

    /// What words that are no plain yes or no answer to `question`, as Holo reads them. Nil: something else, not sure, or no model answers.
    static func understood(_ words: String, question: String, client: HoloClient, pool: ModelPool) async -> Bool? {
        let prompt =
            "An assistant that operates the user's Mac shows this question and waits: “\(question)”"
            + "\nThe user's words, as speech recognition wrote them: “\(words)”"
            + "\nWhat do they answer?"
            + "\nA: yes, do exactly that."
            + "\nB: no, do not do it."
            + "\nC: anything else: a change (“yes, but to Paul”), a condition, a question, a doubt, another request, or words that do not answer."
        guard let choice = try? await Decide.choose(prompt, among: ["A", "B", "C"], client: client, pool: pool) else { return nil }
        let p = choice.p
        // A bare letter cannot show how sure the model is: it can hold an action back, never let one go.
        if p["A", default: 0] >= 0.9 { return choice.measured ? true : nil }
        return p["B", default: 0] >= 0.5 ? false : nil
    }
}
