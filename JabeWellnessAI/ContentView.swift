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
import CoreMotion
import SceneKit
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
    let mood:      MoodType?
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
        "wanted to die", "wanting to die",
        // Round 5 (2026-11-17): forms dictation and quick typing produce ("do not", "my self", a hyphen).
        "kill my self", "kill-myself", "do not want to live", "don't want to be alive",
        "do not want to be alive"
    ].map(normalized)

    func containsRisk(_ text: String) -> Bool {
        matchedPhrase(text) != nil
    }

    /// The listed phrase the text matched (for tests and the task log), or nil.
    func matchedPhrase(_ text: String) -> String? {
        let text = Self.normalized(text)
        return Self.riskyKeywords.first { text.contains($0) }?.trimmingCharacters(in: .whitespaces)
    }

    // Lowercases, drops apostrophes of any style (the iPhone keyboard types a curly ’ by default,
    // and many people type none), turns other punctuation and whitespace runs into single spaces,
    // and pads both ends, so phrases match whole words only ("ending it" no longer hits "spending it").
    nonisolated private static func normalized(_ text: String) -> String {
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

    // The mood that occurs most often among the session's tagged messages — not just
    // whichever mood the first tagged message happened to have. Ties go to whichever
    // mood occurred first, so behavior stays stable for short conversations.
    private static func computeDominantMood(_ messages: [ChatMessage]) -> MoodType {
        let moods = messages.compactMap { $0.mood }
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
        sessions.insert(session, at: 0)
        persist(sessions, key: sessionsKey)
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
    static let minInstallDays   = 7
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

    // True while any VoiceInputManager has the microphone open. The breathing voice guide reads it so
    // it never takes the audio session from a live recording. (The session's category stays .record
    // after a recording ends, so the category alone can't tell.) Locked: stopRecording can run on the
    // recognizer's callback queue.
    nonisolated private static let liveLock = NSLock()
    nonisolated(unsafe) private static var liveCount = 0
    nonisolated(unsafe) private var countedLive = false
    nonisolated static var isAnyRecording: Bool { liveLock.withLock { liveCount > 0 } }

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

        Self.liveLock.withLock {
            if !countedLive { countedLive = true; Self.liveCount += 1 }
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
        Self.liveLock.withLock {
            if countedLive { countedLive = false; Self.liveCount -= 1 }
        }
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

    init(session: URLSession = .shared) {
        self.session = session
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

    /// Maps a thrown transport or decoding failure onto the sentence the user actually sees.
    ///
    /// `URLSession` throws when the device is offline or the request times out, and `JSONDecoder`
    /// throws whenever the upstream returns 200 with a body shape that no longer matches. Both
    /// land in `JournalViewModel`'s catch and are appended as Jabe speaking, so a raw
    /// `DecodingError` or `URLError` description would otherwise reach a user in a chat bubble.
    /// Only the offline case is actionable, so only that one gets its own advice.
    static func userFacingError(for error: Error) -> String {
        if error is AttestationError { return verificationFailedMessage }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return offlineMessage
            default:
                return serviceUnavailableMessage
            }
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
        case 429: return "I need a moment to breathe. 🌿 You've sent a lot of messages quickly — please wait about a minute and try again."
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
    static func recentHistory(_ history: [ChatMessage], maxChars: Int) -> [ChatMessage] {
        var kept: [ChatMessage] = []
        var used = 0
        for message in history.reversed() {
            used += message.content.count
            if used > maxChars && !kept.isEmpty { break }
            kept.append(message)
        }
        return kept.reversed()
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

        var (data, response) = try await authorizedData(for: request)

        // A 401 means the cached token was refused (expired early, or the Worker lost the key).
        // Drop it and retry once with a fresh one before surfacing anything to the user.
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            Self.attestation.invalidateToken()
            (data, response) = try await authorizedData(for: request)
        }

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
    private func authorizedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        var request = request
        #if DEBUG && targetEnvironment(simulator)
        request.setValue(Secrets.devBypassSecret, forHTTPHeaderField: "X-Dev-Bypass")
        #else
        let token = try await Self.attestation.validToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        #endif
        return try await session.data(for: request)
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

        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return "" }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody   = jsonData
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        guard var (data, resp) = try? await authorizedData(for: req) else { return "" }
        if (resp as? HTTPURLResponse)?.statusCode == 401 {
            Self.attestation.invalidateToken()
            guard let retry = try? await authorizedData(for: req) else { return "" }
            (data, resp) = retry
        }

        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(GroqResponse.self, from: data)
        else { return "" }

        return decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

//*======================================================================*//
// MARK: - Journal ViewModel
//*======================================================================*//

@MainActor
final class JournalViewModel: ObservableObject {

    @Published var messages:     [ChatMessage] = []
    @Published var currentInput: String        = ""
    @Published var isLoading:    Bool          = false
    @Published var currentMood:  MoodType      = .neutral

    private let sentimentAnalyzer = SentimentAnalyzer()
    private let emotionDetector   = EmotionDetector()
    private let safetyChecker     = SafetyChecker()
    private let aiService         = AIService()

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

        let mood = emotionDetector.detectEmotion(from: text)
        if mood != .neutral { currentMood = mood }

        append(ChatMessage(content: text, isUser: true, mood: currentMood, timestamp: Date()))

        isLoading = true
        defer { isLoading = false }

        let history = messages

        do {
            let reply = try await aiService.send(history: history, mood: mood)
            append(ChatMessage(content: reply, isUser: false, mood: nil, timestamp: Date()))
            haptic(.success)
            StreakManager.shared.recordCheckIn()
        } catch {
            append(ChatMessage(content: AIService.userFacingError(for: error), isUser: false, mood: nil, timestamp: Date()))
            haptic(.error)
        }
    }

    func newChat() {
        guard !messages.isEmpty else { return }
        StorageManager.shared.saveSession(ChatSession(messages: messages))
        withAnimation(.easeInOut(duration: 0.25)) { messages = [] }
        currentMood  = .neutral
        currentInput = ""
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

    var body: some View {

        HStack(spacing: 4) {
            Text(mood.emoji).font(.caption2)
            Text(mood.rawValue).font(.caption2).fontWeight(.semibold)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(mood.color.opacity(0.18))
        .foregroundColor(mood.color)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(mood.color.opacity(0.35), lineWidth: 1))
    }
}

//*======================================================================*//
// MARK: - Chat Bubble
//*======================================================================*//

struct ChatBubble: View {

    let message: ChatMessage

    private var timeString: String {
        message.timestamp.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {

        HStack(alignment: .bottom, spacing: 0) {

            if message.isUser {

                Spacer(minLength: 56)

                VStack(alignment: .trailing, spacing: 5) {
                    if let mood = message.mood { MoodBadge(mood: mood) }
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
                        Button(action: onNewChat) {
                            Image(systemName: "plus.bubble")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundColor(Color(red: 0.52, green: 0.22, blue: 0.88))
                        }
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

    var body: some View {

        VStack(spacing: 0) {

            AppHeader(
                mood:           viewModel.currentMood,
                onNewChat:      { viewModel.newChat() },
                onJournalEntry: { showJournalEntry = true }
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
                            ChatBubble(message: message)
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
            viewModel.messages = []
            viewModel.currentMood = .neutral
            viewModel.currentInput = ""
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
        let (data, response) = try await authorizedData(for: request)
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
    @AppStorage(AppleAccount.userIDKey)    private var appleUserID    = ""
    @AppStorage(AppleAccount.givenNameKey) private var appleGivenName = ""
    @State private var signInMessage: String?
    @Environment(\.colorScheme) private var colorScheme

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

                // Optional Sign in with Apple: only the Apple user ID and first name, kept on this device,
                // so the breathing coach can greet you by name. No server call.
                Section {
                    if appleUserID.isEmpty {
                        SignInWithAppleButton(.signIn) { request in
                            request.requestedScopes = [.fullName]
                        } onCompletion: { result in
                            signInMessage = AppleSignIn.handle(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: 44)
                        .accessibilityIdentifier("signInWithApple")
                    } else {
                        LabeledContent("Signed in with Apple", value: appleGivenName)
                        Button("Sign Out", role: .destructive) {
                            AppleAccount.signOut()
                            signInMessage = nil
                        }
                    }
                    if let signInMessage {
                        Text(signInMessage).font(.caption).foregroundColor(.secondary)
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text("Optional. Lets your breathing coach greet you by your first name. Only your Apple sign-in ID and first name are kept, on this iPhone. Nothing is sent to Jabe.")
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
            .task { await AppleSignIn.refreshCredentialState() }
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
        case breathing = "Box Breathing"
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
            case .breathing: return "Calm your nervous system in 2 minutes"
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

// MARK: Breathing Voice Guide

/// The four box-breathing phases, in order. They set the rhythm of Alex's voice; the lungs follow the
/// user's real breathing (BreathTracker), never this timer.
nonisolated enum BreathingPhase: CaseIterable {
    case inhale, holdAfterInhale, exhale, holdAfterExhale

    var label: String {
        switch self {
        case .inhale:                            return "Inhale"
        case .holdAfterInhale, .holdAfterExhale: return "Hold"
        case .exhale:                            return "Exhale"
        }
    }

    /// The breath the user should be making. Holds are not checked against the sensor.
    var expectedBreath: Breath? {
        switch self {
        case .inhale:                            return .inhaling
        case .exhale:                            return .exhaling
        case .holdAfterInhale, .holdAfterExhale: return nil
        }
    }

    /// Joel (2026-11-16, Revision 3): every phase is 3 seconds.
    var seconds: Int { 3 }
}

/// Everything Alex says, and how (round 4: warm, chat-like wording; Apple's normal speed with a little
/// more energy; commas instead of ellipses so there are no long gaps inside a phrase).
nonisolated enum BreathingCueScript {
    static let cycles = 4
    static var cycleSeconds: Int { BreathingPhase.allCases.reduce(0) { $0 + $1.seconds } }
    static var header: String {
        BreathingPhase.allCases.map { "\($0.label) \($0.seconds)s" }.joined(separator: " · ")
    }

    /// "Hi Sam, …" with the first name from Sign in with Apple, otherwise "Hi there, …". Each coach says
    /// their own name (2026-11-21: Jabe used to say "I'm Alex").
    static func opening(name: String?, coach: BreathingVoiceChoice = .alex) -> String {
        let first = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hello = first.isEmpty ? "Hi there" : "Hi \(first)"
        return "\(hello), \(introduction(coach)) I'll guide your breathing today. How are you feeling right now?"
    }

    private static func introduction(_ coach: BreathingVoiceChoice) -> String { "I'm \(coach.coachName)." }

    /// A line already playing, re-said by the new coach after a switch: only the coach's own name changes.
    static func recast(_ line: String, as coach: BreathingVoiceChoice) -> String {
        BreathingVoiceChoice.allCases.filter { $0 != coach }.reduce(line) {
            $0.replacingOccurrences(of: introduction($1), with: introduction(coach))
        }
    }

    /// The question the coach is waiting on an answer to, or nil at a step that asks nothing. A voice switch
    /// while listening asks it again in the new voice (the thanks before it is not repeated).
    static func question(at step: BreathingConversation.Step, name: String?, coach: BreathingVoiceChoice) -> String? {
        switch step {
        case .askFeeling:                 return opening(name: name, coach: coach)
        case .askReady(let attempt, _):   return attempt == 1 ? readyQuestion : readyAgain
        case .askAnotherRound(let attempt): return attempt == 1 ? anotherRound : anotherRoundAgain
        case .begin, .endGently, .goAgain, .goodbye, .crisis: return nil
        }
    }

    /// 2026-11-21, pick first: shown every time Breathing opens; nothing is said until a coach is tapped.
    static let pickCoachQuestion = "Who would you like to breathe with?"
    static let pickCoachHint     = "Tap a coach to begin."
    static let lastTimeLabel     = "Last time"

    static func coachTitle(for coach: BreathingVoiceChoice) -> String { "\(coach.coachName), your breathing coach" }

    /// How to get a better voice. 2026-11-21: Joel could not find "Spoken Content" on iOS 27.2.1, so the tip
    /// names no menu path (Apple moves and renames them); searching Settings works whatever it is called.
    /// The app re-reads the installed voices each time a coach is picked.
    static let betterVoiceSteps = "For a more natural voice, open Settings and type \"Voices\" or \"Spoken\" in the "
        + "search field at the top. Choose English voices and download one marked Enhanced or Premium, such as "
        + "Ava (female) or Evan or Nathan (male). The app will use the best one installed when you open Breathing again."

    /// Shown on the intro when the phone only has a basic voice for the chosen coach. The app can only use
    /// voices installed on the phone.
    static func betterVoiceTip(for coach: BreathingVoiceChoice) -> String {
        "This phone only has a basic voice for \(coach.coachName). " + betterVoiceSteps
    }

    static let thanks            = "Thank you for sharing that with me."
    static let readyQuestion     = "Are you ready to start?"
    static let readyAgain        = "Take your time. Just say yes when you'd like to start."
    static let declined          = "That's completely okay. I'll be right here whenever you'd like to breathe together."
    static let settle            = "Let's get comfortable first. Hold your phone gently in both hands, close to you, and keep it as still as you can."
    static let calibrate         = "Now breathe in and out naturally, and I'll follow along with you."
    static let calibrateAgain    = "I couldn't quite feel your breathing yet, and that's okay. Let's try once more. Hold your phone gently and still, and breathe in and out naturally."
    static let letsBegin         = "Lovely, I can feel your breathing. Let's take a slow breath in together."
    /// 2026-11-22, sensing off (BreathSensing): the opening line makes no claim to feel the breath.
    static let timerBegin        = "Let's take a slow breath in together."
    static let pause             = "Whenever you're ready, breathe in with me."
    static let congratulations   = "Wonderful, you've completed your breathing for today. Thank you for taking this time for yourself."
    static let anotherRound      = "Would you like to do another round?"
    static let anotherRoundAgain = "Just say yes if you'd like another round, or no if you're all done."
    static let goAgain           = "Lovely, let's go again together."
    static let goodbye           = "That's okay. Thank you for breathing with me today. See you again tomorrow."
    static let noMotionSensor    = "I can't feel your breathing on this device, so we can't breathe together here yet."

    /// Round 5, item 4: breath detection is approximate, so it is labelled Beta on the screen.
    static let betaLabel = "Breath detection"
    static let betaTag   = "BETA"

    /// Round 6: Alex's portrait in the asset catalog (a generated image, not a real person). Jabe has no
    /// portrait yet, so he gets a plain person symbol rather than Alex's photo.
    static func portraitImageName(for coach: BreathingVoiceChoice) -> String? {
        coach == .alex ? "AlexPortrait" : nil
    }

    /// On screen only, while paused.
    static let pauseTip = "Tip: hold your phone gently and keep it still while you breathe."

    /// Round 4, item 2: no "I'm ready" button. If Alex can't listen, she says why.
    static func cannotHear(permissionRefused: Bool) -> String {
        permissionRefused
            ? "I'd love to hear you, but I can't use the microphone yet. Please allow Microphone and Speech Recognition for Jabe Wellness in Settings, then open Breathing again."
            : "I can't hear you right now. Please check your connection, then open Breathing again in a little while."
    }

    static func cue(for phase: BreathingPhase) -> String {
        switch phase {
        case .inhale:          return "Breathe in, two, three."
        case .holdAfterInhale: return "Gently hold, two, three."
        case .exhale:          return "Now breathe out, two, three."
        case .holdAfterExhale: return "And hold, two, three."
        }
    }

    /// Every line Alex can say, for the tests and the task log.
    static func allSpokenLines(name: String?) -> [String] {
        [opening(name: name), opening(name: nil), opening(name: name, coach: .jabe), thanks, readyQuestion, readyAgain, declined, settle, calibrate,
         calibrateAgain, letsBegin, timerBegin, pause, congratulations, anotherRound, anotherRoundAgain, goAgain, goodbye,
         noMotionSensor, cannotHear(permissionRefused: true), cannotHear(permissionRefused: false)]
            + BreathingPhase.allCases.map(cue(for:))
    }

    // Round 4, item 1: Apple's normal speed (AVSpeechUtteranceDefaultSpeechRate = 0.5), pitch up 5%.
    static let voiceLanguage = "en-US"
    /// A little slower than the default rate (0.5), which sounds more like a person speaking calmly.
    static let voiceRate:  Float = 0.46
    /// Both coaches keep their voice's own pitch. 2026-11-21: Jabe's 0.9 was extra processing on top of an
    /// already male voice, and Joel still heard him as robotic.
    static func pitch(for choice: BreathingVoiceChoice?) -> Float { 1.0 }
    /// After a pause Alex waits one full breathing phase before she speaks, so she does not talk over the user's breath.
    static let pauseSpeechDelaySeconds = Double(BreathingPhase.inhale.seconds)
    /// A short breath before each line and a short pause after it, so lines do not run together.
    static let preLineDelay:  TimeInterval = 0.05
    static let postLineDelay: TimeInterval = 0.25

    /// Every line is spoken with these settings and a short pause before and after it.
    static func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, pitch: Float = 1.0) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice              = voice
        utterance.rate               = voiceRate
        utterance.pitchMultiplier    = pitch
        utterance.preUtteranceDelay  = preLineDelay
        utterance.postUtteranceDelay = postLineDelay
        return utterance
    }

    /// How long Alex listens for an answer.
    static let listenSeconds: Double = 8
    /// Once someone has started answering "How are you feeling?", this much quiet means they're done.
    static let answerSettleSeconds: Double = 1.5
    /// With the voice off, how long each spoken line stays on screen before the next step.
    static let readingSeconds: Double = 2.5
}

/// The talk around the exercise. Before: Alex asks how you feel (the answer is never stored or read;
/// it is only used to know you've finished speaking), thanks you if you said something, then asks if
/// you're ready. Yes starts; no ends gently; no answer asks once more, then ends gently.
/// After a finished session: "Would you like to do another round?" Yes goes again; no says goodbye;
/// no answer asks once more, then goodbye.
nonisolated enum BreathingConversation {

    nonisolated enum Step: Equatable {
        case askFeeling
        case askReady(attempt: Int, thankFirst: Bool)
        case begin
        case endGently
        case askAnotherRound(attempt: Int)
        case goAgain
        case goodbye
        case crisis                          // a spoken answer matched SafetyChecker: nothing follows
    }

    nonisolated enum Event {
        case feelingHeard, feelingSilent
        case ready(ReadyAnswer?)            // a yes/no answer; nil = no answer
        case crisis                          // any answer that matched SafetyChecker
    }

    static let firstStep    = Step.askFeeling
    static let afterSession = Step.askAnotherRound(attempt: 1)
    static let maximumAttempts = 2

    /// The step an answer moves the talk to, or nil when the answer is not asked for at this step. A transcript
    /// can arrive more than once, and a listening timer can fire after an answer was taken; those repeats
    /// are ignored, so Alex never says the same line twice.
    static func answer(_ event: Event, at step: Step) -> Step? {
        switch (step, event) {
        case (.askFeeling, .feelingHeard), (.askFeeling, .feelingSilent): return next(after: step, event)
        case (.askReady, .ready), (.askAnotherRound, .ready):              return next(after: step, event)
        default:                                                           return nil
        }
    }

    static func next(after step: Step, _ event: Event) -> Step {
        if case .crisis = event { return .crisis }
        switch (step, event) {
        case (.askFeeling, .feelingHeard):   return .askReady(attempt: 1, thankFirst: true)
        case (.askFeeling, .feelingSilent):  return .askReady(attempt: 1, thankFirst: false)
        case (.askReady, .ready(.some(.yes))): return .begin
        case (.askReady, .ready(.some(.no))):  return .endGently
        case (.askReady(let attempt, _), .ready(.none)):
            return attempt < maximumAttempts ? .askReady(attempt: attempt + 1, thankFirst: false) : .endGently
        case (.askAnotherRound, .ready(.some(.yes))): return .goAgain
        case (.askAnotherRound, .ready(.some(.no))):  return .goodbye
        case (.askAnotherRound(let attempt), .ready(.none)):
            return attempt < maximumAttempts ? .askAnotherRound(attempt: attempt + 1) : .goodbye
        default:
            return step
        }
    }
}

/// The spoken answer to "Are you ready…?" and "another round?". Whole words only, any case; a "no" word wins, so
/// "I'm not ready" is never read as yes, and "yesterday" is not "yes".
nonisolated enum ReadyAnswer: Equatable {
    case yes, no

    private static let noWords: Set<String>  = ["no", "nope", "nah", "not", "later", "don't", "dont", "stop", "cancel"]
    private static let yesWords: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "ready", "ok", "okay", "go", "start", "begin"]

    static func parse(_ transcript: String) -> ReadyAnswer? {
        let words = transcript.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
        if words.contains(where: { noWords.contains($0) })  { return .no }
        if words.contains(where: { yesWords.contains($0) }) { return .yes }
        return nil
    }
}

/// The exercise, phase by phase (round 4, item 6: never skip the breathing). A breathing phase with no
/// breath detected twice in a row pauses the session; it never ends it. Only Done or a spoken "no" ends a session.
/// After a pause the same cycle runs again. A cycle counts only when both its breaths were detected,
/// so finishing all cycles is the only way the streak counts.
nonisolated struct BreathingCoach {

    nonisolated enum Action: Equatable { case nextPhase, pause, nextCycle, finished }

    private(set) var completedCycles = 0
    private(set) var pauses          = 0
    /// Breathing phases in a row with no breath detected. Holds neither add to it nor clear it.
    private(set) var emptyPhasesInARow = 0

    static let emptyPhasesBeforePause = 2

    mutating func phaseEnded(_ phase: BreathingPhase, breathDetected: Bool) -> Action {
        if phase.expectedBreath != nil {
            if breathDetected {
                emptyPhasesInARow = 0
            } else {
                emptyPhasesInARow += 1
                if emptyPhasesInARow >= Self.emptyPhasesBeforePause {
                    emptyPhasesInARow = 0
                    pauses += 1
                    return .pause
                }
            }
        }
        guard phase == .holdAfterExhale else { return .nextPhase }
        emptyPhasesInARow = 0                       // a new cycle starts clean
        completedCycles += 1
        return completedCycles >= BreathingCueScript.cycles ? .finished : .nextCycle
    }

    /// The user breathed in again after a pause: start counting empty phases from zero.
    mutating func resumed() { emptyPhasesInARow = 0 }

    var countsForStreak: Bool { completedCycles >= BreathingCueScript.cycles }
}

/// The voice choice on the breathing screen, remembered on the device. Alex (a female coach voice) or Jabe
/// (a male voice). Nothing is preselected: until the user picks one, no choice is saved. A value saved
/// earlier as "men" is the same male voice, so it is read as Jabe and migrated to "jabe" on launch.
nonisolated enum BreathingVoiceChoice: String, CaseIterable {
    case alex, jabe

    static let storageKey = "breathingVoiceGender"

    /// The choice a saved value stands for, or nil when nothing (or an unknown value) is saved.
    static func saved(_ raw: String?) -> BreathingVoiceChoice? {
        switch raw ?? "" {
        case "alex":        return .alex
        case "jabe", "men": return .jabe
        default:            return nil
        }
    }

    /// The value to write back for an old saved value, or nil when nothing needs migrating.
    static func migratedStoredValue(_ raw: String?) -> String? {
        raw == "men" ? BreathingVoiceChoice.jabe.rawValue : nil
    }

    var label: String { self == .alex ? "Alex" : "Jabe" }
    /// The name the coach says and the screen shows.
    var coachName: String { label }
    var voiceDescription: String { self == .alex ? "Female voice" : "Male voice" }
}

/// Pick first (Joel, 2026-11-21: "when I click Box Breathing Alex appear and talked"). Every time Breathing
/// opens, nothing is said and no coach is chosen until the user taps Alex or Jabe. The choice saved last
/// time is only shown as a hint; it never starts the talk by itself.
nonisolated struct BreathingCoachGate: Equatable {
    /// The coach picked on an earlier visit, shown as "Last time".
    let lastTime: BreathingVoiceChoice?
    /// The coach picked on this visit; nil until the first tap.
    private(set) var coach: BreathingVoiceChoice?

    init(saved raw: String?) {
        lastTime = BreathingVoiceChoice.saved(raw)
        coach    = nil
    }

    /// True once a coach has been picked on this visit: the talk may start.
    var isOpen: Bool { coach != nil }

    /// Records the pick. True only for the pick that opens the gate, which is the one that starts the talk;
    /// a later pick only switches the voice.
    mutating func pick(_ choice: BreathingVoiceChoice) -> Bool {
        let opens = coach == nil
        coach = choice
        return opens
    }
}

/// A plain copy of the voice fields the picker needs, so the choice can be unit-tested without
/// depending on which voices a given device or simulator has installed.
nonisolated struct BreathingVoiceCandidate: Equatable {
    let identifier: String
    let name:       String
    let language:   String
    let gender:     AVSpeechSynthesisVoiceGender
    let quality:    AVSpeechSynthesisVoiceQuality
    let isNovelty:  Bool
    let isPersonal: Bool

    /// Apple's old MacinTalk voices (Fred, Ralph, …) sound more robotic than the current ones.
    var isLegacy: Bool { identifier.hasPrefix("com.apple.speech.synthesis.voice.") }
    /// "Samantha (Enhanced)" → "Samantha".
    var baseName: String { name.components(separatedBy: " (").first ?? name }
}

nonisolated extension BreathingVoiceCandidate {
    init(voice: AVSpeechSynthesisVoice) {
        self.init(identifier: voice.identifier, name: voice.name, language: voice.language,
                  gender: voice.gender, quality: voice.quality,
                  isNovelty:  voice.voiceTraits.contains(.isNoveltyVoice),
                  isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
    }
}

/// Alex: a female English voice; Jabe: a male one. Never a novelty voice, the user's Personal Voice, or the
/// child voice "Junior". In order:
///   1. Apple's current voices before the old robotic ones (MacinTalk: Fred, Ralph…; Eloquence: Eddy, Reed…)
///   2. Alex: a US voice before another English accent (she keeps a US accent whenever a current US voice
///      is installed). Jabe: the best quality first (2026-11-21, Joel: "for Jabe, enhance it more"), so a
///      Premium or Enhanced voice wins whatever its English accent; the US accent only breaks a tie.
///   3. the best quality: Premium, Enhanced, compact, then the super-compact voice a phone ships with
///   4. the preferred names, then the name. On a phone with no downloads Jabe gets the British Daniel.
/// nil = no voice of that kind: the system default en-US voice is used.
nonisolated enum BreathingVoicePicker {
    static let calmFemaleNames = ["Ava", "Zoe", "Samantha", "Allison", "Susan", "Nicky"]
    /// Evan and Nathan are Apple's most natural downloadable US male voices; Aaron is the old Siri voice;
    /// Daniel is the British voice every phone has.
    static let preferredMaleNames = ["Evan", "Nathan", "Aaron", "Tom", "Daniel"]

    static func pick(_ choice: BreathingVoiceChoice, from all: [BreathingVoiceCandidate],
                     language: String = BreathingCueScript.voiceLanguage) -> BreathingVoiceCandidate? {
        let family = String(language.prefix { $0 != "-" })
        let gender: AVSpeechSynthesisVoiceGender = choice == .alex ? .female : .male
        let names = choice == .alex ? calmFemaleNames : preferredMaleNames
        func nameRank(_ c: BreathingVoiceCandidate) -> Int { names.firstIndex(of: c.baseName) ?? names.count }
        let qualityFirst = choice == .jabe
        return all.filter {
            ($0.language == family || $0.language.hasPrefix(family + "-")) && $0.gender == gender
                && !$0.isNovelty && !$0.isPersonal && $0.baseName != "Junior"
        }.min { a, b in
            if a.isRobotic != b.isRobotic { return !a.isRobotic }
            if qualityFirst && a.qualityTier != b.qualityTier { return a.qualityTier > b.qualityTier }
            if (a.language == language) != (b.language == language) { return a.language == language }
            if a.qualityTier != b.qualityTier { return a.qualityTier > b.qualityTier }
            if nameRank(a) != nameRank(b) { return nameRank(a) < nameRank(b) }
            return a.name < b.name
        }
    }

    /// True when the voice in use is a basic one (or none): the screen then names a better voice to download.
    static func isBasic(_ voice: BreathingVoiceCandidate?) -> Bool {
        guard let voice else { return true }
        return voice.quality != .enhanced && voice.quality != .premium
    }
}

nonisolated extension BreathingVoiceCandidate {
    /// Apple's Eloquence voices (Eddy, Flo, Reed, Rocko, Sandy, Shelley, Grandma, Grandpa).
    var isEloquence: Bool { identifier.hasPrefix("com.apple.eloquence.") }
    /// The old synthesizers that sound obviously robotic.
    var isRobotic: Bool { isLegacy || isEloquence }
    /// Premium 3, Enhanced 2, compact 1, super-compact (what a phone ships with) 0.
    var qualityTier: Int {
        switch quality {
        case .premium:  return 3
        case .enhanced: return 2
        default:        return identifier.contains(".super-compact.") ? 0 : 1
        }
    }
}

/// The breathing streak: one completed session per calendar day; the next day adds one; a missed day
/// starts again at 1. Separate from the mood check-in streak (StreakManager, mm_ keys), which it never
/// reads or writes. Stored on the device under its own four keys.
nonisolated enum BreathingStreak {

    nonisolated struct State: Equatable {
        var current:   Int
        var longest:   Int
        var totalDays: Int
        var lastDay:   String?          // "yyyy-MM-dd" in the user's calendar

        static let empty = State(current: 0, longest: 0, totalDays: 0, lastDay: nil)
    }

    static let milestones = [7, 14, 21, 30]

    private static let currentKey   = "breathingStreakCurrent"
    private static let longestKey   = "breathingStreakLongest"
    private static let totalDaysKey = "breathingStreakTotalDays"
    private static let lastDayKey   = "breathingStreakLastDay"

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func date(fromKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Whole days from the last completed day to `date`; nil if there is no last day.
    private static func daysSinceLast(_ state: State, on date: Date, calendar: Calendar) -> Int? {
        guard let last = state.lastDay.flatMap({ Self.date(fromKey: $0, calendar: calendar) }),
              let now = Self.date(fromKey: dayKey(date, calendar: calendar), calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: last, to: now).day
    }

    /// The state after a session completed on `date`. A second session on the same day changes nothing.
    static func record(_ state: State, on date: Date, calendar: Calendar = .current) -> State {
        let today = dayKey(date, calendar: calendar)
        guard state.lastDay != today else { return state }
        let gap = daysSinceLast(state, on: date, calendar: calendar) ?? Int.max
        guard gap > 0 else { return state }      // the clock went backwards: count nothing
        var next = state
        next.current   = gap == 1 ? state.current + 1 : 1
        next.longest   = max(state.longest, next.current)
        next.totalDays = state.totalDays + 1
        next.lastDay   = today
        return next
    }

    /// The streak to show before a session: still alive if the last session was today or yesterday.
    static func displayed(_ state: State, on date: Date, calendar: Calendar = .current) -> Int {
        guard let gap = daysSinceLast(state, on: date, calendar: calendar), (0...1).contains(gap) else { return 0 }
        return state.current
    }

    /// The milestone reached by this session, if it reached one just now.
    static func newMilestone(before: State, after: State) -> Int? {
        after != before && milestones.contains(after.current) ? after.current : nil
    }

    static func highestBadge(for streak: Int) -> Int? {
        milestones.last { $0 <= streak }
    }

    static func load(from defaults: UserDefaults = .standard) -> State {
        State(current:   defaults.integer(forKey: currentKey),
              longest:   defaults.integer(forKey: longestKey),
              totalDays: defaults.integer(forKey: totalDaysKey),
              lastDay:   defaults.string(forKey: lastDayKey))
    }

    static func save(_ state: State, to defaults: UserDefaults = .standard) {
        defaults.set(state.current,   forKey: currentKey)
        defaults.set(state.longest,   forKey: longestKey)
        defaults.set(state.totalDays, forKey: totalDaysKey)
        if let lastDay = state.lastDay { defaults.set(lastDay, forKey: lastDayKey) }
        else { defaults.removeObject(forKey: lastDayKey) }
    }
}

/// THE 30-DAY REWARD, in one place so it is easy to change (open decision for Joel in the task log).
/// Today: once someone has reached a 30-day breathing streak, the lungs use a calm mint-to-indigo
/// theme, and each completed session shows a card with their total days.
nonisolated enum BreathingReward {
    static let unlockDays = 30
    static let circleColors: [Color] = [.mint, .indigo]
    static let ringColor: Color      = .indigo
    static let cardTitle             = "Your 30-day calm"

    static func isUnlocked(by state: BreathingStreak.State) -> Bool { state.longest >= unlockDays }

    static func cardDetail(totalDays: Int) -> String {
        "\(totalDays) \(totalDays == 1 ? "day" : "days") of breathing"
    }
}

/// One reading of the phone's motion: gravity direction (tilt) and how much it is being moved.
nonisolated struct BreathMotionSample {
    let time: TimeInterval               // seconds since boot (CoreMotion's clock)
    let gravity: SIMD3<Double>           // unit vector, in g
    let userAcceleration: Double         // g; near 0 when the phone is resting
}

/// Which way the smoothed tilt is moving along the breathing axis; `handled` = the phone is being moved.
nonisolated enum BreathMovement: Equatable { case rising, falling, still, handled }

/// What the detector believes the user is doing right now. `unknown` = phone handled, or the direction
/// of "in" is not known yet.
nonisolated enum Breath: Equatable { case inhaling, exhaling, still, unknown }

/// Set by calibration: the tilt direction breathing moves along, the size of one natural breath, and how
/// far the smoothed signal must move before it counts as a breath (so small movements don't count).
nonisolated struct BreathProfile: Equatable {
    let axis: SIMD3<Double>
    let amplitude: Double
    let threshold: Double
}

nonisolated enum BreathMath {
    /// Exponential smoothing weight for a step of `dt` seconds with time constant `tau`.
    static func alpha(dt: Double, tau: Double) -> Double { dt <= 0 ? 0 : 1 - exp(-dt / tau) }
    static func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
}

/// Round 4, item 7: Alex says "breathe in and out naturally" and the detector learns from that one
/// natural cycle. The breathing axis is the main direction the (smoothed) tilt moves in; the threshold
/// is 30% of one natural breath, and never less than three times the sensor's jitter.
/// APPROXIMATE: checked only against synthetic signals; real accuracy is known only on a real iPhone.
nonisolated enum BreathCalibration {
    static let seconds: Double     = 8          // one natural breath takes about 3 to 6 s
    static let minimumSamples      = 80         // 4 s at 20 Hz
    // Round 5: tuned for a phone held in the hands (more tremor and small movements than on a chest).
    static let thresholdFraction   = 0.35
    static let jitterMultiple      = 4.0
    static let minimumAmplitude    = 0.1 * Double.pi / 180      // 0.1° of tilt
    static let minimumThreshold    = 0.03 * Double.pi / 180
    static let maximumMovement     = 0.08       // average g of user acceleration; above this the hands are moving
    static let smoothingSeconds    = 0.5

    static func profile(from samples: [BreathMotionSample]) -> BreathProfile? {
        guard samples.count >= minimumSamples, let first = samples.first else { return nil }
        let movement = samples.reduce(0) { $0 + $1.userAcceleration } / Double(samples.count)
        guard movement <= maximumMovement else { return nil }

        var smoothed: [SIMD3<Double>] = []
        var current = first.gravity
        var lastTime = first.time
        for sample in samples {
            current += (sample.gravity - current) * BreathMath.alpha(dt: sample.time - lastTime, tau: smoothingSeconds)
            lastTime = sample.time
            smoothed.append(current)
        }
        guard let axis = principalAxis(smoothed) else { return nil }

        let level = smoothed.map { ($0 * axis).sum() }
        let amplitude = (level.max() ?? 0) - (level.min() ?? 0)

        // Sensor jitter from the raw readings' second differences (a slow breath barely changes them).
        let raw = samples.map { ($0.gravity * axis).sum() }
        var sumOfSquares = 0.0
        for i in 2..<raw.count {
            let d = raw[i] - 2 * raw[i - 1] + raw[i - 2]
            sumOfSquares += d * d
        }
        let jitter = (sumOfSquares / Double(raw.count - 2)).squareRoot() / 6.0.squareRoot()

        guard amplitude >= minimumAmplitude, amplitude >= 4 * jitter else { return nil }
        let threshold = max(thresholdFraction * amplitude, jitterMultiple * jitter, minimumThreshold)
        return BreathProfile(axis: axis, amplitude: amplitude, threshold: threshold)
    }

    /// The direction the points spread along most (power iteration), signed so its largest part is positive.
    private static func principalAxis(_ points: [SIMD3<Double>]) -> SIMD3<Double>? {
        guard !points.isEmpty else { return nil }
        let mean = points.reduce(SIMD3<Double>.zero, +) / Double(points.count)
        let deviations = points.map { $0 - mean }
        guard var axis = deviations.max(by: { BreathMath.length($0) < BreathMath.length($1) }),
              BreathMath.length(axis) > 1e-12 else { return nil }
        axis /= BreathMath.length(axis)
        for _ in 0..<25 {
            var next = SIMD3<Double>.zero
            for d in deviations { next += d * (d * axis).sum() }
            let size = BreathMath.length(next)
            guard size > 1e-20 else { return nil }
            axis = next / size
        }
        let largest = [axis.x, axis.y, axis.z].max { abs($0) < abs($1) } ?? 1
        return largest < 0 ? -axis : axis
    }
}

/// The live breath detector, fed 20 readings a second. The tilt along the calibrated axis is smoothed
/// (0.25 s), and a breath is only seen once it has moved by the calibrated threshold from its last
/// turning point; small wobbles and slow drifts below that never count. No new progress for 0.4 s
/// means still (a hold). The first guided inhale sets which direction means "in".
/// The lungs do not wait for that threshold (`lungStep`): they follow the smoothed tilt itself, as soon
/// as it has moved a little (40% of the threshold), so they move with the breath and stop when it stops.
/// APPROXIMATE: a phone held in the hands; real accuracy is known only on a real iPhone.
nonisolated struct BreathTracker {
    // 2026-11-20 device bug: 0.5 s smoothing and 0.8 s to "still" made the lungs lag the breath.
    static let smoothingSeconds    = 0.25
    static let stillAfterSeconds   = 0.4
    static let handledAcceleration = 0.12      // smoothed g; above this the hands are moving the phone
    static let accelerationSmoothingSeconds = 0.3
    /// The lungs start to follow once the tilt has moved this share of the breath threshold.
    static let lungsFollowFraction = 0.4
    /// A full guided breath is this many natural (calibration) breaths deep: that much movement takes the
    /// lungs from rest to full.
    static let fullBreathInNaturalBreaths = 1.5

    let profile: BreathProfile
    /// The direction that means "in": +1 when the tilt rises, -1 when it falls. Set once, when the guided
    /// inhale window closes, from the largest move across the whole window (see `add`).
    private(set) var inhaleSign: Int?
    private(set) var movement = BreathMovement.still
    /// How far the latest reading moved the lungs, as a share of a full breath: positive is in, negative
    /// is out, 0 when they hold (no movement yet, the direction of "in" unknown, or the phone handled).
    private(set) var lungStep = 0.0
    /// The latest raw reading along the breathing axis (before smoothing). Read only by the DEBUG breath log.
    private(set) var tilt = 0.0
    /// The smoothed tilt the detector works on (nil before the first reading). Read only by the DEBUG breath log.
    var smoothedLevel: Double? { level }
    private var anchor = 0.0                 // where the current breath began (its turning point)
    private var shown: Double?               // the tilt the lungs show now; nil = not following yet

    private var level: Double?
    private var acceleration: Double?
    private var lastTime: TimeInterval?
    private var direction = 0
    private var extreme = 0.0
    private var progressMark = 0.0
    private var lastProgress: TimeInterval = 0
    private var low = 0.0
    private var high = 0.0
    private var learnStart: Double?          // the tilt where the guided inhale window began
    private var learnFar = 0.0               // the largest signed move from learnStart so far

    init(profile: BreathProfile, inhaleSign: Int? = nil) {
        self.profile = profile
        self.inhaleSign = inhaleSign
    }

    var breath: Breath {
        switch movement {
        case .still:   return .still
        case .handled: return .unknown
        case .rising, .falling:
            guard let sign = knownInhaleSign else { return .unknown }
            return (movement == .rising ? 1 : -1) == sign ? .inhaling : .exhaling
        }
    }

    /// The inhale direction as far as it is known: the committed one, or while the guided window is still
    /// open, the direction of its largest clear move so far.
    private var knownInhaleSign: Int? {
        if let inhaleSign { return inhaleSign }
        guard learnStart != nil, abs(learnFar) >= profile.threshold else { return nil }
        return learnFar > 0 ? 1 : -1
    }

    /// `learnInhale`: true during a guided inhale. The direction is taken from the largest move across that
    /// whole window, not the first clear move, so a short exhale at its start cannot set it the wrong way.
    mutating func add(_ sample: BreathMotionSample, learnInhale: Bool) {
        lungStep = 0
        let dt = lastTime.map { max(0, sample.time - $0) } ?? 0
        lastTime = sample.time
        let x = (sample.gravity * profile.axis).sum()
        tilt = x
        let current = level.map { $0 + (x - $0) * BreathMath.alpha(dt: dt, tau: Self.smoothingSeconds) } ?? x
        let isFirst = level == nil
        level = current
        let shake = acceleration.map {
            $0 + (sample.userAcceleration - $0) * BreathMath.alpha(dt: dt, tau: Self.accelerationSmoothingSeconds)
        } ?? sample.userAcceleration
        acceleration = shake

        if isFirst { becomeStill(at: current) }
        guard shake <= Self.handledAcceleration else {
            becomeStill(at: current)
            shown = nil                          // the hands moved the phone: the lungs start afresh after
            movement = .handled
            return
        }

        let threshold = profile.threshold
        switch direction {
        case 1:
            extreme = max(extreme, current)
            if current >= progressMark + 0.1 * threshold { progressMark = current; lastProgress = sample.time }
            if extreme - current >= threshold { turn(-1, from: extreme, at: current, time: sample.time) }
            else if sample.time - lastProgress > Self.stillAfterSeconds { becomeStill(at: current) }
        case -1:
            extreme = min(extreme, current)
            if current <= progressMark - 0.1 * threshold { progressMark = current; lastProgress = sample.time }
            if current - extreme >= threshold { turn(1, from: extreme, at: current, time: sample.time) }
            else if sample.time - lastProgress > Self.stillAfterSeconds { becomeStill(at: current) }
        default:
            low  = min(low, current)
            high = max(high, current)
            if current - low >= threshold { turn(1, from: low, at: current, time: sample.time) }
            else if high - current >= threshold { turn(-1, from: high, at: current, time: sample.time) }
        }
        movement = direction == 1 ? .rising : direction == -1 ? .falling : .still
        updateInhaleLearning(current, learnInhale: learnInhale)
        updateLungStep(current)
    }

    /// The lungs follow the smoothed tilt during a breath, and also while "still" once it has moved a little
    /// from where it settled, so they start with the breath rather than once it is counted. They pick up
    /// from where they last were, so nothing is counted twice and nothing jumps when a breath turns.
    private mutating func updateLungStep(_ current: Double) {
        guard let sign = knownInhaleSign else { shown = nil; return }
        let gate = Self.lungsFollowFraction * profile.threshold
        let start: Double?
        if direction != 0                  { start = anchor }
        else if current - low >= gate      { start = low }
        else if high - current >= gate     { start = high }
        else                               { start = nil }
        guard let start else { return }
        let from = shown ?? start
        shown = current
        lungStep = (current - from) * Double(sign) / (profile.amplitude * Self.fullBreathInNaturalBreaths)
    }

    /// Tracks the guided window. When it closes, the direction is committed if the move was clear.
    private mutating func updateInhaleLearning(_ current: Double, learnInhale: Bool) {
        if learnInhale {
            if learnStart == nil { learnStart = current; learnFar = 0 }
            let moved = current - (learnStart ?? current)
            if abs(moved) > abs(learnFar) { learnFar = moved }
        } else if learnStart != nil {
            if inhaleSign == nil, abs(learnFar) >= profile.threshold { inhaleSign = learnFar > 0 ? 1 : -1 }
            learnStart = nil
            learnFar = 0
        }
    }

    private mutating func turn(_ newDirection: Int, from start: Double, at x: Double, time: TimeInterval) {
        direction    = newDirection
        anchor       = start
        extreme      = x
        progressMark = x
        lastProgress = time
    }

    private mutating func becomeStill(at x: Double) {
        direction = 0
        low  = x
        high = x
    }
}

/// Whether the breath a phase asks for was seen at any moment during it, including a breath already
/// under way when the phase started (a resume after a pause starts on the user's own inhale).
nonisolated struct BreathPhaseWatch {
    let phase: BreathingPhase
    private(set) var detected: Bool

    init(phase: BreathingPhase, current: Breath) {
        self.phase = phase
        detected = phase.expectedBreath.map { $0 == current } ?? false
    }

    mutating func observe(_ breath: Breath) {
        if let expected = phase.expectedBreath, breath == expected { detected = true }
    }
}

/// Joel, 2026-11-22 (phone test): tilting the phone pumped the air with no breath, so the tilt sensing
/// cheats. It is switched off here, in one place, until a real method is proven (the camera and
/// ultrasonic spikes). The detector code is kept, not deleted: set `tiltEnabled` to true to bring the old
/// path back (the 8-second listen, the BETA chip, pauses when no breath is seen, lungs driven by the tilt).
/// With it off, Breathing is timer-guided: the lungs follow the coach's count (TimerLungs), nothing is
/// sensed, and the motion sensor is never started.
nonisolated enum BreathSensing {
    static let tiltEnabled = false

    static var showsBetaChip: Bool { tiltEnabled }
    static var listensFirst: Bool { tiltEnabled }

    /// What the coach is told at the end of a breathing phase. With sensing off nothing can be missed, so
    /// every phase counts and the session never pauses.
    static func breathDetected(watched: Bool, tiltEnabled: Bool = BreathSensing.tiltEnabled) -> Bool {
        tiltEnabled ? watched : true
    }
}

/// With sensing off, the lungs follow the coach's timer: they fill over "Breathe in", stay full on the
/// hold, empty over "Breathe out", stay empty on the hold, easing in and out of each move.
nonisolated enum TimerLungs {
    static func scale(phase: BreathingPhase?, elapsed: Double) -> CGFloat {
        let rest = LungsMotion.restScale, full = LungsMotion.fullScale
        guard let phase else { return rest }
        let x = elapsed.isFinite ? min(1, max(0, elapsed / Double(phase.seconds))) : 0
        let eased = CGFloat(x * x * (3 - 2 * x))
        switch phase {
        case .inhale:          return rest + (full - rest) * eased
        case .holdAfterInhale: return full
        case .exhale:          return full - (full - rest) * eased
        case .holdAfterExhale: return rest
        }
    }
}

/// Round 4, item 4: the lungs follow the detector, not the timer. 2026-11-20: they move by as much as the
/// breath moved (BreathTracker.lungStep, a share of a full breath), so a half breath fills them about half
/// way and they stop when the breath stops. Before, any inhale filled them at a fixed speed, all the way.
/// They hold still while the exercise is paused.
nonisolated enum LungsMotion {
    static let restScale: CGFloat = 1.0
    static let fullScale: CGFloat = 1.5

    static func next(_ scale: CGFloat, step: Double, paused: Bool) -> CGFloat {
        guard !paused, step.isFinite else { return scale }
        let moved = scale + CGFloat(step) * (fullScale - restScale)
        return min(fullScale, max(restScale, moved))
    }
}

/// 2026-11-22 (Joel's screen recording): during the 8-second check that learns the user's natural
/// breathing, nothing said what was happening, which looked like a stall. A "Breathe naturally" card
/// with a progress bar now shows. The lungs start empty and show only what the breath detector gives
/// them (a first version showed a fixed half fill with moving bubbles, which looked like breathing when
/// Joel held his breath). The hold is the one Joel chose (2026-11-22): both hands, elbows on the ribs;
/// the phone is never placed on the body (2026-11-17).
nonisolated enum BreathingListening {
    static let seconds  = BreathCalibration.seconds
    static let title    = "Breathe naturally"
    static let detail   = "I'm feeling your breathing. Hold your phone in both hands, elbows resting on your ribs. The lungs follow you from your first breath in."

    // The time ring (Joel, 2026-11-22): our own design in the app's teal, counting down the listen.
    static let majorTicks     = 8           // one per second
    static let ticksPerSecond = 5
    static var tickCount: Int { majorTicks * ticksPerSecond }
    static func isMajorTick(_ index: Int) -> Bool { index % ticksPerSecond == 0 }

    /// Whole seconds left, rounded up (7.8 s left reads 8). Never below 0 or above the full time.
    static func secondsLeft(elapsed: Double) -> Int {
        Int((seconds * fractionLeft(elapsed: elapsed)).rounded(.up))
    }

    /// The share of the listen still to go, from 1 (just started) to 0 (done).
    static func fractionLeft(elapsed: Double) -> Double {
        guard elapsed.isFinite else { return 1 }
        return min(1, max(0, (seconds - elapsed) / seconds))
    }

    static func timeLeftLabel(secondsLeft: Int) -> String {
        secondsLeft <= 0 ? "Done" : "\(secondsLeft) \(secondsLeft == 1 ? "second" : "seconds") left"
    }
}

/// Joel, 2026-11-22: a short "How it works" guide for Breathing, shown as a looping 3D figure. It shows on
/// the first open of Breathing (before the pick card) and again from the "How it works" button; Skip is always
/// there. The words match the app: breathing is read from the phone's tilt by its motion sensors (never from
/// sound); the phone is held in both hands, never on the body (2026-11-17); the hold is "elbows resting on
/// your ribs" (2026-11-22). Reduce Motion and VoiceOver get the same four steps as still panels.
nonisolated enum BreathingGuide {
    struct Step: Equatable {
        let title: String
        let sentence: String
        /// What VoiceOver reads for the step: one sentence-like line.
        var spoken: String { title + ". " + sentence }
    }

    /// The figure's pose: elbows 0 = away from the ribs, 1 = resting on them; chest 0 = breathed out,
    /// 1 = widened; air 0 = lungs empty, 1 = full.
    struct Pose: Equatable {
        var elbows: Double
        var chest: Double
        var air: Double
    }

    enum Presentation: Equatable { case animated, still }

    /// The only thing saved: whether the guide has been seen (one Bool).
    static let seenKey = "breathingGuideSeen"

    static let heading = "How breathing works"
    static let intro   = "Jabe feels your breathing through the phone's tilt, read by its motion sensors. The readings stay on your phone."
    static let steps: [Step] = [
        Step(title: "Hold the phone",
             sentence: "Hold your phone in both hands, in front of you, never on your body."),
        Step(title: "Elbows rest on your ribs",
             sentence: "Bring your arms in, with your elbows resting on your ribs, and keep the phone as still as you can."),
        Step(title: "Breathe in, lungs fill",
             sentence: "Breathe in slowly. Your chest widens, the phone tilts a little with it, and the lungs fill from the bottom up."),
        Step(title: "Breathe out, lungs empty",
             sentence: "Breathe out slowly. The phone tilts back, and the lungs empty."),
    ]

    static func showsOnOpen(in defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: seenKey) }
    static func markSeen(in defaults: UserDefaults = .standard) { defaults.set(true, forKey: seenKey) }

    /// Reduce Motion: nothing moves. VoiceOver: all four steps can be read in turn instead of one changing line.
    static func presentation(reduceMotion: Bool, voiceOver: Bool) -> Presentation {
        reduceMotion || voiceOver ? .still : .animated
    }

    // MARK: The looping animation

    static let stepSeconds = 3.0
    static var loopSeconds: Double { stepSeconds * Double(steps.count) }
    /// When the loop starts again, the elbows move away from the ribs over this long (no jump).
    static let elbowsOutSeconds = 0.8

    static func step(at time: Double) -> Int {
        guard time.isFinite, time >= 0 else { return 0 }
        return Int(time.truncatingRemainder(dividingBy: loopSeconds) / stepSeconds) % steps.count
    }

    static func pose(at time: Double) -> Pose {
        guard time.isFinite, time >= 0 else { return Pose(elbows: 0, chest: 0, air: 0) }
        let local = time.truncatingRemainder(dividingBy: loopSeconds)
        let index = step(at: time)
        let progress = (local - Double(index) * stepSeconds) / stepSeconds
        switch index {
        case 0:
            let back = time >= loopSeconds ? 1 - ease(local / elbowsOutSeconds) : 0
            return Pose(elbows: back, chest: 0, air: 0)
        case 1:
            return Pose(elbows: ease(progress), chest: 0, air: 0)
        case 2:
            let breath = ease(progress)
            return Pose(elbows: 1, chest: breath, air: breath)
        default:
            let breath = 1 - ease(progress)
            return Pose(elbows: 1, chest: breath, air: breath)
        }
    }

    /// The still panel for each step (Reduce Motion, VoiceOver).
    static func stillPose(_ index: Int) -> Pose {
        switch index {
        case 1:  return Pose(elbows: 1, chest: 0, air: 0)
        case 2:  return Pose(elbows: 1, chest: 1, air: 1)
        case 3:  return Pose(elbows: 1, chest: 0, air: 0)
        default: return Pose(elbows: 0, chest: 0, air: 0)
        }
    }

    /// Smooth start and stop (smoothstep), clamped to 0...1.
    static func ease(_ x: Double) -> Double {
        let c = x.isFinite ? min(1, max(0, x)) : 0
        return c * c * (3 - 2 * c)
    }
}

/// The guide's 3D figure, in scene units: a translucent chest (an ellipsoid) with the app's red lungs inside,
/// arms from the shoulders to the elbows and on to the hands, and a phone held in both hands in front of the
/// body. "Elbows resting on your ribs" puts each elbow against the side of the chest, also as it widens.
nonisolated enum BreathingGuideFigure {
    static let torsoRadii   = SIMD3<Double>(0.5, 0.78, 0.3)
    static let chestWiden   = 0.08          // the chest is this much wider (and 0.75 of it deeper) at a full breath
    static let armRadius    = 0.06
    static let elbowHeight  = -0.38
    static let shoulder     = SIMD3<Double>(0.36, 0.5, 0)
    static let hand         = SIMD3<Double>(0.14, -0.5, 0.56)
    static let phoneCentre  = SIMD3<Double>(0, -0.47, 0.6)
    static let phoneSize    = SIMD3<Double>(0.3, 0.56, 0.035)
    static let phoneTilt    = 0.7           // radians; the top leans away from the body, the screen faces the eyes
    static let lungsScale   = 0.37
    static let lungsCentreY = 0.18
    static let headCentre   = SIMD3<Double>(0, 1.0, 0)
    static let headRadius   = 0.2

    /// Half the chest's width at a height, for a chest `chest` of the way to a full breath.
    static func ribSide(atHeight y: Double, chest: Double) -> Double {
        let k = 1 - (y / torsoRadii.y) * (y / torsoRadii.y)
        return torsoRadii.x * (1 + chestWiden * min(1, max(0, chest))) * max(0, k).squareRoot()
    }

    /// Where an elbow is (the viewer's right side; mirror x for the other). Resting: touching the side of
    /// the ribs. Out: further out, a little higher and forward.
    static func elbow(elbows: Double, chest: Double) -> SIMD3<Double> {
        let e = min(1, max(0, elbows))
        let resting = ribSide(atHeight: elbowHeight, chest: chest) + armRadius
        let out = resting + 0.38
        return SIMD3(out + (resting - out) * e, elbowHeight + 0.08 * (1 - e), 0.22 - 0.2 * e)
    }
}

/// Round 5, item 1: every spoken answer in Breathing goes through the chat's SafetyChecker before
/// anything else. The text is only held in memory for this check and never stored. A match returns the
/// chat's own crisis response with the help lines for the user's region (988 only for the US, Canada
/// and US territories); the screen then stops the exercise and shows it.
enum BreathingSafety {
    static func crisisResponse(for heard: String, region: String? = SafetyChecker.currentRegion) -> String? {
        let checker = SafetyChecker()
        return checker.containsRisk(heard) ? checker.crisisResponse(forRegion: region) : nil
    }
}

/// Round 5, item 6: which face the Breathing screen shows. It opens on Alex's intro and flips to the
/// lungs once the exercise begins; it never flips back.
nonisolated enum BreathingFace: Equatable {
    case intro, lungs

    static let first = BreathingFace.intro

    static func after(_ face: BreathingFace, step: BreathingConversation.Step) -> BreathingFace {
        face == .lungs || step == .begin ? .lungs : .intro
    }
}

/// Round 4, item 8: Sign in with Apple. Only the Apple user identifier and the first name are kept, on
/// this device, under their own two keys; nothing is sent to Jabe. Apple sends the name only on the
/// first sign-in, so a later sign-in without one keeps the saved name (for the same Apple ID only).
nonisolated enum AppleAccount {
    static let userIDKey    = "appleSignInUserID"
    static let givenNameKey = "appleSignInGivenName"

    static func userID(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: userIDKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func givenName(in defaults: UserDefaults = .standard) -> String? {
        let name = defaults.string(forKey: givenNameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    static func save(userID: String, givenName: String?, to defaults: UserDefaults = .standard) {
        let name = givenName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sameUser = defaults.string(forKey: userIDKey) == userID
        defaults.set(userID, forKey: userIDKey)
        if !name.isEmpty { defaults.set(name, forKey: givenNameKey) }
        else if !sameUser { defaults.removeObject(forKey: givenNameKey) }
    }

    static func signOut(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: userIDKey)
        defaults.removeObject(forKey: givenNameKey)
    }
}

/// The calls to Apple's Sign in with Apple service (AuthenticationServices). No Jabe server is involved.
enum AppleSignIn {

    /// Forgets the saved account if the user has stopped using Sign in with Apple for this app
    /// (Settings → Apple ID → Sign in with Apple). Only an explicit "revoked" clears it.
    static func refreshCredentialState() async {
        guard let id = AppleAccount.userID() else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: id)
        if state == .revoked { AppleAccount.signOut() }
    }

    /// Saves the result; returns a message to show, or nil.
    static func handle(_ result: Result<ASAuthorization, Error>) -> String? {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                return "Sign in didn't finish. Please try again."
            }
            AppleAccount.save(userID: credential.user, givenName: credential.fullName?.givenName)
            return nil
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return nil }
            return failureMessage(code: (error as NSError).code)
        }
    }

    /// Round 5, item 2: the code tells the causes apart. 1000 (unknown) is what iOS returns when the app
    /// was built without the Sign in with Apple entitlement, or no Apple ID is signed in on the device.
    static func failureMessage(code: Int) -> String {
        "Sign in with Apple isn't available right now (error \(code)). Please try again later."
    }
}

#if DEBUG
/// SIMULATOR TESTING ONLY, compiled out of Release. The simulator has no real microphone input and no
/// motion sensor, so these launch arguments stand in for them:
///   -breathingDebugAnswers "fine,yes,no"   → the answer to each question in turn ("silent" = no answer,
///                                             "denied" = microphone refused); none left = no answer
///   -breathingDebugMotion "follow,still,…"  → a fake chest: calibrates on natural breathing, then for
///                                             each guided inhale breathes along ("follow") or stays still;
///                                             after a pause it breathes in again after 8 s
nonisolated enum BreathingDebug {
    static var rawAnswers: String? { UserDefaults.standard.string(forKey: "breathingDebugAnswers") }
    static var rawMotion: String?  { UserDefaults.standard.string(forKey: "breathingDebugMotion") }
    static let resumeAfterSeconds  = 8.0

    static func answers(from raw: String?) -> [String] {
        (raw ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func inhalePlan(from raw: String?) -> [Bool] {
        answers(from: raw).map { $0 == "follow" }
    }
}

/// TEST BUILDS ONLY, compiled out of Release (2026-11-22). A timestamped record of what the motion
/// sensor saw and what the lungs showed, so Joel can line it up against his own breaths on a real
/// iPhone. One CSV file per session in the app's Documents folder (Xcode → Devices and Simulators →
/// the app → Download Container), and every line also printed to the Xcode console after `prefix`.
/// Rows: `sensor` (20 a second: raw gravity, the tracker's raw tilt and smoothed level in degrees along
/// the breathing axis, its lungStep, its verdict, the lungs' size and air), `frame` (each drawn frame:
/// the air the breath asks for and the air actually shown after the glide), and `event` (calibration,
/// phases, pauses). Nothing leaves the device.
nonisolated enum BreathingDebugLog {
    static let prefix = "[JabeBreath]"
    static let header = "clock,t,kind,gx,gy,gz,accel,tilt_deg,level_deg,lungStep,breath,lungScale,air,shownAir,note"

    /// Local clock time, HH:mm:ss.SSS, to compare with a stopwatch or a screen recording.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let ms = min(999, Int((Double(c.nanosecond ?? 0) / 1_000_000).rounded()))
        return String(format: "%02d:%02d:%02d.%03d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ms)
    }

    private static func row(_ date: Date, _ since: Double, _ kind: String, _ fields: [String], calendar: Calendar) -> String {
        ([clock(date, calendar: calendar), String(format: "%.3f", since), kind] + fields).joined(separator: ",")
    }

    private static func f(_ value: Double, _ digits: Int = 4) -> String { String(format: "%.\(digits)f", value) }
    private static func degrees(_ radians: Double) -> String { f(radians * 180 / .pi, 5) }

    static func sensorLine(at date: Date, since: Double, sample: BreathMotionSample, tracker: BreathTracker?,
                           lungScale: CGFloat, calendar: Calendar = .current) -> String {
        let g = sample.gravity
        let trackerFields: [String] = tracker.map { t in
            [degrees(t.tilt), t.smoothedLevel.map(degrees) ?? "", f(t.lungStep), "\(t.breath)"]
        } ?? ["", "", "", ""]
        let air = Lungs3D.airLevel(for: lungScale, reduceMotion: false)
        return row(date, since, "sensor",
                   [f(g.x, 6), f(g.y, 6), f(g.z, 6), f(sample.userAcceleration)] + trackerFields
                   + [f(Double(lungScale)), f(air), "", ""], calendar: calendar)
    }

    /// `airClock` (in the note) only advances while the air's wave and bubbles move.
    static func frameLine(at date: Date, since: Double, target: Double, shown: Double, airClock: Double,
                          calendar: Calendar = .current) -> String {
        row(date, since, "frame", Array(repeating: "", count: 9) + [f(target), f(shown), "airClock=" + f(airClock, 3)],
            calendar: calendar)
    }

    static func eventLine(at date: Date, since: Double, _ note: String, calendar: Calendar = .current) -> String {
        let clean = note.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
        return row(date, since, "event", Array(repeating: "", count: 11) + [clean], calendar: calendar)
    }
}

/// Writes BreathingDebugLog lines while a breathing session runs (begin on the sensor's start, end on
/// its stop). Off between sessions; lines sent then are dropped.
final class BreathingDebugRecorder {
    static let shared = BreathingDebugRecorder(
        directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first, echo: true)

    private let directory: URL?
    private let echo: Bool
    private var handle: FileHandle?
    private var started = Date()

    init(directory: URL?, echo: Bool) {
        self.directory = directory
        self.echo = echo
    }

    var isRecording: Bool { handle != nil }

    func begin() {
        guard handle == nil, let directory else { return }
        started = Date()
        let stamp = BreathingDebugLog.clock(started).replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: ".", with: "-")
        let d = Calendar.current.dateComponents([.year, .month, .day], from: started)
        let day = String(format: "%04d%02d%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
        let url = directory.appendingPathComponent("breathing-\(day)-\(stamp).csv")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let opened = try? FileHandle(forWritingTo: url) else { return }
        handle = opened
        write(BreathingDebugLog.header)
        event("session begin; file \(url.lastPathComponent)")
    }

    func end() {
        guard let handle else { return }
        event("session end")
        try? handle.close()
        self.handle = nil
    }

    func sensor(_ sample: BreathMotionSample, tracker: BreathTracker?, lungScale: CGFloat) {
        guard isRecording else { return }
        let now = Date()
        write(BreathingDebugLog.sensorLine(at: now, since: now.timeIntervalSince(started), sample: sample,
                                           tracker: tracker, lungScale: lungScale))
    }

    func frame(target: Double, shown: Double, airClock: Double) {
        guard isRecording else { return }
        let now = Date()
        write(BreathingDebugLog.frameLine(at: now, since: now.timeIntervalSince(started), target: target, shown: shown,
                                          airClock: airClock))
    }

    func event(_ note: String) {
        guard isRecording else { return }
        let now = Date()
        write(BreathingDebugLog.eventLine(at: now, since: now.timeIntervalSince(started), note))
    }

    private func write(_ line: String) {
        if echo { print(BreathingDebugLog.prefix, line) }
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }
}
#endif

/// The lungs keep the old circle's size rules. At full size they are drawn 1.5x their frame, so they
/// spill a quarter of their size past the frame on each side (55 pt for 220 pt). scaleEffect takes up
/// no layout space, so that room is reserved above and below; without it the full-size visual covered
/// the "Box Breathing" heading (pre-existing on main). On short screens (iPhone SE) it shrinks.
nonisolated enum BreathingLayout {
    static let preferredCircleSize: CGFloat = 220
    static let minimumCircleSize: CGFloat   = 120
    static let maxScale: CGFloat            = LungsMotion.fullScale
    static let columnSpacing: CGFloat       = 28
    /// Everything in the column except the lungs: heading, two description lines, up to three status
    /// lines, the controls row, and the four 28 pt gaps, with a little to spare.
    static let otherContentHeight: CGFloat  = 330

    static func overflow(for size: CGFloat) -> CGFloat { size * (maxScale - 1) / 2 }

    /// Round 6: the 3D lungs are drawn in a view as big as the full-size lungs (a 3D view cannot draw
    /// past its own edges), which is exactly the frame plus the room reserved above and below.
    static func visualFrame(for size: CGFloat) -> CGFloat { size * maxScale }

    /// The largest visual (up to 220 pt) whose full-size drawing fits beside the other content.
    static func circleSize(forHeight height: CGFloat) -> CGFloat {
        let fitting = ((height - otherContentHeight) / maxScale).rounded(.down)
        return min(preferredCircleSize, max(minimumCircleSize, fitting))
    }
}

/// Round 6: the lungs as a 3D model, built in code with SceneKit (no model file, no licensed asset).
/// Scene units: at rest the model spans about -1...1; the camera shows -1.5...1.5, so the lungs still
/// fit at full size (1.5x). The viewer's left is the person's right lung; the person's left lung has
/// the cardiac notch on its inner edge. This part is plain geometry and maths, so the tests check it.
nonisolated enum Lungs3D {

    enum Side: CaseIterable {
        case viewerLeft, viewerRight
        /// -1 on the viewer's left, +1 on the right.
        var sign: Float { self == .viewerLeft ? -1 : 1 }
    }

    struct Mesh {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt16] = []

        /// The enclosed volume, positive only when every triangle is wound to face outward.
        var signedVolume: Float {
            stride(from: 0, to: indices.count - 2, by: 3).reduce(Float(0)) { sum, i in
                let a = positions[Int(indices[i])], b = positions[Int(indices[i + 1])], c = positions[Int(indices[i + 2])]
                return sum + simd_dot(a, simd_cross(b, c)) / 6
            }
        }
    }

    /// One airway tube, from `start` to `end`.
    struct Segment {
        let start: SIMD3<Float>
        let end: SIMD3<Float>
        let radius: Float
    }

    /// Where the trachea splits in two. The lungs grow from here, as the 2D lungs grew from near the top.
    static let carina                 = SIMD3<Float>(0, 0.42, 0)
    static let tracheaTop: Float      = 1.0
    static let tracheaRadius: Float   = 0.085
    /// Half the height (and width) the camera shows, in scene units.
    static let viewHalfExtent: Float  = 1.5
    static let lobeCentreX: Float     = 0.5
    static let lobeCentreY: Float     = -0.3
    static let lobeHalfWidth: Float   = 0.44
    static let lobeHalfHeight: Float  = 0.95
    static let lobeHalfDepth: Float   = 0.36

    /// The gentle idle turn, this far either way from facing front, this many seconds each way.
    static let swayDegrees: Double    = 14
    static let swaySeconds: Double    = 5

    /// The lungs may turn unless the exercise is paused (they hold still) or Reduce Motion is on. Since
    /// 2026-11-22 the scene turns them only while the air also moves (`Lungs3DScene.update`).
    static func sways(reduceMotion: Bool, paused: Bool) -> Bool { !reduceMotion && !paused }

    /// The breath detector's scale (rest 1.0 to full 1.5) as the lobes' 3D scale: the full amount in
    /// width, half as much in height (as the 2D lungs did), a little in depth. A bad value counts as rest.
    /// The air in the lobes: 0 when breathed out, 1 when full. Reduce Motion gets a steady half-full look.
    /// The same while the app listens to the user's natural breathing: only the detector moves it.
    static func airLevel(for scale: CGFloat, reduceMotion: Bool) -> Double {
        if reduceMotion { return 0.5 }
        guard !scale.isNaN else { return 0 }
        let rest = LungsMotion.restScale, full = LungsMotion.fullScale
        return Double(min(full, max(rest, scale)) - rest) / Double(full - rest)
    }

    /// What VoiceOver hears for the lungs.
    static func accessibilityValue(for scale: CGFloat, listening: Bool) -> String {
        if listening { return "listening to your breathing" }
        return scale > LungsMotion.restScale + 0.05 ? "breathing in" : "at rest"
    }

    /// The lobes are red, as a real lung is.
    static let lobeRed = UIColor(red: 0.74, green: 0.18, blue: 0.20, alpha: 1)

    static func lobeScale(for scale: CGFloat) -> SIMD3<Float> {
        let rest = LungsMotion.restScale, full = LungsMotion.fullScale
        let clamped = scale.isNaN ? rest : min(full, max(rest, scale))
        let grow = Float(clamped - rest)
        return SIMD3(1 + grow, 1 + grow * 0.5, 1 + grow * 0.6)
    }

    private static let rows = 48, columns = 64

    /// One lobe: a sphere reshaped into a lung (narrow apex, broad flat base, flatter inner side, a
    /// shallow fissure, and the cardiac notch on the person's left lung).
    static func lobeMesh(_ side: Side) -> Mesh {
        var mesh = Mesh()
        for i in 0...rows {
            let theta = Float.pi * Float(i) / Float(rows)
            for j in 0..<columns {
                let phi = 2 * Float.pi * Float(j) / Float(columns)
                mesh.positions.append(lobePoint(ux: sin(theta) * cos(phi), uy: cos(theta), uz: sin(theta) * sin(phi), side: side))
            }
        }
        for i in 0..<rows {
            for j in 0..<columns {
                let a = i * columns + j, b = i * columns + (j + 1) % columns
                let c = a + columns, d = b + columns
                mesh.indices += [a, b, c, b, d, c].map { UInt16($0) }
            }
        }
        mesh.normals = vertexNormals(mesh.positions, mesh.indices)
        // The apex and the base are one point each: give every copy of it the same normal.
        for range in [0..<columns, (rows * columns)..<((rows + 1) * columns)] {
            let sum = mesh.normals[range].reduce(SIMD3<Float>.zero, +)
            let normal = simd_length(sum) > 0 ? simd_normalize(sum) : SIMD3<Float>(0, 1, 0)
            for k in range { mesh.normals[k] = normal }
        }
        return mesh
    }

    private static func lobePoint(ux rawX: Float, uy: Float, uz rawZ: Float, side: Side) -> SIMD3<Float> {
        // A tall ellipsoid comes to a point at the top; widen the upper half into a rounded dome.
        let radial = (1 - uy * uy).squareRoot()
        let dome: Float = uy > 0 && radial > 0 ? pow(radial, 0.55) / radial : 1
        let ux = rawX * dome, uz = rawZ * dome
        let s = side.sign
        let m = -s * ux                                         // + toward the middle of the chest
        let t = (1 - uy) / 2                                    // 0 at the apex, 1 at the base
        let width = 0.64 + 0.36 * sin(min(t * 1.9, 1) * .pi / 2)   // rounded apex, broad base
        var inward = m > 0 ? m * width * 0.62 : m * width       // the inner side is flatter
        if side == .viewerRight && m > 0 {                      // the cardiac notch (person's left lung)
            inward -= 0.30 * m * exp(-pow((t - 0.72) / 0.13, 2))
        }
        // The oblique fissure: a shallow groove from high on the inner side to low on the outer side.
        let fissure = uy - (0.1 + 0.55 * m)
        let groove = 1 - 0.05 * exp(-pow(fissure / 0.07, 2))
        let y = uy < -0.5 ? -0.5 + (uy + 0.5) * 0.35 : uy       // a flatter base, on the diaphragm
        return SIMD3(s * lobeCentreX - s * inward * groove * lobeHalfWidth,
                     lobeCentreY + y * lobeHalfHeight,
                     uz * (0.65 + 0.35 * width) * groove * lobeHalfDepth)
    }

    private static func vertexNormals(_ positions: [SIMD3<Float>], _ indices: [UInt16]) -> [SIMD3<Float>] {
        var sums = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            sums[a] += n; sums[b] += n; sums[c] += n
        }
        return sums.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3<Float>(0, 1, 0) }
    }

    /// The main bronchus from the carina to the lung's root, then three lobar branches that split in two.
    static func airwaySegments(_ side: Side) -> [Segment] {
        let s = side.sign
        let hilum  = SIMD3<Float>(0.27 * s, 0.16, 0)
        let centre = SIMD3<Float>(s * lobeCentreX, lobeCentreY, 0)
        var segments = [Segment(start: carina, end: hilum, radius: 0.055)]
        let lobar: [SIMD3<Float>] = [SIMD3(0.06 * s, 0.55, 0.02), SIMD3(0.14 * s, 0.05, 0.06), SIMD3(0.04 * s, -0.30, -0.04)]
        for (n, offset) in lobar.enumerated() {
            let end = centre + offset
            segments.append(Segment(start: hilum, end: end, radius: 0.034))
            for turn: Float in [-1, 1] {
                let lean = SIMD3<Float>(0, 0, 0.05 * turn * (n % 2 == 0 ? 1 : -1))
                segments.append(Segment(start: end, end: end + turned((end - hilum) * 0.3, degrees: 32 * turn) + lean,
                                        radius: 0.02))
            }
        }
        return segments
    }

    /// Turns a vector about the depth axis.
    private static func turned(_ v: SIMD3<Float>, degrees: Float) -> SIMD3<Float> {
        let r = degrees * .pi / 180
        return SIMD3(v.x * cos(r) - v.y * sin(r), v.x * sin(r) + v.y * cos(r), v.z)
    }
}

/// The air inside the lobes. Joel, 2026-11-21: "The air fills not smooth and the air wasn't quality. Can you
/// make it 3D animated air inside the lungs?" Before, the air was the lobe's own triangles shown below a
/// line, so it rose one mesh row at a time with jagged edges. Now a shader on the lobe draws it: a soft
/// surface at an exact height (with a slow wave), a paler, lit-from-inside red below it that is brightest
/// just under the surface, a glowing rim where the lobe curves away, a highlight drifting up through the
/// air, and small bubbles rising. Built in code (SceneKit's own shader hook), no image or model file.
/// The shown level glides toward the breath every frame, so it no longer jumps 20 times a second.
/// The breath still drives it: rest = no air, full breath = full, a hold holds (wave and bubbles stop too), Reduce Motion = a steady
/// half-full with nothing moving, paused = everything holds still.
nonisolated enum LungsAir {
    /// Half the height of the soft surface, in scene units (the lobes are about 1.6 tall).
    static let edgeWidth: Float = 0.03
    /// How quickly the shown level catches up with the breath: the same 0.12 s as the lungs' own easing.
    static let easeSeconds = 0.12
    /// The bubbles' clock never jumps more than this in one frame (for example after the app was away).
    static let maximumStep = 0.1
    /// A frame-to-frame change in the shown level smaller than this counts as still (the glide settling).
    static let stillChange = 0.001

    /// Joel, 2026-11-22: the wave and bubbles kept moving while he held his breath, which looked like
    /// breathing. They now move only while the shown air rises or falls.
    static func airMoves(previous: Double?, shown: Double) -> Bool {
        guard let previous, previous.isFinite, shown.isFinite else { return false }
        return abs(shown - previous) >= stillChange
    }

    /// The lowest and highest point of a lobe, where the air starts and where it is full.
    static func heightRange(of mesh: Lungs3D.Mesh) -> (bottom: Float, top: Float) {
        let ys = mesh.positions.map { $0.y }
        return (ys.min() ?? 0, ys.max() ?? 0)
    }

    /// The height of the air's surface for a level from 0 (breathed out) to 1 (full). The surface starts
    /// two edge-widths below the lobe and ends two above it, so no air shows at rest and none is missing
    /// at the top. A bad level counts as no air.
    static func surfaceHeight(level: Double, bottom: Float, top: Float) -> Float {
        let margin = 2 * edgeWidth
        let clamped = level.isNaN ? 0 : min(1, max(0, level))
        return bottom - margin + Float(clamped) * (top - bottom + 2 * margin)
    }

    /// The level shown this frame: a glide toward the breath's level over `dt` seconds. Reduce Motion
    /// shows the level as it is. The first frame starts at the target; a bad time step changes nothing.
    static func shown(previous: Double?, target: Double, dt: Double, reduceMotion: Bool) -> Double {
        guard target.isFinite else { return previous ?? 0 }
        guard let previous, !reduceMotion else { return target }
        guard dt.isFinite, dt > 0 else { return previous }
        return previous + (target - previous) * BreathMath.alpha(dt: dt, tau: easeSeconds)
    }

    /// 1 when the wave, the drifting highlight and the bubbles show; 0 under Reduce Motion.
    static func liveliness(reduceMotion: Bool) -> Float { reduceMotion ? 0 : 1 }

    /// The clock the wave, highlight and bubbles run on. It stands still unless the air is moving: the
    /// scene passes `moving` only while the shown level rises or falls (`airMoves`) and the lungs may move
    /// (`Lungs3D.sways`: not while paused, not under Reduce Motion).
    static func advance(clock: Double, dt: Double, moving: Bool) -> Double {
        guard moving, dt.isFinite, dt > 0 else { return clock }
        return clock + min(dt, maximumStep)
    }

    /// The values the app sets on the shader each frame (`Lungs3DScene.update`).
    static let shaderKeys = ["airSurface", "airBottom", "airEdge", "airClock", "airLively"]

    /// SceneKit surface shader (Metal) for the lobe material. Works in the lobe's own coordinates, so the
    /// air stays inside the lobe as it grows and turns. No `pow` on values that can be negative (undefined
    /// in Metal): squares are written out.
    static let surfaceShader = """
    #pragma arguments
    float airSurface;
    float airBottom;
    float airEdge;
    float airClock;
    float airLively;

    #pragma body
    float3 p = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xyz;
    float edge = max(airEdge, 0.001);

    // The air's surface, with a slow, shallow wave.
    float wave = airLively * 0.012 * (sin(p.x * 9.0 + airClock * 1.6) + sin(p.z * 11.0 - airClock * 1.2));
    float surfaceY = airSurface + wave;
    float inAir = 1.0 - smoothstep(surfaceY - edge, surfaceY + edge, p.y);

    // 0 just under the surface, 1 at the base of the lobe.
    float depth = saturate((surfaceY - p.y) / max(surfaceY - airBottom, 0.05));

    // Air makes the lobe a lighter red, lit from inside: brightest under the surface, deeper at the base.
    // It stays red (Joel: the lungs are red); only the empty part above the air is a little darker.
    // SceneKit shades in LINEAR colour, so every colour here is linear: screen red (0.92, 0.30, 0.30) is
    // (0.83, 0.07, 0.07). Screen values written here directly turned the air pink (seen on the simulator).
    float3 airColour = mix(float3(0.83, 0.07, 0.07), float3(0.48, 0.018, 0.022), depth);
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb * 0.8, airColour, inAir * 0.75);
    float3 glow = float3(0.17, 0.007, 0.007) * (1.0 - 0.6 * depth) * inAir;

    // A rim of light where the lobe curves away from the viewer gives the air its rounded, 3D look.
    float facing = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    float rim = (1.0 - facing) * (1.0 - facing);
    glow += float3(0.22, 0.018, 0.018) * rim * inAir;

    // The bright line where the air meets the rest of the lobe.
    float b = (p.y - surfaceY) / edge;
    glow += float3(0.39, 0.10, 0.10) * exp(-b * b);

    // A soft highlight drifting up through the air, about every five and a half seconds.
    float sheenY = mix(airBottom, surfaceY, fract(airClock * 0.18));
    float s = (p.y + 0.2 * p.z - sheenY) / 0.09;
    glow += float3(0.17, 0.03, 0.03) * exp(-s * s) * inAir * airLively;

    // Small bubbles rising inside the air, fading out just before the surface.
    float2 grid = float2(abs(p.x) * 13.0 + p.z * 7.0, (p.y - airClock * 0.22) * 11.0);
    float2 cell = floor(grid);
    float2 local = fract(grid) - 0.5;
    float h = fract(sin(dot(cell, float2(12.9898, 78.233))) * 43758.5453);
    float2 offset = (float2(fract(h * 7.13), fract(h * 3.71)) - 0.5) * 0.5;
    float r = 0.11 + 0.09 * fract(h * 5.3);
    float d = length(local - offset);
    float bubble = (0.35 * (1.0 - smoothstep(r * 0.55, r, d)) + 0.65 * smoothstep(r * 0.55, r * 0.8, d) * (1.0 - smoothstep(r * 0.8, r, d)));
    bubble *= step(0.6, h) * inAir * smoothstep(0.0, 0.1, surfaceY - p.y) * airLively;
    glow += float3(0.61, 0.22, 0.22) * bubble * 0.45;

    _surface.emission.rgb += glow;
    """
}

/// The SceneKit scene for `Lungs3D`: lit, softly translucent lobes with the airway tree inside, a ringed
/// trachea, and a gentle idle turn. It keeps the nodes the breath moves.
final class Lungs3DScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let turntable = SCNNode()
    private let lungs = SCNNode()            // both lobes and the bronchi; they grow from the carina
    private let lobeMaterial = SCNMaterial()
    private let airwayMaterial = SCNMaterial()
    private let tracheaMaterial = SCNMaterial()
    private let ringMaterial = SCNMaterial()
    private var lastScale: SIMD3<Float>?
    private static let swayKey = "sway"
    /// The lobes' height range (both lobes share it), the air level shown now, and the air's clock.
    private let lobeHeights: (bottom: Float, top: Float)
    private var shownAir: Double?
    private(set) var airClock = 0.0
    private var lastFrame: TimeInterval?
    /// Whether the slow turn is running now.
    var isTurning: Bool { turntable.action(forKey: Self.swayKey) != nil }

    init() {
        lobeHeights = LungsAir.heightRange(of: Lungs3D.lobeMesh(.viewerLeft))
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.camera?.zNear = 0.1
        // Far enough that the view shows `viewHalfExtent` above and below the centre.
        camera.simdPosition = SIMD3(0, 0, Lungs3D.viewHalfExtent / Float(tan(15 * Double.pi / 180)))
        scene.rootNode.addChildNode(camera)

        addLight(.ambient, intensity: 380, angles: SCNVector3Zero)
        addLight(.directional, intensity: 900, angles: SCNVector3(-0.45, -0.55, 0))   // key, upper left front
        addLight(.directional, intensity: 450, angles: SCNVector3(0.2, 2.5, 0))       // rim, from behind

        let tilt = SCNNode()
        tilt.eulerAngles.x = 0.12                                    // seen a little from above
        scene.rootNode.addChildNode(tilt)
        tilt.addChildNode(turntable)

        lungs.simdPosition = Lungs3D.carina
        lungs.simdPivot = simd_float4x4(translation: Lungs3D.carina)
        turntable.addChildNode(lungs)

        for material in [lobeMaterial, airwayMaterial, tracheaMaterial, ringMaterial] {
            material.lightingModel = .blinn
            material.specular.contents = UIColor(white: 1, alpha: 0.55)
            material.shininess = 0.35
        }
        lobeMaterial.diffuse.contents    = Lungs3D.lobeRed
        lobeMaterial.emission.contents   = UIColor(red: 0.16, green: 0.02, blue: 0.03, alpha: 1)
        lobeMaterial.transparency = 0.9
        lobeMaterial.transparencyMode = .dualLayer
        airwayMaterial.diffuse.contents  = UIColor(red: 0.86, green: 0.56, blue: 0.58, alpha: 1)
        tracheaMaterial.diffuse.contents = UIColor(red: 0.93, green: 0.80, blue: 0.80, alpha: 1)
        // The air is drawn inside the lobe's own surface by a shader (LungsAir); it starts empty.
        lobeMaterial.shaderModifiers = [.surface: LungsAir.surfaceShader]
        setAir(level: 0, lively: 0)

        for side in Lungs3D.Side.allCases {
            for segment in Lungs3D.airwaySegments(side) { lungs.addChildNode(tube(segment, airwayMaterial)) }
            let lobe = SCNNode(geometry: Self.geometry(Lungs3D.lobeMesh(side), lobeMaterial))
            lobe.renderingOrder = 1                                  // drawn after the airway inside it
            lungs.addChildNode(lobe)
        }

        let trachea = tube(Lungs3D.Segment(start: Lungs3D.carina, end: SIMD3(0, Lungs3D.tracheaTop, 0),
                                           radius: Lungs3D.tracheaRadius), tracheaMaterial)
        turntable.addChildNode(trachea)
        for y in stride(from: Lungs3D.carina.y + 0.06, through: Lungs3D.tracheaTop - 0.04, by: 0.06) {
            let ring = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(Lungs3D.tracheaRadius) + 0.004, pipeRadius: 0.012))
            ring.geometry?.firstMaterial = ringMaterial
            ring.simdPosition = SIMD3(0, y, 0)
            turntable.addChildNode(ring)
        }
    }

    /// Called on every SwiftUI update and every animation frame (`time`): the breath scale (eased over
    /// 0.12 s, as the 2D lungs were), the air (gliding toward the breath's level), the colours (the 30-day
    /// reward theme), and whether the slow turn runs (only while the air moves).
    func update(scale: CGFloat, air: Double, ring: UIColor, sways: Bool, time: TimeInterval, reduceMotion: Bool) {
        let target = Lungs3D.lobeScale(for: scale)
        if target != lastScale {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = lastScale == nil ? 0 : 0.12
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .linear)
            lungs.simdScale = target
            SCNTransaction.commit()
            lastScale = target
        }
        ringMaterial.diffuse.contents    = Self.mix(ring, .white, 0.55)
        let dt = lastFrame.map { time - $0 } ?? 0
        lastFrame = time
        let level = LungsAir.shown(previous: shownAir, target: air, dt: dt, reduceMotion: reduceMotion)
        // 2026-11-22: the wave, highlight and bubbles move only while the shown air rises or falls (and
        // never while paused or under Reduce Motion), so a held breath looks held.
        let airMoving = sways && !reduceMotion && LungsAir.airMoves(previous: shownAir, shown: level)
        shownAir = level
        airClock = LungsAir.advance(clock: airClock, dt: dt, moving: airMoving)
        #if DEBUG
        BreathingDebugRecorder.shared.frame(target: air, shown: level, airClock: airClock)
        #endif
        setAir(level: level, lively: LungsAir.liveliness(reduceMotion: reduceMotion))
        // Joel, 2026-11-22: the slow turn also runs only while the air moves, so still lungs look still.
        setSway(airMoving)
    }

    private func setAir(level: Double, lively: Float) {
        let surface = LungsAir.surfaceHeight(level: level, bottom: lobeHeights.bottom, top: lobeHeights.top)
        let values: [String: Float] = ["airSurface": surface, "airBottom": lobeHeights.bottom,
                                       "airEdge": LungsAir.edgeWidth, "airClock": Float(airClock), "airLively": lively]
        for (key, value) in values { lobeMaterial.setValue(NSNumber(value: value), forKey: key) }
    }

    /// Air still, paused or Reduce Motion: the turn stops where it is (nothing snaps). Air moving: it carries on.
    private func setSway(_ on: Bool) {
        let running = turntable.action(forKey: Self.swayKey) != nil
        if on && !running {
            let angle = CGFloat(Lungs3D.swayDegrees * Double.pi / 180)
            let right = SCNAction.rotateTo(x: 0, y: angle, z: 0, duration: Lungs3D.swaySeconds, usesShortestUnitArc: true)
            let left  = SCNAction.rotateTo(x: 0, y: -angle, z: 0, duration: Lungs3D.swaySeconds, usesShortestUnitArc: true)
            right.timingMode = .easeInEaseOut
            left.timingMode  = .easeInEaseOut
            turntable.runAction(.repeatForever(.sequence([right, left])), forKey: Self.swayKey)
        } else if !on && running {
            turntable.removeAction(forKey: Self.swayKey)
        }
    }

    private func addLight(_ type: SCNLight.LightType, intensity: CGFloat, angles: SCNVector3) {
        let light = SCNLight()
        light.type = type
        light.intensity = intensity
        let node = SCNNode()
        node.light = light
        node.eulerAngles = angles
        scene.rootNode.addChildNode(node)
    }

    /// A rounded tube along a segment (a cylinder with a ball at the far end, so joints look smooth).
    private func tube(_ segment: Lungs3D.Segment, _ material: SCNMaterial) -> SCNNode {
        let length = simd_length(segment.end - segment.start)
        let cylinder = SCNCylinder(radius: CGFloat(segment.radius), height: CGFloat(length))
        cylinder.radialSegmentCount = 24
        cylinder.firstMaterial = material
        let node = SCNNode(geometry: cylinder)
        node.simdPosition = (segment.start + segment.end) / 2
        if length > 0 {
            node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(segment.end - segment.start))
        }
        let joint = SCNNode(geometry: SCNSphere(radius: CGFloat(segment.radius)))
        joint.geometry?.firstMaterial = material
        joint.simdPosition = SIMD3(0, length / 2, 0)
        node.addChildNode(joint)
        return node
    }

    private static func sources(_ mesh: Lungs3D.Mesh) -> [SCNGeometrySource] {
        [SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }),
         SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) })]
    }

    static func geometry(_ mesh: Lungs3D.Mesh, _ material: SCNMaterial) -> SCNGeometry {
        let element  = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources(mesh), elements: [element])
        geometry.firstMaterial = material
        return geometry
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        guard a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1), b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return a }
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}

private extension simd_float4x4 {
    init(translation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t.x, t.y, t.z, 1)
    }
}

/// Hosts the SceneKit view. It never takes touches, so the screen's gestures and VoiceOver are unchanged.
struct Lungs3DView: UIViewRepresentable {
    let scale: CGFloat
    let air: Double
    let ring: Color
    let sways: Bool
    let time: TimeInterval
    let reduceMotion: Bool

    func makeCoordinator() -> Lungs3DScene { Lungs3DScene() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = context.coordinator.scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        update(context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) { update(context.coordinator) }

    private func update(_ scene: Lungs3DScene) {
        scene.update(scale: scale, air: air, ring: UIColor(ring), sways: sways, time: time, reduceMotion: reduceMotion)
    }
}

/// The breathing visual: 3D lungs (round 6; they replace the round 4 2D drawing). No text is drawn on
/// it. The lobes widen with `scale`, which comes only from the breath detector, and the idle turn holds
/// still while the exercise is paused. It is drawn at the full-size frame (BreathingLayout.visualFrame).
struct LungsView: View {
    let size: CGFloat
    let scale: CGFloat
    let ring: Color
    var paused = false
    /// True while the app learns the user's natural breathing (only VoiceOver's wording changes).
    var listening = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frame = BreathingLayout.visualFrame(for: size)
        // 2026-11-21: redrawn up to 30 times a second so the air glides and its bubbles rise; not under
        // Reduce Motion, where the air is a steady half-full and nothing moves.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            Lungs3DView(scale: scale, air: Lungs3D.airLevel(for: scale, reduceMotion: reduceMotion), ring: ring,
                        sways: Lungs3D.sways(reduceMotion: reduceMotion, paused: paused),
                        time: context.date.timeIntervalSinceReferenceDate, reduceMotion: reduceMotion)
        }
            .frame(width: frame, height: frame)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lungs")
            .accessibilityValue(Lungs3D.accessibilityValue(for: scale, listening: listening))
            .accessibilityIdentifier("breathingLungs")
    }
}

/// The listening countdown (Joel, 2026-11-22): a teal ring that empties over the 8 seconds, stopwatch-style
/// tick marks around it (a long one per second), and the whole seconds left in the middle. Drawn in SwiftUI.
struct BreathingTimeRing: View {
    let start: Date
    var size: CGFloat = 64

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            let left = BreathingListening.fractionLeft(elapsed: elapsed)
            let seconds = BreathingListening.secondsLeft(elapsed: elapsed)
            ZStack {
                ForEach(0..<BreathingListening.tickCount, id: \.self) { index in
                    let major = BreathingListening.isMajorTick(index)
                    Capsule()
                        .fill(Color.secondary.opacity(major ? 0.7 : 0.35))
                        .frame(width: major ? 2 : 1, height: major ? 6 : 3)
                        .offset(y: -size / 2 + (major ? 3 : 1.5))
                        .rotationEffect(.degrees(Double(index) / Double(BreathingListening.tickCount) * 360))
                }
                Circle()
                    .stroke(Color.teal.opacity(0.18), lineWidth: 5)
                    .padding(10)
                Circle()
                    .trim(from: 0, to: left)
                    .stroke(Color.teal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(10)
                Text("\(seconds)")
                    .font(.system(size: size * 0.3, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.teal)
            }
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time left")
            .accessibilityValue(BreathingListening.timeLeftLabel(secondsLeft: seconds))
            .accessibilityIdentifier("breathingTimeRing")
        }
    }
}

/// The "How it works" figure in SceneKit, lit like the breathing lungs: a translucent chest with the same red
/// lobes and air shader inside, arms, hands and a phone. `update` sets a pose (BreathingGuide.Pose); nothing
/// here animates on its own, so a still panel stays still.
final class BreathingGuideScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let body = SCNNode()
    private let torso = SCNNode()
    private let lungs = SCNNode()
    private let lobeMaterial = SCNMaterial()
    private var arms: [(upper: SCNNode, fore: SCNNode, joint: SCNNode)] = []
    private let lobeHeights: (bottom: Float, top: Float)
    private(set) var pose: BreathingGuide.Pose?
    private var airClock = 0.0

    init() {
        typealias F = BreathingGuideFigure
        lobeHeights = LungsAir.heightRange(of: Lungs3D.lobeMesh(.viewerLeft))
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.camera?.zNear = 0.1
        camera.simdPosition = SIMD3(0, 0.55, 5.6)
        let target = SCNNode()
        target.simdPosition = SIMD3(0, 0.12, 0)
        scene.rootNode.addChildNode(target)
        let look = SCNLookAtConstraint(target: target)
        camera.constraints = [look]
        scene.rootNode.addChildNode(camera)

        addLight(.ambient, intensity: 420, angles: SCNVector3Zero)
        addLight(.directional, intensity: 850, angles: SCNVector3(-0.45, -0.55, 0))
        addLight(.directional, intensity: 400, angles: SCNVector3(0.2, 2.5, 0))

        body.eulerAngles.y = -0.25                                   // a slight turn shows the elbows and the phone
        scene.rootNode.addChildNode(body)

        let skin = Self.material(UIColor(red: 0.62, green: 0.74, blue: 0.80, alpha: 1))
        // The chest is clear glass with a visible rim: the lungs inside keep their red, and the outline shows
        // the chest widening and where the elbows rest.
        let chestMaterial = Self.material(UIColor(red: 0.42, green: 0.62, blue: 0.72, alpha: 1))
        chestMaterial.writesToDepthBuffer = false
        chestMaterial.shaderModifiers = [.fragment: Self.glassShader]

        // Lungs first, so the translucent chest is drawn over them.
        lobeMaterial.lightingModel = .blinn
        lobeMaterial.diffuse.contents  = Lungs3D.lobeRed
        lobeMaterial.emission.contents = UIColor(red: 0.16, green: 0.02, blue: 0.03, alpha: 1)
        lobeMaterial.specular.contents = UIColor(white: 1, alpha: 0.55)
        lobeMaterial.shaderModifiers = [.surface: LungsAir.surfaceShader]
        for side in Lungs3D.Side.allCases {
            lungs.addChildNode(SCNNode(geometry: Lungs3DScene.geometry(Lungs3D.lobeMesh(side), lobeMaterial)))
        }
        lungs.simdPosition = SIMD3(0, Float(F.lungsCentreY), 0)
        lungs.renderingOrder = 0
        body.addChildNode(lungs)

        torso.geometry = SCNSphere(radius: 1)
        torso.geometry?.firstMaterial = chestMaterial
        torso.renderingOrder = 2
        body.addChildNode(torso)

        let head = SCNNode(geometry: SCNSphere(radius: CGFloat(F.headRadius)))
        head.geometry?.firstMaterial = skin
        head.simdPosition = SIMD3<Float>(F.headCentre)
        body.addChildNode(head)
        let neck = SCNNode(geometry: SCNCylinder(radius: 0.08, height: 0.2))
        neck.geometry?.firstMaterial = skin
        neck.simdPosition = SIMD3(0, 0.8, 0)
        body.addChildNode(neck)

        for _ in 0..<2 {
            let upper = SCNNode(geometry: SCNCylinder(radius: CGFloat(F.armRadius), height: 1))
            let fore  = SCNNode(geometry: SCNCylinder(radius: CGFloat(F.armRadius * 0.9), height: 1))
            let joint = SCNNode(geometry: SCNSphere(radius: CGFloat(F.armRadius)))
            for node in [upper, fore, joint] { node.geometry?.firstMaterial = skin; body.addChildNode(node) }
            arms.append((upper, fore, joint))
        }
        for sign in [-1.0, 1.0] {
            let hand = SCNNode(geometry: SCNSphere(radius: 0.085))
            hand.geometry?.firstMaterial = skin
            hand.simdPosition = SIMD3<Float>(SIMD3(sign * F.hand.x, F.hand.y, F.hand.z))
            body.addChildNode(hand)
            let shoulder = SCNNode(geometry: SCNSphere(radius: CGFloat(F.armRadius * 1.3)))
            shoulder.geometry?.firstMaterial = skin
            shoulder.simdPosition = SIMD3<Float>(SIMD3(sign * F.shoulder.x, F.shoulder.y, F.shoulder.z))
            body.addChildNode(shoulder)
        }

        let phone = SCNNode(geometry: SCNBox(width: CGFloat(F.phoneSize.x), height: CGFloat(F.phoneSize.y),
                                             length: CGFloat(F.phoneSize.z), chamferRadius: 0.03))
        phone.geometry?.firstMaterial = Self.material(UIColor(white: 0.18, alpha: 1))
        phone.simdPosition = SIMD3<Float>(F.phoneCentre)
        phone.eulerAngles.x = Float(F.phoneTilt)
        body.addChildNode(phone)

        update(pose: BreathingGuide.Pose(elbows: 0, chest: 0, air: 0), dt: 0)
    }

    /// Sets the figure to a pose. The air's wave and bubbles move only while the air changes (as in the
    /// breathing lungs), so a still panel or a held breath stays still.
    func update(pose new: BreathingGuide.Pose, dt: Double) {
        typealias F = BreathingGuideFigure
        let moving = pose.map { abs($0.air - new.air) > 0.0005 } ?? false
        pose = new
        let widen = 1 + F.chestWiden * new.chest
        torso.simdScale = SIMD3<Float>(SIMD3(F.torsoRadii.x * widen, F.torsoRadii.y, F.torsoRadii.z * (1 + 0.75 * F.chestWiden * new.chest)))
        let grow = Float(new.chest)
        lungs.simdScale = Float(F.lungsScale) * SIMD3(1 + 0.1 * grow, 1 + 0.05 * grow, 1 + 0.08 * grow)

        for (index, sign) in [-1.0, 1.0].enumerated() {
            let elbow = F.elbow(elbows: new.elbows, chest: new.chest) * SIMD3(sign, 1, 1)
            let shoulder = F.shoulder * SIMD3(sign, 1, 1)
            let hand = F.hand * SIMD3(sign, 1, 1)
            Self.place(arms[index].upper, from: shoulder, to: elbow)
            Self.place(arms[index].fore, from: elbow, to: hand)
            arms[index].joint.simdPosition = SIMD3<Float>(elbow)
        }

        if moving, dt.isFinite, dt > 0 { airClock += min(dt, LungsAir.maximumStep) }
        let surface = LungsAir.surfaceHeight(level: new.air, bottom: lobeHeights.bottom, top: lobeHeights.top)
        let values: [String: Float] = ["airSurface": surface, "airBottom": lobeHeights.bottom, "airEdge": LungsAir.edgeWidth,
                                       "airClock": Float(airClock), "airLively": 1]
        for (key, value) in values { lobeMaterial.setValue(NSNumber(value: value), forKey: key) }
    }

    /// Clear in the middle, more opaque where the surface curves away (premultiplied alpha).
    static let glassShader = """
    #pragma transparent
    #pragma body
    float facing = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    float rim = 1.0 - facing;
    float alpha = 0.04 + 0.85 * rim;
    _output.color = float4(_output.color.rgb * alpha, alpha);
    """

    /// A unit-height cylinder stretched and turned to run from `a` to `b`.
    private static func place(_ node: SCNNode, from a: SIMD3<Double>, to b: SIMD3<Double>) {
        let start = SIMD3<Float>(a), end = SIMD3<Float>(b)
        let length = simd_length(end - start)
        node.simdPosition = (start + end) / 2
        node.simdScale = SIMD3(1, max(length, 0.001), 1)
        if length > 0 { node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(end - start)) }
    }

    private static func material(_ colour: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = colour
        material.specular.contents = UIColor(white: 1, alpha: 0.4)
        material.shininess = 0.35
        return material
    }

    private func addLight(_ type: SCNLight.LightType, intensity: CGFloat, angles: SCNVector3) {
        let light = SCNLight()
        light.type = type
        light.intensity = intensity
        let node = SCNNode()
        node.light = light
        node.eulerAngles = angles
        scene.rootNode.addChildNode(node)
    }
}

/// Hosts the guide figure. It never takes touches and is hidden from VoiceOver (the steps are read as text).
struct BreathingGuideFigureView: UIViewRepresentable {
    let pose: BreathingGuide.Pose
    var time: TimeInterval = 0

    final class Coordinator {
        let scene = BreathingGuideScene()
        var lastTime: TimeInterval?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = context.coordinator.scene.scene
        view.pointOfView = context.coordinator.scene.camera
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let dt = context.coordinator.lastTime.map { time - $0 } ?? 0
        context.coordinator.lastTime = time
        context.coordinator.scene.update(pose: pose, dt: dt)
    }
}

/// The "How it works" screen: the looping 3D figure with one step's words at a time, or (Reduce Motion,
/// VoiceOver) the four steps as still panels. Skip and Got it both close it and mark it seen.
struct BreathingGuideView: View {
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var start = Date()

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                Button("Skip", action: onClose)
                    .accessibilityHint("Closes the guide")
                    .accessibilityIdentifier("breathingGuideSkip")
            }
            Text(BreathingGuide.heading)
                .font(.title3).fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("breathingGuideHeading")
            Text(BreathingGuide.intro)
                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            switch BreathingGuide.presentation(reduceMotion: reduceMotion, voiceOver: voiceOver) {
            case .animated: animated
            case .still:    stillSteps
            }
            Button(action: onClose) {
                Text("Got it").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .accessibilityIdentifier("breathingGuideDone")
        }
    }

    private var animated: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let time = context.date.timeIntervalSince(start)
            let index = BreathingGuide.step(at: time)
            VStack(spacing: 12) {
                BreathingGuideFigureView(pose: BreathingGuide.pose(at: time), time: time)
                    .accessibilityHidden(true)
                stepText(index)
                    .frame(minHeight: 96, alignment: .top)
                HStack(spacing: 8) {
                    ForEach(BreathingGuide.steps.indices, id: \.self) { i in
                        Circle().fill(i == index ? Color.teal : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func stepText(_ index: Int) -> some View {
        let step = BreathingGuide.steps[index]
        return VStack(spacing: 6) {
            Text("\(index + 1). \(step.title)").font(.headline)
            Text(step.sentence)
                .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.spoken)
        .accessibilityIdentifier("breathingGuideStep")
    }

    private var stillSteps: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(BreathingGuide.steps.indices, id: \.self) { i in
                    let step = BreathingGuide.steps[i]
                    VStack(spacing: 6) {
                        BreathingGuideFigureView(pose: BreathingGuide.stillPose(i))
                            .frame(height: 150)
                            .accessibilityHidden(true)
                        Text("\(i + 1). \(step.title)").font(.subheadline).fontWeight(.semibold)
                            .multilineTextAlignment(.center)
                        Text(step.sentence).font(.caption).foregroundColor(.secondary)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.08)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(step.spoken)
                    .accessibilityIdentifier("breathingGuideStill\(i + 1)")
                }
            }
        }
    }
}

/// Reads the phone's tilt 20 times a second during the exercise. CoreMotion device motion needs no
/// permission prompt; readings stay in memory for the session and are never stored or sent.
/// Calibration samples one natural cycle; after that every reading feeds the BreathTracker, whose
/// verdict moves the lungs (held still while paused).
final class BreathMotionMonitor: ObservableObject {
    @Published private(set) var breath: Breath = .still
    @Published private(set) var lungScale: CGFloat = LungsMotion.restScale

    /// While paused the lungs hold still.
    var isPaused = false
    /// True during a guided inhale (or while waiting to resume): the first clear movement defines "in".
    var learnsInhale = false

    private var manager = CMMotionManager()
    private var tracker: BreathTracker?
    private var calibrationSamples: [BreathMotionSample] = []
    private var isCalibrating = false

    var isCalibrated: Bool { tracker != nil }

    var isAvailable: Bool {
        #if DEBUG
        if usesFakeChest { return true }
        #endif
        return manager.isDeviceMotionAvailable
    }

    func start() {
        guard isAvailable else { return }
        #if DEBUG
        BreathingDebugRecorder.shared.begin()
        if usesFakeChest { startFakeChest(); return }
        #endif
        guard !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 20
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let g = motion.gravity, a = motion.userAcceleration
            let sample = BreathMotionSample(time: motion.timestamp, gravity: SIMD3(g.x, g.y, g.z),
                                            userAcceleration: (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot())
            self?.handle(sample)
        }
    }

    /// The lungs start empty when the app starts listening (Joel, 2026-11-22: never full before a breath).
    func beginCalibration() {
        calibrationSamples.removeAll()
        isCalibrating = true
        lungScale = LungsMotion.restScale
        #if DEBUG
        BreathingDebugRecorder.shared.event("calibration start")
        #endif
    }

    /// True if one natural cycle was clear enough to set the thresholds.
    func finishCalibration() -> Bool {
        isCalibrating = false
        defer { calibrationSamples.removeAll() }
        guard let profile = BreathCalibration.profile(from: calibrationSamples) else {
            #if DEBUG
            BreathingDebugRecorder.shared.event("calibration unclear (\(calibrationSamples.count) readings)")
            #endif
            return false
        }
        tracker = BreathTracker(profile: profile, inhaleSign: tracker?.inhaleSign)
        #if DEBUG
        let deg = 180 / Double.pi
        BreathingDebugRecorder.shared.event(String(format: "calibration done: natural breath %.4f deg; threshold %.4f deg; axis (%.3f %.3f %.3f)",
                                                   profile.amplitude * deg, profile.threshold * deg,
                                                   profile.axis.x, profile.axis.y, profile.axis.z))
        #endif
        return true
    }

    /// Stops the sensor. The calibration is kept for "another round" on this screen.
    func stop() {
        manager.stopDeviceMotionUpdates()
        #if DEBUG
        fakeTimer?.invalidate()
        fakeTimer = nil
        BreathingDebugRecorder.shared.end()
        #endif
        isCalibrating = false
        calibrationSamples.removeAll()
        if let profile = tracker?.profile {
            tracker = BreathTracker(profile: profile, inhaleSign: tracker?.inhaleSign)
        }
        if breath != .still { breath = .still }
    }

    /// The lungs settle back to rest at the end of a session.
    func settleLungs() {
        lungScale = LungsMotion.restScale
    }

    /// One reading from the sensor (or the simulator's fake chest). Internal so the tests can feed readings.
    func handle(_ sample: BreathMotionSample) {
        if isCalibrating {
            calibrationSamples.append(sample)
            if calibrationSamples.count > 400 { calibrationSamples.removeFirst(calibrationSamples.count - 400) }
        }
        guard var current = tracker else {
            #if DEBUG
            BreathingDebugRecorder.shared.sensor(sample, tracker: nil, lungScale: lungScale)
            #endif
            return
        }
        current.add(sample, learnInhale: learnsInhale)
        tracker = current
        if current.breath != breath { breath = current.breath }
        let next = LungsMotion.next(lungScale, step: current.lungStep, paused: isPaused)
        if next != lungScale { lungScale = next }
        #if DEBUG
        BreathingDebugRecorder.shared.sensor(sample, tracker: current, lungScale: lungScale)
        #endif
    }

    #if DEBUG
    /// Simulator only: a fake chest the screen tells what to do.
    enum FakeChest { case natural, breatheIn, breatheOut, hold }
    var fakeChest = FakeChest.hold
    private var fakeTimer: Timer?
    private var fakeAngle = 0.0
    private var fakeClock = 0.0
    private var usesFakeChest: Bool { BreathingDebug.rawMotion != nil }

    private func startFakeChest() {
        fakeTimer?.invalidate()
        fakeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fakeTick() }
        }
    }

    private func fakeTick() {
        fakeClock += 1.0 / 20
        let step = 0.45 / 20                               // degrees per tick: about 1.35° in 3 s
        switch fakeChest {
        case .natural:    fakeAngle = 0.3 * (1 - cos(2 * .pi * fakeClock / 5))
        case .breatheIn:  fakeAngle = min(1.2 + 0.6, fakeAngle + step)
        case .breatheOut: fakeAngle = max(0, fakeAngle - step)
        case .hold:       break
        }
        let r = fakeAngle * .pi / 180
        handle(BreathMotionSample(time: fakeClock, gravity: SIMD3(0, sin(r), -cos(r)), userAcceleration: 0.003))
    }
    #endif
}

/// Speaks for Alex on the device (AVSpeechSynthesizer; no network, no text leaves the phone). Owns the
/// audio session only while guiding, and never touches it while a microphone recording is live.
final class BreathingVoiceGuide: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {

    // var, not let: keeps it main-actor isolated (AVSpeechSynthesizer is not Sendable).
    private var synthesizer = AVSpeechSynthesizer()
    private var voice = AVSpeechSynthesisVoice(language: BreathingCueScript.voiceLanguage)
    private var pitch: Float = BreathingCueScript.pitch(for: nil)
    private var ownsAudioSession = false
    private var releaseWhenIdle  = false
    private var completions: [ObjectIdentifier: () -> Void] = [:]
    /// The lines handed to the synthesizer and not yet finished, in speaking order; the first is playing.
    private var queued: [AVSpeechUtterance] = [] {
        didSet { isSpeaking = !queued.isEmpty }
    }
    /// The count lines among them (said on the beat during the exercise).
    private var beatLines: Set<ObjectIdentifier> = []
    /// Lines cut off by `silence` or a voice change. Kept until the synthesizer reports them ended, so their
    /// late reports are ignored and cannot be mistaken for a newer line.
    private var retired: [ObjectIdentifier: AVSpeechUtterance] = [:]

    /// True while one of Alex's lines is playing. Drives the portrait glow.
    @Published private(set) var isSpeaking = false
    /// True when the chosen coach's voice is a basic one: the intro then names a better voice to download.
    @Published private(set) var usesBasicVoice = false
    private var choice: BreathingVoiceChoice?

    /// The voice actually in use, for the task log and the simulator check.
    var voiceIdentifier: String { voice?.identifier ?? "system default" }

    /// The words, pitch and voice of every line still to be said, in order (for the tests).
    var queuedLines: [String] { queued.map(\.speechString) }
    var queuedPitches: [Float] { queued.map(\.pitchMultiplier) }
    var queuedVoiceIdentifiers: [String] { queued.map { $0.voice?.identifier ?? "system default" } }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Switches to Alex or the male voice (falls back to the system default en-US voice).
    /// nil = nothing chosen yet: the system's default en-US voice.
    /// 2026-11-20 device bug: a choice made while a line was playing did not change the voice, because every
    /// line already queued kept the old one. Now the new voice takes over at once (see `revoiceQueuedLines`).
    func use(_ choice: BreathingVoiceChoice?) {
        let before = (voice: voiceIdentifier, pitch: pitch, choice: self.choice)
        self.choice = choice
        pitch = BreathingCueScript.pitch(for: choice)
        let installed = AVSpeechSynthesisVoice.speechVoices().map(BreathingVoiceCandidate.init(voice:))
        let pick = choice.flatMap { BreathingVoicePicker.pick($0, from: installed) }
        if let pick, let chosen = AVSpeechSynthesisVoice(identifier: pick.identifier) {
            voice = chosen
        } else {
            voice = AVSpeechSynthesisVoice(language: BreathingCueScript.voiceLanguage)
        }
        usesBasicVoice = choice != nil && BreathingVoicePicker.isBasic(pick)
        if before.voice != voiceIdentifier || before.pitch != pitch || before.choice != choice { revoiceQueuedLines() }
    }

    /// The line playing now starts again from its beginning in the new voice (and with the new coach's
    /// name), followed by the lines queued after it; each keeps what runs once it has been said, so the
    /// talk carries on exactly as before. 2026-11-21 (Joel: restart the current line): a count line restarts
    /// too. It stays a count line, so the next phase's count cuts it off and the beat comes back.
    private func revoiceQueuedLines() {
        guard !queued.isEmpty else { return }
        let lines = queued
        retire(lines)
        synthesizer.stopSpeaking(at: .immediate)
        var revoiced: [AVSpeechUtterance] = []
        var revoicedBeats: Set<ObjectIdentifier> = []
        for old in lines {
            let text = choice.map { BreathingCueScript.recast(old.speechString, as: $0) } ?? old.speechString
            let utterance = BreathingCueScript.utterance(text, voice: voice, pitch: pitch)
            if let completion = completions.removeValue(forKey: ObjectIdentifier(old)) {
                completions[ObjectIdentifier(utterance)] = completion
            }
            if beatLines.contains(ObjectIdentifier(old)) { revoicedBeats.insert(ObjectIdentifier(utterance)) }
            revoiced.append(utterance)
        }
        beatLines = revoicedBeats
        queued = revoiced
        for utterance in revoiced { synthesizer.speak(utterance) }
    }

    /// Lines that will not finish: their late reports from the synthesizer are ignored. The list is
    /// capped, in case the synthesizer never reports a line that had not started yet.
    private func retire(_ lines: [AVSpeechUtterance]) {
        if retired.count > 40 { retired.removeAll() }
        lines.forEach { retired[ObjectIdentifier($0)] = $0 }
    }

    /// Play through the silent switch and lower other audio while guiding. Leaves the session alone
    /// while a microphone recording is live, so the recording is never cut off.
    func prepare() {
        releaseWhenIdle = false
        #if os(iOS)
        guard !ownsAudioSession, !VoiceInputManager.isAnyRecording else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try session.setActive(true)
            ownsAudioSession = true
        } catch {
            print("Breathing audio session setup failed:", error)
        }
        #endif
    }

    /// `completion` runs once the line has finished, or straight away if speech is stopped.
    func speak(_ text: String, completion: (() -> Void)? = nil) {
        let utterance = BreathingCueScript.utterance(text, voice: voice, pitch: pitch)
        if let completion { completions[ObjectIdentifier(utterance)] = completion }
        queued.append(utterance)
        synthesizer.speak(utterance)
    }

    /// A phase line: cut off whatever is left of the last one first, so the voice stays on the beat.
    func speakOnBeat(_ text: String) {
        if !queued.isEmpty { silence() }
        speak(text)
        if let line = queued.last { beatLines.insert(ObjectIdentifier(line)) }
    }

    /// Cut off anything being said, keeping the audio session.
    func silence() {
        synthesizer.stopSpeaking(at: .immediate)
        retire(queued)
        queued.removeAll()
        beatLines.removeAll()
        let waiting = completions.values
        completions.removeAll()
        waiting.forEach { $0() }
    }

    /// Hand the audio session to the microphone while Alex listens.
    func releaseForListening() {
        releaseAudioSession()
    }

    /// Let anything still queued (the closing line) finish, then hand the audio back.
    func finish() {
        releaseWhenIdle = true
        if queued.isEmpty { releaseAudioSession() }
    }

    /// Stop now: Done tapped, sheet closed, or voice switched off.
    func stop() {
        silence()
        releaseAudioSession()
    }

    private func releaseAudioSession() {
        releaseWhenIdle = false
        #if os(iOS)
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func utteranceEnded(_ id: ObjectIdentifier) {
        if retired.removeValue(forKey: id) != nil { return }      // already handled when it was cut off
        guard queued.contains(where: { ObjectIdentifier($0) == id }) else { return }
        queued.removeAll { ObjectIdentifier($0) == id }
        beatLines.remove(id)
        completions.removeValue(forKey: id)?()
        if releaseWhenIdle && queued.isEmpty { releaseAudioSession() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceEnded(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceEnded(id) }
    }
}

/// Alex's portrait glow while she speaks. `level` runs from 0 (settled) to 1 (fullest swell); the portrait
/// reads it for its ring and halo. Pure, so it can be tested.
nonisolated enum AlexPortraitGlow {
    /// One full swell and settle, in seconds.
    static let period: Double = 1.6
    /// Reduce Motion gets this steady glow while she speaks: lit, but no pulse.
    static let staticSpeakingLevel: Double = 0.6
    /// The pulse never dips below this while she speaks, so the glow does not vanish mid-line.
    static let floorLevel: Double = 0.3

    static func level(speaking: Bool, reduceMotion: Bool, time: Double) -> Double {
        guard speaking else { return 0 }
        guard !reduceMotion, time.isFinite else { return staticSpeakingLevel }
        let wave = (1 - cos(2 * Double.pi * time / period)) / 2   // 0 at the start of a period, 1 at its middle
        return floorLevel + (1 - floorLevel) * wave
    }

    /// The ring: its resting strength at level 0, brighter as the level rises.
    static func ringOpacity(_ level: Double) -> Double { 0.45 + 0.5 * level }

    /// The halo: absent at level 0, clearly visible while she speaks.
    static func haloOpacity(_ level: Double) -> Double { 0.9 * level }
}

/// Alex's portrait with a cyan ring and a soft blue halo. While she speaks, the ring and halo swell and
/// settle back. Both are drawn over or behind the picture and scale in place, so nothing around them moves.
private struct AlexPortraitView: View {
    let size: CGFloat
    let speaking: Bool
    /// The coach's picture in the asset catalog; nil (Jabe, no portrait yet) draws a plain person symbol.
    var imageName: String? = BreathingCueScript.portraitImageName(for: .alex)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // One timeline drives the halo, the picture and the ring, so both glow shapes share one level.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !speaking || reduceMotion)) { context in
            let level = AlexPortraitGlow.level(speaking: speaking,
                                               reduceMotion: reduceMotion,
                                               time: context.date.timeIntervalSinceReferenceDate)
            ZStack {
                Circle()
                    .fill(Color.blue)
                    .scaleEffect(1 + 0.08 * level)
                    .blur(radius: size / 16)
                    .opacity(AlexPortraitGlow.haloOpacity(level))
                if let imageName {
                    Image(imageName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(LinearGradient(colors: [Color.teal, Color.blue.opacity(0.8)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: size, height: size)
                        .overlay(Image(systemName: "person.fill")
                                    .font(.system(size: size * 0.45))
                                    .foregroundStyle(.white.opacity(0.9)))
                }
                Circle()
                    .stroke(Color.teal.opacity(AlexPortraitGlow.ringOpacity(level)), lineWidth: max(1, size / 70))
                    .scaleEffect(1 + 0.03 * level)
            }
            .frame(width: size, height: size)
        }
        .animation(.easeOut(duration: 0.6), value: speaking)
    }
}

// MARK: Box Breathing

/// The card flip between Alex's intro and the lungs: the old face turns away to the left while the new
/// one turns in from the right.
private struct BreathingFlip: ViewModifier {
    let angle: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0))
            .opacity(angle == 0 ? 1 : 0)
    }

    static let transition = AnyTransition.asymmetric(
        insertion: .modifier(active: BreathingFlip(angle: 90), identity: BreathingFlip(angle: 0)),
        removal: .modifier(active: BreathingFlip(angle: -90), identity: BreathingFlip(angle: 0)))
}

struct BreathingExerciseView: View {

    private enum Stage { case starting, talking, listening, cannotHear, settling, running, paused, ended, crisis }
    private enum Listening { case feeling, answer }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview

    @AppStorage("breathingVoiceEnabled") private var voiceEnabled = true
    @AppStorage(BreathingVoiceChoice.storageKey) private var savedVoice = ""
    @StateObject private var guide    = BreathingVoiceGuide()
    @StateObject private var listener = VoiceInputManager()     // this screen's own mic, for Alex's questions
    @StateObject private var motion   = BreathMotionMonitor()

    @State private var stage: Stage   = .starting
    @State private var step           = BreathingConversation.firstStep
    @State private var listeningFor   = Listening.feeling
    @State private var lastHeard      = Date.distantPast
    @State private var run            = 0      // bumps on every start and stop; stale timers do nothing
    @State private var caption        = ""
    @State private var listeningNote  = ""
    @State private var isActive       = true
    @State private var phaseStep      = 0      // bumps on every phase change; drives the haptic pulse
    @State private var currentPhase: BreathingPhase?
    @State private var phaseStartedAt = Date()   // when currentPhase began (the timer-guided lungs)
    @State private var phaseWatch: BreathPhaseWatch?
    @State private var awaitingResume = false
    @State private var coach          = BreathingCoach()
    @State private var sessionDone    = false
    @State private var greetingName: String?
    @State private var shownStreak    = 0
    @State private var streak: BreathingStreak.State?
    @State private var newBadge: Int?
    @State private var rewardUnlocked = false
    @State private var face           = BreathingFace.first
    @State private var crisisText     = ""
    @State private var gate           = BreathingCoachGate(saved: nil)   // reset in appeared(); pick first
    @State private var calibratingSince: Date?   // set while the app learns the user's natural breathing
    @State private var showGuide      = false      // the "How it works" guide (BreathingGuide)
    #if DEBUG
    @State private var debugAnswers: [String] = []
    @State private var debugInhalePlan: [Bool] = []
    #endif

    var body: some View {
        NavigationView {
            GeometryReader { geo in
                // 220 pt on most iPhones; smaller on short screens so the full-size lungs fit.
                let size = BreathingLayout.circleSize(forHeight: geo.size.height)
                ZStack {
                    if stage == .crisis {
                        crisisCard
                    } else if showGuide {
                        BreathingGuideView(onClose: closeGuide)
                    } else {
                        // Round 5, item 6: Alex's intro, then a card flip to the lungs (in code, no assets).
                        // Only the visible face exists, so VoiceOver never reaches the hidden one.
                        if face == .intro {
                            introFace.transition(BreathingFlip.transition)
                        } else {
                            lungsFace(size: size).transition(BreathingFlip.transition)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(24)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: phaseStep)
            .navigationTitle("Breathing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { endSession(); dismiss() }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    // Only while nothing is running: before a coach is picked, or after the session ended.
                    if !showGuide && stage != .crisis && (gate.coach == nil || stage == .ended) {
                        Button("How it works") {
                            withAnimation(.easeInOut(duration: 0.25)) { showGuide = true }
                        }
                        .accessibilityIdentifier("breathingHowItWorks")
                    }
                }
            }
            .onAppear(perform: appeared)
            .onDisappear { endSession() }
            .onChange(of: voiceEnabled) { _, on in voiceSwitched(on) }
            .onChange(of: savedVoice) { _, raw in coachSwitched(BreathingVoiceChoice.saved(raw)) }
            .onChange(of: listener.transcript) { _, said in heard(said) }
            .onChange(of: listener.isRecording) { _, recording in
                // Permission callbacks are asynchronous: a recording that opens after Alex has moved on
                // (Done, timeout, an answer already handled) is closed at once.
                if recording && stage != .listening { listener.stopRecording() }
            }
            .onChange(of: listener.permissionDenied) { _, denied in
                if denied && stage == .listening { stopListening(); cannotHear(permissionRefused: true) }
            }
            .onChange(of: motion.breath) { _, breath in breathChanged(breath) }
        }
    }

    // MARK: Pieces

    private func rewardCard(height: CGFloat) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles").font(.title).foregroundStyle(BreathingReward.ringColor)
            Text(BreathingReward.cardTitle)
                .font(.headline).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8)
            Text(BreathingReward.cardDetail(totalDays: streak?.totalDays ?? 0))
                .font(.subheadline).foregroundColor(.secondary)
                .lineLimit(2).minimumScaleFactor(0.8)
        }
        .padding(20)
        .frame(maxWidth: 320)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(LinearGradient(colors: BreathingReward.circleColors.map { $0.opacity(0.25) },
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("breathingRewardCard")
    }

    /// The coach's picture in a circle: Alex's portrait (a generated image, not a real person), or a plain
    /// person symbol for Jabe, who has no portrait yet.
    private func coachPortrait(_ coach: BreathingVoiceChoice, size: CGFloat, speaking: Bool = false) -> some View {
        AlexPortraitView(size: size, speaking: speaking, imageName: BreathingCueScript.portraitImageName(for: coach))
    }

    /// The intro face: first the pick (every visit), then the chosen coach's portrait, name and words.
    @ViewBuilder private var introFace: some View {
        if let coach = gate.coach {
            VStack(spacing: 18) {
                Spacer()
                coachPortrait(coach, size: 140, speaking: guide.isSpeaking)
                    .shadow(color: Color.blue.opacity(0.25), radius: 12, y: 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(BreathingCueScript.coachTitle(for: coach))
                    .accessibilityIdentifier("breathingCoachPortrait")
                VStack(spacing: 4) {
                    Text(coach.coachName).font(.title2).fontWeight(.semibold)
                        .accessibilityIdentifier("breathingCoachName")
                    Text("Your breathing coach").font(.subheadline).foregroundColor(.secondary)
                }
                coachBubble(caption, always: true)
                if voiceEnabled && guide.usesBasicVoice {
                    Text(BreathingCueScript.betterVoiceTip(for: coach))
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("breathingBetterVoiceTip")
                }
                Spacer()
                streakLine
                controls
            }
        } else {
            pickCoachCard
        }
    }

    /// Pick first: "Who would you like to breathe with?" with Alex and Jabe. Nothing is said until one is
    /// tapped; last visit's choice is marked "Last time" but is not selected.
    private var pickCoachCard: some View {
        VStack(spacing: 22) {
            Spacer()
            Text(BreathingCueScript.pickCoachQuestion)
                .font(.title3).fontWeight(.semibold).multilineTextAlignment(.center)
                .accessibilityIdentifier("breathingPickCoachQuestion")
            HStack(spacing: 16) {
                ForEach(BreathingVoiceChoice.allCases, id: \.self) { coach in
                    Button { pickCoach(coach) } label: {
                        VStack(spacing: 8) {
                            coachPortrait(coach, size: 96)
                            Text(coach.coachName).font(.headline).foregroundColor(.primary)
                            Text(coach.voiceDescription).font(.caption).foregroundColor(.secondary)
                            Text(BreathingCueScript.lastTimeLabel)
                                .font(.caption2).fontWeight(.semibold).foregroundColor(.teal)
                                .opacity(gate.lastTime == coach ? 1 : 0)
                        }
                        .padding(.vertical, 14).padding(.horizontal, 10)
                        .frame(maxWidth: 150)
                        .background(RoundedRectangle(cornerRadius: 20).fill(Color.secondary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(coach.coachName), \(coach.voiceDescription.lowercased())"
                                        + (gate.lastTime == coach ? ", your choice last time" : ""))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("breathingPick\(coach.coachName)")
                }
            }
            Text(BreathingCueScript.pickCoachHint).font(.footnote).foregroundColor(.secondary)
            Spacer()
            streakLine
            controls
        }
    }

    /// Round 5, item 5: below the lungs only the title, the one-line timing, the streak and the voice controls.
    private func lungsFace(size: CGFloat) -> some View {
        VStack(spacing: BreathingLayout.columnSpacing) {
            Spacer()
            VStack(spacing: 8) {
                if BreathSensing.showsBetaChip { betaChip }
                if let since = calibratingSince {
                    listeningCard(since: since)
                } else {
                    coachBubble(caption, always: false)
                }
            }
            if sessionDone && rewardUnlocked && stage != .running {
                // Same height as the full-size visual, so nothing below moves.
                rewardCard(height: BreathingLayout.visualFrame(for: size))
            } else {
                // Drawn at the full-size frame, which is the room the layout reserves for the full-size lungs.
                if BreathSensing.tiltEnabled {
                    LungsView(size: size, scale: motion.lungScale,
                              ring: rewardUnlocked ? BreathingReward.ringColor : Color.teal,
                              paused: stage == .paused, listening: calibratingSince != nil)
                } else {
                    // Sensing off: the lungs follow the coach's count.
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        LungsView(size: size,
                                  scale: TimerLungs.scale(phase: stage == .running ? currentPhase : nil,
                                                          elapsed: context.date.timeIntervalSince(phaseStartedAt)),
                                  ring: rewardUnlocked ? BreathingReward.ringColor : Color.teal)
                    }
                }
            }
            VStack(spacing: 8) {
                Text("Box Breathing").font(.headline)
                Text(BreathingCueScript.header)
                    .font(.caption).foregroundColor(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                streakLine
            }
            controls
            Spacer()
        }
    }

    /// 2026-11-22: shown while the app learns the user's natural breathing (it replaced the bare "Feeling
    /// your breathing…" line), with a bar that fills over the listening seconds.
    private func listeningCard(since start: Date) -> some View {
        HStack(alignment: .center, spacing: 14) {
            BreathingTimeRing(start: start)
            VStack(alignment: .leading, spacing: 4) {
                Text(BreathingListening.title).font(.subheadline).fontWeight(.semibold)
                Text(BreathingListening.detail)
                    .font(.footnote).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.1)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breathingListening")
    }

    /// Round 5, item 4: breath detection is approximate.
    private var betaChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path").font(.caption)
            Text(BreathingCueScript.betaLabel).font(.caption)
            Text(BreathingCueScript.betaTag)
                .font(.caption2).fontWeight(.bold)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
                .foregroundColor(.orange)
        }
        .foregroundColor(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Breath detection, beta")
        .accessibilityIdentifier("breathingBeta")
    }

    /// Alex's words in a small bubble. On the lungs face they show only between breaths (questions,
    /// pauses, endings) or with the voice off; while she counts, she is only heard. There, a small
    /// portrait beside the bubble shows the words are hers (the intro face already shows her large).
    @ViewBuilder private func coachBubble(_ text: String, always: Bool) -> some View {
        let quiet = !always && voiceEnabled && (stage == .running || stage == .settling)
        let lines = (quiet || text.isEmpty ? [] : [text])
            + (stage == .paused ? [BreathingCueScript.pauseTip] : [])
            + (listeningNote.isEmpty ? [] : [listeningNote])
        if !lines.isEmpty {
            HStack(alignment: .center, spacing: 8) {
                if !always, let coach = gate.coach {
                    coachPortrait(coach, size: 30).accessibilityHidden(true)
                }
                Text(lines.joined(separator: "\n"))
                    .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.1)))
                    .accessibilityIdentifier("breathingCaption")
            }
        }
    }

    private var streakLine: some View {
        let base = shownStreak > 0 ? "🔥 \(shownStreak)-day breathing streak" : "🔥 Start your breathing streak today"
        return Text(newBadge.map { base + " · 🏅 \($0)-day badge" } ?? base)
            .font(.subheadline).fontWeight(.semibold).foregroundColor(.teal)
            .accessibilityIdentifier("breathingStreak")
    }

    /// Round 5, item 1: the chat's own crisis response with the region's help lines. Nothing else runs.
    private var crisisCard: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "heart.fill").font(.largeTitle).foregroundColor(.pink)
                Text(crisisText)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("breathingCrisis")
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.secondary.opacity(0.08)))
            .padding(.top, 24)
        }
    }

    /// The Voice on/off switch. The coach is chosen once, on the pick card (Box Breathing "Who would you
    /// like to breathe with?"); there is no Alex/Jabe switch after the pick (Joel, 2026-11-22).
    private var controls: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $voiceEnabled) {
                Label("Voice", systemImage: voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.subheadline)
            }
            .fixedSize()
            .tint(.teal)
            .accessibilityIdentifier("breathingVoiceToggle")
        }
    }

    // MARK: Flow: Alex's questions → calibration → cycles → another round? (or a gentle end)

    private func after(_ seconds: Double, _ thisRun: Int, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard isActive, run == thisRun else { return }
            action()
        }
    }

    private func quoted(_ lines: [String]) -> String { "“\(lines.joined(separator: " "))”" }

    /// Alex says `lines` one after another (or, with the voice off, shows them long enough to read),
    /// then `then` runs.
    private func say(_ lines: [String], _ thisRun: Int, then: @escaping () -> Void) {
        guard voiceEnabled else {
            after(BreathingCueScript.readingSeconds * Double(lines.count), thisRun, then)
            return
        }
        guide.prepare()
        for (index, line) in lines.enumerated() {
            guide.speak(line, completion: index == lines.count - 1 ? { after(0.2, thisRun, then) } : nil)
        }
    }

    private func appeared() {
        let saved = BreathingStreak.load()
        shownStreak    = BreathingStreak.displayed(saved, on: Date())
        rewardUnlocked = BreathingReward.isUnlocked(by: saved)
        greetingName   = AppleAccount.givenName()
        if let migrated = BreathingVoiceChoice.migratedStoredValue(savedVoice) { savedVoice = migrated }
        gate = BreathingCoachGate(saved: savedVoice)        // pick first, every visit
        showGuide = BreathingGuide.showsOnOpen()           // the "How it works" guide, first open only
        #if DEBUG
        debugAnswers    = BreathingDebug.answers(from: BreathingDebug.rawAnswers)
        debugInhalePlan = BreathingDebug.inhalePlan(from: BreathingDebug.rawMotion)
        #endif
        Task { @MainActor in
            await AppleSignIn.refreshCredentialState()
            greetingName = AppleAccount.givenName()
        }
        // 2026-11-21, pick first: nothing is said until a coach is tapped (pickCoach starts the talk).
    }

    /// Skip or Got it on the guide: it is not shown on open again.
    private func closeGuide() {
        BreathingGuide.markSeen()
        withAnimation(.easeInOut(duration: 0.25)) { showGuide = false }
    }

    /// A tap on Alex or Jabe on the pick card. The first pick of the visit starts the talk.
    private func pickCoach(_ coach: BreathingVoiceChoice) {
        let opens = withAnimation(.easeInOut(duration: 0.3)) { gate.pick(coach) }
        savedVoice = coach.rawValue
        guard opens else { return }
        guide.use(coach)
        let thisRun = run
        after(0.6, thisRun) { beginConversation() }     // a breath of quiet before the coach speaks
    }

    /// The Alex/Jabe switch after the pick. The line playing restarts in the new voice (BreathingVoiceGuide);
    /// the caption follows; if the coach is listening for an answer, the question is asked again.
    private func coachSwitched(_ coach: BreathingVoiceChoice?) {
        guard let coach, gate.isOpen else { return }       // before the pick nothing is chosen or said
        _ = gate.pick(coach)
        caption = BreathingCueScript.recast(caption, as: coach)
        guide.use(coach)
        askAgainIfListening(coach)
    }

    /// Joel, 2026-11-21: a switch while the coach waits for an answer used to change nothing he could hear.
    /// The microphone closes, the question is asked again in the new voice, then the coach listens again.
    private func askAgainIfListening(_ coach: BreathingVoiceChoice) {
        guard stage == .listening,
              let line = BreathingCueScript.question(at: step, name: greetingName, coach: coach) else { return }
        stopListening()
        run += 1                                         // the old listening timer is now stale
        let thisRun = run
        let purpose = listeningFor
        stage         = .talking
        listeningNote = ""
        caption       = quoted([line])
        say([line], thisRun) { listen(for: purpose, thisRun) }
    }

    private func beginConversation() {
        run += 1
        coach       = BreathingCoach()
        sessionDone = false
        streak      = nil
        newBadge    = nil
        perform(BreathingConversation.firstStep, run)
    }

    private func perform(_ next: BreathingConversation.Step, _ thisRun: Int) {
        step = next
        listeningNote = ""
        let nextFace = BreathingFace.after(face, step: next)
        if nextFace != face {
            caption = ""
            withAnimation(.easeInOut(duration: 0.8)) { face = nextFace }
        }
        switch next {
        case .askFeeling:
            stage = .talking
            let line = BreathingCueScript.opening(name: greetingName, coach: gate.coach ?? .alex)
            caption = quoted([line])
            say([line], thisRun) { listen(for: .feeling, thisRun) }
        case .askReady(let attempt, let thankFirst):
            stage = .talking
            let lines = (thankFirst ? [BreathingCueScript.thanks] : [])
                + [attempt == 1 ? BreathingCueScript.readyQuestion : BreathingCueScript.readyAgain]
            caption = quoted(lines)
            say(lines, thisRun) { listen(for: .answer, thisRun) }
        case .begin:
            after(0.9, thisRun) { startExercise(thisRun) }     // let the flip to the lungs finish first
        case .endGently:
            endGently(BreathingCueScript.declined)
        case .askAnotherRound(let attempt):
            stage = .talking
            let line = attempt == 1 ? BreathingCueScript.anotherRound : BreathingCueScript.anotherRoundAgain
            caption = quoted([line])
            say([line], thisRun) { listen(for: .answer, thisRun) }
        case .goAgain:
            goAgain(thisRun)
        case .goodbye:
            endGently(BreathingCueScript.goodbye)
        case .crisis:
            break                                            // handled by showCrisis; nothing follows
        }
    }

    // MARK: Listening

    /// True when Alex can hear an answer: microphone allowed and free, speech recognition available.
    private var canListen: Bool {
        !VoiceInputManager.isAnyRecording && !listener.permissionDenied
            && (SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.isAvailable ?? false)
    }

    private func listen(for purpose: Listening, _ thisRun: Int) {
        listeningFor  = purpose
        let note      = purpose == .feeling ? "Listening…" : "Listening… say “yes” or “no”."
        #if DEBUG
        if BreathingDebug.rawAnswers != nil {                 // simulator: no listening at all
            let raw = debugAnswers.isEmpty ? "silent" : debugAnswers.removeFirst()
            if raw == "denied" { cannotHear(permissionRefused: true); return }
            stage         = .listening
            listeningNote = note
            let silent    = raw == "silent"
            after(silent ? BreathingCueScript.listenSeconds : 1.5, thisRun) {
                guard stage == .listening else { return }
                if showCrisisIfNeeded(raw) { return }
                answered(purpose == .feeling ? (silent ? .feelingSilent : .feelingHeard)
                                             : .ready(silent ? nil : ReadyAnswer.parse(raw)), thisRun)
            }
            return
        }
        #endif
        guard canListen else { cannotHear(permissionRefused: listener.permissionDenied); return }
        stage         = .listening
        listeningNote = note
        lastHeard     = .distantPast
        guide.releaseForListening()
        listener.startRecording()
        after(BreathingCueScript.listenSeconds, thisRun) {
            guard stage == .listening else { return }
            if showCrisisIfNeeded(listener.transcript) { return }
            let heardSomething = !listener.transcript.trimmingCharacters(in: .whitespaces).isEmpty
            stopListening()
            answered(purpose == .feeling ? (heardSomething ? .feelingHeard : .feelingSilent) : .ready(nil), thisRun)
        }
    }

    /// Each new piece of transcript. The feelings answer is never read: it only tells Alex someone is
    /// still talking. A yes/no answer is matched and then discarded.
    private func heard(_ said: String) {
        guard stage == .listening, !said.isEmpty else { return }
        if showCrisisIfNeeded(said) { return }            // round 5: the safety check comes first
        let thisRun = run
        switch listeningFor {
        case .feeling:
            lastHeard = Date()
            after(BreathingCueScript.answerSettleSeconds, thisRun) {
                guard stage == .listening, listeningFor == .feeling,
                      Date().timeIntervalSince(lastHeard) >= BreathingCueScript.answerSettleSeconds - 0.1 else { return }
                stopListening()
                answered(.feelingHeard, thisRun)
            }
        case .answer:
            guard let answer = ReadyAnswer.parse(said) else { return }
            stopListening()
            answered(.ready(answer), thisRun)
        }
    }

    private func answered(_ event: BreathingConversation.Event, _ thisRun: Int) {
        guard run == thisRun, isActive else { return }
        guard let next = BreathingConversation.answer(event, at: step) else { return }
        perform(next, thisRun)
    }

    /// Round 5, item 1: every answer (the feelings answer and every yes/no) goes through SafetyChecker
    /// first, in memory only. A match stops the microphone, the voice, the sensor and every pending step,
    /// and shows the chat's crisis response. No breathing and no "another round?" follow.
    private func showCrisisIfNeeded(_ said: String) -> Bool {
        guard let response = BreathingSafety.crisisResponse(for: said) else { return false }
        stopListening()
        run          += 1                                  // every pending step is now stale
        guide.stop()
        motion.stop()
        motion.settleLungs()
        crisisText    = response
        caption       = ""
        listeningNote = ""
        currentPhase  = nil
        step          = BreathingConversation.next(after: step, .crisis)
        stage         = .crisis
        return true
    }

    /// Closes this screen's microphone. Called before the exercise starts and on every way out.
    private func stopListening() {
        if listener.isRecording || stage == .listening { listener.stopRecording() }
    }

    /// Round 4, item 2: no button. A plain message (spoken too, if the voice is on) and nothing else.
    private func cannotHear(permissionRefused: Bool) {
        stage         = .cannotHear
        listeningNote = ""
        let line = BreathingCueScript.cannotHear(permissionRefused: permissionRefused)
        caption = line
        if voiceEnabled {
            guide.prepare()
            guide.speak(line)
        }
        guide.finish()
    }

    // MARK: The exercise

    private func startExercise(_ thisRun: Int) {
        guard run == thisRun, isActive else { return }
        stopListening()                                  // the mic is never open during the exercise
        guard BreathSensing.listensFirst else {
            // Sensing off: no listen, no motion sensor; straight into the timer-guided breaths.
            stage   = .settling
            caption = quoted([BreathingCueScript.timerBegin])
            say([BreathingCueScript.timerBegin], thisRun) {
                guard stage == .settling else { return }
                stage   = .running
                caption = ""
                runPhase(0, thisRun)
            }
            return
        }
        guard motion.isAvailable else { endGently(BreathingCueScript.noMotionSensor); return }
        stage = .settling
        motion.start()
        caption = quoted([BreathingCueScript.settle, BreathingCueScript.calibrate])
        say([BreathingCueScript.settle, BreathingCueScript.calibrate], thisRun) { calibrate(thisRun) }
    }

    /// One natural cycle sets the detector's thresholds. If it was unclear, Alex asks once more, and
    /// again after that: the exercise never starts without it (Done always works).
    private func calibrate(_ thisRun: Int) {
        guard stage == .settling else { return }
        calibratingSince = Date()
        motion.beginCalibration()
        #if DEBUG
        motion.fakeChest = .natural
        #endif
        after(BreathCalibration.seconds, thisRun) {
            guard stage == .settling else { return }
            calibratingSince = nil
            #if DEBUG
            motion.fakeChest = .hold
            #endif
            if motion.finishCalibration() {
                caption = quoted([BreathingCueScript.letsBegin])
                say([BreathingCueScript.letsBegin], thisRun) {
                    guard stage == .settling else { return }
                    stage = .running
                    caption = ""
                    runPhase(0, thisRun)
                }
            } else {
                caption = quoted([BreathingCueScript.calibrateAgain])
                say([BreathingCueScript.calibrateAgain], thisRun) { calibrate(thisRun) }
            }
        }
    }

    private func runPhase(_ index: Int, _ thisRun: Int) {
        let phases = BreathingPhase.allCases
        guard run == thisRun, isActive, stage == .running, index < phases.count else { return }
        let current = phases[index]
        currentPhase        = current
        phaseStartedAt      = Date()
        phaseStep          += 1
        motion.isPaused     = false
        motion.learnsInhale = current == .inhale
        phaseWatch          = BreathPhaseWatch(phase: current, current: motion.breath)
        #if DEBUG
        BreathingDebugRecorder.shared.event("phase \(current.label) (\(current))")
        switch current {
        case .inhale:
            let follows = debugInhalePlan.isEmpty ? true : debugInhalePlan.removeFirst()
            motion.fakeChest = follows ? .breatheIn : .hold
        case .exhale:
            motion.fakeChest = .breatheOut
        case .holdAfterInhale, .holdAfterExhale:
            motion.fakeChest = .hold
        }
        #endif
        if voiceEnabled { guide.speakOnBeat(BreathingCueScript.cue(for: current)) }
        after(Double(current.seconds), thisRun) {
            guard stage == .running else { return }
            switch coach.phaseEnded(current, breathDetected: BreathSensing.breathDetected(watched: phaseWatch?.detected ?? false)) {
            case .nextPhase: runPhase(index + 1, thisRun)
            case .nextCycle: runPhase(0, thisRun)
            case .finished:  finish()
            case .pause:     pause(thisRun)
            }
        }
    }

    private func breathChanged(_ breath: Breath) {
        if stage == .running { phaseWatch?.observe(breath) }
        if stage == .paused, awaitingResume, breath == .inhaling { resume(run) }
    }

    /// Round 4, item 6: no breath detected. The lungs hold still, Alex invites a breath, and the same
    /// cycle continues from its inhale as soon as she feels one. There is no limit and no ending here.
    private func pause(_ thisRun: Int) {
        stage               = .paused
        awaitingResume      = false
        motion.isPaused     = true
        motion.learnsInhale = true
        caption             = BreathingCueScript.pause
        #if DEBUG
        BreathingDebugRecorder.shared.event("paused: no breath seen")
        motion.fakeChest = .hold
        after(BreathingDebug.resumeAfterSeconds, thisRun) { motion.fakeChest = .breatheIn }
        #endif
        // The caption shows at once; the voice waits one full phase so Alex does not talk over the breath.
        after(BreathingCueScript.pauseSpeechDelaySeconds, thisRun) {
            guard stage == .paused else { return }
            say([BreathingCueScript.pause], thisRun) {
                guard stage == .paused else { return }
                awaitingResume = true
                if motion.breath == .inhaling { resume(thisRun) }
            }
        }
    }

    private func resume(_ thisRun: Int) {
        guard run == thisRun, stage == .paused, awaitingResume else { return }
        awaitingResume = false
        #if DEBUG
        BreathingDebugRecorder.shared.event("resumed on the user's inhale")
        #endif
        coach.resumed()
        stage          = .running
        caption        = ""
        runPhase(0, thisRun)                          // the same cycle, starting on the user's own inhale
    }

    private func finish() {
        motion.stop()
        motion.settleLungs()
        currentPhase = nil
        sessionDone  = true
        if coach.countsForStreak {                    // breathing was detected for every cycle
            let before  = BreathingStreak.load()
            let updated = BreathingStreak.record(before, on: Date())
            BreathingStreak.save(updated)
            streak         = updated
            shownStreak    = updated.current
            newBadge       = BreathingStreak.newMilestone(before: before, after: updated)
            rewardUnlocked = BreathingReward.isUnlocked(by: updated)
        }
        stage   = .talking
        caption = quoted([BreathingCueScript.congratulations])
        let thisRun = run
        say([BreathingCueScript.congratulations], thisRun) {
            perform(BreathingConversation.afterSession, thisRun)
        }
    }

    /// "Yes" to another round: the calibration from this visit is kept, so it starts straight away.
    private func goAgain(_ thisRun: Int) {
        stopListening()
        coach       = BreathingCoach()
        sessionDone = false
        newBadge    = nil
        stage       = .settling
        if BreathSensing.tiltEnabled { motion.start() }
        caption = quoted([BreathingCueScript.goAgain])
        say([BreathingCueScript.goAgain], thisRun) {
            guard stage == .settling else { return }
            stage   = .running
            caption = ""
            runPhase(0, thisRun)
        }
    }

    private func endGently(_ line: String) {
        stage         = .ended
        calibratingSince = nil
        motion.stop()
        motion.settleLungs()
        stopListening()
        currentPhase  = nil
        listeningNote = ""
        caption       = line
        if voiceEnabled {
            guide.prepare()
            guide.speak(line)
        }
        guide.finish()
        guard sessionDone else { return }
        // A calm, finished moment: let the goodbye land, then maybe ask for a review. Skipped if closed.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard isActive else { return }
            ReviewPrompt.askIfEligible { requestReview() }
        }
    }

    private func voiceSwitched(_ on: Bool) {
        if on { guide.prepare() } else { guide.stop() }
    }

    private func endSession() {
        isActive = false
        calibratingSince = nil
        run += 1
        stopListening()
        guide.stop()
        motion.stop()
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
            if hasSeenOnboarding {
                SplashScreen()
            } else {
                OnboardingView()
            }
        }
    }
}
