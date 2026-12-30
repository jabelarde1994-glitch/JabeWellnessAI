//+-------------------------------------+//
// Jabe Wellness AI
// Creator: Jabe
// AI Emotional Wellness Chatbot
// ENHANCED VERSION v3 — Premium Features
//+-------------------------------------+//

import SwiftUI
import Foundation
import Combine
import UserNotifications
import Charts
import Speech
import AVFoundation
import StoreKit
import Security
import AuthenticationServices

//*======================================================================*//
// MARK: - Secrets
//*======================================================================*//

enum Secrets {

    // The app holds no Groq key: the Worker does. Do not add one back here.

    // Simulator-only: the simulator cannot attest, so DEBUG simulator builds present this to the
    // Worker instead. Compiled out of every device build so it cannot ship in the binary.
    #if DEBUG && targetEnvironment(simulator)
    static let devBypassSecret = SecretsStore.devBypassSecret
    #endif
}

//*======================================================================*//
// MARK: - MoodType
//*======================================================================*//

enum MoodType: String, Codable {

    case happy   = "Happy"
    case sad     = "Sad"
    case anxious = "Anxious"
    case angry   = "Angry"
    case neutral = "Neutral"

    // The order the journal's mood picker uses; the chat's tag correction menu offers the same five.
    static let choices: [MoodType] = [.happy, .neutral, .sad, .anxious, .angry]

    var emoji: String {
        switch self {
        case .happy:   return "😊"
        case .sad:     return "😢"
        case .anxious: return "😰"
        case .angry:   return "😤"
        case .neutral: return "😐"
        }
    }

    var color: Color {
        switch self {
        case .happy:   return Color(red: 1.00, green: 0.75, blue: 0.00)
        case .sad:     return Color(red: 0.35, green: 0.55, blue: 0.95)
        case .anxious: return Color(red: 0.95, green: 0.55, blue: 0.15)
        case .angry:   return Color(red: 0.90, green: 0.25, blue: 0.25)
        case .neutral: return Color(red: 0.40, green: 0.65, blue: 0.85)
        }
    }

    // 1–5 scale used by the mood chart
    var score: Int {
        switch self {
        case .happy:   return 5
        case .neutral: return 3
        case .anxious: return 2
        case .sad:     return 2
        case .angry:   return 1
        }
    }

    var bubbleGradient: LinearGradient {
        switch self {
        case .happy:
            return LinearGradient(
                colors: [Color(red: 1.00, green: 0.82, blue: 0.25), Color(red: 0.95, green: 0.55, blue: 0.10)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .sad:
            return LinearGradient(
                colors: [Color(red: 0.45, green: 0.62, blue: 1.00), Color(red: 0.25, green: 0.38, blue: 0.88)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .anxious:
            return LinearGradient(
                colors: [Color(red: 1.00, green: 0.68, blue: 0.28), Color(red: 0.90, green: 0.42, blue: 0.10)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .angry:
            return LinearGradient(
                colors: [Color(red: 1.00, green: 0.38, blue: 0.32), Color(red: 0.80, green: 0.12, blue: 0.12)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .neutral:
            return LinearGradient(
                colors: [Color(red: 0.52, green: 0.42, blue: 0.95), Color(red: 0.32, green: 0.22, blue: 0.85)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }
}

//*======================================================================*//
// MARK: - ChatMessage
//*======================================================================*//

struct ChatMessage: Identifiable, Codable {

    let id:        UUID
    let content:   String
    let isUser:    Bool
    // `var` since 1.0.6 so the user can correct a tag in the open chat. Saved exactly as before
    // (same key "mood", same values), so saved chats and older versions read it unchanged.
    var mood:      MoodType?
    let timestamp: Date

    init(content: String, isUser: Bool, mood: MoodType?, timestamp: Date) {
        self.id        = UUID()
        self.content   = content
        self.isUser    = isUser
        self.mood      = mood
        self.timestamp = timestamp
    }
}

//*======================================================================*//
// MARK: - Sentiment Analyzer
//*======================================================================*//

final class SentimentAnalyzer {

    private let positiveWords: Set<String> = [
        "happy", "great", "good", "amazing", "wonderful", "fantastic",
        "excited", "joyful", "love", "grateful", "thankful", "blessed",
        "hopeful", "optimistic", "peaceful", "content", "proud", "cheerful",
        "delighted", "glad", "relieved", "calm", "motivated", "energized",
        "inspired", "confident", "strong", "better", "fine", "okay"
    ]

    private let negativeWords: Set<String> = [
        "sad", "depressed", "angry", "tired", "hopeless", "worthless",
        "lonely", "afraid", "stressed", "overwhelmed", "hurt", "pain",
        "lost", "empty", "broken", "anxious", "worried", "scared",
        "frustrated", "upset", "miserable", "exhausted", "numb", "stuck",
        "trapped", "useless", "failure", "helpless", "drained", "awful"
    ]

    func analyze(text: String) -> Double {

        let words = text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }

        var score = 0.0

        for word in words {
            if positiveWords.contains(word) { score += 1.0 }
            if negativeWords.contains(word) { score -= 1.0 }
        }

        let normalized = score / max(1.0, Double(words.count) * 0.3)

        return max(-1.0, min(1.0, normalized))
    }
}

//*======================================================================*//
// MARK: - Emotion Detector
//*======================================================================*//

final class EmotionDetector {

    private static let emotionMap: [(MoodType, [String])] = [

        (.happy, [
            "happy", "excited", "great", "amazing", "joy", "joyful", "love",
            "wonderful", "fantastic", "glad", "thrilled", "elated", "cheerful",
            "delighted", "blessed", "grateful", "hopeful", "proud"
        ]),

        (.sad, [
            "sad", "cry", "crying", "cried", "cries", "lonely", "depressed", "hopeless", "empty",
            "broken", "miss", "grief", "sorrow", "tears", "miserable",
            "heartbroken", "lost", "tired", "exhausted", "drained", "numb"
        ]),

        (.anxious, [
            "anxious", "worried", "nervous", "scared", "afraid",
            "stressed", "panic", "overwhelmed", "dread", "uneasy", "tense",
            "restless", "fear", "overthinking", "overthink", "panicking", "panicked",
            "racing thoughts", "thoughts are racing", "mind is racing"
        ]),

        (.angry, [
            "angry", "mad", "furious", "frustrated", "rage", "annoyed",
            "irritated", "hate", "livid", "outraged", "bitter", "upset",
            "resentful", "fed up"
        ])
    ]

    // A keyword matches a whole word or the word plus a regular ending, so "hated" and "sadness" count
    // but "made" (mad), "mission" (miss) and "crystal" (cry) don't. Irregular forms are listed above.
    // Built once: every counted word form per mood, and multi-word phrases as word sequences.
    private static let endings = ["", "s", "es", "d", "ed", "ing", "ly", "ness", "ful"]
    private static let matchers: [(mood: MoodType, forms: Set<String>, phrases: [[String]])] =
        emotionMap.map { mood, keywords in
            let forms = keywords.filter { !$0.contains(" ") }.flatMap { k in endings.map { k + $0 } }
            let phrases = keywords.filter { $0.contains(" ") }.map { $0.split(separator: " ").map(String.init) }
            return (mood, Set(forms), phrases)
        }

    func detectEmotion(from text: String) -> MoodType {

        let negations: Set<String> = ["not", "no", "never", "don't", "dont", "without", "isn't", "isnt", "am not"]
        // Curly apostrophes (the iPhone default) are straightened so "don’t" still negates, and emoji or
        // other symbols split words so "happy😊" still reads as "happy".
        let words = text.lowercased()
            .replacingOccurrences(of: "[\u{2018}\u{2019}\u{02BC}]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}'-]+", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'-")) }
            .filter { !$0.isEmpty }

        func negated(at i: Int) -> Bool {
            words[max(0, i - 2) ..< i].contains(where: negations.contains)
        }

        // Ties go to the mood listed first (happy, sad, anxious, angry), never to a random one.
        var best: (mood: MoodType, score: Int) = (.neutral, 0)

        for matcher in Self.matchers {
            var score = 0
            for (i, word) in words.enumerated() where matcher.forms.contains(word) && !negated(at: i) {
                score += 1
            }
            for phrase in matcher.phrases where words.count >= phrase.count {
                for i in 0 ... (words.count - phrase.count)
                    where Array(words[i ..< i + phrase.count]) == phrase && !negated(at: i) {
                    score += 1
                }
            }
            if score > best.score { best = (matcher.mood, score) }
        }

        return best.mood
    }
}

//*======================================================================*//
// MARK: - Safety Checker
//*======================================================================*//

final class SafetyChecker {

    // Kept specific on purpose: a match replaces the AI reply with the crisis response, so a phrase
    // that also covers everyday venting ("this is killing me") would cut those conversations off.
    private static let riskyKeywords = [
        "suicide", "suicidal", "kill myself", "self harm", "self-harm",
        "end my life", "want to die", "don't want to live",
        "hurt myself", "take my life", "no reason to live",
        "can't go on", "ending it", "end it all",
        "unalive", "cutting myself", "took an overdose", "take an overdose",
        "don't see the point anymore", "better off without me", "better off dead",
        "wish i was dead", "wish i were dead", "wish i wasn't here", "rather be dead",
        "don't want to be here anymore", "nothing to live for", "not worth living",
        "isn't worth living", "sleep and never wake up", "never wake up again",
        "self-harming", "self harming", "self-harmed", "self harmed", "killing myself",
        "hurting myself", "harming myself", "ending my life", "taking my life",
        "wanted to die", "wanting to die"
    ].map(normalized)

    func containsRisk(_ text: String) -> Bool {
        let text = Self.normalized(text)
        return Self.riskyKeywords.contains { text.contains($0) }
    }

    // Lowercases, drops apostrophes of any style (the iPhone keyboard types a curly ’ by default,
    // and many people type none), turns other punctuation and whitespace runs into single spaces,
    // and pads both ends, so phrases match whole words only ("ending it" no longer hits "spending it").
    private static func normalized(_ text: String) -> String {
        let words = text.lowercased()
            .replacingOccurrences(of: "['\u{2018}\u{2019}\u{02BC}]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}-]+", with: " ", options: .regularExpression)
            .split(separator: " ")
        return " " + words.joined(separator: " ") + " "
    }

    // 988 reaches only the US and Canada; every other listed country has its own line. Numbers checked
    // 2026-10-11 against Find A Helpline and, for the Philippines, DOH's December 2025 / January 2026
    // announcements. Any other region gets the local-emergency + directory fallback. The region is read
    // on the device from Settings → Language & Region; nothing is sent anywhere.
    private struct CrisisLines {
        let message: String   // the block shown in the chat crisis response
        let short: String     // the clause shown on the onboarding disclaimer page
    }

    private static let unitedStates = CrisisLines(
        message: "📞 988 Suicide & Crisis Lifeline\nCall or text 988 — available 24/7, free & confidential\n\n💬 Crisis Text Line\nText HOME to 741741",
        short: "call or text 988 (Suicide & Crisis Lifeline) anytime")

    // US territories (PR, GU, VI, AS, MP) are served by 988 too.
    private static let linesByRegion: [String: CrisisLines] = [
        "US": unitedStates, "PR": unitedStates, "GU": unitedStates, "VI": unitedStates,
        "AS": unitedStates, "MP": unitedStates,
        "CA": CrisisLines(
            message: "📞 9-8-8 Suicide Crisis Helpline\nCall or text 988 — available 24/7",
            short: "call or text 988 (Suicide Crisis Helpline) anytime"),
        "PH": CrisisLines(
            message: "📞 NCMH Crisis Hotline\nCall 1553, or 0917-899-8727 / 0919-057-1553 — available 24/7",
            short: "call the NCMH Crisis Hotline at 1553 or 0917-899-8727, 24/7"),
        "GB": CrisisLines(
            message: "📞 Samaritans\nCall 116 123 — available 24/7, free",
            short: "call Samaritans on 116 123, free, 24/7"),
        "IE": CrisisLines(
            message: "📞 Samaritans\nCall 116 123 — available 24/7, free\n\n💬 Text About It\nText 50808 — available 24/7, free",
            short: "call Samaritans on 116 123 or text 50808, 24/7"),
        "AU": CrisisLines(
            message: "📞 Lifeline\nCall 13 11 14 — available 24/7, or text 0477 13 11 14",
            short: "call Lifeline on 13 11 14, 24/7"),
        "NZ": CrisisLines(
            message: "📞 Need to talk?\nCall or text 1737 — free, any time",
            short: "call or text 1737, free, any time"),
        "IN": CrisisLines(
            message: "📞 Tele-MANAS\nCall 14416 — available 24/7, free",
            short: "call Tele-MANAS on 14416, free, 24/7"),
        "SG": CrisisLines(
            message: "📞 Samaritans of Singapore\nCall 1767 — available 24/7",
            short: "call Samaritans of Singapore on 1767, 24/7"),
        "MY": CrisisLines(
            message: "📞 Talian HEAL\nCall 15555\n\n📞 Befrienders Kuala Lumpur\nCall 03-7627 2929",
            short: "call Talian HEAL on 15555 or Befrienders on 03-7627 2929"),
        "ZA": CrisisLines(
            message: "📞 SADAG Suicide Crisis Line\nCall 0800 567 567 — free\n\n📞 Lifeline South Africa\nCall 0861 322 322 — available 24/7",
            short: "call the SADAG Suicide Crisis Line on 0800 567 567"),
    ]

    private static let fallback = CrisisLines(
        message: "📞 Call your local emergency number, or find a free crisis line for your country at findahelpline.com",
        short: "call your local emergency number, or find a free crisis line at findahelpline.com")

    // The Region setting can be wrong (travel, expats), so a listed country's message also says what to do elsewhere.
    private static let elsewhere = "If you're somewhere else, call your local emergency number."

    static var currentRegion: String? { Locale.current.region?.identifier }

    static func crisisLine(forRegion region: String?) -> String {
        "If you're in crisis, \((listedLines(forRegion: region) ?? fallback).short)."
    }

    private static func listedLines(forRegion region: String?) -> CrisisLines? {
        region.flatMap { linesByRegion[$0.uppercased()] }
    }

    var crisisResponse: String { crisisResponse(forRegion: Self.currentRegion) }

    func crisisResponse(forRegion region: String?) -> String {
        let listed = Self.listedLines(forRegion: region)
        let resources = (listed ?? Self.fallback).message
        let elsewhere = listed == nil ? "" : "\n\n" + Self.elsewhere
        return """
        You are not alone, and what you're feeling matters deeply. 💙

        Please reach out for support right now:

        \(resources)\(elsewhere)

        You deserve care and support. I'm here with you.
        """
    }
}

//*======================================================================*//
// MARK: - Persistent Data Models
//*======================================================================*//

struct ChatSession: Identifiable, Codable {

    let id:           UUID
    let date:         Date
    let messages:     [ChatMessage]
    let dominantMood: MoodType

    init(messages: [ChatMessage], date: Date = Date()) {
        self.id           = UUID()
        self.date         = date
        self.messages     = messages
        self.dominantMood = Self.computeDominantMood(messages)
    }

    // The feeling that occurs most often among the session's tagged messages — not just
    // whichever mood the first tagged message happened to have. Ties go to whichever
    // feeling occurred first, so behavior stays stable for short conversations.
    // Neutral counts only when no message has a feeling (since 1.0.6, Joel's decision 2026-12-27): each
    // message now carries its own tag, so questions, follow-ups and crisis messages are Neutral, and
    // counting them turned chats with a clear feeling into "Neutral Conversation". Worked out only when a
    // chat is saved; saved chats keep the mood they were stored with.
    private static func computeDominantMood(_ messages: [ChatMessage]) -> MoodType {
        let moods = messages.compactMap { $0.mood }.filter { $0 != .neutral }
        guard !moods.isEmpty else { return .neutral }

        var counts: [MoodType: Int] = [:]
        for mood in moods { counts[mood, default: 0] += 1 }

        let maxCount = counts.values.max() ?? 0
        return moods.first { counts[$0] == maxCount } ?? .neutral
    }
}

struct JournalEntry: Identifiable, Codable {

    let id:         UUID
    let date:       Date
    let mood:       MoodType
    let reflection: String

    init(mood: MoodType, reflection: String, date: Date = Date()) {
        self.id         = UUID()
        self.date       = date
        self.mood       = mood
        self.reflection = reflection
    }
}

// The chat that is open on the Chat tab, kept until "+" moves it into History. Before 1.0.6 it lived
// only in memory, so closing the app before "+" lost the conversation. It has its own key so the saved
// History ("mm_sessions") and journal keep exactly the shape they had. The header mood is saved as
// shown, not worked out again from the tags, so a restored chat looks the way it did when it closed.
struct ChatDraft: Codable {
    let messages:   [ChatMessage]
    let headerMood: MoodType
}

struct ChatDraftStore {

    static let key = "mm_openChat"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    // Unreadable data (damaged, or written by a later version) gives an empty chat, as before 1.0.6.
    func load() -> ChatDraft? {
        guard let data = defaults.data(forKey: Self.key),
              let draft = try? JSONDecoder().decode(ChatDraft.self, from: data),
              !draft.messages.isEmpty else { return nil }
        return draft
    }

    func save(_ draft: ChatDraft) {
        guard !draft.messages.isEmpty else { clear(); return }
        if let data = try? JSONEncoder().encode(draft) {
            defaults.set(data, forKey: Self.key)
        }
    }

    func clear() { defaults.removeObject(forKey: Self.key) }
}

//*======================================================================*//
// MARK: - Storage Manager
//*======================================================================*//

final class StorageManager: ObservableObject {

    static let shared = StorageManager()

    @Published var sessions:       [ChatSession]  = []
    @Published var journalEntries: [JournalEntry] = []

    private let sessionsKey = "mm_sessions"
    private let journalKey  = "mm_journal"

    init() { loadAll() }

    func saveSession(_ session: ChatSession) {
        sessions = Self.inserting(session, into: sessions)
        persist(sessions, key: sessionsKey)
    }

    // Saved chats are kept newest first: History (within a day), the chart's latest 20 and the Weekly
    // Insight's latest 7 all rely on it. Since 1.0.6 a chat is dated by its newest message, so one
    // restored and saved days later goes in its date's place rather than on top. Others are not moved.
    static func inserting(_ session: ChatSession, into sessions: [ChatSession]) -> [ChatSession] {
        var result = sessions
        let index  = result.firstIndex { $0.date <= session.date } ?? result.endIndex
        result.insert(session, at: index)
        return result
    }

    func deleteSession(_ session: ChatSession) {
        sessions.removeAll { $0.id == session.id }
        persist(sessions, key: sessionsKey)
    }

    func clearAllSessions() {
        sessions = []
        persist(sessions, key: sessionsKey)
    }

    func saveJournalEntry(_ entry: JournalEntry) {
        journalEntries.insert(entry, at: 0)
        persist(journalEntries, key: journalKey)
    }

    func deleteJournalEntry(_ entry: JournalEntry) {
        journalEntries.removeAll { $0.id == entry.id }
        persist(journalEntries, key: journalKey)
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func loadAll() {
        sessions       = load([ChatSession].self,  key: sessionsKey) ?? []
        journalEntries = load([JournalEntry].self, key: journalKey)  ?? []
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

//*======================================================================*//
// MARK: - Streak Manager
//*======================================================================*//

final class StreakManager: ObservableObject {

    static let shared = StreakManager()

    @Published private(set) var currentStreak: Int = 0
    @Published private(set) var longestStreak: Int = 0

    private let fmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    init() {
        currentStreak = UserDefaults.standard.integer(forKey: "mm_currentStreak")
        longestStreak = UserDefaults.standard.integer(forKey: "mm_longestStreak")
    }

    func recordCheckIn() {
        let today     = fmt.string(from: Date())
        let stored    = UserDefaults.standard.string(forKey: "mm_lastCheckIn") ?? ""
        guard today != stored else { return }
        let yesterday = fmt.string(
            from: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        )
        currentStreak = (stored == yesterday) ? currentStreak + 1 : 1
        longestStreak = max(longestStreak, currentStreak)
        UserDefaults.standard.set(currentStreak, forKey: "mm_currentStreak")
        UserDefaults.standard.set(longestStreak, forKey: "mm_longestStreak")
        UserDefaults.standard.set(today,         forKey: "mm_lastCheckIn")
    }

    var isCheckedInToday: Bool {
        fmt.string(from: Date()) == (UserDefaults.standard.string(forKey: "mm_lastCheckIn") ?? "")
    }
}

//*======================================================================*//
// MARK: - Review Prompt
//*======================================================================*//

/// When it is reasonable to ask for an App Store rating. Pure, so every rule is unit-tested.
/// Apple decides whether anything is shown (and caps it at 3 a year); this only picks the moment.
enum ReviewPromptGate {

    static let minStreak        = 3
    static let minInstallDays   = 3
    static let minDaysBetween   = 120

    static func shouldAsk(longestStreak: Int, installDate: Date?, lastAsked: Date?,
                          lastAskedVersion: String?, currentVersion: String, now: Date) -> Bool {
        guard longestStreak >= minStreak, let installDate else { return false }
        guard lastAskedVersion != currentVersion else { return false }
        let cal = Calendar.current
        guard let installAge = cal.dateComponents([.day], from: installDate, to: now).day,
              installAge >= minInstallDays else { return false }
        if let lastAsked {
            guard let sinceAsk = cal.dateComponents([.day], from: lastAsked, to: now).day,
                  sinceAsk >= minDaysBetween else { return false }
        }
        return true
    }
}

/// The short wait before the rating request. The caller keeps the returned task and cancels it when the screen is
/// left or a new session starts, so the dialog can never appear over something else.
@MainActor
enum ReviewPromptDelay {
    static func start(afterNanoseconds delay: UInt64,
                      stillWanted: @escaping @MainActor () -> Bool,
                      ask: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            guard (try? await Task.sleep(nanoseconds: delay)) != nil, !Task.isCancelled else { return }
            guard stillWanted() else { return }
            ask()
        }
    }
}

enum ReviewPrompt {

    private static let lastAskedKey   = "mm_reviewLastAsked"
    private static let lastVersionKey = "mm_reviewLastVersion"

    /// Records the ask and then calls `ask`, only when the gate allows it. Recording comes first so a
    /// crash or an early dismissal can never cause a second ask for the same version.
    static func askIfEligible(
        defaults: UserDefaults = .standard,
        installDate: Date? = TrialAnchorStore.load(),
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        now: Date = Date(),
        ask: () -> Void
    ) {
        let lastAsked = defaults.object(forKey: lastAskedKey) as? Date
        guard ReviewPromptGate.shouldAsk(
            longestStreak: defaults.integer(forKey: "mm_longestStreak"),
            installDate: installDate,
            lastAsked: lastAsked,
            lastAskedVersion: defaults.string(forKey: lastVersionKey),
            currentVersion: version,
            now: now
        ) else { return }

        defaults.set(now,     forKey: lastAskedKey)
        defaults.set(version, forKey: lastVersionKey)
        ask()
    }
}

//*======================================================================*//
// MARK: - Trial Anchor Store
//*======================================================================*//

// The date the free trial started, kept in the Keychain rather than UserDefaults.
// Keychain items survive deleting the app; UserDefaults does not, so a UserDefaults
// anchor handed out a fresh 7-day trial on every reinstall.
enum TrialAnchorStore {

    private static let service = "com.jabe.wellnessai"
    private static let account = "trialAnchor"

    private static var baseQuery: [String: Any] {
        [
            kSecClass       as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func load() -> Date? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data   = item as? Data,
              let string = String(data: data, encoding: .utf8)
        else { return nil }

        return ISO8601DateFormatter().date(from: string)
    }

    static func save(_ date: Date) {
        guard let data = ISO8601DateFormatter().string(from: date).data(using: .utf8) else { return }

        SecItemDelete(baseQuery as CFDictionary)

        var attributes = baseQuery
        attributes[kSecValueData     as String] = data
        // Needs to be readable on a background launch, but never syncs to iCloud
        // or migrates to a new device — the trial is per-install, not per-account.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

//*======================================================================*//
// MARK: - Premium Manager (StoreKit 2)
//*======================================================================*//

// Where an entitlement came from, not merely whether one exists. isPremium is lossy —
// true for a trial and true for a purchase alike — so a purchase made DURING a trial
// moves nothing observable and the paywall has nothing to react to.
enum EntitlementState: Equatable {
    case locked
    case trial(daysRemaining: Int)
    case purchased
}

@MainActor
final class PremiumManager: ObservableObject {

    static let shared = PremiumManager()

    // Whether the user is entitled AT ALL. Correct as a gate, but useless as a change
    // trigger: it is already true during the trial and stays true after a purchase, so
    // .onChange never fires on it. Views that need to react to a purchase must watch
    // entitlementState instead.
    @Published private(set) var isPremium: Bool    = false
    @Published private(set) var entitlementState: EntitlementState = .locked
    @Published private(set) var product:   Product?
    @Published var showPaywall: Bool = false
    @Published var purchaseError: String?

    // Replace with your App Store Connect product ID before submitting
    private let productID = "com.jabe.premium"
    private let trialDays = 7

    // Offline cache of the last entitlement check, never the grant itself.
    // Transaction.currentEntitlements is the source of truth: refreshEntitlements()
    // overwrites this on launch, on foreground, and after any purchase or restore,
    // so hand-editing the key in the app container buys at most one session.
    private var isPurchased: Bool {
        get { UserDefaults.standard.bool(forKey: "mm_isPurchased") }
        set { UserDefaults.standard.set(newValue, forKey: "mm_isPurchased"); refreshStatus() }
    }

    private var trialStartDate: Date? {
        if let anchored = TrialAnchorStore.load() { return anchored }

        // Adopt the old UserDefaults anchor if one is there, so an install that
        // started its trial before this moved to the Keychain keeps the days it used.
        if let legacy = UserDefaults.standard.string(forKey: "mm_firstLaunch"),
           let date   = ISO8601DateFormatter().date(from: legacy) {
            TrialAnchorStore.save(date)
            return date
        }

        return nil
    }

    init() {
        if trialStartDate == nil {
            let now = Date()
            TrialAnchorStore.save(now)
            UserDefaults.standard.set(ISO8601DateFormatter().string(from: now), forKey: "mm_firstLaunch")
        }

        refreshStatus()
        Task { await loadProduct() }
        Task { await refreshEntitlements() }

        // A purchase made on another device, or a refund, arrives here rather than
        // through the paywall — pick it up and re-derive status either way.
        Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refreshEntitlements()
            }
        }

        Task { [weak self] in
            // notifications(named:) hands back an AsyncSequence synchronously — it is not
            // itself async, so awaiting it did nothing but raise a warning. The suspension
            // that matters is the `for await` below.
            let foreground = NotificationCenter.default.notifications(
                named: UIApplication.willEnterForegroundNotification
            )
            for await _ in foreground { await self?.refreshEntitlements() }
        }
    }

    private func refreshStatus() {
        #if DEBUG
        // UI-test hook. The locked branch is otherwise unreachable from a clean install:
        // a fresh install starts a 7-day trial, so the app is entitled and nothing is
        // gated. Compiled out of Release, so it cannot reach an archive or the store.
        if ProcessInfo.processInfo.arguments.contains("-jabeForceLocked") {
            isPremium = false
            entitlementState = .locked
            return
        }
        #endif
        isPremium = isPurchased || isInTrial
        entitlementState = Self.entitlementState(isPurchased: isPurchased,
                                                 isInTrial: isInTrial,
                                                 trialDaysRemaining: trialDaysRemaining)
    }

    // Authoritative entitlement check. Sets isPurchased false as readily as true, so a
    // refunded or revoked purchase actually downgrades instead of staying unlocked forever.
    func refreshEntitlements() async {
        var entitled = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == productID,
               transaction.revocationDate == nil {
                entitled = true
            }
        }
        isPurchased = entitled
    }

    var isInTrial: Bool {
        guard !isPurchased else { return false }
        guard let start = trialStartDate else { return true }
        return Self.isInTrial(start: start, now: Date(), trialDays: trialDays)
    }

    var trialDaysRemaining: Int {
        guard !isPurchased else { return 0 }
        guard let start = trialStartDate else { return trialDays }
        return Self.trialDaysRemaining(start: start, now: Date(), trialDays: trialDays)
    }

    // Pure, so the trial window can be tested without StoreKit, the Keychain, or the device
    // clock. nonisolated because the rest of the class is @MainActor and this needs neither.
    nonisolated static func trialDaysRemaining(start: Date, now: Date, trialDays: Int) -> Int {
        let elapsed = Calendar.current.dateComponents([.day], from: start, to: now).day ?? 0
        return max(0, trialDays - max(0, elapsed))
    }

    nonisolated static func isInTrial(start: Date, now: Date, trialDays: Int) -> Bool {
        trialDaysRemaining(start: start, now: now, trialDays: trialDays) > 0
    }

    // The single question every gated feature asks. Reads entitlementState rather than
    // isPremium so there is one tested source of truth: a trial unlocks, a purchase
    // unlocks, an expired trial does not.
    nonisolated static func isFeatureUnlocked(_ state: EntitlementState) -> Bool {
        switch state {
        case .locked:               return false
        case .trial, .purchased:    return true
        }
    }

    nonisolated static func entitlementState(isPurchased: Bool,
                                             isInTrial: Bool,
                                             trialDaysRemaining: Int) -> EntitlementState {
        if isPurchased { return .purchased }
        if isInTrial   { return .trial(daysRemaining: trialDaysRemaining) }
        return .locked
    }

    func purchase() async {
        if product == nil {
            purchaseError = nil
            await loadProduct()
        }
        guard let product else {
            if purchaseError == nil {
                purchaseError = "Store isn't ready yet — please try again in a moment."
            }
            return
        }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    isPurchased = true
                    await transaction.finish()
                case .unverified:
                    purchaseError = "Your purchase couldn't be verified. Please try again."
                }
            case .userCancelled:
                break
            case .pending:
                purchaseError = "Your purchase is pending approval."
            @unknown default:
                break
            }
        } catch {
            purchaseError = error.localizedDescription
        }
    }

    func restorePurchases() async {
        do {
            try await AppStore.sync()
        } catch {
            purchaseError = error.localizedDescription
        }
        await refreshEntitlements()
    }

    private func loadProduct() async {
        do {
            let products = try await Product.products(for: [productID])
            product = products.first
            if product == nil {
                purchaseError = "Product '\(productID)' wasn't found. Check that a StoreKit Configuration file is selected in Xcode's scheme (Edit Scheme → Run → Options), or that this product exists in App Store Connect."
            }
        } catch {
            purchaseError = "Couldn't load the product from the store: \(error.localizedDescription)"
        }
    }
}

//*======================================================================*//
// MARK: - Voice Input Manager
//*======================================================================*//

final class VoiceInputManager: ObservableObject {

    @Published var isRecording:      Bool   = false
    @Published var transcript:       String = ""
    @Published var permissionDenied: Bool   = false

    private let recognizer  = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request:    SFSpeechAudioBufferRecognitionRequest?
    private var task:       SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    // Prevents late-arriving recognition callbacks from overwriting text after stop
    private var stopped = false

    func startRecording() {
        stopped = false
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized else { self?.permissionDenied = true; return }
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        if granted { self?.beginSession() } else { self?.permissionDenied = true }
                    }
                }
            }
        }
    }

    private func beginSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("Audio session setup failed:", error)
            DispatchQueue.main.async { self.permissionDenied = true }
            return
        }
        #endif

        request = SFSpeechAudioBufferRecognitionRequest()
        guard let request, let recognizer, recognizer.isAvailable else { return }
        request.shouldReportPartialResults = true

        // Keep voice audio on the device. Left unset this defaults to false, which lets
        // iOS transcribe via Apple's servers — the privacy policy says transcription is
        // on-device, so ask for it explicitly wherever the device can do it.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let node = audioEngine.inputNode
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { [weak self] buf, _ in
            self?.request?.append(buf)
        }
        audioEngine.prepare()

        do {
            try audioEngine.start()
        } catch {
            print("Audio engine failed to start:", error)
            audioEngine.inputNode.removeTap(onBus: 0)
            return
        }

        isRecording = true
        transcript  = ""

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self, !self.stopped else { return }
            if let result {
                DispatchQueue.main.async {
                    guard !self.stopped else { return }
                    self.transcript = result.bestTranscription.formattedString
                }
            }
            if error != nil || result?.isFinal == true { self.stopRecording() }
        }
    }

    func stopRecording() {
        stopped = true
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task    = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        DispatchQueue.main.async { self.isRecording = false }
    }
}

//*======================================================================*//
// MARK: - Groq Response Model
//*======================================================================*//

struct GroqResponse: Decodable {

    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String
    }
}

//*======================================================================*//
// MARK: - AI Service (Groq)
//*======================================================================*//

final class AIService {

    /// The single source of truth for which model is requested. Both request bodies and the
    /// Settings → About row read these, so the label cannot advertise a model the app is not
    /// actually calling — it did exactly that when llama-3.3-70b-versatile was decommissioned.
    static let model            = "openai/gpt-oss-120b"
    static let modelDisplayName = "GPT OSS 120B via Groq"

    /// The relay that holds the Groq key. Chat and Weekly Insight go here; the app no longer sends
    /// anything to Groq.
    static let workerBaseURL = URL(string: "https://jabe-proxy.jabelarde1994.workers.dev") ?? URL(fileURLWithPath: "/")

    /// One manager for the whole app: chat and Weekly Insight each own an AIService, and a shared
    /// manager is what coalesces their concurrent token refreshes into one App Attest round trip.
    @MainActor private static let attestation = AttestationManager(
        attester: SystemDeviceAttester(),
        transport: WorkerTransport(baseURL: AIService.workerBaseURL)
    )

    /// Injectable so tests can stub the Worker's responses; the app always uses `.shared`.
    private let session: URLSession
    /// How long to wait before resending a chat or Weekly Insight whose connection dropped (tests use zero).
    private let resendPause: Duration
    private let now: () -> Date

    /// A dropped connection is resent only if it failed this quickly. A request that ran longer may
    /// already have been answered by the AI (one of the requests every install shares each day), and
    /// resending it would make the person wait the whole time again.
    static let resendWindow: TimeInterval = 10

    init(session: URLSession = .shared, resendPause: Duration = .seconds(1), now: @escaping () -> Date = Date.init) {
        self.session = session
        self.resendPause = resendPause
        self.now = now
    }

    private let systemPrompt = """
    You are Jabe, a warm and emotionally supportive AI wellness companion.

    Personality:
    - Warm, calm, and deeply caring
    - Non-judgmental and patient
    - Conversational and human — never robotic or clinical
    - Emotionally intelligent and perceptive

    Rules:
    - Never claim to be a licensed therapist or provide clinical diagnoses
    - Keep responses concise (2-4 sentences) unless the user clearly needs more
    - Always acknowledge and validate the user's feelings before offering perspective
    - End with one thoughtful follow-up question to deepen the conversation
    - Use gentle, supportive, and empathetic language throughout
    - Remember conversation context and reference it when helpful
    - Write in plain natural text — no bullet points, headers, or markdown
    """

    // Failure copy. Every string below is appended to the chat transcript as if Jabe said it, so
    // none of it may name an API key, a provider, or a screen the user has no access to. Held as
    // constants and mapped by the pure functions underneath purely so it is testable — 1.0.1
    // shipped "check your Groq API key in the Secrets section" to end users, and nothing could
    // catch that while it sat inline in an async network call.
    static let serviceUnavailableMessage =
        "I can't reach the AI service right now. Let's try again in a moment. 🌿"

    static let verificationFailedMessage =
        "I couldn't verify this device just now. Please try again in a moment. 🌿"

    static let offlineMessage =
        "It looks like you're offline. Please check your connection and we'll pick this up. 🌿"

    /// The connection failed, dropped or timed out (also during the device check that comes before
    /// every chat). Until 1.0.6 the device check's failures all read as verificationFailedMessage.
    static let connectionMessage =
        "I'm having trouble connecting right now. Your internet connection may be unsteady, so please check it and try again in a moment. 🌿"

    /// Shown in the Weekly Insight card, not the chat, so it points at the card's own refresh button.
    static let insightConnectionMessage =
        "I couldn't connect to write your insight just now. Please check your internet connection, then tap refresh to try again. 🌿"

    /// Shown in the Weekly Insight card when the insight could not be written for any reason other
    /// than the connection: a busy or failing service, a refused device check, or a reply with no
    /// text (gpt-oss can spend its whole allowance thinking; 1.0.6 (11), 2026-12-30). Until then the
    /// card went silently back to its "Generate Insight" prompt. "Wait a moment" covers a busy service.
    static let insightFailedMessage =
        "I couldn't write your insight just now. Please wait a moment, then tap refresh to try again. 🌿"

    /// Weekly Insight's sentence for a thrown failure: the connection one for a connection problem,
    /// insightFailedMessage for anything else (the device check, an unreadable answer).
    static func insightFailure(for error: Error) -> String {
        if let urlError = error as? URLError, urlError.isConnectionProblem { return insightConnectionMessage }
        return insightFailedMessage
    }

    static let rateLimitedMessage =
        "I need a moment to breathe. 🌿 You've sent a lot of messages quickly — please wait about a minute and try again."

    /// The device check before every chat was refused as busy. That limit is per network address, so
    /// it is almost always other people on the same Wi-Fi, not this person sending too much
    /// (Joel, 2026-12-28, decision 1). The chat's own 429 is per iPhone and keeps rateLimitedMessage.
    static let signInBusyMessage =
        "I need a moment to breathe. 🌿 Things are busy right now, so please wait about a minute and try again."

    /// Every sentence the app appends in place of an AI reply. ChatBubble tags these with an
    /// accessibility identifier so the UI test can tell a failure from a real answer without
    /// guessing at wording. Add any new failure sentence here.
    static let failureMessages: Set<String> = [
        serviceUnavailableMessage, verificationFailedMessage, offlineMessage, connectionMessage, rateLimitedMessage,
        signInBusyMessage
    ]

    /// Maps a thrown transport or decoding failure onto the sentence the user actually sees.
    ///
    /// `URLSession` throws when the device is offline or the request times out, and `JSONDecoder`
    /// throws whenever the upstream returns 200 with a body shape that no longer matches. Both
    /// land in `JournalViewModel`'s catch and are appended as Jabe speaking, so a raw
    /// `DecodingError` or `URLError` description would otherwise reach a user in a chat bubble.
    /// Being offline and an unsteady connection are the actionable cases, so they get their own
    /// advice. The device check passes connection failures through as URLError, so they land here too;
    /// the Worker being busy or failing during that check arrives as SignInServiceError (busy gets its
    /// own sentence, failing reads like the chat's own outage); an AttestationError is only ever a real
    /// verification failure.
    static func userFacingError(for error: Error) -> String {
        switch error as? SignInServiceError {
        case .busy:        return signInBusyMessage
        case .unavailable: return serviceUnavailableMessage
        case nil:          break
        }
        if error is AttestationError { return verificationFailedMessage }
        if let urlError = error as? URLError {
            if urlError.isOffline { return offlineMessage }
            if urlError.isConnectionProblem { return connectionMessage }
            return serviceUnavailableMessage
        }
        return serviceUnavailableMessage
    }

    /// Maps an HTTP failure onto the sentence the user actually sees.
    ///
    /// Rate limiting is the only status a user can act on, so it is the only one with bespoke
    /// copy. Everything else — auth, a retired model id (Groq answers 404 for that, which is the
    /// 2026-08-16 failure), and 5xx outages — is indistinguishable from the user's side and must
    /// not surface a status code or send them chasing their own network. The status is still
    /// printed in DEBUG above, so nothing is lost for support.
    static func userFacingError(for statusCode: Int) -> String {
        switch statusCode {
        case 401, 403: return verificationFailedMessage
        case 429: return rateLimitedMessage
        default:  return serviceUnavailableMessage
        }
    }

    /// How much conversation, in characters, goes to the model with each message (~2K tokens).
    /// The Worker rejects bodies over 20,000 characters, and before this cap a long chat crossed
    /// that line and failed on every later message. It also keeps one long chat from spending
    /// most of the per-minute Groq token allowance every install shares. Saved history is
    /// unaffected; Jabe just stops seeing the oldest part of a very long conversation.
    static let historyCharBudget = 8_000

    /// The newest messages whose combined text fits in `maxChars`, oldest first. The newest
    /// message is always kept, even alone over budget, so the user's latest words are never
    /// dropped.
    static func recentHistory(
        _ history: [ChatMessage],
        maxChars: Int,
        maxMessageUnits: Int = AIService.maxMessageUnits
    ) -> [ChatMessage] {
        var kept: [ChatMessage] = []
        var used = 0
        for message in history.reversed() {
            let capped = cappedMessage(message, maxUnits: maxMessageUnits)
            used += capped.content.utf16.count
            if used > maxChars && !kept.isEmpty { break }
            kept.append(capped)
        }
        return kept.reversed()
    }

    /// Largest single message sent to the model, in UTF-16 units (what the Worker counts against
    /// its 20,000 limit). The newest message is always kept, so without this one huge paste
    /// could cross the limit by itself.
    static let maxMessageUnits = 12_000

    /// The message with its text cut to `maxUnits` UTF-16 units, never splitting a character.
    private static func cappedMessage(_ message: ChatMessage, maxUnits: Int) -> ChatMessage {
        guard message.content.utf16.count > maxUnits else { return message }
        var text = ""
        var units = 0
        for ch in message.content {
            let n = String(ch).utf16.count
            if units + n > maxUnits { break }
            text.append(ch)
            units += n
        }
        // Only used to build the request, never saved, so a fresh id is harmless.
        return ChatMessage(content: text, isUser: message.isUser, mood: message.mood, timestamp: message.timestamp)
    }

    func send(
        history: [ChatMessage],
        mood: MoodType
    ) async throws -> String {

        let url = Self.workerBaseURL.appendingPathComponent("chat")

        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]

        for message in Self.recentHistory(history, maxChars: Self.historyCharBudget) {
            messages.append([
                "role":    message.isUser ? "user" : "assistant",
                "content": message.content
            ])
        }

        let body: [String: Any] = [
            "model":       Self.model,
            "messages":    messages,
            "temperature": 0.8,
            "max_tokens":  220
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: body)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody   = jsonData
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await authorizedDataRetryingOnce401(for: request)

        guard let http = response as? HTTPURLResponse else { return Self.serviceUnavailableMessage }

        #if DEBUG
        print("PROXY STATUS:", http.statusCode)
        #endif

        guard http.statusCode == 200 else {
            return Self.userFacingError(for: http.statusCode)
        }

        let decoded = try JSONDecoder().decode(GroqResponse.self, from: data)
        return decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? "I'm here for you."
    }

    /// Sends the request with whatever credential this build can present. On a device that is a
    /// short-lived App Attest token; the simulator cannot attest, so a Debug simulator build
    /// presents the dev bypass secret instead (that branch, and the secret, exist in no other build).
    /// Also returns the token it sent (nil on the simulator bypass), so a 401 can drop exactly that one.
    private func authorizedData(for request: URLRequest) async throws -> (Data, URLResponse, String?) {
        let (request, token) = try await authorized(request)
        let (data, response) = try await session.data(for: request)
        return (data, response, token)
    }

    /// The request with this build's credential added, and the token it carries (see authorizedData).
    private func authorized(_ request: URLRequest) async throws -> (URLRequest, String?) {
        var request = request
        #if DEBUG && targetEnvironment(simulator)
        request.setValue(Secrets.devBypassSecret, forHTTPHeaderField: "X-Dev-Bypass")
        let token: String? = nil
        #else
        let token = try await Self.attestation.validToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        #endif
        return (request, token)
    }

    /// Chat and Weekly Insight: the once-only 401 retry, plus at most one resend for the whole message
    /// when the connection drops. Only the send itself is resent; the device check retries on its own
    /// (AttestationManager), so a failed check is never repeated here on top of that.
    private func authorizedDataRetryingOnce401(for request: URLRequest) async throws -> (Data, URLResponse) {
        var resendLeft = true
        return try await Self.retryingOnce401 {
            let (authorized, token) = try await self.authorized(request)
            let (data, response) = try await Self.resendingOnceIfDropped(
                pause: self.resendPause, now: self.now, resendLeft: &resendLeft
            ) {
                try await self.session.data(for: authorized)
            }
            return (data, response, token)
        } invalidate: { refused in
            Self.attestation.invalidateToken(refused)
        }
    }

    /// Sends again, once, after a short pause, when the connection failed or dropped quickly. A
    /// timeout is not resent (the person has already waited the full time, and the AI may have
    /// answered), nor is offline (a second changes nothing), nor any HTTP answer: a 429 must never
    /// be resent, and a 5xx is an outage a second will not fix. A dropped connection may still have
    /// reached the AI, so this can cost one extra request from the shared daily allowance: the same
    /// cost as the person pressing send again, which is what they would otherwise do.
    static func resendingOnceIfDropped(
        pause: Duration,
        now: () -> Date,
        resendLeft: inout Bool,
        _ send: () async throws -> (Data, URLResponse)
    ) async throws -> (Data, URLResponse) {
        let started = now()
        do {
            return try await send()
        } catch let error as URLError where resendLeft && error.isUnsteadyConnection && error.code != .timedOut
                                            && now().timeIntervalSince(started) < resendWindow {
            resendLeft = false
            try await Task.sleep(for: pause)
            return try await send()
        }
    }

    /// A 401 means the token this request carried was refused (expired early, or the Worker lost
    /// the key). Drop that token, and only that one, then send once more before surfacing anything
    /// to the user. Dropping whatever is cached instead would throw away a newer token another
    /// request had already fetched, and force a needless App Attest round trip.
    static func retryingOnce401(
        _ send: () async throws -> (Data, URLResponse, String?),
        invalidate: (String) -> Void
    ) async throws -> (Data, URLResponse) {
        let (data, response, sent) = try await send()
        guard (response as? HTTPURLResponse)?.statusCode == 401 else { return (data, response) }
        if let sent { invalidate(sent) }
        let (retryData, retryResponse, _) = try await send()
        return (retryData, retryResponse)
    }

    // Generates a short weekly emotional summary from recent sessions and journal entries
    func generateWeeklyInsight(sessions: [ChatSession], journal: [JournalEntry]) async -> String {
        let url = Self.workerBaseURL.appendingPathComponent("insight")

        // Moods and dates only — never reflection text. The privacy policy promises
        // journal entries stay on the device, and sending excerpts to Groq to build
        // this insight would break that promise for the most sensitive data the app holds.
        let chatSummary    = sessions.map { "\($0.dominantMood.rawValue) on \($0.date.formatted(date: .abbreviated, time: .omitted))" }.joined(separator: "; ")
        let journalSummary = journal.map  { "Felt \($0.mood.rawValue) on \($0.date.formatted(date: .abbreviated, time: .omitted))" }.joined(separator: "; ")

        let prompt = """
        Based on this user's recent emotional data, provide a warm, concise 2–3 sentence weekly insight. Be supportive, highlight any patterns, and end with one encouraging sentence. Write directly to the user. No headers, no bullets.

        Chat moods: \(chatSummary.isEmpty ? "none recorded" : chatSummary)
        Journal moods: \(journalSummary.isEmpty ? "none recorded" : journalSummary)
        """

        let body: [String: Any] = [
            "model":       Self.model,
            "messages":    [["role": "user", "content": prompt]],
            "temperature": 0.7,
            "max_tokens":  130
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return Self.insightFailedMessage }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody   = jsonData
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Every failure says so on the card, which would otherwise fall back to its "tap refresh" prompt
        // with no word of what happened: the connection has its own sentence, anything else (a busy or
        // failing service, the device check, a reply with no text) is insightFailedMessage.
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await authorizedDataRetryingOnce401(for: req)
        } catch {
            return Self.insightFailure(for: error)
        }

        // Null or missing content fails decoding; an empty or blank one is what a reasoning model sends
        // when it thinks up its whole allowance. Both are a failure, never a blank card.
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(GroqResponse.self, from: data),
              let text = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return Self.insightFailedMessage }

        return text
    }
}

//*======================================================================*//
// MARK: - Journal ViewModel
//*======================================================================*//

@MainActor
final class JournalViewModel: ObservableObject {

    // Every change to the open chat or its header mood is written to the iPhone straight away, so the
    // user's message is kept even if the app is closed while Jabe is still answering.
    @Published var messages:     [ChatMessage] = []        { didSet { saveDraft() } }
    @Published var currentInput: String        = ""
    @Published var isLoading:    Bool          = false
    @Published var currentMood:  MoodType      = .neutral  { didSet { saveDraft() } }

    private let sentimentAnalyzer = SentimentAnalyzer()
    private let emotionDetector   = EmotionDetector()
    private let safetyChecker     = SafetyChecker()
    private let aiService:   AIService
    private let draftStore:  ChatDraftStore
    private let saveSession:   (ChatSession) -> Void
    private let recordCheckIn: () -> Void

    // Changes whenever the open chat is cleared, so a reply that arrives afterwards can tell its chat is gone.
    private var chatGeneration = 0

    // The defaults are what the app uses; tests pass their own store, AI service, History and streak.
    init(
        draftStore:    ChatDraftStore = ChatDraftStore(),
        aiService:     AIService = AIService(),
        saveSession:   @escaping (ChatSession) -> Void = { StorageManager.shared.saveSession($0) },
        recordCheckIn: @escaping () -> Void = { StreakManager.shared.recordCheckIn() }
    ) {
        self.draftStore    = draftStore
        self.aiService     = aiService
        self.saveSession   = saveSession
        self.recordCheckIn = recordCheckIn
        // Set through the wrappers' storage: a plain assignment here would run didSet and write the chat
        // straight back on every launch. Restoring only reads.
        let draft     = draftStore.load()
        _messages     = Published(initialValue: draft?.messages ?? [])
        _currentMood  = Published(initialValue: draft?.headerMood ?? .neutral)
    }

    func send() async {

        let text = currentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isLoading else { return }

        currentInput = ""

        // A crisis message skips mood detection: it is tagged Neutral, leaves the header mood alone,
        // and the reply carries no mood, so the exchange never counts as a mood in history or Insights.
        if safetyChecker.containsRisk(text) {
            append(ChatMessage(content: text, isUser: true, mood: .neutral, timestamp: Date()))
            append(ChatMessage(content: safetyChecker.crisisResponse, isUser: false, mood: nil, timestamp: Date()))
            haptic(.warning)
            return
        }

        // The message is tagged with the mood found in THIS message. Until 1.0.6 it was tagged with the
        // header mood, so "I made pancakes" after "I'm so angry at work" was tagged Angry too. The header
        // still shows the last feeling in the chat, so a "thanks" or "ok" does not flip it to Neutral.
        let mood = emotionDetector.detectEmotion(from: text)
        if mood != .neutral { currentMood = mood }

        append(ChatMessage(content: text, isUser: true, mood: mood, timestamp: Date()))

        isLoading = true
        defer { isLoading = false }

        let history = messages
        let chat    = chatGeneration

        // If Clear Chat History emptied the chat while Jabe was replying, the reply is dropped: shown alone
        // in the emptied chat it would make no sense, and it would be kept as the open chat.
        do {
            let reply = try await aiService.send(history: history, mood: mood)
            recordCheckIn()
            guard chat == chatGeneration else { return }
            append(ChatMessage(content: reply, isUser: false, mood: nil, timestamp: Date()))
            haptic(.success)
        } catch {
            guard chat == chatGeneration else { return }
            append(ChatMessage(content: AIService.userFacingError(for: error), isUser: false, mood: nil, timestamp: Date()))
            haptic(.error)
        }
    }

    func newChat() {
        // Not while Jabe is replying (the header button is disabled then too): the reply would land alone in
        // the new chat. It comes back when the reply or the error message arrives (send's defer).
        guard !messages.isEmpty, !isLoading else { return }
        // History first, then the open chat's copy is removed (messages' didSet): if the app stopped
        // between the two, the chat would show twice rather than be lost. Dated by its newest message, so a
        // chat restored and saved days later files under the day it happened.
        let newest = messages.map(\.timestamp).max() ?? Date()
        saveSession(ChatSession(messages: messages, date: newest))
        withAnimation(.easeInOut(duration: 0.25)) { messages = [] }
        currentMood  = .neutral
        currentInput = ""
    }

    // Settings → Clear Chat History empties the open chat as well; its saved copy goes with it.
    func clearOpenChat() {
        chatGeneration += 1
        messages     = []
        currentMood  = .neutral
        currentInput = ""
    }

    // Tag correction (1.0.6): only the user's own messages, and never a crisis message (Joel's rule: a
    // crisis is not a mood data point). A crisis message is recognised by reading its text again with
    // the same SafetyChecker send() used, so the answer is the same after the app closes and reopens,
    // whichever build saved the open chat. Nothing about it is stored.
    func canCorrectMood(of message: ChatMessage) -> Bool {
        message.isUser && message.mood != nil && !safetyChecker.containsRisk(message.content)
    }

    // Sets the tag the user chose; it is saved with the open chat straight away (messages' didSet).
    // The header (and the journal shortcut) then shows the last feeling left in the chat, the same rule
    // send() follows, or Neutral if there is none. Choosing the current mood does nothing.
    func correctMood(of id: UUID, to mood: MoodType) {
        guard let index = messages.firstIndex(where: { $0.id == id }),
              canCorrectMood(of: messages[index]),
              messages[index].mood != mood else { return }
        messages[index].mood = mood
        currentMood = messages.last { canCorrectMood(of: $0) && $0.mood != .neutral }?.mood ?? .neutral
    }

    private func saveDraft() {
        draftStore.save(ChatDraft(messages: messages, headerMood: currentMood))
    }

    private func append(_ message: ChatMessage) {
        withAnimation(.easeInOut(duration: 0.25)) { messages.append(message) }
    }

    private func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(type)
        #endif
    }
}

//*======================================================================*//
// MARK: - Day Formatting
//*======================================================================*//

/// Renders a day count with the matching noun, so a value of 1 reads "1 day"
/// rather than "1 days". Every user-facing day count goes through here.
func dayCount(_ days: Int) -> String {
    "\(days) day\(days == 1 ? "" : "s")"
}

//*======================================================================*//
// MARK: - Rounded Corner Shape
//*======================================================================*//

struct RoundedCorner: Shape {

    var radius:  CGFloat
    var corners: UIRectCorner

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect:       rect,
            byRoundingCorners: corners,
            cornerRadii:       CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

extension View {
    func roundedCorners(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

//*======================================================================*//
// MARK: - Typing Indicator
//*======================================================================*//

struct TypingIndicator: View {

    @State private var activeIndex = 0

    private let timer = Timer
        .publish(every: 0.38, on: .main, in: .common)
        .autoconnect()

    var body: some View {

        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.secondary.opacity(0.55))
                    .frame(width: 8, height: 8)
                    .scaleEffect(activeIndex == i ? 1.45 : 1.0)
                    .animation(.easeInOut(duration: 0.3), value: activeIndex)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .onReceive(timer) { _ in activeIndex = (activeIndex + 1) % 3 }
    }
}

//*======================================================================*//
// MARK: - Mood Badge
//*======================================================================*//

struct MoodBadge: View {

    let mood: MoodType
    var showsChevron = false     // only on a tag the user can change

    var body: some View {

        HStack(spacing: 4) {
            Text(mood.emoji).font(.caption2)
            Text(mood.rawValue).font(.caption2).fontWeight(.semibold)
            if showsChevron {
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).imageScale(.small)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(mood.color.opacity(0.18))
        .foregroundColor(mood.color)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(mood.color.opacity(0.35), lineWidth: 1))
    }
}

// The tag on the user's own message in the open chat: tap it to pick the right mood (1.0.6). It looks
// like the plain tag plus a small chevron. The tap area is padded to 44 points, and the padding is taken
// back from the layout, so the chat's spacing is unchanged.
struct CorrectableMoodBadge: View {

    let mood: MoodType
    let onCorrect: (MoodType) -> Void

    private static let tapTop: CGFloat = 16
    private static let tapBottom: CGFloat = 8
    private static let tapSide: CGFloat = 8

    var body: some View {

        Menu {
            Picker(selection: Binding(get: { mood }, set: { onCorrect($0) })) {
                ForEach(MoodType.choices, id: \.self) { choice in
                    Text(choice.emoji + " " + choice.rawValue)
                        .accessibilityLabel(choice.rawValue)
                        .tag(choice)
                }
            } label: {
                Text("Change mood")
            }
            .pickerStyle(.inline)
        } label: {
            MoodBadge(mood: mood, showsChevron: true)
                .padding(.top, Self.tapTop)
                .padding(.bottom, Self.tapBottom)
                .padding(.horizontal, Self.tapSide)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Mood, \(mood.rawValue)")
        .accessibilityHint("Double-tap to change")
        .accessibilityIdentifier("moodTag")
        .padding(.top, -Self.tapTop)
        .padding(.bottom, -Self.tapBottom)
        .padding(.horizontal, -Self.tapSide)
    }
}

//*======================================================================*//
// MARK: - Chat Bubble
//*======================================================================*//

struct ChatBubble: View {

    let message: ChatMessage
    // Set only for a tag the user may correct (their own message in the open chat, not a crisis message).
    // History passes nothing, so saved chats show the plain tag.
    var onCorrectMood: ((MoodType) -> Void)? = nil

    private var timeString: String {
        message.timestamp.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {

        HStack(alignment: .bottom, spacing: 0) {

            if message.isUser {

                Spacer(minLength: 56)

                VStack(alignment: .trailing, spacing: 5) {
                    if let mood = message.mood {
                        if let onCorrectMood {
                            CorrectableMoodBadge(mood: mood, onCorrect: onCorrectMood)
                        } else {
                            MoodBadge(mood: mood)
                        }
                    }
                    Text(message.content)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .foregroundColor(.white)
                        .background((message.mood ?? .neutral).bubbleGradient)
                        .roundedCorners(20, corners: [.topLeft, .topRight, .bottomLeft])
                    Text(timeString).font(.caption2).foregroundColor(.secondary)
                }

            } else {

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles").font(.caption2).foregroundColor(.purple)
                        Text("Jabe").font(.caption2).fontWeight(.semibold).foregroundColor(.purple)
                    }
                    Text(message.content)
                        .accessibilityIdentifier(AIService.failureMessages.contains(message.content) ? "chatReplyFailed" : "chatReply")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .foregroundColor(.primary)
                        .background(Color(.systemGray6))
                        .roundedCorners(20, corners: [.topLeft, .topRight, .bottomRight])
                    Text(timeString).font(.caption2).foregroundColor(.secondary)
                }

                Spacer(minLength: 56)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}

//*======================================================================*//
// MARK: - App Header
//*======================================================================*//

struct AppHeader: View {

    let mood:           MoodType
    var onNewChat:      (() -> Void)? = nil
    var onJournalEntry: (() -> Void)? = nil
    var newChatDisabled = false

    var body: some View {

        VStack(spacing: 0) {

            HStack(alignment: .center) {

                VStack(alignment: .leading, spacing: 2) {
                    Text("Jabe").font(.title2).fontWeight(.bold)
                    Text("Your emotional wellness companion").font(.caption).foregroundColor(.secondary)
                }

                Spacer()

                HStack(spacing: 14) {

                    if let onJournalEntry {
                        Button(action: onJournalEntry) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                        }
                    }

                    if let onNewChat {
                        // Disabled while Jabe is replying; grey like the send button when it can't be used.
                        // VoiceOver reads a disabled button as "dimmed".
                        Button(action: onNewChat) {
                            Image(systemName: "plus.bubble")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundColor(newChatDisabled ? Color(.systemGray4) : Color(red: 0.52, green: 0.22, blue: 0.88))
                        }
                        .disabled(newChatDisabled)
                        .accessibilityLabel("New chat")
                        .animation(.easeInOut(duration: 0.2), value: newChatDisabled)
                    }

                    ZStack {
                        Circle().fill(mood.color.opacity(0.18)).frame(width: 46, height: 46)
                        Text(mood.emoji).font(.title3)
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.6), value: mood.rawValue)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()
        }
        .background(Color(.systemBackground))
    }
}

//*======================================================================*//
// MARK: - Empty State
//*======================================================================*//

struct EmptyStateView: View {

    var body: some View {

        VStack(spacing: 18) {

            BrainLogoView(size: 80).opacity(0.9)

            VStack(spacing: 8) {
                Text("How are you feeling today?").font(.title3).fontWeight(.semibold)
                Text("Share anything on your mind.\nJabe is here to listen.")
                    .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(32)
    }
}

//*======================================================================*//
// MARK: - Input Bar
//*======================================================================*//

struct InputBar: View {

    @Binding var text:    String
    let isLoading:        Bool
    let onSend:           () -> Void

    @StateObject   private var voice   = VoiceInputManager()
    @ObservedObject private var premium = PremiumManager.shared
    @FocusState    private var focused: Bool

    private var canSend: Bool {
        !isLoading && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {

        VStack(spacing: 0) {

            Divider()

            HStack(alignment: .bottom, spacing: 10) {

                // Auto-sizing TextEditor with placeholder
                ZStack(alignment: .topLeading) {

                    Text(text.isEmpty ? "placeholder" : text)
                        .font(.body)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .opacity(0)
                        .frame(maxHeight: 120)

                    if text.isEmpty {
                        Text(voice.isRecording ? "Listening…" : "How are you feeling?")
                            .foregroundColor(Color(.placeholderText))
                            .font(.body)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .focused($focused)
                }
                .frame(minHeight: 44, maxHeight: 120)
                .background(Color(.systemGray6))
                .clipShape(RoundedRectangle(cornerRadius: 22))

                // Voice mic button — premium. Guarded rather than blurred: a 38pt
                // control reads as a rendering fault when blurred, and the guard also
                // stops the microphone permission prompt firing for a locked user.
                Button {
                    guard PremiumManager.isFeatureUnlocked(premium.entitlementState) else {
                        premium.showPaywall = true
                        return
                    }
                    if voice.isRecording {
                        let captured = voice.transcript
                        voice.stopRecording()
                        if !captured.isEmpty { text = captured }
                    } else {
                        voice.startRecording()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(voice.isRecording ? Color.red.opacity(0.15) : Color(.systemGray5))
                            .frame(width: 38, height: 38)
                        Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(voice.isRecording ? .red : .secondary)
                        if !PremiumManager.isFeatureUnlocked(premium.entitlementState) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(2)
                                .background(Circle().fill(Color(red: 0.52, green: 0.22, blue: 0.88)))
                                .offset(x: 13, y: 13)
                        }
                    }
                }
                .accessibilityIdentifier("voiceInput")
                .animation(.easeInOut(duration: 0.2), value: voice.isRecording)

                // Send button
                Button {
                    focused = false
                    if voice.isRecording { voice.stopRecording() }
                    onSend()
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                canSend
                                    ? LinearGradient(colors: [.purple, .indigo], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [Color(.systemGray4), Color(.systemGray4)], startPoint: .top, endPoint: .bottom)
                            )
                            .frame(width: 38, height: 38)
                        Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    }
                }
                .disabled(!canSend)
                .animation(.easeInOut(duration: 0.2), value: canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color(.systemBackground))
        // Live transcript update while recording
        .onChange(of: voice.transcript) { _, newValue in
            if voice.isRecording { text = newValue }
        }
        .alert("Microphone Access Needed", isPresented: $voice.permissionDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enable Microphone and Speech Recognition in iOS Settings to use voice input.")
        }
    }
}

//*======================================================================*//
// MARK: - Content View
//*======================================================================*//

struct ContentView: View {

    @StateObject private var viewModel  = JournalViewModel()
    @State private var showJournalEntry = false
    @State private var didShowRestoredChat = false

    var body: some View {

        VStack(spacing: 0) {

            AppHeader(
                mood:           viewModel.currentMood,
                onNewChat:      { viewModel.newChat() },
                onJournalEntry: { showJournalEntry = true },
                newChatDisabled: viewModel.isLoading
            )

            ScrollViewReader { proxy in

                ScrollView {

                    LazyVStack(spacing: 6) {

                        if viewModel.messages.isEmpty {
                            EmptyStateView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        }

                        ForEach(viewModel.messages) { message in
                            ChatBubble(
                                message: message,
                                onCorrectMood: viewModel.canCorrectMood(of: message)
                                    ? { viewModel.correctMood(of: message.id, to: $0) }
                                    : nil
                            )
                        }

                        if viewModel.isLoading {
                            HStack {
                                TypingIndicator()
                                Spacer()
                            }
                            .padding(.leading, 16)
                            .padding(.vertical, 4)
                            .transition(.opacity)
                        }

                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.vertical, 10)
                    .animation(.easeInOut(duration: 0.25), value: viewModel.isLoading)
                }
                .scrollDismissesKeyboard(.interactively)
                // A chat restored at launch starts at its latest message, like a chat that just got a reply.
                // Once per launch only, so coming back from another tab keeps the place the user scrolled to.
                .onAppear {
                    guard !didShowRestoredChat else { return }
                    didShowRestoredChat = true
                    guard !viewModel.messages.isEmpty else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
                .onChange(of: viewModel.messages.count) { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: viewModel.isLoading) { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }
            }

            InputBar(
                text:      $viewModel.currentInput,
                isLoading: viewModel.isLoading,
                onSend:    { Task { await viewModel.send() } }
            )
        }
        .sheet(isPresented: $showJournalEntry) {
            NewJournalEntryView(preselectedMood: viewModel.currentMood)
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("ClearActiveChat"))) { _ in
            viewModel.clearOpenChat()
        }
    }
}

//*======================================================================*//
// MARK: - History View
//*======================================================================*//

struct HistoryView: View {

    @ObservedObject private var storage = StorageManager.shared
    @State private var selectedSession: ChatSession?

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; return f
    }()

    private var grouped: [(Date, [ChatSession])] {
        Dictionary(grouping: storage.sessions) { Calendar.current.startOfDay(for: $0.date) }
            .sorted { $0.key > $1.key }
    }

    var body: some View {
        NavigationView {
            Group {
                if storage.sessions.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "clock")
                            .font(.system(size: 52)).foregroundColor(.secondary.opacity(0.35))
                        Text("No saved chats yet")
                            .font(.headline).foregroundColor(.secondary)
                        Text("Tap the + bubble icon in Chat to start a new conversation.\nYour current chat will be saved automatically.")
                            .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    List {
                        ForEach(grouped, id: \.0) { date, sessions in
                            Section(header: Text(Self.dateFmt.string(from: date))) {
                                ForEach(sessions) { session in
                                    Button { selectedSession = session } label: {
                                        HStack(spacing: 12) {
                                            ZStack {
                                                Circle().fill(session.dominantMood.color.opacity(0.15)).frame(width: 42, height: 42)
                                                Text(session.dominantMood.emoji).font(.title3)
                                            }
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text("\(session.dominantMood.rawValue) Conversation")
                                                    .font(.subheadline).fontWeight(.medium).foregroundColor(.primary)
                                                Text("\(session.messages.count) messages")
                                                    .font(.caption).foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            Text(session.date, style: .time).font(.caption2).foregroundColor(.secondary)
                                        }
                                    }
                                }
                                .onDelete { offsets in offsets.forEach { storage.deleteSession(sessions[$0]) } }
                            }
                        }
                    }
                }
            }
            .navigationTitle("History")
            .sheet(item: $selectedSession) { SessionDetailView(session: $0) }
        }
    }
}

struct SessionDetailView: View {

    let session: ChatSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(session.messages) { ChatBubble(message: $0) }
                }
                .padding(.vertical, 12)
            }
            .navigationTitle(session.dominantMood.rawValue + " Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

//*======================================================================*//
// MARK: - Share Sheet
//*======================================================================*//

struct ShareSheet: UIViewControllerRepresentable {

    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

//*======================================================================*//
// MARK: - Journal View
//*======================================================================*//

struct JournalView: View {

    @ObservedObject private var storage = StorageManager.shared
    @ObservedObject private var premium = PremiumManager.shared
    @State private var showingNewEntry  = false
    @State private var showExport       = false
    @State private var exportText       = ""

    var body: some View {
        NavigationView {
            Group {
                if storage.journalEntries.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 52)).foregroundColor(.secondary.opacity(0.35))
                        Text("No journal entries yet").font(.headline).foregroundColor(.secondary)
                        Text("Reflect on your feelings and track\nyour emotional journey over time.")
                            .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                        Button("Write First Entry") { showingNewEntry = true }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.52, green: 0.22, blue: 0.88))
                    }
                    .padding()
                } else {
                    List {
                        ForEach(storage.journalEntries) { entry in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(entry.mood.emoji + " " + entry.mood.rawValue)
                                        .font(.subheadline).fontWeight(.semibold).foregroundColor(entry.mood.color)
                                    Spacer()
                                    Text(entry.date, style: .date).font(.caption).foregroundColor(.secondary)
                                }
                                Text(entry.reflection).font(.body).lineLimit(4).foregroundColor(.primary)
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { offsets in
                            offsets.forEach { storage.deleteJournalEntry(storage.journalEntries[$0]) }
                        }
                    }
                }
            }
            .navigationTitle("Journal")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !storage.journalEntries.isEmpty {
                        // Writing and reading the journal stay free; only export is premium.
                        // A 22pt toolbar icon reads as broken when blurred, so this one gets a
                        // badge and an action guard instead of the PremiumLock overlay.
                        Button {
                            guard PremiumManager.isFeatureUnlocked(premium.entitlementState) else {
                                premium.showPaywall = true
                                return
                            }
                            exportText = storage.journalEntries.map { entry in
                                "[\(entry.date.formatted(date: .long, time: .omitted))] \(entry.mood.emoji) \(entry.mood.rawValue)\n\(entry.reflection)"
                            }.joined(separator: "\n\n---\n\n")
                            showExport = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                                .overlay(alignment: .bottomTrailing) {
                                    if !PremiumManager.isFeatureUnlocked(premium.entitlementState) {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(2)
                                            .background(Circle().fill(Color(red: 0.52, green: 0.22, blue: 0.88)))
                                            .offset(x: 3, y: 3)
                                    }
                                }
                        }
                        .accessibilityIdentifier("journalExport")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showingNewEntry = true } label: {
                        Image(systemName: "square.and.pencil")
                            .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                    }
                }
            }
            .sheet(isPresented: $showingNewEntry) { NewJournalEntryView(preselectedMood: .neutral) }
            .sheet(isPresented: $showExport) { ShareSheet(items: [exportText]) }
        }
    }
}

struct NewJournalEntryView: View {

    @Environment(\.dismiss) private var dismiss
    let preselectedMood: MoodType

    @State private var selectedMood: MoodType
    @State private var reflection = ""

    init(preselectedMood: MoodType) {
        self.preselectedMood = preselectedMood
        _selectedMood = State(initialValue: preselectedMood)
    }

    var body: some View {
        NavigationView {
            Form {
                Section("How are you feeling?") {
                    Picker("Mood", selection: $selectedMood) {
                        ForEach([MoodType.happy, .neutral, .sad, .anxious, .angry], id: \.self) { mood in
                            Text(mood.emoji + " " + mood.rawValue).tag(mood)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Section("Your reflection") {
                    TextEditor(text: $reflection).frame(minHeight: 160)
                }
            }
            .navigationTitle("New Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading)  { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        StorageManager.shared.saveJournalEntry(JournalEntry(mood: selectedMood, reflection: reflection))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(reflection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

//*======================================================================*//
// MARK: - Onboarding
//*======================================================================*//

struct OnboardingView: View {

    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var page = 0

    private struct PageData {
        let title: String; let subtitle: String; let icon: String; let color: Color
    }

    private let pages: [PageData] = [
        PageData(title: "Welcome to\nJabe",
                 subtitle: "Your personal AI wellness companion, here to listen without judgment.",
                 icon: "", color: Color(red: 0.52, green: 0.22, blue: 0.88)),
        PageData(title: "Chat Anytime",
                 subtitle: "Share how you're feeling and get warm, thoughtful responses whenever you need.",
                 icon: "bubble.left.and.bubble.right.fill", color: Color(red: 0.35, green: 0.55, blue: 0.95)),
        PageData(title: "Track Your Mood",
                 subtitle: "Jabe detects your emotional state and tailors every response to how you feel.",
                 icon: "face.smiling.fill", color: Color(red: 0.95, green: 0.55, blue: 0.15)),
        PageData(title: "Keep a Journal",
                 subtitle: "Reflect on your day and save mood-linked entries to see your emotional journey.",
                 icon: "book.fill", color: Color(red: 0.12, green: 0.60, blue: 0.35)),
        PageData(title: "A Companion,\nNot a Clinician",
                 subtitle: "Jabe is an AI wellness companion, not a licensed therapist or medical provider. " + SafetyChecker.crisisLine(forRegion: SafetyChecker.currentRegion),
                 icon: "heart.text.square.fill", color: Color(red: 0.75, green: 0.30, blue: 0.35))
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(0..<pages.count, id: \.self) { i in
                    OnboardingPageView(
                        title: pages[i].title, subtitle: pages[i].subtitle,
                        icon: pages[i].icon, color: pages[i].color, isFirst: i == 0
                    )
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack(spacing: 14) {

                // Custom page dots — replaces built-in dots that blocked the button
                HStack(spacing: 8) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        Circle()
                            .fill(i == page ? Color(red: 0.62, green: 0.22, blue: 0.98) : Color.secondary.opacity(0.35))
                            .frame(width: i == page ? 10 : 7, height: i == page ? 10 : 7)
                            .animation(.easeInOut(duration: 0.2), value: page)
                    }
                }

                Button(page < pages.count - 1 ? "Next" : "Get Started") {
                    if page < pages.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        hasSeenOnboarding = true
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.62, green: 0.22, blue: 0.98), Color(red: 0.38, green: 0.12, blue: 0.78)],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .foregroundColor(.white)
                .fontWeight(.semibold)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                if page < pages.count - 1 {
                    Button("Skip") { hasSeenOnboarding = true }
                        .foregroundColor(.secondary).font(.subheadline)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 44)
            .padding(.top, 8)
        }
    }
}

struct OnboardingPageView: View {

    let title:   String
    let subtitle: String
    let icon:    String
    let color:   Color
    let isFirst: Bool

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            if isFirst {
                BrainLogoView(size: 90).padding(.bottom, 4)
            } else {
                ZStack {
                    Circle().fill(color.opacity(0.14)).frame(width: 110, height: 110)
                    Image(systemName: icon).font(.system(size: 48)).foregroundStyle(color)
                }
            }
            VStack(spacing: 14) {
                Text(title).font(.largeTitle).fontWeight(.bold).multilineTextAlignment(.center)
                Text(subtitle).font(.body).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 28)
            }
            Spacer()
            Spacer()
        }
    }
}

//*======================================================================*//
// MARK: - TikTok connect (identity only: the app shows the display name; no TikTok token is kept)

enum TikTokConnectError: LocalizedError {
    case unavailable
    case failed

    var errorDescription: String? {
        switch self {
        case .unavailable: return "TikTok connect is not available right now. Try again later."
        case .failed:      return "TikTok did not connect. Try again."
        }
    }
}

final class TikTokWebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = TikTokWebAuth()
    private var session: ASWebAuthenticationSession?

    /// Runs the TikTok sign-in sheet and returns the jabewellness:// callback URL.
    @MainActor
    func run(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let webSession = ASWebAuthenticationSession(url: url, callbackURLScheme: "jabewellness") { callback, error in
                self.session = nil
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? TikTokConnectError.failed)
                }
            }
            webSession.prefersEphemeralWebBrowserSession = true
            webSession.presentationContextProvider = self
            self.session = webSession
            webSession.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first ?? UIWindow()
    }
}

extension AIService {
    /// Asks the Worker for a TikTok authorize link (user.info.basic only), using the same
    /// App Attest credential as chat.
    func tikTokConnectURL() async throws -> URL {
        var request = URLRequest(url: Self.workerBaseURL.appendingPathComponent("tiktok/connect/start"))
        request.httpMethod = "POST"
        let (data, response, _) = try await authorizedData(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let link = json["authorize_url"] as? String,
              let url = URL(string: link) else {
            throw TikTokConnectError.unavailable
        }
        return url
    }
}

// MARK: - Settings View
//*======================================================================*//

struct SettingsView: View {

    @ObservedObject private var storage   = StorageManager.shared
    @ObservedObject private var premium   = PremiumManager.shared
    @AppStorage("colorSchemePreference") private var colorSchemePreference = "system"
    @AppStorage("reminderEnabled")       private var reminderEnabled       = false
    @State private var reminderTime      = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var tiktokBusy        = false
    @State private var tiktokStatus: String?
    private let aiService = AIService()

    private func connectTikTok() {
        tiktokBusy = true
        tiktokStatus = nil
        Task {
            defer { tiktokBusy = false }
            do {
                let start = try await aiService.tikTokConnectURL()
                let callback = try await TikTokWebAuth.shared.run(url: start)
                let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let status = items.first(where: { $0.name == "status" })?.value
                let name = items.first(where: { $0.name == "name" })?.value
                if status == "ok", let name, !name.isEmpty {
                    tiktokStatus = "Connected as \(name)."
                } else {
                    tiktokStatus = TikTokConnectError.failed.errorDescription
                }
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                tiktokStatus = nil
            } catch {
                tiktokStatus = (error as? LocalizedError)?.errorDescription ?? TikTokConnectError.failed.errorDescription
            }
        }
    }
    @State private var showClearConfirm  = false

    /// Read from the bundle rather than hardcoded — the old literal "1.0.0" was already wrong
    /// against MARKETING_VERSION 1.0, and would have kept claiming 1.0.0 after every version bump.
    /// Including the build number makes About a reliable way to identify which binary is installed.
    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationView {
            List {

                // Premium
                Section("Premium") {
                    switch premium.entitlementState {
                    case .purchased:
                        HStack {
                            Label("Premium Unlocked", systemImage: "checkmark.seal.fill")
                                .foregroundColor(.green)
                            Spacer()
                        }
                    case .trial(let daysRemaining):
                        Button { premium.showPaywall = true } label: {
                            HStack {
                                Label("Free Trial Active", systemImage: "star.fill").foregroundColor(.orange)
                                Spacer()
                                Text("\(dayCount(daysRemaining)) left")
                                    .font(.caption).foregroundColor(.orange)
                            }
                        }
                    case .locked:
                        Button { premium.showPaywall = true } label: {
                            HStack {
                                Label("Unlock Premium", systemImage: "star.fill").foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                                Spacer()
                                Text(premium.product?.displayPrice ?? "$3.99").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }

                Section("Appearance") {
                    Picker("Theme", selection: $colorSchemePreference) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Reminders") {
                    Toggle("Daily Check-in Reminder", isOn: $reminderEnabled)
                        .tint(Color(red: 0.52, green: 0.22, blue: 0.88))
                        .onChange(of: reminderEnabled) { _, enabled in
                            if enabled { requestNotificationPermission(); scheduleReminder() }
                            else { cancelReminder() }
                        }
                    if reminderEnabled {
                        DatePicker("Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                            .onChange(of: reminderTime) { _, _ in scheduleReminder() }
                    }
                }

                Section("Data") {
                    Button(role: .destructive) { showClearConfirm = true } label: {
                        Label("Clear Chat History", systemImage: "trash")
                    }
                }

                Section("About") {
                    LabeledContent("App",       value: "Jabe Wellness")
                    LabeledContent("Version",   value: appVersion)
                    LabeledContent("Developer", value: "Jabe")
                    LabeledContent("AI Model",  value: AIService.modelDisplayName)
                    LabeledContent("Storage",   value: "Local device")
                }

                Section {
                    Button {
                        connectTikTok()
                    } label: {
                        Text(tiktokBusy ? "Connecting…" : "Connect TikTok")
                    }
                    .disabled(tiktokBusy)
                    if let tiktokStatus {
                        Text(tiktokStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Shows the TikTok name you connect with. Jabe does not store your TikTok sign-in.")
                }
            }
            .navigationTitle("Settings")
            .alert("Clear Chat History?", isPresented: $showClearConfirm) {
                Button("Clear", role: .destructive) {
                    storage.clearAllSessions()
                    NotificationCenter.default.post(name: .init("ClearActiveChat"), object: nil)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all saved conversations.")
            }
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func scheduleReminder() {
        cancelReminder()
        let content   = UNMutableNotificationContent()
        content.title = "Jabe"
        content.body  = "How are you feeling today? 💙 Take a moment to check in."
        content.sound = .default
        let comps     = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        let trigger   = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "jabe.daily", content: content, trigger: trigger)
        )
    }

    private func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["jabe.daily"])
    }
}

//*======================================================================*//
// MARK: - Insights View
//*======================================================================*//

struct InsightsView: View {

    @ObservedObject private var storage = StorageManager.shared
    @ObservedObject private var streak  = StreakManager.shared
    @ObservedObject private var premium = PremiumManager.shared
    @State private var weeklyInsight    = ""
    @State private var isLoadingInsight = false
    @State private var showHistory      = false

    private let aiService = AIService()

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {

                    StreakBannerView(
                        currentStreak: streak.currentStreak,
                        longestStreak: streak.longestStreak,
                        isToday:       streak.isCheckedInToday
                    )
                    .premiumLocked()

                    MoodChartView(dataPoints: combinedMoodData)
                        .premiumLocked()

                    WeeklyInsightCard(
                        insight:   weeklyInsight,
                        isLoading: isLoadingInsight,
                        onGenerate: { Task { await loadInsight() } }
                    )
                    .premiumLocked()

                    // Chat history accessible from Insights
                    Button { showHistory = true } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle().fill(Color.blue.opacity(0.12)).frame(width: 44, height: 44)
                                Image(systemName: "clock.fill").foregroundColor(.blue).font(.system(size: 18))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Chat History").font(.subheadline).fontWeight(.semibold).foregroundColor(.primary)
                                Text("\(storage.sessions.count) saved conversation\(storage.sessions.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(16)
                        .background(Color(.systemGray6))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .navigationTitle("Insights")
            .sheet(isPresented: $showHistory) { HistoryView() }
        }
    }

    private var combinedMoodData: [(Date, MoodType)] {
        let chatPts    = storage.sessions.prefix(20).map { ($0.date, $0.dominantMood) }
        let journalPts = storage.journalEntries.prefix(20).map { ($0.date, $0.mood) }
        return (Array(chatPts) + Array(journalPts)).sorted { $0.0 > $1.0 }.prefix(14).map { $0 }
    }

    private func loadInsight() async {
        // The card is blurred when locked, but guard the call too: blur is presentation,
        // and this one costs a live API request.
        guard PremiumManager.isFeatureUnlocked(premium.entitlementState) else {
            premium.showPaywall = true
            return
        }
        guard !storage.sessions.isEmpty || !storage.journalEntries.isEmpty else {
            weeklyInsight = "Start chatting and journaling — your personalized insight will appear here after a few days."
            return
        }
        isLoadingInsight = true
        weeklyInsight = await aiService.generateWeeklyInsight(
            sessions: Array(storage.sessions.prefix(7)),
            journal:  Array(storage.journalEntries.prefix(7))
        )
        isLoadingInsight = false
    }
}

struct StreakBannerView: View {

    let currentStreak: Int
    let longestStreak: Int
    let isToday:       Bool

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.orange, .red], startPoint: .top, endPoint: .bottom))
                    .frame(width: 58, height: 58)
                Text("🔥").font(.system(size: 28))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("\(currentStreak) day streak")
                    .font(.title3).fontWeight(.bold)
                Text(isToday ? "You checked in today!" : "Chat today to keep your streak")
                    .font(.caption).foregroundColor(.secondary)
                if longestStreak > 0 {
                    Text("Best: \(dayCount(longestStreak))")
                        .font(.caption2).foregroundColor(.orange)
                }
            }

            Spacer()
        }
        .padding(16)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct MoodChartView: View {

    let dataPoints: [(Date, MoodType)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Mood").font(.headline)

            if dataPoints.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "chart.bar")
                        .font(.system(size: 40)).foregroundColor(.secondary.opacity(0.35))
                    Text("No mood data yet.\nStart chatting to see your trends.")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
            } else {
                Chart {
                    ForEach(Array(dataPoints.enumerated()), id: \.0) { index, point in
                        BarMark(
                            x: .value("Entry", index),
                            y: .value("Score", point.1.score)
                        )
                        .foregroundStyle(point.1.color.gradient)
                        .cornerRadius(5)
                        .annotation(position: .top) {
                            Text(point.1.emoji).font(.system(size: 10))
                        }
                    }
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...5)
                .chartYAxis {
                    AxisMarks(values: [1, 3, 5]) { val in
                        AxisValueLabel {
                            if let v = val.as(Int.self) {
                                Text(v == 5 ? "😊" : v == 3 ? "😐" : "😤").font(.caption2)
                            }
                        }
                        AxisGridLine()
                    }
                }
                .frame(height: 150)
            }
        }
        .padding(16)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct WeeklyInsightCard: View {

    let insight:    String
    let isLoading:  Bool
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Weekly Insight", systemImage: "sparkles").font(.headline)
                Spacer()
                Button(action: onGenerate) {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline).foregroundColor(.secondary)
                }
                .disabled(isLoading)
            }

            if isLoading {
                HStack { Spacer(); ProgressView(); Spacer() }.frame(height: 50)
            } else if insight.isEmpty {
                VStack(spacing: 10) {
                    Text("Tap the refresh button above to generate your personalized weekly emotional summary.")
                        .font(.subheadline).foregroundColor(.secondary)
                    Button("Generate Insight", action: onGenerate)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                }
            } else {
                Text(insight).font(.subheadline).foregroundColor(.primary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

//*======================================================================*//
// MARK: - Guided Exercises View
//*======================================================================*//

struct GuidedExercisesView: View {

    enum ExerciseType: String, CaseIterable, Identifiable {
        case breathing = "Paced Breathing"
        case grounding = "5-4-3-2-1 Grounding"
        case cbt       = "Reframe Your Thoughts"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .breathing: return "lungs.fill"
            case .grounding: return "hand.raised.fill"
            case .cbt:       return "brain.head.profile"
            }
        }

        var color: Color {
            switch self {
            case .breathing: return .teal
            case .grounding: return .green
            case .cbt:       return .purple
            }
        }

        var subtitle: String {
            switch self {
            case .breathing: return "Gentle, steady breathing at a pace you choose"
            case .grounding: return "Anchor yourself to the present moment"
            case .cbt:       return "Challenge and reframe negative thoughts"
            }
        }
    }

    @State private var selectedExercise: ExerciseType?

    var body: some View {
        NavigationView {
            List(ExerciseType.allCases) { exercise in
                Button { selectedExercise = exercise } label: {
                    HStack(spacing: 16) {
                        ZStack {
                            Circle().fill(exercise.color.opacity(0.15)).frame(width: 52, height: 52)
                            Image(systemName: exercise.icon).font(.system(size: 22)).foregroundColor(exercise.color)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(exercise.rawValue).font(.subheadline).fontWeight(.semibold).foregroundColor(.primary)
                            Text(exercise.subtitle).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                .premiumLocked()
            }
            .navigationTitle("Exercises")
            .sheet(item: $selectedExercise) { exercise in
                switch exercise {
                case .breathing: BreathingExerciseView()
                case .grounding: GroundingExerciseView()
                case .cbt:       CBTExerciseView()
                }
            }
        }
    }
}

// MARK: Paced Breathing
// A fixed timer (BreathingSession.swift). The optional microphone only shows "Breathing activity detected";
// it never changes the timer. Pause, Resume and End are always on screen while a session runs.

struct BreathingExerciseView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @StateObject private var model = BreathingSessionModel()
    @State private var showGuide = false      // the "How it works" guide (BreathingGuide.swift)
    @State private var guideChecked = false
    @State private var reviewTask: Task<Void, Never>?   // the 1.5 s wait before the rating request

    /// While the session waits up to 1 s for the last breath (decision 12), the last phase's word, not "Well done".
    private var display: BreathingDisplay {
        BreathingDisplay(plan: model.plan, elapsed: model.displayElapsed, reduceMotion: reduceMotion)
    }

    private var inSession: Bool { model.status == .running || model.status == .paused }

    var body: some View {
        NavigationView {
            Group {
                if showGuide {
                    // Only reachable while no session runs (BreathingGuide.buttonShown, and the first open).
                    BreathingGuideView(onClose: closeGuide).padding(24)
                } else {
                    exercise
                }
            }
            .navigationTitle("Breathing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if BreathingGuide.buttonShown(status: model.status, guideShowing: showGuide) {
                        Button(BreathingGuide.buttonTitle) {
                            withAnimation(.easeInOut(duration: 0.25)) { showGuide = true }
                        }
                        .accessibilityIdentifier("breathingHowItWorks")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { model.end(); dismiss() }
                }
            }
            .sheet(isPresented: $model.showMicExplainer) { micExplainer }
            // Joel, 2026-12-11: a session with detection on that did not count says so in a pop-up as well.
            .alert(BreathingCopy.sessionEnded, isPresented: $model.showNotCountedNotice) {
                Button("OK", role: .cancel) { model.showNotCountedNotice = false }
            } message: {
                Text(BreathingCopy.notCounted)
            }
            .task(id: model.status) {
                // The fixed timer: ten ticks a second while running, nothing else moves it.
                while model.status == .running, !Task.isCancelled {
                    announce(model.tick())
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            .onChange(of: model.status) { _, status in
                if status == .finished { finished() } else { reviewTask?.cancel() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.pause() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw == AVAudioSession.InterruptionType.began.rawValue { model.pause() }
            }
            // Decision 5 (revision 5): wired headphones plugged in or out mid-session switch the microphone; the
            // session pauses, as for a phone call, and learns the quiet level again on Resume. Posted off the main
            // thread, so it is moved there first.
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in
                model.audioRouteChanged()
            }
        }
        // On the NavigationView, not the Group inside it: a Group passes onAppear and onDisappear to each child, so
        // switching between the guide and the exercise would re-run them (the guide closed itself on the simulator).
        .onAppear {
            // Once per opening of Breathing, and on the first opening only.
            guard !guideChecked else { return }
            guideChecked = true
            showGuide = BreathingGuide.showsOnOpen()
        }
        .onDisappear {
            reviewTask?.cancel()
            model.end()
        }
    }

    /// Skip or Got it on the guide: it is not shown on open again.
    private func closeGuide() {
        BreathingGuide.markSeen()
        withAnimation(.easeInOut(duration: 0.25)) { showGuide = false }
    }

    private var exercise: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    // The picked coach (BreathingCoach.swift) speaks the timer's cues; the portrait glows while
                    // a line plays. The Voice switch mutes or unmutes without stopping the timer.
                    breathingCircle
                        .id("breathingTop")

                    if inSession {
                        if model.micAssistOn { activityLine }
                    }
                    // Decision 14: why it paused, only for a microphone change. Clears on Resume.
                    if model.status == .paused && model.micChangedWhilePaused {
                        Text(BreathingCopy.micChanged)
                            .font(.subheadline).foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("breathingMicChanged")
                    }
                    #if DEBUG
                    // `-breathDetectLog` test builds only: the numbers-only detection CSV (BreathingDetectLog.swift).
                    if BreathingDetectLog.requested, !inSession, let url = model.detectLogURL {
                        ShareLink(item: url) { Label("Share detection log", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("breathingDetectLogShare")
                    }
                    #endif
                    // Option A (2026-12-08): a session with detection on that did not count. On screen only. Since
                    // 2026-12-11 a calm note that nothing was saved, in place of the not-detected message.
                    if model.status == .finished && !model.sessionCounted {
                        Text(BreathingCopy.notCounted)
                            .font(.subheadline).foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("breathingNotCounted")
                    }
                    // Natural breathing already shows the time left inside the circle.
                    if inSession && model.plan.pace != .natural {
                        Text("\(BreathingDisplay.clock(seconds: model.plan.secondsLeftInSession(at: model.elapsed))) left")
                            .font(.subheadline.monospacedDigit()).foregroundColor(.secondary)
                            .accessibilityLabel("\(BreathingDisplay.spoken(seconds: model.plan.secondsLeftInSession(at: model.elapsed))) left")
                    }

                    // The breathing streak (round 3, restored 2026-12-08): before a session and after one ends.
                    // The milestone badge has its own card now (2026-12-08), so the streak line no longer repeats it.
                    if !inSession {
                        Text(BreathingCopy.streakLine(days: model.streakDays, badge: nil))
                            .font(.subheadline).fontWeight(.semibold).foregroundColor(.teal)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("breathingStreak")
                    }

                    // Rewards (Joel, 2026-12-08): the milestone badge and the before-and-after mood check. Setup and
                    // finished screens only; nothing here reaches the timer, and the mood answers are never saved.
                    if model.status == .finished, let days = model.newBadge {
                        milestoneBadge(days)
                    }
                    if model.asksMoodBefore {
                        moodCheck(question: BreathingCopy.moodBeforeQuestion, hint: BreathingCopy.moodHint,
                                  picked: model.moodBefore, id: "breathingMoodBefore") { model.pickMoodBefore($0) }
                    }
                    if model.asksMoodAfter {
                        moodCheck(question: BreathingCopy.moodAfterQuestion, hint: nil,
                                  picked: model.moodAfter, id: "breathingMoodAfter") { model.pickMoodAfter($0) }
                        if let change = model.moodChange {
                            Text(change.line)
                                .font(.subheadline).fontWeight(.semibold).foregroundColor(.teal)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("breathingMoodChange")
                        }
                    }

                    controls

                    // The figure (BreathingAirflow.swift), below the controls so Pause and End stay put: the
                    // real-breathing video on the session clock (Joel, 2026-12-07: Standard at normal speed, Slower at
                    // 0.75x, Natural a plain loop). On Standard and Slower the airflow line and the 3D lungs
                    // (BreathingLungs3D.swift) sit on top and follow the cue timer; Natural has no in and out to show.
                    if inSession {
                        BreathingAirflowPanel(airflow: model.airflow(reduceMotion: reduceMotion), reduceMotion: reduceMotion,
                                              airflowAt: { model.airflow(at: $0, reduceMotion: reduceMotion) },
                                              lungsAir: model.lungsAir(reduceMotion: reduceMotion),
                                              paused: model.status == .paused,
                                              pace: model.plan.pace,
                                              videoTime: BreathingFigure.videoTime(plan: model.plan, elapsed: model.elapsed,
                                                                                   reduceMotion: reduceMotion),
                                              videoPlaying: BreathingFigure.videoPlays(plan: model.plan, elapsed: model.elapsed,
                                                                                       running: model.status == .running,
                                                                                       reduceMotion: reduceMotion))
                    }

                    if !inSession { options }

                    Text(BreathingCopy.safety)
                        .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("breathingSafety")
                }
                .padding(24)
            }
            // The "Microphone on" bar and the coach bar are pinned under the navigation bar, outside the scroll
            // view, stacked one above the other (2026-12-08: the mic bar used to scroll and slide under the coach
            // bar). The solid background keeps scrolled content from showing through either bar.
            .safeAreaInset(edge: .top, spacing: 0) {
                let coach = (inSession || model.status == .finished) ? model.coach : nil
                if model.micActive || coach != nil {
                    VStack(spacing: 8) {
                        if model.micActive { micIndicator }
                        if let coach { coachBar(coach) }
                    }
                    .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 8)
                    .background(Color(.systemBackground))
                }
            }
            // A session starts at the top, so the circle is never half under the pinned bars after scrolling down
            // to the options on the setup screen.
            .onChange(of: inSession) { _, started in
                if started { proxy.scrollTo("breathingTop", anchor: .top) }
            }
        }
    }

    // MARK: Pieces

    private var breathingCircle: some View {
        let showing = inSession || model.status == .finished
        // A finished session that did not count (Option A) never says "Well done".
        let uncounted = model.status == .finished && !model.sessionCounted
        let label = model.status == .paused ? BreathingCopy.paused
                  : model.status == .setup ? BreathingCopy.ready
                  : model.status == .finished ? model.finishTitle : display.label
        let symbol = model.status == .paused ? "pause.circle"
                   : model.status == .setup ? "circle"
                   : uncounted ? "stop.circle" : display.symbol
        return ZStack {
            // Revision 2 (2026-12-11): drawn every frame from the session clock (model.circleScale(at:)), so each
            // breath grows or shrinks in one smooth movement over its whole phase. It used to follow the 10 Hz tick
            // with 0.1 s straight-line slides and moved in steps. Paused or under Reduce Motion it stays still.
            TimelineView(.animation(paused: model.status != .running || reduceMotion)) { context in
                let scale = showing ? model.circleScale(at: context.date, reduceMotion: reduceMotion) : 1
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [.teal.opacity(0.25), .blue.opacity(0.25)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 190, height: 190)
                        .scaleEffect(scale)
                    Circle()
                        .stroke(Color.teal.opacity(0.5), lineWidth: 2)
                        .frame(width: 190, height: 190)
                        .scaleEffect(scale)
                }
            }
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2).foregroundColor(.teal)
                Text(label).font(.title2).fontWeight(.semibold).multilineTextAlignment(.center)
                if inSession && model.status == .running && !model.awaitingLastBreath {
                    Text(model.plan.pace == .natural && display.phase == .natural
                         ? BreathingDisplay.clock(seconds: display.countdown) : "\(display.countdown)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundColor(.secondary)
                } else if model.status == .finished && model.sessionCounted {
                    Text(BreathingCopy.finishedDetail).font(.caption).foregroundColor(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 160)
                }
            }
        }
        .frame(width: 290, height: 290)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Breathing")
        .accessibilityValue(model.status == .running && !model.awaitingLastBreath ? display.accessibilityValue : label)
        .accessibilityIdentifier("breathingCircle")
    }

    private var micIndicator: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill").foregroundColor(.orange)
            Text(BreathingCopy.micOn).font(.subheadline).fontWeight(.semibold)
            Spacer()
            Button(BreathingCopy.micTurnOff) { model.setMicAssist(false) }
                .font(.subheadline)
                .accessibilityLabel("Turn off the microphone")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Capsule().fill(Color.orange.opacity(0.12)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breathingMicIndicator")
    }

    /// The coach while a session runs: portrait (glowing while speaking), name, and the Voice switch. Since option B
    /// (2026-12-08) the coach speaks with detection on too, so there is no "voice is off" note any more.
    private func coachBar(_ coach: BreathingVoiceChoice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                BreathingCoachPortrait(coach: coach, size: 40, speaking: model.coachSpeaking)
                Text(coach.coachName).font(.subheadline).fontWeight(.semibold)
                    .accessibilityIdentifier("breathingCoachName")
                Spacer()
                Toggle(isOn: $model.voiceOn) {
                    Label("Voice", systemImage: model.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.subheadline)
                }
                .fixedSize()
                .tint(.teal)
                .accessibilityIdentifier("breathingVoiceToggle")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.08)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breathingCoachBar")
    }

    /// Pick first (round 3): nothing is preselected; last visit's coach is marked "Last time". Optional.
    private var coachPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(BreathingCoachScript.pickQuestion).font(.subheadline).fontWeight(.semibold)
                .accessibilityIdentifier("breathingPickCoachQuestion")
            HStack(spacing: 12) {
                ForEach(BreathingVoiceChoice.allCases) { coach in
                    let picked = model.coach == coach
                    Button { model.pickCoach(coach) } label: {
                        VStack(spacing: 6) {
                            BreathingCoachPortrait(coach: coach, size: 56)
                            Text(coach.coachName).font(.subheadline).fontWeight(.semibold).foregroundColor(.primary)
                            Text(coach.voiceDescription).font(.caption2).foregroundColor(.secondary)
                            Text(BreathingCoachScript.lastTimeLabel)
                                .font(.caption2).fontWeight(.semibold).foregroundColor(.teal)
                                .opacity(model.lastCoach == coach && model.coach == nil ? 1 : 0)
                        }
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(picked ? 0.16 : 0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(picked ? Color.teal : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(coach.coachName), \(coach.voiceDescription.lowercased())"
                                        + (model.lastCoach == coach && model.coach == nil ? ", your choice last time" : ""))
                    .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("breathingPick\(coach.coachName)")
                }
            }
            Text(BreathingCoachScript.pickHint).font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let coach = model.coach {
                Toggle(isOn: $model.voiceOn) {
                    Label(BreathingCoachScript.voiceToggleTitle, systemImage: model.voiceOn ? "speaker.wave.2" : "speaker.slash")
                        .font(.subheadline).fontWeight(.semibold)
                }
                .tint(.teal)
                .accessibilityIdentifier("breathingVoiceToggle")
                if model.voiceOn && model.coachVoiceIsBasic {
                    Text(BreathingCoachScript.betterVoiceTip(for: coach))
                        .font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("breathingBetterVoiceTip")
                }
            }
        }
    }

    /// The badge for a session that reached 7, 14, 21 or 30 days in a row (BreathingStreak.milestones).
    private func milestoneBadge(_ days: Int) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "medal.fill").font(.system(size: 34)).foregroundColor(.orange)
                .accessibilityHidden(true)
            Text(BreathingCopy.milestoneBadge(days)).font(.headline)
            Text(BreathingCopy.milestoneLine(days)).font(.subheadline).foregroundColor(.secondary)
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.orange.opacity(0.1)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("breathingMilestoneBadge")
    }

    /// One row of the app's moods (the journal's order) under a question. Tapping a mood picks it.
    private func moodCheck(question: String, hint: String?, picked: MoodType?, id: String,
                           pick: @escaping (MoodType) -> Void) -> some View {
        VStack(spacing: 10) {
            Text(question).font(.subheadline).fontWeight(.semibold)
            HStack(spacing: 8) {
                ForEach(BreathingSessionModel.moodChoices, id: \.self) { mood in
                    let selected = picked == mood
                    Button { pick(mood) } label: {
                        VStack(spacing: 4) {
                            Text(mood.emoji).font(.title2)
                            Text(mood.rawValue).font(.caption2).fontWeight(.semibold).foregroundColor(.primary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 12)
                            .fill(selected ? mood.color.opacity(0.2) : Color.secondary.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? mood.color : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(mood.rawValue)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("\(id)\(mood.rawValue)")
                }
            }
            if let hint {
                Text(hint).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    /// Light feedback: a sign when activity is noticed and, after a Breathe in or Breathe out phase with none
    /// (Joel, 2026-12-07), the not-detected message in the same place. Both are always laid out, so showing one never
    /// moves Pause and End. The message is on screen only: no VoiceOver announcement is posted for it.
    private var activityLine: some View {
        ZStack {
            Text(BreathingCopy.notDetected)
                .font(.subheadline).foregroundColor(.orange)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(model.breathNotDetected ? 1 : 0)
                .accessibilityHidden(!model.breathNotDetected)
                .accessibilityIdentifier("breathingNotDetected")
            Label(BreathingCopy.detected, systemImage: "waveform")
                .font(.subheadline).foregroundColor(.teal)
                .opacity(model.activityDetected ? 1 : 0)
                .accessibilityHidden(!model.activityDetected)
                .accessibilityIdentifier("breathingActivity")
        }
        .animation(.easeInOut(duration: 0.2), value: model.activityDetected)
        .animation(.easeInOut(duration: 0.2), value: model.breathNotDetected)
    }

    @ViewBuilder private var controls: some View {
        switch model.status {
        case .setup, .finished:
            Button { model.start() } label: {
                Text(model.status == .finished ? "Start again" : "Start")
                    .fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.teal).controlSize(.large)
            .accessibilityIdentifier("breathingStart")
        case .running, .paused:
            HStack(spacing: 12) {
                Button {
                    if model.status == .running {
                        model.pause()
                        announce(text: BreathingCopy.paused)
                    } else {
                        model.resume()
                    }
                } label: {
                    Label(model.status == .running ? "Pause" : "Resume",
                          systemImage: model.status == .running ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.teal).controlSize(.large)
                .accessibilityIdentifier("breathingPauseResume")
                Button { model.end() } label: {
                    Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.secondary).controlSize(.large)
                .accessibilityIdentifier("breathingEnd")
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(BreathingCopy.title).font(.headline)
            Text(BreathingCopy.intro).font(.subheadline).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Pace", selection: $model.pace) {
                ForEach(BreathingPace.allCases) { pace in Text(pace.title).tag(pace) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("breathingPace")
            Text(model.pace.summary).font(.caption).foregroundColor(.secondary)

            Divider()

            coachPicker

            Divider()

            Toggle(isOn: Binding(get: { model.micAssistOn }, set: { model.setMicAssist($0) })) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(BreathingCopy.micToggleTitle, systemImage: "mic").font(.subheadline).fontWeight(.semibold)
                    Text(BreathingCopy.micToggleDetail).font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(.teal)
            .accessibilityIdentifier("breathingMicToggle")

            // Joel, 2026-12-11: where the phone goes for detection (near the face, never on the body).
            if model.micAssistOn {
                Label(BreathingCopy.micPlacement, systemImage: "iphone")
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("breathingMicPlacement")
            }

            if BreathingSound.optionVisible {
                Toggle(isOn: $model.soundOn) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(BreathingCopy.soundToggleTitle, systemImage: "headphones")
                            .font(.subheadline).fontWeight(.semibold)
                        Text(BreathingCopy.soundToggleDetail).font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(.teal)
                .accessibilityIdentifier("breathingSoundToggle")
            }

            if let notice = model.micNotice {
                VStack(alignment: .leading, spacing: 6) {
                    Text(notice == .denied ? BreathingCopy.deniedNotice : BreathingCopy.unavailableNotice)
                        .font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if notice == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button(BreathingCopy.openSettings) { openURL(url) }.font(.caption)
                    }
                }
                .accessibilityIdentifier("breathingMicNotice")
            }
        }
        .padding(16)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var micExplainer: some View {
        VStack(spacing: 18) {
            Image(systemName: "mic.circle").font(.system(size: 44)).foregroundColor(.teal)
            Text(BreathingCopy.explainerTitle).font(.title3).fontWeight(.bold)
            Text(BreathingCopy.explainerBody).font(.subheadline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { Task { await model.confirmMicExplainer() } } label: {
                Text(BreathingCopy.explainerContinue).fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.teal).controlSize(.large)
            .accessibilityIdentifier("breathingMicContinue")
            Button(BreathingCopy.explainerNotNow) { model.declineMicExplainer() }
                .accessibilityIdentifier("breathingMicNotNow")
        }
        .padding(24)
        .presentationDetents([.medium, .large])
    }

    // MARK: Helpers

    /// VoiceOver hears each phase half a second before it starts ("Breathe in, 3 seconds"), unless the coach is
    /// already saying it, so the two voices never talk over each other.
    private func announce(_ cues: [BreathingCue]) {
        guard let cue = cues.last, !model.coachVoiceActive else { return }
        announce(text: cue.announcement)
    }

    private func announce(text: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    private func finished() {
        // A session that did not count (Option A) gets no closing line and no review request; VoiceOver hears the
        // circle's "Session ended" title only (the not-detected message is never announced).
        guard model.sessionCounted else {
            announce(text: BreathingCopy.sessionEnded)
            return
        }
        if !model.coachVoiceActive { announce(text: BreathingCoachScript.closingLine) }
        // A calm, finished moment: let it land, then maybe ask. Cancelled if closed or restarted (reviewTask).
        reviewTask?.cancel()
        reviewTask = ReviewPromptDelay.start(afterNanoseconds: 1_500_000_000,
                                             stillWanted: { model.status == .finished }) {
            ReviewPrompt.askIfEligible { requestReview() }
        }
    }
}

// MARK: 5-4-3-2-1 Grounding

struct GroundingExerciseView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @State private var step = 0

    private let steps: [(Int, String, String, Color)] = [
        (5, "See",   "Name 5 things you can see right now",         .blue),
        (4, "Touch", "Name 4 things you can physically feel",       .teal),
        (3, "Hear",  "Name 3 things you can hear around you",       .green),
        (2, "Smell", "Name 2 things you can smell right now",       .orange),
        (1, "Taste", "Name 1 thing you can taste",                  .purple)
    ]

    var body: some View {
        NavigationView {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    if step < steps.count {
                        let s = steps[step]
                        VStack(spacing: 20) {
                            Spacer(minLength: 16)
                            ZStack {
                                Circle().fill(s.3.opacity(0.15)).frame(width: 110, height: 110)
                                Text("\(s.0)").font(.system(size: 52, weight: .bold)).foregroundColor(s.3)
                            }
                            VStack(spacing: 10) {
                                Text(s.1).font(.title).fontWeight(.bold)
                                Text(s.2)
                                    .font(.body).foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 24)
                            }
                            Spacer(minLength: 16)
                            Button(step < steps.count - 1 ? "Next →" : "Finish") {
                                withAnimation { step += 1 }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                            .background(s.3).foregroundColor(.white).fontWeight(.semibold)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .padding(.horizontal, 28).padding(.bottom, 24)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        VStack(spacing: 20) {
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 72)).foregroundColor(.green)
                            Text("Grounded!").font(.largeTitle).fontWeight(.bold)
                                .task {
                                    // Cancelled when the view goes away, so a closed screen never asks.
                                    guard (try? await Task.sleep(nanoseconds: 1_500_000_000)) != nil else { return }
                                    ReviewPrompt.askIfEligible { requestReview() }
                                }
                            Text("You're present, safe, and connected to this moment.")
                                .font(.body).foregroundColor(.secondary)
                                .multilineTextAlignment(.center).padding(.horizontal, 28)
                            Spacer()
                            Button("Close") { dismiss() }
                                .frame(maxWidth: .infinity).padding(.vertical, 16)
                                .background(Color.green).foregroundColor(.white).fontWeight(.semibold)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .padding(.horizontal, 28).padding(.bottom, 24)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .navigationTitle("5-4-3-2-1 Grounding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
            }
        }
    }
}

// MARK: CBT Thought Reframing

struct CBTExerciseView: View {

    @Environment(\.dismiss) private var dismiss
    @State private var thought   = ""
    @State private var evidence  = ""
    @State private var reframe   = ""
    @State private var step      = 0
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Cognitive Reframing").font(.headline)
                        Text("Work through a negative thought in 3 steps.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Step 1 — The Thought") {
                    TextField("What's the negative thought bothering you?", text: $thought, axis: .vertical)
                        .lineLimit(3...5)
                        .focused($isFieldFocused)
                }

                if step >= 1 {
                    Section("Step 2 — Challenge It") {
                        TextField("What evidence contradicts this thought? What would you tell a friend?", text: $evidence, axis: .vertical)
                            .lineLimit(3...5)
                            .focused($isFieldFocused)
                    }
                }

                if step >= 2 {
                    Section("Step 3 — Reframe") {
                        TextField("Write a more balanced, compassionate version of the thought…", text: $reframe, axis: .vertical)
                            .lineLimit(3...5)
                            .focused($isFieldFocused)
                    }
                }

                Section {
                    if step < 2 {
                        Button("Next Step →") { withAnimation { step += 1 } }
                            .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                            .disabled((step == 0 && thought.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ||
                                      (step == 1 && evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    } else {
                        Button("Save to Journal") {
                            StorageManager.shared.saveJournalEntry(
                                JournalEntry(
                                    mood: .neutral,
                                    reflection: "Thought: \(thought)\n\nChallenge: \(evidence)\n\nReframe: \(reframe)"
                                )
                            )
                            dismiss()
                        }
                        .foregroundColor(.green)
                        .disabled(reframe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle("Reframe Thoughts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isFieldFocused = false }
                }
            }
        }
    }
}

//*======================================================================*//
// MARK: - Premium Paywall View
//*======================================================================*//

struct PremiumPaywallView: View {

    @ObservedObject private var premium = PremiumManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isPurchasing = false
    @State private var isRestoring  = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 28) {

                    // Header
                    VStack(spacing: 14) {
                        BrainLogoView(size: 80)
                        Text("Jabe Premium")
                            .font(.largeTitle).fontWeight(.bold)

                        if premium.isInTrial {
                            HStack {
                                Image(systemName: "clock.fill").foregroundColor(.orange)
                                Text("\(dayCount(premium.trialDaysRemaining)) left in your free trial")
                                    .fontWeight(.medium)
                            }
                            .font(.subheadline)
                            .foregroundColor(.orange)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Color.orange.opacity(0.12))
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.top, 24)

                    // Features list
                    VStack(alignment: .leading, spacing: 18) {
                        paywallRow(icon: "clock.fill",         color: .blue,   title: "Chat History",       sub: "Save and revisit every conversation")
                        paywallRow(icon: "book.fill",          color: .green,  title: "Journal + Export",   sub: "Write entries and export as text")
                        paywallRow(icon: "chart.bar.fill",     color: .purple, title: "Mood Insights",      sub: "Track emotional patterns over time")
                        paywallRow(icon: "lungs.fill",         color: .teal,   title: "Guided Exercises",   sub: "Breathing, grounding, and CBT tools")
                        paywallRow(icon: "mic.fill",           color: .red,    title: "Voice Input",        sub: "Speak your thoughts instead of typing")
                        paywallRow(icon: "sparkles",           color: .orange, title: "AI Weekly Insights", sub: "Personalized weekly emotional summary")
                    }
                    .padding(.horizontal, 24)

                    // Purchase
                    VStack(spacing: 12) {
                        if premium.entitlementState == .purchased {
                            // There is nothing left to sell, so say so. Without this the
                            // "$3.99" button stayed on screen after a completed purchase and
                            // people tapped it again — StoreKit no-ops silently on an
                            // already-owned non-consumable, so nothing happened.
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                Text("Premium Unlocked").fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color.green.opacity(0.15))
                            .foregroundColor(.green)
                            .clipShape(RoundedRectangle(cornerRadius: 14))

                            Text("Thank you — every feature above is yours for good.")
                                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                        } else {
                            Button {
                                Task { isPurchasing = true; await premium.purchase(); isPurchasing = false }
                            } label: {
                                Group {
                                    if isPurchasing {
                                        ProgressView().tint(.white)
                                    } else {
                                        Text("Unlock for \(premium.product?.displayPrice ?? "$3.99")")
                                        .fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    LinearGradient(
                                        colors: [Color(red: 0.62, green: 0.22, blue: 0.98),
                                                 Color(red: 0.38, green: 0.12, blue: 0.78)],
                                        startPoint: .leading, endPoint: .trailing
                                    )
                                )
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .disabled(isPurchasing)

                            Text("One-time purchase · No subscription · No recurring charges")
                                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                        }

                        Button {
                            Task { isRestoring = true; await premium.restorePurchases(); isRestoring = false }
                        } label: {
                            Group {
                                if isRestoring { ProgressView() }
                                else           { Text("Restore Purchase") }
                            }
                            .font(.caption).foregroundColor(.secondary)
                        }
                        .disabled(isRestoring)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 36)
                }
                .alert(
                    "Purchase Failed",
                    isPresented: Binding(
                        get: { premium.purchaseError != nil },
                        set: { if !$0 { premium.purchaseError = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { premium.purchaseError = nil }
                } message: {
                    Text(premium.purchaseError ?? "")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { Button("Close") { dismiss() } }
            }
        }
        // Deliberately no auto-dismiss. The old rule watched isPremium, which is already
        // true throughout the trial and stays true after buying, so it never fired for
        // anyone who purchased during their first seven days — they paid and the paywall
        // sat there unchanged. Confirming in place also keeps Restore Purchase reachable,
        // which vanishes the instant the sheet closes.
    }

    @ViewBuilder
    private func paywallRow(icon: String, color: Color, title: String, sub: String) -> some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(color.opacity(0.15)).frame(width: 46, height: 46)
                Image(systemName: icon).font(.system(size: 18)).foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).fontWeight(.semibold)
                Text(sub).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: "checkmark").font(.caption).foregroundColor(.green)
        }
    }
}

//*======================================================================*//
// MARK: - Main Tab View
//*======================================================================*//

//*======================================================================*//
// MARK: - Premium Gate
//*======================================================================*//

// Blurs a premium surface and routes taps to the paywall when the user is not
// entitled. Trial users ARE entitled, so nothing changes for them — the blur only
// appears once a trial expires without a purchase.
//
// The content gets allowsHitTesting(false) rather than disabled(true): disabled
// propagates through the environment and would swallow the overlay's own taps.
private struct PremiumLock: ViewModifier {

    @ObservedObject private var premium = PremiumManager.shared

    func body(content: Content) -> some View {
        if PremiumManager.isFeatureUnlocked(premium.entitlementState) {
            content
        } else {
            content
                .blur(radius: 6)
                .allowsHitTesting(false)
                .overlay {
                    Button { premium.showPaywall = true } label: {
                        Color.clear
                            .contentShape(Rectangle())
                            .overlay(PremiumLockBadge())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("premiumLock")
                    .accessibilityLabel("Premium feature. Tap to unlock.")
                }
        }
    }
}

struct PremiumLockBadge: View {
    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(.white)
            .padding(9)
            .background(Circle().fill(Color(red: 0.52, green: 0.22, blue: 0.88)))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
    }
}

extension View {
    // Marks a view as premium. No-op for entitled users.
    func premiumLocked() -> some View { modifier(PremiumLock()) }
}

struct MainTabView: View {

    @ObservedObject private var premium = PremiumManager.shared
    @AppStorage("colorSchemePreference") private var colorSchemePreference = "system"

    private var preferredScheme: ColorScheme? {
        switch colorSchemePreference {
        case "light": return .light
        case "dark":  return .dark
        default:      return nil
        }
    }

    var body: some View {
        TabView {
            ContentView()
                .tabItem { Label("Chat",      systemImage: "bubble.left.and.bubble.right.fill") }
            InsightsView()
                .tabItem { Label("Insights",  systemImage: "chart.bar.fill") }
            GuidedExercisesView()
                .tabItem { Label("Exercises", systemImage: "lungs.fill") }
            JournalView()
                .tabItem { Label("Journal",   systemImage: "book.fill") }
            SettingsView()
                .tabItem { Label("Settings",  systemImage: "gearshape.fill") }
        }
        .tint(Color(red: 0.52, green: 0.22, blue: 0.88))
        .preferredColorScheme(preferredScheme)
        // Presented here, not in SettingsView: showPaywall is a flag on the shared
        // PremiumManager, but a sheet only presents from the hierarchy it is attached
        // to. While it lived in Settings, every gated feature in the other four tabs
        // could set the flag and show nothing at all.
        .sheet(isPresented: $premium.showPaywall) { PremiumPaywallView() }
    }
}

//*======================================================================*//
// MARK: - Brain Logo
//*======================================================================*//

struct BrainLogoView: View {

    var size: CGFloat = 80

    var body: some View {

        ZStack {
            brainCircle(color: Color(red: 0.85, green: 0.18, blue: 0.12), w: 0.70, ox:  0.02, oy: -0.18)
            brainCircle(color: Color(red: 0.90, green: 0.58, blue: 0.05), w: 0.58, ox: -0.26, oy: -0.02)
            brainCircle(color: Color(red: 0.12, green: 0.50, blue: 0.18), w: 0.62, ox: -0.16, oy:  0.22)
            brainCircle(color: Color(red: 0.08, green: 0.62, blue: 0.58), w: 0.70, ox:  0.12, oy:  0.18)
            brainCircle(color: Color(red: 0.22, green: 0.48, blue: 0.88), w: 0.52, ox:  0.28, oy:  0.04)
            brainCircle(color: Color(red: 0.48, green: 0.14, blue: 0.72), w: 0.50, ox:  0.24, oy: -0.22)
            brainCircle(color: Color(red: 0.88, green: 0.28, blue: 0.52), w: 0.32, ox:  0.04, oy: -0.04)
        }
        .mask(
            Image(systemName: "brain")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        )
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func brainCircle(color: Color, w: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        Circle()
            .fill(color.opacity(0.88))
            .frame(width: size * w, height: size * w)
            .offset(x: size * ox, y: size * oy)
    }
}

//*======================================================================*//
// MARK: - Holographic Brain (Splash Only)
//*======================================================================*//

struct HolographicBrainView: View {

    var size: CGFloat = 120

    @State private var huePhase:   Double  = 0
    @State private var glowScale:  CGFloat = 0.85
    @State private var shimmerX:   CGFloat = -0.5
    @State private var lightAlpha: [Double] = [0, 0, 0]
    @State private var tick:       Int     = 0

    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {

            // Pulsing glow halos
            ForEach(0..<3, id: \.self) { i in
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(hue: hmod(huePhase + Double(i) * 0.15),
                                      saturation: 0.9, brightness: 1.0).opacity(0.25),
                                .clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: size * (0.55 + CGFloat(i) * 0.20)
                        )
                    )
                    .frame(
                        width:  size * (1.5 + CGFloat(i) * 0.40),
                        height: size * (1.3 + CGFloat(i) * 0.35)
                    )
                    .scaleEffect(glowScale + CGFloat(i) * 0.04)
                    .blur(radius: 8 + CGFloat(i) * 4)
            }

            // Neon lightning arcs
            Canvas { ctx, sz in
                let cx = sz.width / 2
                let cy = sz.height / 2
                let arcs: [(CGPoint, CGPoint, CGPoint)] = [
                    (CGPoint(x: cx - size*0.58, y: cy - size*0.28),
                     CGPoint(x: cx - size*0.32, y: cy - size*0.52),
                     CGPoint(x: cx - size*0.10, y: cy - size*0.20)),
                    (CGPoint(x: cx + size*0.42, y: cy - size*0.38),
                     CGPoint(x: cx + size*0.60, y: cy + size*0.02),
                     CGPoint(x: cx + size*0.36, y: cy + size*0.26)),
                    (CGPoint(x: cx - size*0.20, y: cy + size*0.46),
                     CGPoint(x: cx + size*0.06, y: cy + size*0.64),
                     CGPoint(x: cx + size*0.30, y: cy + size*0.40)),
                ]
                for (i, arc) in arcs.enumerated() {
                    guard lightAlpha[i] > 0.05 else { continue }
                    var p = Path()
                    p.move(to: arc.0)
                    p.addQuadCurve(to: arc.2, control: arc.1)
                    ctx.stroke(
                        p,
                        with: .color(
                            Color(hue: hmod(huePhase + Double(i) * 0.22),
                                  saturation: 0.95, brightness: 1.0)
                                .opacity(lightAlpha[i])
                        ),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                }
            }
            .frame(width: size * 2.4, height: size * 2.4)

            // Holographic brain circles
            ZStack {
                hBrainCircle(hue: hmod(huePhase + 0.00), w: 0.70, ox:  0.02, oy: -0.18)
                hBrainCircle(hue: hmod(huePhase + 0.14), w: 0.58, ox: -0.26, oy: -0.02)
                hBrainCircle(hue: hmod(huePhase + 0.28), w: 0.62, ox: -0.16, oy:  0.22)
                hBrainCircle(hue: hmod(huePhase + 0.42), w: 0.70, ox:  0.12, oy:  0.18)
                hBrainCircle(hue: hmod(huePhase + 0.57), w: 0.52, ox:  0.28, oy:  0.04)
                hBrainCircle(hue: hmod(huePhase + 0.71), w: 0.50, ox:  0.24, oy: -0.22)
                hBrainCircle(hue: hmod(huePhase + 0.85), w: 0.32, ox:  0.04, oy: -0.04)
            }
            .mask(
                Image(systemName: "brain")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            )
            .frame(width: size, height: size)

            // Shimmer sweep (Rectangle masked to brain shape)
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.50), .clear],
                        startPoint: UnitPoint(x: shimmerX - 0.20, y: 0.2),
                        endPoint:   UnitPoint(x: shimmerX + 0.20, y: 0.8)
                    )
                )
                .frame(width: size, height: size)
                .mask(
                    Image(systemName: "brain")
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                )
                .blendMode(.overlay)
        }
        .onReceive(timer) { _ in
            tick     += 1
            huePhase  = hmod(huePhase + 0.006)
            glowScale = CGFloat(0.88 + sin(Double(tick) * 0.18) * 0.07)
            shimmerX += 0.03
            if shimmerX > 1.5 { shimmerX = -0.5 }
            if tick % 4 == 0 {
                for i in 0..<3 { lightAlpha[i] = Double.random(in: 0...0.72) }
            }
        }
    }

    private func hmod(_ v: Double) -> Double {
        let r = v.truncatingRemainder(dividingBy: 1.0)
        return r < 0 ? r + 1.0 : r
    }

    @ViewBuilder
    private func hBrainCircle(hue: Double, w: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        Circle()
            .fill(Color(hue: hue, saturation: 0.85, brightness: 0.95).opacity(0.9))
            .frame(width: size * w, height: size * w)
            .offset(x: size * ox, y: size * oy)
    }
}

//*======================================================================*//
// MARK: - Typewriter Text
//*======================================================================*//

struct TypewriterText: View {

    let fullText:  String
    let speed:     Double

    @State private var displayed  = ""
    @State private var showCursor = true
    @State private var typingDone = false

    private let cursorTimer = Timer
        .publish(every: 0.5, on: .main, in: .common)
        .autoconnect()

    var body: some View {

        HStack(spacing: 2) {
            Text(displayed)
                .font(.system(size: 42, weight: .bold))
                .foregroundColor(.white)
            Rectangle()
                .fill(Color.white)
                .frame(width: 3, height: 42)
                .opacity(typingDone ? 0 : (showCursor ? 1 : 0))
                .animation(.easeInOut(duration: 0.1), value: showCursor)
        }
        .onAppear {
            displayed = ""
            for (i, char) in fullText.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + speed * Double(i)) {
                    displayed += String(char)
                    if displayed.count == fullText.count {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            withAnimation { typingDone = true }
                        }
                    }
                }
            }
        }
        .onReceive(cursorTimer) { _ in showCursor.toggle() }
    }
}

//*======================================================================*//
// MARK: - Splash Screen
//*======================================================================*//

struct SplashScreen: View {

    @State private var showIcon     = false
    @State private var showTitle    = false
    @State private var showSubtitle = false
    @State private var isActive     = false
    @State private var bgHue: Double = 0.70
    @State private var particles: [(CGFloat, CGFloat, CGFloat, Double)] = []

    private let titleText   = "Jabe"
    private let typingSpeed: Double = 0.09
    private let bgTimer = Timer.publish(every: 0.10, on: .main, in: .common).autoconnect()

    var body: some View {

        if isActive {
            MainTabView().transition(.opacity)
        } else {
            ZStack {

                // Slowly shifting gradient background
                LinearGradient(
                    colors: [
                        Color(hue: bgHue, saturation: 0.72, brightness: 0.52),
                        Color(hue: (bgHue + 0.09).truncatingRemainder(dividingBy: 1.0),
                              saturation: 0.88, brightness: 0.28),
                    ],
                    startPoint: .topLeading,
                    endPoint:   .bottomTrailing
                )
                .ignoresSafeArea()

                // Ambient glow orb (fixed size — no GeometryReader needed)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(hue: (bgHue + 0.05).truncatingRemainder(dividingBy: 1.0),
                                      saturation: 0.75, brightness: 0.95).opacity(0.16),
                                .clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 250
                        )
                    )
                    .frame(width: 500, height: 500)
                    .offset(y: -80)
                    .blendMode(.screen)

                // Floating particles via Canvas (fills screen, no GeometryReader)
                Canvas { ctx, sz in
                    for p in particles {
                        let r = p.2 / 2
                        let rect = CGRect(
                            x: sz.width * p.0 - r,
                            y: sz.height * p.1 - r,
                            width: p.2, height: p.2
                        )
                        ctx.fill(Path(ellipseIn: rect),
                                 with: .color(Color.white.opacity(p.3)))
                    }
                }
                .ignoresSafeArea()

                // Main content — direct ZStack child so it is always centered
                VStack(spacing: 20) {
                    HolographicBrainView(size: 120)
                        .frame(width: 288, height: 200)
                        .opacity(showIcon ? 1 : 0)
                        .scaleEffect(showIcon ? 1 : 0.4)
                        .animation(.spring(response: 0.6, dampingFraction: 0.65), value: showIcon)

                    if showTitle {
                        TypewriterText(fullText: titleText, speed: typingSpeed)
                    }

                    Text("Your emotional wellness companion")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.75))
                        .opacity(showSubtitle ? 1 : 0)
                        .offset(y: showSubtitle ? 0 : 8)
                        .animation(.easeOut(duration: 0.6), value: showSubtitle)
                }
            }
            .onReceive(bgTimer) { _ in
                bgHue = (bgHue + 0.002).truncatingRemainder(dividingBy: 1.0)
            }
            .onAppear {
                particles = (0..<20).map { _ in
                    (CGFloat.random(in: 0.05...0.95),
                     CGFloat.random(in: 0.05...0.95),
                     CGFloat.random(in: 2...5),
                     Double.random(in: 0.08...0.32))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showIcon = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showTitle = true }
                let typingDuration = typingSpeed * Double(titleText.count) + 0.8
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + typingDuration) { showSubtitle = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + typingDuration + 1.0) {
                    withAnimation(.easeInOut(duration: 0.8)) { isActive = true }
                }
            }
        }
    }
}

//*======================================================================*//
// MARK: - App Entry
//*======================================================================*//

@main
struct JabeWellnessAIApp: App {

    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if MicBreathSpike.requested {
                MicBreathSpikeView()           // the microphone breath spike, `-breathSpike mic` only (MicBreathSpike.swift)
            } else {
                appContent
            }
            #else
            appContent
            #endif
        }
    }

    @ViewBuilder private var appContent: some View {
        if hasSeenOnboarding {
            SplashScreen()
        } else {
            OnboardingView()
        }
    }
}
