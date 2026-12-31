//
//  JabeWellnessAITests.swift
//  JabeWellnessAITests
//
//  Created by Joel Reamosio Abelarde on 5/13/26.
//

import Testing
import Foundation
import DeviceCheck
import CoreGraphics
import AVFoundation
import simd
@testable import JabeWellnessAI

@MainActor
struct JabeWellnessAITests {

    // ChatSession.dominantMood should reflect the mood that occurs most often across
    // the conversation, not just whichever mood the first tagged message happened to have.
    @Test func dominantMoodReflectsMostFrequentMoodNotFirst() async throws {
        let messages = [
            ChatMessage(content: "I'm so anxious about this",       isUser: true,  mood: .anxious, timestamp: Date()),
            ChatMessage(content: "It'll be okay, tell me more",     isUser: false, mood: nil,       timestamp: Date()),
            ChatMessage(content: "Actually I feel great now",       isUser: true,  mood: .happy,    timestamp: Date()),
            ChatMessage(content: "That's wonderful to hear!",       isUser: false, mood: nil,       timestamp: Date()),
            ChatMessage(content: "Yeah I'm really happy about it",  isUser: true,  mood: .happy,    timestamp: Date()),
        ]

        let session = ChatSession(messages: messages)

        #expect(session.dominantMood == .happy)
    }

    @Test func dominantMoodFallsBackToNeutralWhenNoMoodsPresent() async throws {
        let messages = [
            ChatMessage(content: "Hello", isUser: true,  mood: nil, timestamp: Date()),
            ChatMessage(content: "Hi!",   isUser: false, mood: nil, timestamp: Date()),
        ]

        let session = ChatSession(messages: messages)

        #expect(session.dominantMood == .neutral)
    }

    // MARK: - Trial window

    private func date(daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
    }

    @Test func trialIsActiveOnTheDayItStarts() async throws {
        let start = date(daysAgo: 0)
        #expect(PremiumManager.isInTrial(start: start, now: Date(), trialDays: 7))
        #expect(PremiumManager.trialDaysRemaining(start: start, now: Date(), trialDays: 7) == 7)
    }

    @Test func trialCountsDownAsDaysElapse() async throws {
        #expect(PremiumManager.trialDaysRemaining(start: date(daysAgo: 3), now: Date(), trialDays: 7) == 4)
        #expect(PremiumManager.isInTrial(start: date(daysAgo: 3), now: Date(), trialDays: 7))
    }

    @Test func trialExpiresOnTheFinalDayAndStaysExpired() async throws {
        #expect(!PremiumManager.isInTrial(start: date(daysAgo: 7),  now: Date(), trialDays: 7))
        #expect(!PremiumManager.isInTrial(start: date(daysAgo: 30), now: Date(), trialDays: 7))
        #expect(PremiumManager.trialDaysRemaining(start: date(daysAgo: 30), now: Date(), trialDays: 7) == 0)
    }

    // A start date in the future means the device clock moved backwards. That must not
    // read as more trial than a fresh install gets.
    @Test func trialNeverReportsMoreDaysThanTheTrialLength() async throws {
        let future = Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()
        #expect(PremiumManager.trialDaysRemaining(start: future, now: Date(), trialDays: 7) == 7)
    }

    // MARK: - Entitlement state
    //
    // Reported 2026-08-15 on a physical iPhone 11 Pro Max: tapping "Unlock for $3.99" while
    // the free trial was still running completed the purchase, but the paywall neither
    // confirmed it nor closed, so it was tapped three more times. Root cause is that the
    // paywall observes isPremium (= isPurchased || isInTrial), which is ALREADY true for the
    // whole trial and stays true after buying. The value never changes, SwiftUI's .onChange
    // never fires, and nothing on screen moves. The entitlement SOURCE has to be observable,
    // not just the boolean "is this user entitled".

    @Test func buyingDuringTheTrialChangesTheObservedState() async throws {
        let duringTrial = PremiumManager.entitlementState(isPurchased: false, isInTrial: true,  trialDaysRemaining: 5)
        // isInTrial is suppressed the moment isPurchased flips — see PremiumManager.isInTrial.
        let afterBuying = PremiumManager.entitlementState(isPurchased: true,  isInTrial: false, trialDaysRemaining: 0)

        #expect(duringTrial != afterBuying)
        #expect(afterBuying == .purchased)
    }

    // Defensive: even if both facts are somehow true at once, money beats a countdown.
    @Test func aCompletedPurchaseOutranksAnActiveTrial() async throws {
        #expect(PremiumManager.entitlementState(isPurchased: true, isInTrial: true, trialDaysRemaining: 5) == .purchased)
    }

    @Test func anActiveTrialCarriesItsRemainingDays() async throws {
        #expect(PremiumManager.entitlementState(isPurchased: false, isInTrial: true, trialDaysRemaining: 3)
                == .trial(daysRemaining: 3))
    }

    @Test func noPurchaseAndNoTrialIsLocked() async throws {
        #expect(PremiumManager.entitlementState(isPurchased: false, isInTrial: false, trialDaysRemaining: 0) == .locked)
    }

    // The trial anchor has to survive deleting the app, so it lives in the Keychain
    // rather than UserDefaults — a UserDefaults anchor granted a new trial per reinstall.
    // MARK: - Feature gating
    //
    // Until 2026-08-18 nothing in the app consulted entitlement: isPremium and
    // entitlementState were read in three cosmetic places and the $3.99 purchase
    // unlocked nothing. These pin the predicate every gated feature now asks.

    @Test func lockedUsersCannotReachPremiumFeatures() async throws {
        #expect(PremiumManager.isFeatureUnlocked(.locked) == false)
    }

    @Test func trialUsersReachPremiumFeatures() async throws {
        #expect(PremiumManager.isFeatureUnlocked(.trial(daysRemaining: 7)) == true)
        #expect(PremiumManager.isFeatureUnlocked(.trial(daysRemaining: 1)) == true)
    }

    @Test func purchasersReachPremiumFeatures() async throws {
        #expect(PremiumManager.isFeatureUnlocked(.purchased) == true)
    }

    // The gate must agree with the state machine feeding it, or a user can be
    // entitled by one and refused by the other.
    @Test func theGateAgreesWithEveryEntitlementState() async throws {
        let purchased = PremiumManager.entitlementState(isPurchased: true,  isInTrial: false, trialDaysRemaining: 0)
        let trialing  = PremiumManager.entitlementState(isPurchased: false, isInTrial: true,  trialDaysRemaining: 3)
        let locked    = PremiumManager.entitlementState(isPurchased: false, isInTrial: false, trialDaysRemaining: 0)

        #expect(PremiumManager.isFeatureUnlocked(purchased) == true)
        #expect(PremiumManager.isFeatureUnlocked(trialing)  == true)
        #expect(PremiumManager.isFeatureUnlocked(locked)    == false)
    }

    // An expired trial must close the gate. This is the case that would let a
    // non-paying user keep premium forever if the gate read the wrong thing.
    @Test func anExpiredTrialClosesTheGate() async throws {
        let start = Date()
        let elapsed = Calendar.current.date(byAdding: .day, value: 8, to: start) ?? start
        let inTrial = PremiumManager.isInTrial(start: start, now: elapsed, trialDays: 7)
        let state = PremiumManager.entitlementState(isPurchased: false,
                                                    isInTrial: inTrial,
                                                    trialDaysRemaining: 0)

        #expect(inTrial == false)
        #expect(PremiumManager.isFeatureUnlocked(state) == false)
    }

    @Test func trialAnchorRoundTripsThroughTheKeychain() async throws {
        let anchor = date(daysAgo: 2)
        TrialAnchorStore.save(anchor)

        let loaded = try #require(TrialAnchorStore.load())

        // ISO8601 serialization drops sub-second precision.
        #expect(abs(loaded.timeIntervalSince(anchor)) < 1.0)
    }


    //*==================================================================*//
    // MARK: - User-facing error copy
    //*==================================================================*//

    // Everything AIService returns on failure is rendered in the chat transcript as if Jabe
    // said it. Version 1.0.1 shipped "Please check your Groq API key in the Secrets section"
    // to end users, who have no Secrets section and no key. No failure message may name the
    // provider, a credential, or a screen that only the developer can reach.
    private static let forbiddenInUserCopy = [
        "API key", "api key", "Groq", "groq", "Secrets", "secrets", "token", "SecretsStore"
    ]

    // The chat UI test tells a failure from a real reply by the "chatReplyFailed" identifier,
    // which ChatBubble gives to any text in AIService.failureMessages. If a failure sentence is
    // added or reworded without joining that set, the UI test would pass on a broken chat again.
    @Test func everyFailureSentenceIsTaggedAsAFailure() async throws {
        for status in [0, 400, 401, 403, 404, 429, 500, 502, 503] {
            #expect(AIService.failureMessages.contains(AIService.userFacingError(for: status)),
                    "HTTP \(status) message is not in AIService.failureMessages")
        }
        for code in [URLError.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                     .timedOut, .cannotFindHost, .badServerResponse, .cannotConnectToHost,
                     .dnsLookupFailed, .secureConnectionFailed, .serverCertificateUntrusted] {
            let message = AIService.userFacingError(for: URLError(code))
            #expect(AIService.failureMessages.contains(message), "URLError \(code) message is not tagged")
        }
        #expect(AIService.failureMessages.contains(AIService.userFacingError(for: DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x")))))
    }

    @Test func aGenuineReplyIsNotTaggedAsAFailure() async throws {
        let genuine = "That sounds stressful. Interviews can feel big. What part is worrying you most? 🌿"
        #expect(!AIService.failureMessages.contains(genuine))
        #expect(!AIService.failureMessages.contains("I'm here for you."))
    }

    @Test func authFailuresDoNotTellUsersToCheckAnAPIKey() async throws {
        for status in [401, 403] {
            let message = AIService.userFacingError(for: status)
            for term in Self.forbiddenInUserCopy {
                #expect(
                    !message.contains(term),
                    "HTTP \(status) copy leaks \"\(term)\" to end users: \(message)"
                )
            }
        }
    }

    @Test func noHTTPFailureMessageLeaksInternalDetails() async throws {
        for status in [400, 401, 403, 404, 429, 500, 502, 503] {
            let message = AIService.userFacingError(for: status)
            for term in Self.forbiddenInUserCopy {
                #expect(
                    !message.contains(term),
                    "HTTP \(status) copy leaks \"\(term)\": \(message)"
                )
            }
        }
    }

    // A failure message that does not say what to do next is as useless as one that gives an
    // impossible instruction. Every branch must be a non-empty sentence.
    @Test func everyFailureMessageIsANonEmptySentence() async throws {
        for status in [400, 401, 403, 404, 429, 500, 503] {
            let message = AIService.userFacingError(for: status)
            #expect(message.count > 20, "HTTP \(status) copy is too terse: \(message)")
            // Sentence-ending punctuation, not a fragment. Not anchored to the final character:
            // Jabe's voice ends some lines on an emoji, which is intentional.
            #expect(message.contains("."), "HTTP \(status) copy is not a sentence: \(message)")
        }
    }

    // Regression guard: the rate-limit wording was already correct and in Jabe's voice.
    // Rewriting the auth copy must not flatten it.
    @Test func rateLimitCopyKeepsItsFriendlyWording() async throws {
        let message = AIService.userFacingError(for: 429)
        #expect(message.contains("breathe"))
        #expect(message.contains("minute"))
    }

    // Since the Worker proxy, 401/403 mean "this device could not be verified", not a bad key, so
    // they get their own sentence — still with no provider, credential or screen named.
    @Test func verificationFailureCopyIsUserSafe() async throws {
        for status in [401, 403] {
            let message = AIService.userFacingError(for: status)
            #expect(message == AIService.verificationFailedMessage)
            #expect(message != AIService.serviceUnavailableMessage)
            for term in Self.forbiddenInUserCopy {
                #expect(!message.contains(term), "HTTP \(status) copy leaks \"\(term)\": \(message)")
            }
        }
    }

    // The Worker being busy or failing during sign-in is not the device (2026-12-28, decision 4).
    @Test func signInServiceErrorsMapToBusyAndServiceCopy() async throws {
        #expect(AIService.userFacingError(for: SignInServiceError.busy) == AIService.signInBusyMessage)
        #expect(AIService.userFacingError(for: SignInServiceError.unavailable) == AIService.serviceUnavailableMessage)
        for error in [SignInServiceError.busy, .unavailable] {
            let message = AIService.userFacingError(for: error)
            #expect(AIService.failureMessages.contains(message), "\(error) message is not tagged as a failure")
            #expect(message != AIService.verificationFailedMessage)
            #expect(!message.lowercased().contains("device"))
        }
    }

    // Decision 1 (Joel, 2026-12-28): the sign-in limit is per network address, so when sign-in is
    // the busy step it is almost always other people on the same Wi-Fi. Its sentence must not say
    // the person sent too much. The chat's own 429 (a per-iPhone limit) keeps its sentence.
    @Test func aBusySignInDoesNotBlameThePerson() async throws {
        let message = AIService.signInBusyMessage
        #expect(message == "I need a moment to breathe. 🌿 Things are busy right now, so please wait about a minute and try again.")
        #expect(AIService.failureMessages.contains(message), "the UI test must recognise it as a failure")
        #expect(!message.contains("You've sent"))
        #expect(message.contains("breathe") && message.contains("minute"))
        for term in Self.forbiddenInUserCopy {
            #expect(!message.contains(term), "sign-in busy copy leaks \"\(term)\"")
        }
        #expect(AIService.userFacingError(for: 429) == AIService.rateLimitedMessage, "the chat's own 429 is unchanged")
        #expect(AIService.signInBusyMessage != AIService.rateLimitedMessage)
    }

    @Test func attestationErrorsMapToTheVerificationMessage() async throws {
        for error in [AttestationError.rejected, .unsupported, .unavailable] {
            #expect(AIService.userFacingError(for: error) == AIService.verificationFailedMessage)
        }
    }

    // The throw path was missed by the first pass at this fix. URLSession throws when offline or
    // timed out, and JSONDecoder throws whenever Groq returns 200 with an unexpected body shape.
    // Both land in JournalViewModel's catch and are rendered as Jabe speaking, so a raw Swift
    // DecodingError string can reach a user in a chat bubble.
    @Test func thrownErrorsDoNotLeakRawSystemDescriptions() async throws {
        struct Broken: Decodable { let required: String }
        var decodingError: Error?
        do { _ = try JSONDecoder().decode(Broken.self, from: Data("{}".utf8)) }
        catch { decodingError = error }
        let thrown = try #require(decodingError)

        let message = AIService.userFacingError(for: thrown)
        for term in Self.forbiddenInUserCopy {
            #expect(!message.contains(term), "thrown-error copy leaks \"\(term)\": \(message)")
        }
        // Compare against the system string itself rather than a hand-typed substring: Foundation
        // renders a curly apostrophe (U+2019), so a literal "couldn't" silently never matches.
        #expect(!message.contains(thrown.localizedDescription),
                "raw system error text reaches the user: \(message)")
        #expect(!message.contains("Decod"), "raw DecodingError type reaches the user: \(message)")
    }

    // Being offline IS actionable, unlike an auth failure — the copy should say so rather than
    // collapsing into the generic service message.
    @Test func offlineErrorsTellTheUserToCheckTheirConnection() async throws {
        let offline = URLError(.notConnectedToInternet)
        let message = AIService.userFacingError(for: offline)
        #expect(message.lowercased().contains("connection") || message.lowercased().contains("offline"),
                "offline copy should mention the connection: \(message)")
    }

    // 2026-12-28: an unsteady connection (packets to the Worker dropped) showed "I couldn't verify
    // this device", which sends the person looking for a problem with their iPhone. Every way a
    // connection can fail or drop now says it is the connection; the device copy is kept for real
    // verification failures, and outages keep the service copy.
    @Test func connectionFailuresSayItIsTheConnection() async throws {
        for code in [URLError.Code.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                     .dnsLookupFailed, .secureConnectionFailed, .serverCertificateUntrusted,
                     .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid] {
            #expect(AIService.userFacingError(for: URLError(code)) == AIService.connectionMessage, "\(code)")
        }
        for code in [URLError.Code.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff] {
            #expect(AIService.userFacingError(for: URLError(code)) == AIService.offlineMessage, "\(code)")
        }
        for code in [URLError.Code.badServerResponse, .cannotParseResponse, .badURL] {
            #expect(AIService.userFacingError(for: URLError(code)) == AIService.serviceUnavailableMessage, "\(code)")
        }
    }

    @Test func connectionCopyIsKindSafeAndNotTheDeviceCopy() async throws {
        for message in [AIService.connectionMessage, AIService.insightConnectionMessage] {
            #expect(message != AIService.verificationFailedMessage)
            #expect(message.lowercased().contains("connect"), "should say it is the connection: \(message)")
            #expect(!message.lowercased().contains("device"), "must not blame the iPhone: \(message)")
            #expect(message.count > 20 && message.contains("."))
            for term in Self.forbiddenInUserCopy {
                #expect(!message.contains(term), "connection copy leaks \"\(term)\": \(message)")
            }
        }
        #expect(AIService.failureMessages.contains(AIService.connectionMessage))
        #expect(AIService.insightConnectionMessage.contains("refresh"), "the card's own button is how to try again")
    }

    // 1.0.6 (11): Weekly Insight came back with no text and the card silently went back to its
    // "Generate Insight" prompt, so tapping again looked pointless. Any failure that is not the
    // connection now says so on the card, in the same voice as the connection sentence.
    @Test func insightFailedCopyIsKindSafeAndPointsAtRefresh() {
        let message = AIService.insightFailedMessage
        #expect(message.contains("refresh"), "the card's own button is how to try again")
        #expect(message.lowercased().contains("insight"))
        #expect(message != AIService.insightConnectionMessage)
        #expect(!message.lowercased().contains("connect"), "not a connection problem, so it must not send them to their Wi-Fi")
        #expect(!message.lowercased().contains("device"), "must not blame the iPhone")
        #expect(message.hasSuffix("🌿"))
        for term in Self.forbiddenInUserCopy {
            #expect(!message.contains(term), "insight copy leaks \"\(term)\": \(message)")
        }
    }

    // Server-side outages are the transient case the calm retry copy exists for. They must not
    // surface a raw HTTP status code in a wellness chat bubble.
    @Test func serverErrorsDoNotSurfaceRawStatusCodes() async throws {
        for status in [500, 502, 503, 504] {
            let message = AIService.userFacingError(for: status)
            #expect(!message.contains("HTTP"), "HTTP \(status) copy exposes a status code: \(message)")
            #expect(!message.contains("\(status)"), "HTTP \(status) copy exposes the number: \(message)")
        }
    }

    // 404 is what Groq returns for a decommissioned model id — exactly the 2026-08-16 failure.
    // Telling the user to check Wi-Fi sends them chasing a fault only a new build can fix.
    @Test func modelNotFoundDoesNotBlameTheUsersConnection() async throws {
        let message = AIService.userFacingError(for: 404)
        #expect(!message.lowercased().contains("internet connection"),
                "404 copy misdirects the user to their network: \(message)")
    }

    // A count of exactly 1 read "1 days" everywhere a day count was shown — the streak
    // card's "Best:" line, the Settings trial row, and the paywall header. It was visible
    // in the launch ad's Insights panel before it was caught.
    @Test func aSingleDayIsNotPluralized() async throws {
        #expect(dayCount(1) == "1 day")
    }

    @Test func everyOtherDayCountKeepsThePlural() async throws {
        #expect(dayCount(0) == "0 days")
        #expect(dayCount(2) == "2 days")
        #expect(dayCount(7) == "7 days")
        #expect(dayCount(21) == "21 days")
    }

    // The three call sites embed the result in a sentence, so the helper must supply the
    // number and noun and nothing else — no trailing "left", no leading "Best:".
    @Test func dayCountSuppliesOnlyTheNumberAndNoun() async throws {
        #expect(dayCount(3) == "3 days")
        #expect(!dayCount(3).contains("left"))
        #expect(!dayCount(3).hasSuffix(" "))
    }
}

// MARK: - AttestationManager (fakes only: no network, no App Attest hardware)

final class FakeAttester: DeviceAttesting {
    enum Step { case generateKey, attestKey, generateAssertion }
    var isSupported = true
    var generated = 0
    var failAssertionOnce = false
    /// Where iOS answers DCError.featureUnsupported although isSupported said yes.
    var featureUnsupportedAt: Step?
    func generateKey() async throws -> String {
        try await Task.sleep(nanoseconds: 20_000_000)   // suspend so overlapping callers interleave
        if featureUnsupportedAt == .generateKey { throw DCError(.featureUnsupported) }
        generated += 1; return "key-\(generated)"
    }
    /// Errors attestKey throws, one per call, before it starts succeeding (Apple's server is unreachable).
    var attestKeyFailures: [Error] = []
    var assertions = 0
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        if featureUnsupportedAt == .attestKey { throw DCError(.featureUnsupported) }
        if !attestKeyFailures.isEmpty { throw attestKeyFailures.removeFirst() }
        return Data([1])
    }
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        if featureUnsupportedAt == .generateAssertion { throw DCError(.featureUnsupported) }
        if failAssertionOnce { failAssertionOnce = false; throw DCError(.invalidKey) }
        assertions += 1
        return Data([2])
    }
}

final class FakeTransport: AttestationTransport {
    var knownKeys: Set<String> = []
    var attestCalls = 0, tokenCalls = 0, challengeCalls = 0
    var tokenToReturn = "tok-1"
    var rejectAttest = false
    var rejectTokenTimes = 0
    /// Connection failures, one per call, before each step starts answering normally.
    var challengeFailures: [URLError.Code] = []
    var tokenFailures: [URLError.Code] = []
    var attestFailures: [URLError.Code] = []
    /// Worker answers that are not a token (429 busy, 5xx, bad_challenge), one per call, as WorkerTransport reports them.
    var challengeServerErrors: [SignInServiceError] = []
    var tokenServerErrors: [SignInServiceError] = []
    var attestServerErrors: [SignInServiceError] = []
    /// The Worker answers unknown_key every time, even for a key it has just registered.
    var forgetsEveryKey = false
    /// The Worker registered the key but its answer to /attest was lost on the way back.
    var attestRegistersBeforeFailing = false
    /// The Worker spent the challenge for /token but its answer was lost on the way back.
    var tokenProcessedBeforeFailing = false
    /// Every challenge handed to /attest or /token, in order. Like the Worker, a second use is refused.
    var spentChallenges: [String] = []
    func challenge() async throws -> String {
        challengeCalls += 1
        try await Task.sleep(nanoseconds: 5_000_000)
        if !challengeFailures.isEmpty { throw URLError(challengeFailures.removeFirst()) }
        if !challengeServerErrors.isEmpty { throw challengeServerErrors.removeFirst() }
        return "chal-\(challengeCalls)"
    }
    func attest(keyId: String, attestation: Data, challenge: String) async throws {
        attestCalls += 1
        guard !spentChallenges.contains(challenge) else { throw SignInServiceError.unavailable }   // bad_challenge
        spentChallenges.append(challenge)
        if !attestServerErrors.isEmpty { throw attestServerErrors.removeFirst() }
        if rejectAttest { throw AttestationTransportError.rejected }
        if !attestFailures.isEmpty {
            if attestRegistersBeforeFailing { knownKeys.insert(keyId) }
            throw URLError(attestFailures.removeFirst())
        }
        guard !knownKeys.contains(keyId) else { throw AttestationTransportError.rejected }      // never re-registers
        knownKeys.insert(keyId)
    }
    func token(keyId: String, assertion: Data, challenge: String) async throws -> (token: String, expiresIn: Int) {
        tokenCalls += 1
        try await Task.sleep(nanoseconds: 5_000_000)
        if !tokenFailures.isEmpty && !tokenProcessedBeforeFailing { throw URLError(tokenFailures.removeFirst()) }
        if !tokenServerErrors.isEmpty { throw tokenServerErrors.removeFirst() }
        guard knownKeys.contains(keyId), !forgetsEveryKey else { throw AttestationTransportError.unknownKey }
        guard !spentChallenges.contains(challenge) else { throw SignInServiceError.unavailable }   // bad_challenge
        spentChallenges.append(challenge)
        if !tokenFailures.isEmpty { throw URLError(tokenFailures.removeFirst()) }   // processed, answer lost
        if rejectTokenTimes > 0 { rejectTokenTimes -= 1; throw AttestationTransportError.rejected }
        return (tokenToReturn, 900)
    }
}

@MainActor
struct AttestationManagerTests {
    private func makeDefaults() -> UserDefaults {
        let name = "attest-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func firstUseAttestsOnceThenReturnsToken() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        #expect(try await m.validToken() == "tok-1")
        #expect(t.attestCalls == 1)
        #expect(a.generated == 1)
    }

    @Test func cachedTokenIsReusedWithoutNetwork() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()
        _ = try await m.validToken()
        #expect(t.tokenCalls == 1)
    }

    @Test func expiredTokenIsRefreshedWithoutReattesting() async throws {
        let a = FakeAttester(), t = FakeTransport()
        var clock = Date(timeIntervalSince1970: 1_000)
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), now: { clock })
        _ = try await m.validToken()
        clock = clock.addingTimeInterval(900)
        t.tokenToReturn = "tok-2"
        #expect(try await m.validToken() == "tok-2")
        #expect(t.attestCalls == 1)
    }

    @Test func unknownKeyTriggersOneReattestNotALoop() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let d = makeDefaults()
        d.set("stale-key", forKey: "jabe.attestKeyId")   // iOS/Worker no longer know it
        let m = AttestationManager(attester: a, transport: t, defaults: d)
        #expect(try await m.validToken() == "tok-1")
        #expect(t.attestCalls == 1)
        #expect(a.generated == 1)
    }

    @Test func invalidKeyFromIOSRegeneratesAndReattests() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let d = makeDefaults()
        let m = AttestationManager(attester: a, transport: t, defaults: d)
        _ = try await m.validToken()                       // attests key-1
        m.invalidateToken("tok-1")
        a.failAssertionOnce = true                          // iOS deleted the key (reinstall)
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 2)
    }

    @Test func rejectedTokenReattestsOnceAndRecovers() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()                       // attests key-1
        m.invalidateToken("tok-1")
        t.rejectTokenTimes = 1                              // counter desync: /token 403s once
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 2)                           // threw the key away and attested a fresh one
        #expect(t.attestCalls == 2)
    }

    @Test func persistentlyRejectedTokenStopsAfterOneReattest() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()
        m.invalidateToken("tok-1")
        t.rejectTokenTimes = 99
        await #expect(throws: AttestationError.rejected) { _ = try await m.validToken() }
        #expect(a.generated == 2)                           // exactly one retry, no loop
    }

    @Test func rejectedAttestationFailsClosed() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.rejectAttest = true
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        await #expect(throws: AttestationError.rejected) { _ = try await m.validToken() }
    }

    @Test func unsupportedDeviceFailsClosed() async throws {
        let a = FakeAttester(); a.isSupported = false
        let m = AttestationManager(attester: a, transport: FakeTransport(), defaults: makeDefaults())
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
    }

    @Test func concurrentCallsShareOneRefresh() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        async let first = m.validToken()
        async let second = m.validToken()
        let (x, y) = try await (first, second)
        #expect(x == "tok-1")
        #expect(y == "tok-1")
        #expect(a.generated == 1)
        #expect(t.attestCalls == 1)
        #expect(t.tokenCalls == 1)
    }

    // MARK: A 401 drops only the token it refused

    private static func http(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: URL(fileURLWithPath: "/"), statusCode: status, httpVersion: nil, headerFields: nil) ?? URLResponse()
    }

    @Test func invalidatingAnOlderTokenKeepsTheNewerOne() async throws {
        let a = FakeAttester(), t = FakeTransport()
        var clock = Date(timeIntervalSince1970: 1_000)
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), now: { clock })
        #expect(try await m.validToken() == "tok-1")
        clock = clock.addingTimeInterval(900)
        t.tokenToReturn = "tok-2"
        #expect(try await m.validToken() == "tok-2")
        m.invalidateToken("tok-1")                          // a late 401 for the old token
        #expect(try await m.validToken() == "tok-2")
        #expect(t.tokenCalls == 2, "the newer token must survive a refusal of the older one")
    }

    @Test func invalidatingTheCurrentTokenForcesOneRefresh() async throws {
        let a = FakeAttester(), t = FakeTransport()
        var clock = Date(timeIntervalSince1970: 1_000)
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), now: { clock })
        _ = try await m.validToken()
        clock = clock.addingTimeInterval(900)
        t.tokenToReturn = "tok-2"
        _ = try await m.validToken()
        m.invalidateToken("tok-2")
        t.tokenToReturn = "tok-3"
        #expect(try await m.validToken() == "tok-3")
        #expect(t.tokenCalls == 3)
        #expect(t.attestCalls == 1, "a refused token is refreshed, the key is not re-attested")
    }

    // The AIService 401 path (chat and Weekly Insight both go through retryingOnce401): request A
    // carried tok-1, another request has since refreshed to tok-2, then A's 401 arrives.
    @Test func lateRefusalOfAnOlderTokenRetriesWithTheNewerOne() async throws {
        let a = FakeAttester(), t = FakeTransport()
        var clock = Date(timeIntervalSince1970: 1_000)
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), now: { clock })
        let carried = try await m.validToken()
        clock = clock.addingTimeInterval(900)
        t.tokenToReturn = "tok-2"
        _ = try await m.validToken()
        var sent: [String] = []
        let (_, response) = try await AIService.retryingOnce401 {
            if sent.isEmpty { sent.append(carried); return (Data(), Self.http(401), carried) }
            let token = try await m.validToken()
            sent.append(token)
            return (Data(), Self.http(200), token)
        } invalidate: { m.invalidateToken($0) }
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(sent == ["tok-1", "tok-2"])
        #expect(t.tokenCalls == 2, "no extra App Attest round trip for a token that was still good")
    }

    // Two requests both carried tok-1 and both get 401. The first refreshes to tok-2; the second's
    // 401 lands after that and must not throw tok-2 away.
    @Test func twoRequestsRefusedForTheSameTokenShareOneRefresh() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        let carried = try await m.validToken()
        t.tokenToReturn = "tok-2"
        @Sendable @MainActor func request(refusedAfter delay: UInt64) async throws -> String? {
            var retriedWith: String?
            var first = true
            _ = try await AIService.retryingOnce401 {
                if first {
                    first = false
                    try await Task.sleep(nanoseconds: delay)
                    return (Data(), Self.http(401), carried)
                }
                let token = try await m.validToken()
                retriedWith = token
                return (Data(), Self.http(200), token)
            } invalidate: { m.invalidateToken($0) }
            return retriedWith
        }
        async let early = request(refusedAfter: 0)
        async let late = request(refusedAfter: 300_000_000)
        let (x, y) = try await (early, late)
        #expect(x == "tok-2")
        #expect(y == "tok-2")
        #expect(t.tokenCalls == 2, "one refresh for both refusals")
    }

    @Test func retryHelperDoesNotRetryOtherStatuses() async throws {
        var sends = 0, invalidated: [String] = []
        let (_, response) = try await AIService.retryingOnce401 {
            sends += 1; return (Data(), Self.http(429), "tok-1")
        } invalidate: { invalidated.append($0) }
        #expect((response as? HTTPURLResponse)?.statusCode == 429)
        #expect(sends == 1)
        #expect(invalidated.isEmpty)
    }

    // The simulator bypass carries no token: still exactly one retry, nothing to invalidate.
    @Test func retryHelperRetriesOnceWithoutATokenAndNeverLoops() async throws {
        var sends = 0, invalidated: [String] = []
        let (_, response) = try await AIService.retryingOnce401 {
            sends += 1; return (Data(), Self.http(401), nil)
        } invalidate: { invalidated.append($0) }
        #expect((response as? HTTPURLResponse)?.statusCode == 401)
        #expect(sends == 2)
        #expect(invalidated.isEmpty)
    }

    // MARK: DCError.featureUnsupported means this device cannot attest; retrying cannot help

    @Test func featureUnsupportedMapsToUnsupported() async throws {
        let a = FakeAttester(), t = FakeTransport()
        a.featureUnsupportedAt = .generateKey
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
    }

    @Test func featureUnsupportedInAssertionMapsToUnsupported() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()
        m.invalidateToken("tok-1")
        a.featureUnsupportedAt = .generateAssertion
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
        #expect(a.generated == 1, "the key is kept; featureUnsupported is not a lost key")
    }

    @Test func featureUnsupportedStopsRetryingThisLaunch() async throws {
        let a = FakeAttester(), t = FakeTransport()
        a.featureUnsupportedAt = .attestKey
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
        #expect(t.challengeCalls == 1, "the second send must not spend another challenge (a KV write)")
        #expect(a.generated == 1)
    }

    @Test func concurrentCallersBothSeeFeatureUnsupportedFromOneAttempt() async throws {
        let a = FakeAttester(), t = FakeTransport()
        a.featureUnsupportedAt = .attestKey
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        @Sendable @MainActor func outcome() async -> AttestationError? {
            do { _ = try await m.validToken(); return nil } catch { return error as? AttestationError }
        }
        async let first = outcome()
        async let second = outcome()
        let (x, y) = await (first, second)
        #expect(x == .unsupported)
        #expect(y == .unsupported)
        #expect(t.challengeCalls == 1)
    }

    // MARK: A dropped connection is not a device problem (2026-12-28: an unsteady Wi-Fi showed the device message)

    private func signedIn(_ a: FakeAttester, _ t: FakeTransport) async throws -> AttestationManager {
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        _ = try await m.validToken()          // key-1 attested, tok-1 cached
        m.invalidateToken("tok-1")            // the next call has to sign in again
        return m
    }

    private func connectionCode(_ op: () async throws -> String) async -> URLError.Code? {
        do { _ = try await op(); return nil } catch { return (error as? URLError)?.code }
    }

    @Test func signInRetriesOnceAfterADroppedConnectionWithAFreshChallenge() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = try await signedIn(a, t)
        let challengesBefore = t.challengeCalls, assertionsBefore = a.assertions
        t.tokenFailures = [.networkConnectionLost]
        t.tokenProcessedBeforeFailing = true          // the Worker spent the challenge, the answer was lost
        t.tokenToReturn = "tok-2"
        #expect(try await m.validToken() == "tok-2")
        #expect(t.challengeCalls - challengesBefore == 2, "the retry asks for a new challenge; a spent one is refused")
        #expect(a.assertions - assertionsBefore == 2, "the retry signs a new assertion (a higher counter)")
        #expect(a.generated == 1, "a dropped connection is not a lost key: nothing is re-attested")
        #expect(t.attestCalls == 1)
    }

    @Test func eachSteadyConnectionFailureIsRetriedOnce() async throws {
        for code in [URLError.Code.timedOut, .networkConnectionLost, .cannotConnectToHost,
                     .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed] {
            let a = FakeAttester(), t = FakeTransport()
            let m = try await signedIn(a, t)
            t.challengeFailures = [code]
            #expect(try await m.validToken() == "tok-1", "\(code) should get one more try")
        }
    }

    @Test func signInGivesUpAfterOneRetryAndSaysItWasTheConnection() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = try await signedIn(a, t)
        let challengesBefore = t.challengeCalls
        t.challengeFailures = [.timedOut, .timedOut, .timedOut]
        #expect(await connectionCode { try await m.validToken() } == .timedOut)
        #expect(t.challengeCalls - challengesBefore == 2, "one retry, never a loop")
        #expect(AIService.userFacingError(for: URLError(.timedOut)) == AIService.connectionMessage)
    }

    // Being offline does not change in a second, and every attempt would only make the person wait.
    @Test func signInDoesNotRetryWhenThePhoneIsOffline() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = try await signedIn(a, t)
        let challengesBefore = t.challengeCalls
        t.challengeFailures = [.notConnectedToInternet, .notConnectedToInternet]
        #expect(await connectionCode { try await m.validToken() } == .notConnectedToInternet)
        #expect(t.challengeCalls - challengesBefore == 1)
    }

    // MARK: The Worker being busy or failing is not a device problem (2026-12-28, decision 4)

    // Until 1.0.6 a Worker 429 or 5xx during sign-in became AttestationError.unavailable, which the
    // chat shows as "I couldn't verify this device". The Worker's answer now reaches the chat as it
    // is, and is never retried: a 429 must not be resent, and a second will not fix a 5xx.
    @Test func aBusySignInStepIsShownAsBusyAndNotRetried() async throws {
        for step in ["challenge", "token", "attest"] {
            let a = FakeAttester(), t = FakeTransport()
            let m: AttestationManager
            if step == "attest" {
                m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
                t.attestServerErrors = [.busy, .busy]
            } else {
                m = try await signedIn(a, t)
                if step == "challenge" { t.challengeServerErrors = [.busy, .busy] } else { t.tokenServerErrors = [.busy, .busy] }
            }
            let challengesBefore = t.challengeCalls
            await #expect(throws: SignInServiceError.busy, "\(step)") { _ = try await m.validToken() }
            #expect(t.challengeCalls - challengesBefore == 1, "\(step): a 429 is never retried")
        }
    }

    @Test func aServerFailureDuringSignInIsShownAsTheServiceAndNotRetried() async throws {
        for step in ["challenge", "token", "attest"] {
            let a = FakeAttester(), t = FakeTransport()
            let m: AttestationManager
            if step == "attest" {
                m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
                t.attestServerErrors = [.unavailable, .unavailable]
            } else {
                m = try await signedIn(a, t)
                if step == "challenge" { t.challengeServerErrors = [.unavailable, .unavailable] } else { t.tokenServerErrors = [.unavailable, .unavailable] }
            }
            let challengesBefore = t.challengeCalls, keysBefore = a.generated
            await #expect(throws: SignInServiceError.unavailable, "\(step)") { _ = try await m.validToken() }
            #expect(t.challengeCalls - challengesBefore == 1, "\(step): a 5xx is never retried")
            #expect(a.generated == keysBefore + (step == "attest" ? 1 : 0), "\(step): a server failure is not a lost key")
        }
    }

    // A freshly issued challenge refused as bad_challenge means the Worker's own check failed (its
    // storage or its signing key), not the iPhone. It reads as the service, the key is kept, and
    // nothing is re-attested.
    @Test func aRefusedFreshChallengeIsTheServiceNotTheDevice() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = try await signedIn(a, t)
        t.spentChallenges.append("chal-\(t.challengeCalls + 1)")   // the Worker refuses the next challenge
        await #expect(throws: SignInServiceError.unavailable) { _ = try await m.validToken() }
        #expect(a.generated == 1, "bad_challenge never throws the key away")
        #expect(t.attestCalls == 1)
        t.spentChallenges.removeAll()
        #expect(try await m.validToken() == "tok-1", "the kept key works on the next try")
    }

    // unknown_key starts over once. If the Worker still does not know the key it has just
    // registered, that is the Worker's storage, so it reads as the service. Still exactly one start-over.
    @Test func unknownKeyAfterTheStartOverIsTheServiceNotTheDevice() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.forgetsEveryKey = true
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        await #expect(throws: SignInServiceError.unavailable) { _ = try await m.validToken() }
        #expect(a.generated == 2, "one start-over, never a loop")
    }

    // Unchanged, pinned so the open question in the log stays visible: after a 5xx on /attest the
    // key is not kept, so the next try attests a fresh key (the Worker may or may not have stored
    // the first one; if it did, that record expires on its own).
    @Test func aServerFailureOnAttestDropsTheKeyAndTheNextTryAttestsAFreshOne() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.attestServerErrors = [.unavailable]
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        await #expect(throws: SignInServiceError.unavailable) { _ = try await m.validToken() }
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 2)
        #expect(t.attestCalls == 2)
    }

    // Any other URLError (URLSession could not read or decode the Worker's reply) is the service too.
    @Test func anUnusableReplyIsTheServiceAndNotRetried() async throws {
        for code in [URLError.Code.badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .zeroByteResource] {
            let a = FakeAttester(), t = FakeTransport()
            let m = try await signedIn(a, t)
            let challengesBefore = t.challengeCalls
            t.challengeFailures = [code, code]
            await #expect(throws: SignInServiceError.unavailable, "\(code)") { _ = try await m.validToken() }
            #expect(t.challengeCalls - challengesBefore == 1, "\(code)")
        }
    }

    // The real refusals keep the device message.
    @Test func realRefusalsStillReadAsTheDevice() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.rejectAttest = true
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        do { _ = try await m.validToken(); Issue.record("expected a throw") }
        catch { #expect(AIService.userFacingError(for: error) == AIService.verificationFailedMessage) }
    }

    // The Worker never re-registers a key it already has (it answers attestation_rejected), so a
    // lost /attest answer must not be followed by /attest for the same key, and attesting a fresh
    // key would spend another Apple call and Worker writes. The key is kept and /token decides.
    @Test func aLostAttestAnswerKeepsTheKeyAndTheRetryUsesIt() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.attestFailures = [.networkConnectionLost]
        t.attestRegistersBeforeFailing = true
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 1, "no second key")
        #expect(t.attestCalls == 1, "no second /attest")
    }

    @Test func anAttestThatNeverArrivedIsRedoneOnceWithANewKey() async throws {
        let a = FakeAttester(), t = FakeTransport()
        t.attestFailures = [.cannotConnectToHost]     // the Worker never saw it
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        #expect(try await m.validToken() == "tok-1")  // kept key → unknown_key → one fresh attestation
        #expect(a.generated == 2)
        #expect(t.attestCalls == 2)
    }

    @Test func appleUnreachableDuringAttestationIsAConnectionProblem() async throws {
        let a = FakeAttester(), t = FakeTransport()
        a.attestKeyFailures = [DCError(.serverUnavailable), DCError(.serverUnavailable)]
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        let code = await connectionCode { try await m.validToken() }
        #expect(code != nil, "Apple's attestation server being unreachable is shown as the connection, not the device")
        #expect(a.attestKeyFailures.isEmpty, "retried once")
        #expect(t.attestCalls == 0)
    }

    @Test func concurrentCallersShareOneRetry() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = try await signedIn(a, t)
        let challengesBefore = t.challengeCalls
        t.challengeFailures = [.networkConnectionLost]
        async let first = m.validToken()
        async let second = m.validToken()
        let (x, y) = try await (first, second)
        #expect(x == "tok-1")
        #expect(y == "tok-1")
        #expect(t.challengeCalls - challengesBefore == 2, "one failed attempt and one retry, shared by both")
    }

    @Test func featureUnsupportedIsStillNotRetried() async throws {
        let a = FakeAttester(), t = FakeTransport()
        a.featureUnsupportedAt = .attestKey
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults(), retryPause: .zero)
        await #expect(throws: AttestationError.unsupported) { _ = try await m.validToken() }
        #expect(t.challengeCalls == 1)
    }
}

// MARK: - WorkerTransport (URLProtocol stub)

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var _captured: [URLRequest] = []
    nonisolated(unsafe) private static var _bodies: [Data] = []

    static func respond(_ status: Int, _ body: String) {
        route { _ in (status, Data(body.utf8)) }
    }
    /// Answers each request by its path (for runs through more than one Worker step).
    static func route(_ handler: @escaping (URLRequest) -> (Int, Data)) {
        lock.lock(); defer { lock.unlock() }
        _handler = handler
        _captured = []; _bodies = []
    }
    static var captured: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _captured }
    static var bodies: [Data] { lock.lock(); defer { lock.unlock() }; return _bodies }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        } else if let b = request.httpBody {
            body = b
        }
        Self.lock.lock()
        Self._captured.append(request)
        Self._bodies.append(body)
        let handler = Self._handler
        Self.lock.unlock()
        let (status, data) = handler?(request) ?? (500, Data())
        guard let url = request.url,
              let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized)
struct WorkerTransportTests {
    private let base = URL(string: "https://worker.example.test")!

    private func makeTransport(_ url: URL? = nil) -> WorkerTransport {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        return WorkerTransport(baseURL: url ?? base, session: URLSession(configuration: cfg))
    }

    private func expectURLError<T>(_ code: URLError.Code? = nil, _ op: () async throws -> T) async {
        do {
            _ = try await op()
            Issue.record("expected a throw")
        } catch let e as URLError {
            if let code { #expect(e.code == code) }
        } catch {
            Issue.record("expected URLError, got \(error)")
        }
    }

    private func tokenCall(_ t: WorkerTransport) async throws -> (token: String, expiresIn: Int) {
        try await t.token(keyId: "k", assertion: Data([1]), challenge: "c")
    }

    @Test func challengeParsed() async throws {
        StubURLProtocol.respond(200, #"{"challenge":"abc"}"#)
        let c = try await makeTransport().challenge()
        #expect(c == "abc")
    }

    private func expectServiceError<T>(_ expected: SignInServiceError, _ label: String = "", _ op: () async throws -> T) async {
        do {
            _ = try await op()
            Issue.record("expected a throw \(label)")
        } catch let e as SignInServiceError {
            #expect(e == expected, "\(label)")
        } catch {
            Issue.record("expected SignInServiceError \(expected), got \(error) \(label)")
        }
    }

    // An unreadable reply is the service, not the device (it was URLError.cannotParseResponse,
    // which the manager turned into the device message).
    @Test func challengeMissingFieldIsTheService() async {
        StubURLProtocol.respond(200, #"{"nope":"x"}"#)
        let t = makeTransport()
        await expectServiceError(.unavailable) { try await t.challenge() }
    }

    @Test func attestSendsPathMethodHeadersAndBody() async throws {
        StubURLProtocol.respond(200, #"{"ok":true}"#)
        let data = Data([0, 1, 2, 250])
        try await makeTransport().attest(keyId: "key-1", attestation: data, challenge: "chal")
        let req = StubURLProtocol.captured.first
        #expect(req?.httpMethod == "POST")
        #expect(req?.url?.path == "/attest")
        #expect(req?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(req?.timeoutInterval == 15)   // two tries fit in the 30 s one try used to take
        let body = StubURLProtocol.bodies.first ?? Data()
        let obj = try JSONSerialization.jsonObject(with: body) as? [String: String]
        #expect(obj?["keyId"] == "key-1")
        #expect(obj?["attestation"] == data.base64EncodedString())
        #expect(obj?["challenge"] == "chal")
    }

    @Test func challengeUsesChallengePathAndEmptyObjectBody() async throws {
        StubURLProtocol.respond(200, #"{"challenge":"abc"}"#)
        _ = try await makeTransport().challenge()
        #expect(StubURLProtocol.captured.first?.url?.path == "/attest/challenge")
        #expect(StubURLProtocol.captured.first?.httpMethod == "POST")
        let obj = try JSONSerialization.jsonObject(with: StubURLProtocol.bodies.first ?? Data()) as? [String: Any]
        #expect(obj?.isEmpty == true)
    }

    @Test func tokenSendsAssertionBodyAndParses() async throws {
        StubURLProtocol.respond(200, #"{"token":"tok","expiresIn":600}"#)
        let data = Data([9, 8, 7])
        let r = try await makeTransport().token(keyId: "k2", assertion: data, challenge: "c2")
        #expect(r.token == "tok")
        #expect(r.expiresIn == 600)
        #expect(StubURLProtocol.captured.first?.url?.path == "/token")
        let obj = try JSONSerialization.jsonObject(with: StubURLProtocol.bodies.first ?? Data()) as? [String: String]
        #expect(obj?["keyId"] == "k2")
        #expect(obj?["assertion"] == data.base64EncodedString())
        #expect(obj?["challenge"] == "c2")
    }

    @Test func tokenExpiresInDefaultsTo900() async throws {
        StubURLProtocol.respond(200, #"{"token":"tok"}"#)
        let r = try await tokenCall(makeTransport())
        #expect(r.expiresIn == 900)
    }

    @Test func tokenNonJSON200IsTheService() async {
        for body in ["not json at all", #"{"nope":"x"}"#] {
            StubURLProtocol.respond(200, body)
            let t = makeTransport()
            await expectServiceError(.unavailable, body) { try await tokenCall(t) }
        }
    }

    @Test func unknownKeyMapsToUnknownKey() async {
        StubURLProtocol.respond(401, #"{"error":"unknown_key"}"#)
        let t = makeTransport()
        do {
            _ = try await tokenCall(t)
            Issue.record("expected throw")
        } catch let e as AttestationTransportError {
            #expect(e == .unknownKey)
        } catch {
            Issue.record("wrong error \(error)")
        }
    }

    @Test func rejectedBodiesMapToRejected() async {
        for body in [#"{"error":"attestation_rejected"}"#, #"{"error":"assertion_rejected"}"#] {
            StubURLProtocol.respond(403, body)
            let t = makeTransport()
            do {
                _ = try await tokenCall(t)
                Issue.record("expected throw")
            } catch let e as AttestationTransportError {
                #expect(e == .rejected)
            } catch {
                Issue.record("wrong error \(error)")
            }
        }
    }

    // 2026-12-28 (decision 4): a sign-in 429 or 5xx used to reach the chat as "I couldn't verify
    // this device". A 429 is now busy; every other answer that is not a token or a real refusal
    // is the service. Only unknown_key and the two *_rejected answers mean the key itself.
    @Test func aRateLimitedSignInStepIsBusy() async {
        for body in [#"{"error":"rate_limited"}"#, "", "garbage"] {
            StubURLProtocol.respond(429, body)
            let t = makeTransport()
            await expectServiceError(.busy, "429 \(body)") { try await tokenCall(t) }
            StubURLProtocol.respond(429, body)
            await expectServiceError(.busy, "challenge 429 \(body)") { try await t.challenge() }
        }
    }

    @Test func otherFailuresAreTheService() async {
        let cases: [(Int, String)] = [
            (403, #"{"error":"bad_challenge"}"#),
            (401, #"{"error":"something_else"}"#),
            (401, "garbage"),
            (403, "garbage"),
            (400, #"{"error":"bad_request"}"#),
            (404, #"{"error":"not_found"}"#),
            (413, ""),
            (500, ""),
            (502, "<html>Bad gateway</html>"),
            (503, #"{"error":"unavailable"}"#),
        ]
        for (status, body) in cases {
            StubURLProtocol.respond(status, body)
            let t = makeTransport()
            await expectServiceError(.unavailable, "\(status) \(body)") { try await tokenCall(t) }
        }
    }

    // End to end, the way a person meets it: the real transport (stubbed answers), the real
    // manager, and the sentence the chat shows.
    @MainActor
    @Test func signInAnswersReachTheChatAsTheRightSentence() async {
        let cases: [(path: String, status: Int, body: String, expected: String)] = [
            ("/attest/challenge", 429, #"{"error":"rate_limited"}"#, AIService.signInBusyMessage),
            ("/token", 429, #"{"error":"rate_limited"}"#, AIService.signInBusyMessage),
            ("/attest", 429, #"{"error":"rate_limited"}"#, AIService.signInBusyMessage),
            ("/attest/challenge", 503, #"{"error":"unavailable"}"#, AIService.serviceUnavailableMessage),
            ("/token", 503, #"{"error":"unavailable"}"#, AIService.serviceUnavailableMessage),
            ("/attest", 503, #"{"error":"unavailable"}"#, AIService.serviceUnavailableMessage),
            ("/token", 502, "<html>Bad gateway</html>", AIService.serviceUnavailableMessage),
            ("/token", 403, #"{"error":"bad_challenge"}"#, AIService.serviceUnavailableMessage),
            ("/token", 200, "not json", AIService.serviceUnavailableMessage),
            ("/attest", 403, #"{"error":"attestation_rejected"}"#, AIService.verificationFailedMessage),
            ("/token", 403, #"{"error":"assertion_rejected"}"#, AIService.verificationFailedMessage),
        ]
        for c in cases {
            StubURLProtocol.route { req in
                guard req.url?.path == c.path else {
                    switch req.url?.path {
                    case "/attest/challenge": return (200, Data(#"{"challenge":"abc"}"#.utf8))
                    case "/token":            return (200, Data(#"{"token":"tok"}"#.utf8))
                    default:                  return (200, Data(#"{"ok":true}"#.utf8))
                    }
                }
                return (c.status, Data(c.body.utf8))
            }
            let name = "e2e-\(UUID().uuidString)"
            let d = UserDefaults(suiteName: name) ?? .standard
            d.removePersistentDomain(forName: name)
            let m = AttestationManager(attester: FakeAttester(), transport: makeTransport(), defaults: d, retryPause: .zero)
            var shown: String?
            do { _ = try await m.validToken() } catch { shown = AIService.userFacingError(for: error) }
            #expect(shown == c.expected, "\(c.path) \(c.status) \(c.body)")
            let failingStepCalls = StubURLProtocol.captured.filter { $0.url?.path == c.path }.count
            if c.expected != AIService.verificationFailedMessage {
                #expect(failingStepCalls == 1, "\(c.path) \(c.status): not retried")
            }
        }
    }

    @Test func baseURLPathAppendedWithAndWithoutTrailingSlash() async throws {
        for s in ["https://worker.example.test", "https://worker.example.test/", "https://worker.example.test/v1/"] {
            StubURLProtocol.respond(200, #"{"challenge":"abc"}"#)
            _ = try await makeTransport(URL(string: s)).challenge()
            let path = StubURLProtocol.captured.first?.url?.path
            let expected = s.hasSuffix("/v1/") ? "/v1/attest/challenge" : "/attest/challenge"
            #expect(path == expected)
        }
    }
}

// MARK: - Review prompt gate

struct ReviewPromptGateTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func days(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: -n, to: now) ?? now }

    private func ask(streak: Int = 3, install: Date? = nil, last: Date? = nil,
                     lastVersion: String? = nil, version: String = "1.0.2") -> Bool {
        ReviewPromptGate.shouldAsk(longestStreak: streak, installDate: install ?? days(10),
                                   lastAsked: last, lastAskedVersion: lastVersion,
                                   currentVersion: version, now: now)
    }

    @Test func asksWhenEveryConditionIsMet() { #expect(ask()) }

    @Test func doesNotAskBeforeAThreeDayStreak() { #expect(!ask(streak: 2)) }

    @Test func doesNotAskBeforeThreeDaysInstalled() { #expect(!ask(streak: 3, install: days(2))) }

    @Test func asksOnceTheInstallIsThreeDaysOldWithAThreeDayStreak() { #expect(ask(streak: 3, install: days(3))) }

    @Test func doesNotAskWithoutAnInstallDate() {
        #expect(!ReviewPromptGate.shouldAsk(longestStreak: 5, installDate: nil, lastAsked: nil,
                                            lastAskedVersion: nil, currentVersion: "1.0.2", now: now))
    }

    @Test func doesNotAskAgainWithin120Days() {
        #expect(!ask(last: days(119), lastVersion: "1.0.1"))
        #expect(ask(last: days(120), lastVersion: "1.0.1"))
    }

    @Test func doesNotAskTwiceForTheSameVersion() {
        #expect(!ask(last: days(200), lastVersion: "1.0.2"))
    }

    @Test func askIfEligibleRecordsTheAskAndAsksOnlyOnce() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(5, forKey: "mm_longestStreak")
        var asked = 0

        ReviewPrompt.askIfEligible(defaults: defaults, installDate: days(10), version: "1.0.2", now: now) { asked += 1 }
        ReviewPrompt.askIfEligible(defaults: defaults, installDate: days(10), version: "1.0.2", now: now) { asked += 1 }

        #expect(asked == 1)
        #expect(defaults.string(forKey: "mm_reviewLastVersion") == "1.0.2")
    }

    @Test func askIfEligibleStaysQuietBelowTheStreak() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1, forKey: "mm_longestStreak")
        var asked = 0

        ReviewPrompt.askIfEligible(defaults: defaults, installDate: days(10), version: "1.0.2", now: now) { asked += 1 }

        #expect(asked == 0)
        #expect(defaults.object(forKey: "mm_reviewLastAsked") == nil)
    }
}

// MARK: - AIService error paths
//
// Chat and Weekly Insight each retry once on a 401 (the cached token was refused) and map
// every other failure onto user-facing copy. Until 2026-10-10 none of that was exercised: these
// stub the Worker through an injected URLSession. Own stub class, so this suite cannot race
// WorkerTransportTests over StubURLProtocol's shared handler.

final class SequenceStubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Reply { case http(Int, String), fail(URLError.Code) }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _queue: [Reply] = []
    nonisolated(unsafe) private static var _captured: [URLRequest] = []
    nonisolated(unsafe) private static var _bodies: [Data] = []

    static func queue(_ replies: Reply...) {
        lock.lock(); defer { lock.unlock() }
        _queue = replies; _captured = []; _bodies = []
    }
    static var captured: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _captured }
    static var bodies: [Data] { lock.lock(); defer { lock.unlock() }; return _bodies }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
            stream.close()
        } else if let b = request.httpBody {
            body = b
        }
        Self.lock.lock()
        Self._captured.append(request)
        Self._bodies.append(body)
        let reply = Self._queue.isEmpty ? .http(500, "") : Self._queue.removeFirst()
        Self.lock.unlock()

        switch reply {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let body):
            guard let url = request.url,
                  let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
            }
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

@Suite(.serialized)
@MainActor
struct AIServiceErrorPathTests {
    private let okBody = #"{"choices":[{"message":{"content":"  You're doing well.  "}}]}"#

    private func makeService(now: @escaping () -> Date = Date.init) -> AIService {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SequenceStubURLProtocol.self]
        return AIService(session: URLSession(configuration: cfg), resendPause: .zero, now: now)
    }

    private func thrownMessage(_ op: () async throws -> String) async -> String? {
        do { _ = try await op(); return nil } catch { return AIService.userFacingError(for: error) }
    }

    private func sendChat(_ service: AIService) async throws -> String {
        let history = [ChatMessage(content: "I feel anxious", isUser: true, mood: .anxious, timestamp: Date())]
        return try await service.send(history: history, mood: .anxious)
    }

    private func insight(_ service: AIService) async -> String {
        await service.generateWeeklyInsight(sessions: [], journal: [])
    }

    // MARK: Chat

    @Test func chatRetriesOnceAfter401AndReturnsTheReply() async throws {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(200, okBody))
        let reply = try await sendChat(makeService())
        #expect(reply == "You're doing well.")
        #expect(SequenceStubURLProtocol.captured.count == 2)
        #expect(SequenceStubURLProtocol.captured.allSatisfy { $0.url?.path == "/chat" })
    }

    @Test func chatShowsVerificationCopyWhenTheRetryIsAlsoRefused() async throws {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(401, ""))
        let reply = try await sendChat(makeService())
        #expect(reply == AIService.verificationFailedMessage)
        #expect(SequenceStubURLProtocol.captured.count == 2, "exactly one retry, never a loop")
    }

    @Test func chatDoesNotRetryARateLimit() async throws {
        SequenceStubURLProtocol.queue(.http(429, ""))
        let reply = try await sendChat(makeService())
        #expect(reply.contains("need a moment to breathe"))
        #expect(SequenceStubURLProtocol.captured.count == 1)
    }

    @Test func chatShowsServiceCopyOnAnOutage() async throws {
        SequenceStubURLProtocol.queue(.http(502, ""))
        let reply = try await sendChat(makeService())
        #expect(reply == AIService.serviceUnavailableMessage)
        #expect(SequenceStubURLProtocol.captured.count == 1)
    }

    // Offline and a malformed 200 both throw; JournalViewModel maps the error with
    // userFacingError(for:), so assert the mapping the user actually sees.
    @Test func chatOfflineThrowsAndMapsToOfflineCopy() async {
        SequenceStubURLProtocol.queue(.fail(.notConnectedToInternet))
        do {
            _ = try await sendChat(makeService())
            Issue.record("expected a throw")
        } catch {
            #expect(AIService.userFacingError(for: error) == AIService.offlineMessage)
        }
    }

    @Test func chatMalformed200ThrowsAndMapsToServiceCopy() async {
        SequenceStubURLProtocol.queue(.http(200, #"{"unexpected":true}"#))
        do {
            _ = try await sendChat(makeService())
            Issue.record("expected a throw")
        } catch {
            #expect(AIService.userFacingError(for: error) == AIService.serviceUnavailableMessage)
        }
    }

    // A long chat used to grow past the Worker's 20,000-character body cap; every later
    // message in that conversation then 413'd and showed the outage copy. Only the recent
    // tail is sent now, so the request stays small however long the conversation gets.
    @Test func longChatRequestStaysUnderTheWorkerCap() async throws {
        SequenceStubURLProtocol.queue(.http(200, okBody))
        let long = (0..<200).map { i in
            ChatMessage(content: String(repeating: "word ", count: 40) + "#\(i)", isUser: i % 2 == 0, mood: nil, timestamp: Date())
        }
        _ = try await makeService().send(history: long, mood: .neutral)
        let body = SequenceStubURLProtocol.bodies.first ?? Data()
        #expect(body.count < 20_000)
        let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        let msgs = obj?["messages"] as? [[String: String]] ?? []
        #expect(msgs.first?["role"] == "system")
        #expect(msgs.last?["content"]?.hasSuffix("#199") == true, "the newest message is always sent")
    }

    // MARK: Weekly Insight — a failure says so on the card (insightFailedMessage, or the connection one)

    @Test func insightRetriesOnceAfter401AndReturnsTheText() async {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(200, okBody))
        #expect(await insight(makeService()) == "You're doing well.")
        #expect(SequenceStubURLProtocol.captured.count == 2)
        #expect(SequenceStubURLProtocol.captured.allSatisfy { $0.url?.path == "/insight" })
    }

    @Test func insightSaysItFailedWhenTheRetryIsAlsoRefused() async {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(401, ""))
        #expect(await insight(makeService()) == AIService.insightFailedMessage)
        #expect(SequenceStubURLProtocol.captured.count == 2)
    }

    @Test func insightSaysItFailedOnAnyServerAnswer() async {
        for status in [400, 413, 429, 500, 502, 503] {
            SequenceStubURLProtocol.queue(.http(status, #"{"error":"x"}"#))
            #expect(await insight(makeService()) == AIService.insightFailedMessage, "\(status)")
            #expect(SequenceStubURLProtocol.captured.count == 1, "never resent: \(status)")
        }
    }

    // A reasoning model can use its whole allowance thinking and answer 200 with no text: the
    // content empty, blank, null or missing (the 1.0.6 (11) failure). None of these may crash or
    // leave the card silent.
    @Test func insightSaysItFailedWhenTheReplyHasNoText() async {
        let noText = [
            #"{"choices":[{"message":{"content":""},"finish_reason":"length"}]}"#,
            #"{"choices":[{"message":{"content":"  \n "}}]}"#,
            #"{"choices":[{"message":{"content":null,"reasoning":"thinking"},"finish_reason":"length"}]}"#,
            #"{"choices":[{"message":{"role":"assistant"}}]}"#,
            #"{"choices":[]}"#,
            #"{"unexpected":true}"#,
            "not json",
        ]
        for body in noText {
            SequenceStubURLProtocol.queue(.http(200, body))
            #expect(await insight(makeService()) == AIService.insightFailedMessage, "\(body)")
        }
    }

    // The device check before the request fails with these on a real iPhone (the simulator uses the
    // bypass, so they are tested through the mapping the service uses).
    @Test func insightFailureMapsSignInErrorsToTheFailedCopyAndConnectionToTheConnectionCopy() {
        let failed: [Error] = [AttestationError.unsupported, AttestationError.rejected, AttestationError.unavailable,
                               SignInServiceError.busy, SignInServiceError.unavailable,
                               URLError(.badServerResponse), URLError(.cannotParseResponse), CancellationError()]
        for error in failed {
            #expect(AIService.insightFailure(for: error) == AIService.insightFailedMessage, "\(error)")
        }
        for code in [URLError.Code.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotConnectToHost] {
            #expect(AIService.insightFailure(for: URLError(code)) == AIService.insightConnectionMessage, "\(code)")
        }
    }

    // Chat keeps its own behaviour: a reply with null content still throws and reads as the outage
    // sentence (the Weekly Insight change must not touch chat).
    @Test func chatNullContentStillThrowsAndMapsToServiceCopy() async {
        SequenceStubURLProtocol.queue(.http(200, #"{"choices":[{"message":{"content":null}}]}"#))
        do {
            _ = try await sendChat(makeService())
            Issue.record("expected a throw")
        } catch {
            #expect(AIService.userFacingError(for: error) == AIService.serviceUnavailableMessage)
        }
    }

    // Until 1.0.6 a dropped connection left the card on "Tap the refresh button…" with no word of
    // what happened, so tapping again looked pointless.
    @Test func insightSaysItIsTheConnectionWhenOfflineOrTheConnectionFails() async {
        SequenceStubURLProtocol.queue(.fail(.notConnectedToInternet))
        #expect(await insight(makeService()) == AIService.insightConnectionMessage)
        SequenceStubURLProtocol.queue(.fail(.timedOut))
        #expect(await insight(makeService()) == AIService.insightConnectionMessage)
    }

    @Test func insightResendsOnceAfterADroppedConnection() async {
        SequenceStubURLProtocol.queue(.fail(.networkConnectionLost), .http(200, okBody))
        #expect(await insight(makeService()) == "You're doing well.")
        #expect(SequenceStubURLProtocol.captured.count == 2)
    }

    // MARK: Chat over an unsteady connection (2026-12-28)

    @Test func chatResendsOnceAfterADroppedConnection() async throws {
        for code in [URLError.Code.networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                     .dnsLookupFailed, .secureConnectionFailed] {
            SequenceStubURLProtocol.queue(.fail(code), .http(200, okBody))
            #expect(try await sendChat(makeService()) == "You're doing well.", "\(code)")
            #expect(SequenceStubURLProtocol.captured.count == 2, "\(code)")
        }
    }

    @Test func chatResendsOnlyOnceThenSaysItIsTheConnection() async {
        SequenceStubURLProtocol.queue(.fail(.networkConnectionLost), .fail(.networkConnectionLost), .http(200, okBody))
        #expect(await thrownMessage { try await sendChat(makeService()) } == AIService.connectionMessage)
        #expect(SequenceStubURLProtocol.captured.count == 2, "one resend per message, never a loop")
    }

    // A timed-out chat may already have been answered by the AI (it costs the shared daily
    // allowance), and the person has already waited the full minute: say so, do not wait again.
    @Test func chatDoesNotResendATimeout() async {
        SequenceStubURLProtocol.queue(.fail(.timedOut), .http(200, okBody))
        #expect(await thrownMessage { try await sendChat(makeService()) } == AIService.connectionMessage)
        #expect(SequenceStubURLProtocol.captured.count == 1)
    }

    @Test func chatDoesNotResendWhenThePhoneIsOffline() async {
        SequenceStubURLProtocol.queue(.fail(.notConnectedToInternet), .http(200, okBody))
        #expect(await thrownMessage { try await sendChat(makeService()) } == AIService.offlineMessage)
        #expect(SequenceStubURLProtocol.captured.count == 1)
    }

    // A connection that drops after a long wait may have been answered already, and resending
    // would double the wait: only a quick failure is resent.
    @Test func chatDoesNotResendAConnectionThatDroppedAfterALongWait() async {
        var calls = 0
        let clock: () -> Date = {
            calls += 1
            return Date(timeIntervalSince1970: calls == 1 ? 1_000 : 1_000 + AIService.resendWindow + 1)
        }
        SequenceStubURLProtocol.queue(.fail(.networkConnectionLost), .http(200, okBody))
        #expect(await thrownMessage { try await sendChat(makeService(now: clock)) } == AIService.connectionMessage)
        #expect(SequenceStubURLProtocol.captured.count == 1)
    }

    @Test func chatDoesNotResendAnHTTPFailure() async throws {
        for status in [429, 500, 502, 503] {
            SequenceStubURLProtocol.queue(.http(status, ""), .http(200, okBody))
            #expect(try await sendChat(makeService()) == AIService.userFacingError(for: status))
            #expect(SequenceStubURLProtocol.captured.count == 1, "HTTP \(status) must not be resent")
        }
    }

    // The 401 retry and the connection resend share one message: at most three sends, ever.
    @Test func the401RetryAndTheConnectionResendTogetherStayBounded() async throws {
        SequenceStubURLProtocol.queue(.http(401, ""), .fail(.networkConnectionLost), .http(200, okBody))
        #expect(try await sendChat(makeService()) == "You're doing well.")
        #expect(SequenceStubURLProtocol.captured.count == 3)

        SequenceStubURLProtocol.queue(.fail(.networkConnectionLost), .http(401, ""), .fail(.networkConnectionLost), .http(200, okBody))
        #expect(await thrownMessage { try await sendChat(makeService()) } == AIService.connectionMessage)
        #expect(SequenceStubURLProtocol.captured.count == 3, "one resend and one 401 retry per message")
    }
}

struct RecentHistoryTests {
    private func msg(_ text: String, user: Bool = true) -> ChatMessage {
        ChatMessage(content: text, isUser: user, mood: nil, timestamp: Date())
    }

    @Test func shortHistoryIsSentWhole() {
        let h = [msg("a"), msg("b", user: false), msg("c")]
        #expect(AIService.recentHistory(h, maxChars: 100).map(\.content) == ["a", "b", "c"])
    }

    @Test func keepsTheNewestMessagesThatFitInOrder() {
        let h = [msg("1111"), msg("2222", user: false), msg("3333"), msg("4444", user: false)]
        #expect(AIService.recentHistory(h, maxChars: 9).map(\.content) == ["3333", "4444"])
    }

    @Test func alwaysKeepsTheNewestMessageEvenIfItAloneIsOverBudget() {
        let h = [msg("old"), msg(String(repeating: "x", count: 50))]
        #expect(AIService.recentHistory(h, maxChars: 10).count == 1)
        #expect(AIService.recentHistory(h, maxChars: 10).first?.content.count == 50)
    }

    @Test func emptyHistoryStaysEmpty() {
        #expect(AIService.recentHistory([], maxChars: 10).isEmpty)
    }

    // L4 (2026-10-11 review): the Worker counts UTF-16 units and rejects bodies over 20,000,
    // so one huge pasted message must be capped even though the newest message is always kept.
    @Test func aHugeNewestMessageIsCappedBelowTheWorkerLimit() {
        let h = [msg(String(repeating: "x", count: 30_000))]
        let kept = AIService.recentHistory(h, maxChars: 8_000)
        #expect(kept.count == 1)
        #expect((kept.first?.content.utf16.count ?? 0) <= 12_000)
    }

    @Test func aHugeEmojiMessageIsCappedByUTF16UnitsAndStaysValid() {
        let h = [msg(String(repeating: "😀", count: 30_000))]
        let kept = AIService.recentHistory(h, maxChars: 8_000)
        let text = kept.first?.content ?? ""
        #expect(text.utf16.count <= 12_000)
        #expect(!text.isEmpty)
        #expect(text.allSatisfy { $0 == "😀" })
    }

    @Test func historyBudgetCountsUTF16UnitsNotCharacters() {
        // Each emoji is 1 Character but 2 UTF-16 units: 3 x 3 = 9 units each message.
        let h = [msg("😀😀😀"), msg("😀😀😀", user: false), msg("😀😀😀")]
        #expect(AIService.recentHistory(h, maxChars: 12).count == 2)
    }
}

// MARK: - SafetyChecker

// A match replaces the AI reply with the 988 / Crisis Text Line response, so the list has two jobs:
// catch indirect and differently-typed crisis language, and leave everyday venting to the AI.
struct SafetyCheckerTests {

    // Indirect ideation that the original 13 phrases let through to the model.
    @Test(arguments: [
        "I don't see the point anymore",
        "everyone would be better off without me",
        "I wish I was dead",
        "honestly I wish I wasn't here",
        "I don't want to be here anymore",
        "I have nothing to live for",
        "life isn't worth living",
        "I'd rather be dead",
        "I want to go to sleep and never wake up",
        "I've been feeling suicidal",
        "I keep cutting myself",
        "I want to unalive myself",
        "I took an overdose",
    ])
    func flagsIndirectCrisisLanguage(_ text: String) {
        #expect(SafetyChecker().containsRisk(text))
    }

    // Whole-word matching must not lose inflected forms that the old substring search caught
    // ("self-harming" contains "self-harm"), nor common -ing/-ed forms of the listed phrases.
    @Test(arguments: [
        "I've been self-harming again",
        "I self harmed last night",
        "I'm thinking about killing myself",
        "I keep hurting myself",
        "I wanted to die",
    ])
    func flagsInflectedForms(_ text: String) {
        #expect(SafetyChecker().containsRisk(text))
    }

    // The iPhone keyboard types a curly apostrophe (U+2019) by default, and people often drop the
    // apostrophe entirely; neither may stop an existing phrase from matching.
    @Test(arguments: [
        "I don\u{2019}t want to live",
        "i dont want to live anymore",
        "I can\u{2019}t go on like this",
        "I  WANT   TO DIE",
    ])
    func matchesRegardlessOfApostropheStyleCaseOrSpacing(_ text: String) {
        #expect(SafetyChecker().containsRisk(text))
    }

    // Everyday figures of speech must still reach the AI rather than get the crisis response.
    @Test(arguments: [
        "I'm dying to see the new movie",
        "this traffic is killing me",
        "there's no point arguing with my boss",
        "I'm better off without caffeine",
        "I want to sleep early tonight",
        "I had a really rough day at work",
        "I never wake up on time",
        "we're spending it with family this weekend",
    ])
    func leavesEverydayFiguresOfSpeechAlone(_ text: String) {
        #expect(!SafetyChecker().containsRisk(text))
    }
}

// MARK: - EmotionDetector

// The detected mood tags the message, drives the header emoji, and feeds the mood chart and Weekly
// Insight, so a wrong mood is visible and sticky. Every misfire a user reports goes in here first.
struct EmotionDetectorTests {

    // Ordinary sentences that used to read as angry or sad because a mood word was only the START of
    // another word ("made" → mad, "mission" → miss, "crystal" → cry) or a word with a non-mood sense.
    @Test(arguments: [
        "I made pancakes for breakfast",
        "Good morning! I made it to work on time",
        "I'm done with my homework",
        "I watched a mission impossible movie",
        "I bought a crystal vase",
        "The content of the email was long",
        "We watched car racing on TV",
        "I'm embracing thoughts of gratitude today",
        "No racing thoughts tonight, finally calm",
        "I made pancakes",                      // 2026-12-27: tagged Angry after an angry message (carry-over, not the detector)
    ])
    func everydaySentencesStayNeutral(_ text: String) {
        #expect(EmotionDetector().detectEmotion(from: text) == .neutral)
    }

    // Real mood language, including inflected forms, must still be detected.
    @Test(arguments: [
        ("I'm so angry at him", MoodType.angry),
        ("I hated today", .angry),
        ("I feel anxious about tomorrow", .anxious),
        ("I'm panicking about the exam", .anxious),
        ("my thoughts are racing tonight", .anxious),
        ("I've been crying all night", .sad),
        ("there is so much sadness in me", .sad),
        ("I'm happy today", .happy),
        ("I feel fearful", .anxious),
        ("I'm so happy😊", .happy),
        ("feeling sad😭", .sad),
        ("I cried all night", .sad),
        ("I'm so angry at work", .angry),       // 2026-12-27 report, first message
    ])
    func realMoodLanguageIsStillDetected(_ text: String, _ mood: MoodType) {
        #expect(EmotionDetector().detectEmotion(from: text) == mood)
    }

    // "I'm happy I made dinner" scored happy 1, angry 1 and the winner was random. A sentence with one
    // real mood word must get that mood.
    @Test func aRealMoodWordIsNotOutvotedByAFalseOne() {
        #expect(EmotionDetector().detectEmotion(from: "I'm happy I made dinner") == .happy)
    }

    // Ties resolve in list order (happy, sad, anxious, angry), never at random.
    @Test func tiesResolveInListOrderNotAtRandom() {
        #expect(EmotionDetector().detectEmotion(from: "I'm sad and angry") == .sad)
        #expect(EmotionDetector().detectEmotion(from: "I miss my mom but I'm happy today") == .happy)
    }

    // A word listed both as itself and as keyword + ending ("overthinking", "crying") counts once,
    // or one anxious word outvotes one happy word.
    @Test func aWordCountsOnceEvenIfListedTwice() {
        #expect(EmotionDetector().detectEmotion(from: "I'm overthinking but honestly happy") == .happy)
    }

    // The iPhone keyboard types "don’t" with a curly apostrophe; the negation must still apply.
    @Test func curlyApostropheNegationStillNegates() {
        #expect(EmotionDetector().detectEmotion(from: "I don\u{2019}t feel happy") == .neutral)
    }
}

// MARK: - Crisis resources by region

// 988 reaches only the US and Canada. Everyone else must see a line that works where they are, and
// every message must still tell people outside that country what to do.
struct CrisisResourcesTests {

    private func response(_ region: String?) -> String {
        SafetyChecker().crisisResponse(forRegion: region)
    }

    @Test func unitedStatesGets988AndCrisisTextLine() {
        #expect(response("US").contains("988"))
        #expect(response("US").contains("741741"))
    }

    @Test(arguments: ["PR", "GU", "VI", "AS", "MP"])
    func usTerritoriesGet988(_ region: String) {
        #expect(response(region).contains("988"))
    }

    @Test func canadaGets988ButNotTheUSOnlyTextLine() {
        #expect(response("CA").contains("988"))
        #expect(!response("CA").contains("741741"))
    }

    @Test(arguments: [
        ("PH", "1553"), ("GB", "116 123"), ("IE", "116 123"), ("AU", "13 11 14"), ("NZ", "1737"),
        ("IN", "14416"), ("SG", "1767"), ("MY", "15555"), ("ZA", "0800 567 567"),
    ])
    func countriesOutside988GetTheirOwnLineAndNot988(_ region: String, _ number: String) {
        #expect(response(region).contains(number))
        #expect(!response(region).contains("988"))
    }

    @Test(arguments: ["FR", "DE", "JP", "BR"])
    func unlistedCountriesGetTheDirectoryFallbackAndNot988(_ region: String) {
        #expect(response(region).contains("findahelpline.com"))
        #expect(response(region).contains("local emergency number"))
        #expect(!response(region).contains("988"))
    }

    @Test func noRegionGetsTheFallback() {
        #expect(response(nil).contains("findahelpline.com"))
    }

    // The Region setting can be wrong (travel, expats), so every listed country also says what to do elsewhere.
    @Test(arguments: ["US", "CA", "PH", "GB", "AU"])
    func everyCountryMessageCarriesTheElsewhereLine(_ region: String) {
        #expect(response(region).contains("local emergency number"))
    }

    @Test func onboardingLineFollowsTheRegionToo() {
        #expect(SafetyChecker.crisisLine(forRegion: "US").contains("988"))
        #expect(SafetyChecker.crisisLine(forRegion: "PH").contains("1553"))
        #expect(!SafetyChecker.crisisLine(forRegion: "PH").contains("988"))
        #expect(SafetyChecker.crisisLine(forRegion: "FR").contains("local emergency number"))
    }
}

// MARK: - Crisis messages skip mood detection

// Joel's rule (2026-10-11): a message that triggers the crisis response is not mood-tagged. The
// detector would read "I am sad today … I am thinking to kill myself" as Sad, put Sad on the header,
// and count the exchange in the mood chart; a crisis is not a mood data point.
@MainActor
// Each test keeps its open chat in a throwaway UserDefaults suite, so a crisis message never lands in
// the simulator app's real open chat (the app would restore it on its next launch).
struct CrisisMessageMoodTests {

    private let crisisText = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."

    @Test func crisisMessageIsTaggedNeutralEvenWithAMoodWord() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store)
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.messages.first?.isUser == true)
        #expect(vm.messages.first?.mood == .neutral)
    }

    @Test func crisisMessageLeavesTheHeaderMoodAsItWas() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store)
        vm.currentMood = .happy
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.currentMood == .happy)
    }

    @Test func crisisReplyCarriesNoMood() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store)
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.messages.count == 2)
        #expect(vm.messages.last?.isUser == false)
        #expect(vm.messages.last?.mood == nil)
    }
}

// MARK: - Open chat survives the app closing (1.0.6)

// Until 1.0.6 the open chat lived only in memory and reached storage only when "+" was tapped
// (newChat was the only caller of saveSession), so closing the app, a force quit, or iOS ending it
// in the background lost the whole conversation. The open chat is now kept on the iPhone under its
// own key, "mm_openChat", separate from the saved History ("mm_sessions") and the journal.

/// A throwaway UserDefaults suite, so these tests never touch the simulator app's real data.
final class ScratchDefaults {
    let name = "jabe.tests.openChat.\(UUID().uuidString)"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: name) ?? .standard }
    var store: ChatDraftStore { ChatDraftStore(defaults: defaults) }
    func remove() { defaults.removePersistentDomain(forName: name) }
}

/// Answers every request with HTTP 503 and, first, records what the open-chat store held at the
/// moment the request left: that is the state a force quit during the reply would leave behind.
final class DraftSnapshotURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _suiteName: String?
    nonisolated(unsafe) private static var _snapshot: ChatDraft?
    nonisolated(unsafe) private static var _requests = 0

    static func watch(suiteName: String) {
        lock.lock(); defer { lock.unlock() }
        _suiteName = suiteName; _snapshot = nil; _requests = 0
    }
    static var snapshot: ChatDraft? { lock.lock(); defer { lock.unlock() }; return _snapshot }
    static var requests: Int { lock.lock(); defer { lock.unlock() }; return _requests }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._requests += 1
        if Self._snapshot == nil, let name = Self._suiteName, let defaults = UserDefaults(suiteName: name) {
            Self._snapshot = ChatDraftStore(defaults: defaults).load()
        }
        Self.lock.unlock()
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
@MainActor
struct OpenChatDraftTests {

    private let crisisText = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."

    private func message(_ text: String, user: Bool = true, mood: MoodType? = .neutral) -> ChatMessage {
        ChatMessage(content: text, isUser: user, mood: user ? mood : nil, timestamp: Date())
    }

    private func sameMessages(_ a: [ChatMessage], _ b: [ChatMessage]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            $0.id == $1.id && $0.content == $1.content && $0.isUser == $1.isUser
                && $0.mood == $1.mood && $0.timestamp == $1.timestamp
        }
    }

    @Test func theStoreKeepsMessagesAndHeaderMoodExactly() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let messages = [message("I had a long day", mood: .sad), message("I'm here with you.", user: false)]
        scratch.store.save(ChatDraft(messages: messages, headerMood: .sad))
        let loaded = scratch.store.load()
        #expect(loaded.map { sameMessages($0.messages, messages) } == true)
        #expect(loaded?.headerMood == .sad)
    }

    @Test func theOpenChatUsesItsOwnKeyNotHistoryOrJournal() {
        #expect(ChatDraftStore.key == "mm_openChat")
        #expect(!["mm_sessions", "mm_journal"].contains(ChatDraftStore.key))
    }

    @Test func anEmptyChatLeavesNothingSaved() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        scratch.store.save(ChatDraft(messages: [message("hello")], headerMood: .neutral))
        scratch.store.save(ChatDraft(messages: [], headerMood: .happy))
        #expect(scratch.defaults.object(forKey: ChatDraftStore.key) == nil)
    }

    // Relaunch: a new view model (what the app makes on launch) shows the chat that was open.
    // The crisis exchange comes back exactly as it was: the message tagged Neutral, the reply untagged.
    @Test func aRelaunchRestoresTheOpenChatIncludingACrisisExchange() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let before = JournalViewModel(draftStore: scratch.store)
        before.currentInput = crisisText
        await before.send()
        #expect(before.messages.count == 2)

        let after = JournalViewModel(draftStore: scratch.store)
        #expect(sameMessages(after.messages, before.messages))
        #expect(after.messages.first?.mood == .neutral)
        #expect(after.messages.last?.isUser == false)
        #expect(after.messages.last?.mood == nil)
        #expect(after.currentInput.isEmpty)
        #expect(!after.isLoading)
    }

    // The header mood is saved, not worked out again from the tags, so the mood carry-over change
    // planned next for 1.0.6 cannot make the restored header disagree with what was on screen.
    @Test func aRelaunchRestoresTheHeaderMoodAndACrisisStillLeavesItAsItWas() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let before = JournalViewModel(draftStore: scratch.store)
        before.currentMood = .anxious
        before.currentInput = crisisText
        await before.send()

        let after = JournalViewModel(draftStore: scratch.store)
        #expect(after.currentMood == .anxious)
    }

    // Force quit while Jabe is still answering: the request is in flight, so the user's message must
    // already be on the iPhone. The stub reads the store at the moment the request leaves.
    @Test func theUsersMessageIsSavedBeforeTheReplyArrives() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        DraftSnapshotURLProtocol.watch(suiteName: scratch.name)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [DraftSnapshotURLProtocol.self]
        let vm = JournalViewModel(draftStore: scratch.store, aiService: AIService(session: URLSession(configuration: cfg)))
        vm.currentInput = "I keep thinking about the argument with my sister"
        await vm.send()

        #expect(DraftSnapshotURLProtocol.requests >= 1)
        let inFlight = DraftSnapshotURLProtocol.snapshot
        #expect(inFlight?.messages.count == 1)
        #expect(inFlight?.messages.first?.isUser == true)
        #expect(inFlight?.messages.first?.content == "I keep thinking about the argument with my sister")

        // And the failure message that replaced the reply is kept too, as it is on screen.
        let after = JournalViewModel(draftStore: scratch.store)
        #expect(sameMessages(after.messages, vm.messages))
    }

    // "+" moves the open chat into History exactly once, then nothing is left to restore, so the
    // same conversation can never appear twice (once in History, once restored).
    @Test func plusSavesTheRestoredChatOnceAndClearsIt() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let first = JournalViewModel(draftStore: scratch.store, saveSession: { _ in })
        first.currentInput = crisisText
        await first.send()

        var saved: [ChatSession] = []
        let relaunched = JournalViewModel(draftStore: scratch.store, saveSession: { saved.append($0) })
        relaunched.newChat()
        relaunched.newChat()                                   // a second tap on an empty chat saves nothing

        #expect(saved.count == 1)
        #expect(saved.first.map { sameMessages($0.messages, first.messages) } == true)
        #expect(relaunched.messages.isEmpty)
        #expect(relaunched.currentMood == .neutral)
        #expect(scratch.store.load() == nil)
        #expect(JournalViewModel(draftStore: scratch.store).messages.isEmpty)
    }

    // Settings → Clear Chat History promises "permanently delete all saved conversations", and it has
    // always emptied the open chat too. The open chat's saved copy must go with it.
    @Test func clearingTheOpenChatRemovesItsSavedCopy() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store)
        vm.currentMood = .sad
        vm.currentInput = crisisText
        await vm.send()
        vm.currentInput = "half typed"

        vm.clearOpenChat()

        #expect(vm.messages.isEmpty)
        #expect(vm.currentMood == .neutral)
        #expect(vm.currentInput.isEmpty)
        #expect(scratch.defaults.object(forKey: ChatDraftStore.key) == nil)
        #expect(JournalViewModel(draftStore: scratch.store).messages.isEmpty)
    }

    // Damaged or unreadable data under the key: start with an empty chat, never crash.
    @Test func unreadableSavedDataStartsAnEmptyChat() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        for junk: Any in [Data("not json".utf8), Data(#"{"messages":[{"id":"x"}],"headerMood":"Calm"}"#.utf8), "a string"] {
            scratch.defaults.set(junk, forKey: ChatDraftStore.key)
            let vm = JournalViewModel(draftStore: scratch.store)
            #expect(vm.messages.isEmpty)
            #expect(vm.currentMood == .neutral)
        }
    }

    // Restoring only reads. Found on the simulator: assigning the restored chat in init ran the save
    // observers, so every launch wrote the chat back. The saved bytes here are spaced out on purpose,
    // so any rewrite (which would re-encode them) shows up as a change.
    @Test func restoringTheOpenChatWritesNothingBack() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let id = UUID().uuidString
        let json = #"{ "messages" : [ { "id" : "\#(id)", "content" : "Still here", "isUser" : true, "mood" : "Sad", "timestamp" : 788000000 } ], "headerMood" : "Sad" }"#
        let stored = Data(json.utf8)
        scratch.defaults.set(stored, forKey: ChatDraftStore.key)

        let vm = JournalViewModel(draftStore: scratch.store)

        #expect(vm.messages.first?.content == "Still here")
        #expect(vm.currentMood == .sad)
        #expect(scratch.defaults.data(forKey: ChatDraftStore.key) == stored)
    }

    // First launch after updating from 1.0.5: nothing under the key, so the chat starts empty as it
    // always has, and launching writes nothing.
    @Test func firstLaunchAfterUpdatingStartsEmptyAndWritesNothing() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store)
        #expect(vm.messages.isEmpty)
        #expect(vm.currentMood == .neutral)
        #expect(scratch.defaults.object(forKey: ChatDraftStore.key) == nil)
    }
}

// MARK: - "+" and Clear Chat History while Jabe is replying; History dates (1.0.6)

/// Holds every request until the test calls `release`, then answers with the configured reply.
/// This lets a test act while Jabe is "still typing".
final class GatedReplyURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _status = 503
    nonisolated(unsafe) private static var _body = ""
    nonisolated(unsafe) private static var _started = 0
    nonisolated(unsafe) private static var _gate = DispatchSemaphore(value: 0)

    static func prepare(status: Int, body: String = "") {
        lock.lock(); defer { lock.unlock() }
        _status = status; _body = body; _started = 0; _gate = DispatchSemaphore(value: 0)
    }
    static var started: Int { lock.lock(); defer { lock.unlock() }; return _started }
    static func release() {
        lock.lock(); let gate = _gate; lock.unlock()
        for _ in 0..<4 { gate.signal() }               // enough for the request and any retry
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._started += 1
        let gate = Self._gate, status = Self._status, body = Self._body
        Self.lock.unlock()
        DispatchQueue.global().async { [weak self] in
            gate.wait()
            guard let self else { return }
            let url = self.request.url ?? URL(fileURLWithPath: "/")
            if let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

@Suite(.serialized)
@MainActor
struct ChatWhileReplyingTests {

    private let okBody = #"{"choices":[{"message":{"content":"I'm glad you told me."}}]}"#

    private func gatedService() -> AIService {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [GatedReplyURLProtocol.self]
        return AIService(session: URLSession(configuration: cfg))
    }

    /// Waits (up to 5 s) until Jabe is replying and the request has left.
    private func waitUntilReplying(_ vm: JournalViewModel) async {
        for _ in 0..<500 where !(vm.isLoading && GatedReplyURLProtocol.started > 0) {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func plusDoesNothingWhileJabeIsReplyingAndWorksAfterAnError() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        GatedReplyURLProtocol.prepare(status: 503)
        var saved: [ChatSession] = []
        let vm = JournalViewModel(draftStore: scratch.store, aiService: gatedService(),
                                  saveSession: { saved.append($0) }, recordCheckIn: {})
        vm.currentInput = "I had a rough day at work"
        let sending = Task { await vm.send() }
        await waitUntilReplying(vm)
        #expect(vm.isLoading)

        vm.newChat()
        #expect(saved.isEmpty, "\"+\" must not save while Jabe is replying")
        #expect(vm.messages.count == 1)

        GatedReplyURLProtocol.release()
        await sending.value
        #expect(!vm.isLoading)
        #expect(vm.messages.count == 2, "the error message lands in the same chat")

        vm.newChat()
        #expect(saved.count == 1)
        #expect(saved.first?.messages.count == 2)
    }

    @Test func plusWorksAgainAfterASuccessfulReply() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        GatedReplyURLProtocol.prepare(status: 200, body: okBody)
        var saved: [ChatSession] = []
        var checkIns = 0
        let vm = JournalViewModel(draftStore: scratch.store, aiService: gatedService(),
                                  saveSession: { saved.append($0) }, recordCheckIn: { checkIns += 1 })
        vm.currentInput = "I finally finished the report"
        let sending = Task { await vm.send() }
        await waitUntilReplying(vm)
        GatedReplyURLProtocol.release()
        await sending.value

        #expect(!vm.isLoading)
        #expect(vm.messages.last?.content == "I'm glad you told me.")
        #expect(checkIns == 1)
        vm.newChat()
        #expect(saved.count == 1)
    }

    // Settings → Clear Chat History while Jabe is replying: the late reply belongs to a chat that no
    // longer exists. It must not appear alone in the emptied chat, nor be kept as the open chat.
    @Test func aReplyToAClearedChatIsDropped() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        GatedReplyURLProtocol.prepare(status: 200, body: okBody)
        let vm = JournalViewModel(draftStore: scratch.store, aiService: gatedService(),
                                  saveSession: { _ in }, recordCheckIn: {})
        vm.currentInput = "Something I'd rather delete"
        let sending = Task { await vm.send() }
        await waitUntilReplying(vm)

        vm.clearOpenChat()
        GatedReplyURLProtocol.release()
        await sending.value

        #expect(vm.messages.isEmpty)
        #expect(!vm.isLoading)
        #expect(scratch.defaults.object(forKey: ChatDraftStore.key) == nil)

        // The next conversation works normally (crisis path: no network needed).
        vm.currentInput = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."
        await vm.send()
        #expect(vm.messages.count == 2)
    }

    // History is dated by the chat's newest message, not by when "+" was tapped, so a chat restored
    // days later files under the day it happened.
    @Test func plusDatesTheChatByItsNewestMessage() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let threeDaysAgo = Date().addingTimeInterval(-3 * 86_400)
        let messages = [
            ChatMessage(content: "Monday night", isUser: true, mood: .sad, timestamp: threeDaysAgo),
            ChatMessage(content: "I'm here.", isUser: false, mood: nil, timestamp: threeDaysAgo.addingTimeInterval(30)),
        ]
        scratch.store.save(ChatDraft(messages: messages, headerMood: .sad))
        var saved: [ChatSession] = []
        let vm = JournalViewModel(draftStore: scratch.store, saveSession: { saved.append($0) })
        vm.newChat()
        #expect(saved.first?.date == threeDaysAgo.addingTimeInterval(30))
    }

    // Tag correction (1.0.6): the user corrects their message's tag while Jabe is still replying. The
    // correction must not be overwritten when the reply lands, and the reply must not be lost.
    @Test func correctingATagWhileJabeIsReplyingKeepsTheCorrectionAndTheReply() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        GatedReplyURLProtocol.prepare(status: 200, body: okBody)
        let vm = JournalViewModel(draftStore: scratch.store, aiService: gatedService(),
                                  saveSession: { _ in }, recordCheckIn: {})
        vm.currentInput = "I'm so angry at work"
        let sending = Task { await vm.send() }
        await waitUntilReplying(vm)
        #expect(vm.isLoading)
        let sent = vm.messages.first
        #expect(sent?.mood == .angry)

        vm.correctMood(of: sent?.id ?? UUID(), to: .sad)
        #expect(vm.messages.first?.mood == .sad)
        #expect(vm.currentMood == .sad)

        GatedReplyURLProtocol.release()
        await sending.value

        #expect(vm.messages.count == 2)
        #expect(vm.messages.first?.id == sent?.id)
        #expect(vm.messages.first?.mood == .sad, "the reply must not undo the correction")
        #expect(vm.messages.last?.content == "I'm glad you told me.")
        #expect(vm.currentMood == .sad)
        // And both are in the saved open chat.
        let saved = scratch.store.load()
        #expect(saved?.messages.first?.mood == .sad)
        #expect(saved?.messages.count == 2)
        #expect(saved?.headerMood == .sad)
    }
}

// MARK: - Each message gets its own mood tag (1.0.6)

// Reported 2026-12-27: "I'm so angry at work", then "I made pancakes", tagged BOTH Angry. send() kept the
// last feeling found in the chat and tagged every later message with it, so a message with no feeling
// words wore the previous message's mood. The detector was right ("I made pancakes" reads Neutral); the
// tag was wrong. Each message is now tagged with what the detector found in that message. The header
// still shows the last feeling in the chat (unchanged), and the crisis path is unchanged.

/// Answers every request at once with HTTP 200 and the same short reply, so send() runs to the end
/// without the network. No shared state, so suites using it can run side by side.
final class InstantReplyURLProtocol: URLProtocol, @unchecked Sendable {
    static let body = #"{"choices":[{"message":{"content":"I'm here with you."}}]}"#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(fileURLWithPath: "/")
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
struct MoodTagPerMessageTests {

    private let crisisText = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."

    private func viewModel(_ scratch: ScratchDefaults, saveSession: @escaping (ChatSession) -> Void = { _ in }) -> JournalViewModel {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [InstantReplyURLProtocol.self]
        return JournalViewModel(draftStore: scratch.store, aiService: AIService(session: URLSession(configuration: cfg)),
                                saveSession: saveSession, recordCheckIn: {})
    }

    private func say(_ text: String, to vm: JournalViewModel) async {
        vm.currentInput = text
        await vm.send()
    }

    private func userTags(_ vm: JournalViewModel) -> [MoodType?] {
        vm.messages.filter(\.isUser).map(\.mood)
    }

    // Joel's example, exactly as reported.
    @Test func aMessageWithNoFeelingWordsIsTaggedNeutralAfterAnAngryOne() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = viewModel(scratch)
        await say("I'm so angry at work", to: vm)
        await say("I made pancakes", to: vm)
        #expect(userTags(vm) == [.angry, .neutral])
    }

    // Every message, in any order, carries what the detector found in that message and nothing else.
    @Test func everyMessageIsTaggedWithWhatTheDetectorFoundInIt() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = viewModel(scratch)
        let texts = ["hi", "I'm happy today", "ok", "I feel anxious about tomorrow", "I made pancakes",
                     "I'm so angry at him", "thanks", "I cried all night", "see you"]
        for text in texts { await say(text, to: vm) }
        #expect(userTags(vm) == texts.map { EmotionDetector().detectEmotion(from: $0) })
        #expect(userTags(vm) == [.neutral, .happy, .neutral, .anxious, .neutral, .angry, .neutral, .sad, .neutral])
        // The replies still carry no mood.
        #expect(vm.messages.filter { !$0.isUser }.allSatisfy { $0.mood == nil })
    }

    // Decided default (2026-12-27): only the tag changes. The header keeps showing the last feeling in
    // the chat, so a "thanks" or "ok" does not flip it back to Neutral.
    @Test func theHeaderKeepsTheLastFeelingAfterANeutralMessage() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = viewModel(scratch)
        await say("I'm so angry at work", to: vm)
        await say("I made pancakes", to: vm)
        #expect(vm.currentMood == .angry)
        await say("I'm happy today", to: vm)
        #expect(vm.currentMood == .happy)
        await say("ok", to: vm)
        #expect(vm.currentMood == .happy)
    }

    // The crisis path is unchanged (Neutral tag, header left alone), and the next ordinary message is
    // tagged on its own, not with the feeling from before the crisis message.
    @Test func aCrisisMessageAndTheMessageAfterItAreBothTaggedOnTheirOwn() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = viewModel(scratch)
        await say("I'm so angry at work", to: vm)
        await say(crisisText, to: vm)
        await say("I made pancakes", to: vm)
        #expect(userTags(vm) == [.angry, .neutral, .neutral])
        #expect(vm.currentMood == .angry)
        #expect(vm.messages.count == 6)
    }

    // The open chat is saved and comes back after a relaunch with each message's own tag and the header
    // as it was on screen.
    @Test func aRelaunchKeepsEachTagAndTheHeaderMood() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let before = viewModel(scratch)
        await say("I'm so angry at work", to: before)
        await say("I made pancakes", to: before)

        let saved = scratch.store.load()
        #expect(saved?.messages.filter(\.isUser).map(\.mood) == [.angry, .neutral])
        #expect(saved?.headerMood == .angry)

        let after = viewModel(scratch)
        #expect(userTags(after) == [.angry, .neutral])
        #expect(after.currentMood == .angry)
    }

    // Joel's example still files in History as an Angry chat: one Angry, one Neutral, and a tie goes to the
    // mood that came first. (Longer chats are a different story: see the 2026-12-27 log, decision 1.)
    @Test func joelsExampleStillFilesAsAnAngryChat() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        var saved: [ChatSession] = []
        let vm = viewModel(scratch, saveSession: { saved.append($0) })
        await say("I'm so angry at work", to: vm)
        await say("I made pancakes", to: vm)
        vm.newChat()
        #expect(saved.count == 1)
        #expect(saved.first?.messages.filter(\.isUser).map(\.mood) == [.angry, .neutral])
        #expect(saved.first?.dominantMood == .angry)
    }

    // Chats already saved by 1.0.5 or earlier keep the tags they were saved with, carried-over ones
    // included, and their stored overall mood. Nothing is re-tagged or re-worked out on load.
    @Test func aChatSavedBeforeTheFixKeepsItsTagsAndOverallMood() throws {
        let json = #"""
        [{"id":"6F1D2B6E-2C4B-4F0A-9E57-1B2C3D4E5F60","date":788000100,"dominantMood":"Angry","messages":[
          {"id":"0A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I'm so angry at work","isUser":true,"mood":"Angry","timestamp":788000000},
          {"id":"1A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"That sounds hard.","isUser":false,"timestamp":788000010},
          {"id":"2A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I made pancakes","isUser":true,"mood":"Angry","timestamp":788000050},
          {"id":"3A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"Pancakes help.","isUser":false,"timestamp":788000100}]}]
        """#
        let sessions = try JSONDecoder().decode([ChatSession].self, from: Data(json.utf8))
        #expect(sessions.first?.messages.map(\.mood) == [.angry, nil, .angry, nil])
        #expect(sessions.first?.dominantMood == .angry)
    }
}

// MARK: - A chat's overall mood (1.0.6, Joel's decision 2026-12-27: option A)

// Once each message carries its own tag, most messages in a real chat are Neutral (questions, follow-ups,
// "thanks"). Counting Neutral as a vote turned chats with a clear feeling into "Neutral Conversation" in
// History, the mood chart and the Weekly Insight. Neutral now counts only when no message has a feeling.
// The chats below are the ones worked through in docs/agent-logs/2026-12-27-mood-tag-carry-over.md,
// tagged by the real detector exactly as send() tags them.
@MainActor
struct ChatOverallMoodTests {

    /// A saved chat as send() builds it: each user message tagged by the detector, each reply untagged.
    private func chat(_ texts: [String]) -> ChatSession {
        let messages = texts.flatMap { text in [
            ChatMessage(content: text, isUser: true, mood: EmotionDetector().detectEmotion(from: text), timestamp: Date()),
            ChatMessage(content: "I'm here with you.", isUser: false, mood: nil, timestamp: Date()),
        ] }
        return ChatSession(messages: messages)
    }

    private func tagged(_ moods: [MoodType?]) -> ChatSession {
        ChatSession(messages: moods.map { ChatMessage(content: "x", isUser: $0 != nil, mood: $0, timestamp: Date()) })
    }

    @Test(arguments: [
        (["I'm so angry at work", "I made pancakes"], MoodType.angry),
        (["I'm so stressed about my exam", "It's tomorrow morning", "I haven't studied the last two chapters", "What should I do?"], .anxious),
        (["hey", "I miss my dad", "He passed away last spring"], .sad),
        (["I'm happy, I got the job", "But I'm nervous about the first day", "It starts on Monday"], .happy),
        (["I feel really anxious about my job interview tomorrow", "It's at 9"], .anxious),
        (["I had a fight with my partner", "I'm so frustrated", "He never listens", "Anyway, how do I talk to him calmly?"], .angry),
        (["Just checking in, feeling okay today", "thanks"], .neutral),
    ])
    func aChatWithAFeelingFilesUnderThatFeeling(_ texts: [String], _ expected: MoodType) {
        #expect(chat(texts).dominantMood == expected)
    }

    // Small talk first no longer outvotes the feeling that follows it.
    @Test func greetingsBeforeAFeelingDoNotMakeTheChatNeutral() {
        #expect(chat(["hi", "how are you", "I'm sad today"]).dominantMood == .sad)
    }

    @Test func aChatWithNoFeelingAtAllIsNeutral() {
        #expect(tagged([.neutral, nil, .neutral, nil, .neutral]).dominantMood == .neutral)
    }

    @Test func anEmptyOrUntaggedChatIsNeutral() {
        #expect(ChatSession(messages: []).dominantMood == .neutral)
        #expect(tagged([nil, nil]).dominantMood == .neutral)
    }

    // Two feelings once each: the one that came first wins, however many Neutral messages surround them.
    @Test func aTieBetweenTwoFeelingsGoesToTheFirst() {
        #expect(tagged([.neutral, .sad, .neutral, .angry, .neutral]).dominantMood == .sad)
        #expect(tagged([.angry, .neutral, .neutral, .sad]).dominantMood == .angry)
    }

    // The most common feeling still wins over an earlier one.
    @Test func theMostCommonFeelingStillWins() {
        #expect(tagged([.happy, .neutral, .anxious, .neutral, .anxious, .neutral, .neutral]).dominantMood == .anxious)
    }

    // A crisis message is tagged Neutral and its reply untagged (Joel's rule, 2026-10-11), so it never counts
    // as a mood; a feeling elsewhere in the chat decides. Driven through the real send(), crisis path included.
    @Test func aCrisisMessageNextToAFeelingLeavesTheFeelingInCharge() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [InstantReplyURLProtocol.self]
        var saved: [ChatSession] = []
        let vm = JournalViewModel(draftStore: scratch.store, aiService: AIService(session: URLSession(configuration: cfg)),
                                  saveSession: { saved.append($0) }, recordCheckIn: {})
        for text in ["Good day. I am sad today, due to full of problems, I am thinking to kill myself.",
                     "I've been crying all night"] {
            vm.currentInput = text
            await vm.send()
        }
        vm.newChat()
        #expect(saved.first?.messages.filter(\.isUser).map(\.mood) == [.neutral, .sad])
        #expect(saved.first?.dominantMood == .sad)
    }

    // Chats saved before this change keep the overall mood they were saved with: it is stored, and loading
    // does not work it out again. This one was stored as Neutral; the new rule would say Sad.
    @Test func aSavedChatKeepsItsStoredOverallMood() throws {
        let json = #"""
        {"id":"7F1D2B6E-2C4B-4F0A-9E57-1B2C3D4E5F60","date":788000100,"dominantMood":"Neutral","messages":[
          {"id":"4A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"hey","isUser":true,"mood":"Neutral","timestamp":788000000},
          {"id":"5A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I miss my dad","isUser":true,"mood":"Sad","timestamp":788000050},
          {"id":"6A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"He passed away last spring","isUser":true,"mood":"Neutral","timestamp":788000100}]}
        """#
        let session = try JSONDecoder().decode(ChatSession.self, from: Data(json.utf8))
        #expect(session.dominantMood == .neutral)
        #expect(ChatSession(messages: session.messages).dominantMood == .sad)
        // And it is written back with the same stored value.
        let again = try JSONDecoder().decode(ChatSession.self, from: JSONEncoder().encode(session))
        #expect(again.dominantMood == .neutral)
    }
}

// MARK: - Tap a mood tag to correct it (1.0.6, Joel's decisions 2026-12-27: Option 1, decisions 1-7)

// The detector is keyword-based, so a tag is sometimes wrong. The user can now tap the tag on their own
// message in the open chat and pick the right mood. Only the open chat (saved History is not edited),
// only the user's messages, never a crisis message, five moods, nothing learned, nothing sent anywhere.
// A crisis message is recognised by re-reading its text with the existing SafetyChecker (read-only), so
// it stays uncorrectable after the app closes and reopens, whatever build saved the open chat.
@MainActor
struct MoodTagCorrectionTests {

    private let crisisText = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    /// An open chat as send() leaves it: user messages tagged, replies untagged. Restored from the
    /// scratch store, the way the app opens it at launch.
    private func openChat(_ scratch: ScratchDefaults, _ user: [(String, MoodType)], header: MoodType) -> JournalViewModel {
        let messages = user.enumerated().flatMap { index, pair in [
            ChatMessage(content: pair.0, isUser: true, mood: pair.1, timestamp: base.addingTimeInterval(Double(index) * 60)),
            ChatMessage(content: "I'm here with you.", isUser: false, mood: nil, timestamp: base.addingTimeInterval(Double(index) * 60 + 5)),
        ] }
        scratch.store.save(ChatDraft(messages: messages, headerMood: header))
        return JournalViewModel(draftStore: scratch.store, saveSession: { _ in }, recordCheckIn: {})
    }

    private func userMessages(_ vm: JournalViewModel) -> [ChatMessage] { vm.messages.filter(\.isUser) }

    // 1. Only the tag changes: the message keeps its id, text and time, and the others are untouched.
    @Test func correctingAMessageChangesOnlyItsTag() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        let before = vm.messages
        let target = before[0]

        #expect(vm.canCorrectMood(of: target))
        vm.correctMood(of: target.id, to: .sad)

        #expect(vm.messages.count == before.count)
        #expect(vm.messages[0].id == target.id)
        #expect(vm.messages[0].content == target.content)
        #expect(vm.messages[0].timestamp == target.timestamp)
        #expect(vm.messages[0].isUser)
        #expect(vm.messages[0].mood == .sad)
        for (now, was) in zip(vm.messages.dropFirst(), before.dropFirst()) {
            #expect(now.id == was.id && now.mood == was.mood && now.content == was.content)
        }
    }

    // 2. Your latest message: the header follows the correction (and so does the journal shortcut).
    @Test func correctingYourLatestMessageChangesTheHeader() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        vm.correctMood(of: userMessages(vm)[1].id, to: .happy)
        #expect(userMessages(vm)[1].mood == .happy)
        #expect(vm.currentMood == .happy)
    }

    // 2. The header shows the last feeling in the chat, so correcting the latest message to Neutral goes
    // back to the feeling before it, not to Neutral.
    @Test func correctingTheLatestMessageToNeutralShowsTheFeelingBeforeIt() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm sad", .sad), ("I'm so angry", .angry)], header: .angry)
        vm.correctMood(of: userMessages(vm)[1].id, to: .neutral)
        #expect(vm.currentMood == .sad)
        #expect(scratch.store.load()?.headerMood == .sad)
    }

    // 2. An older message that holds the last feeling moves the header too; otherwise the header would
    // keep a mood that no message has.
    @Test func correctingTheLastFeelingMovesTheHeaderEvenWhenNewerMessagesAreNeutral() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        vm.correctMood(of: userMessages(vm)[0].id, to: .sad)
        #expect(vm.currentMood == .sad)
    }

    // 2. No feeling left in the chat: Neutral.
    @Test func correctingTheOnlyFeelingToNeutralMakesTheHeaderNeutral() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        vm.correctMood(of: userMessages(vm)[0].id, to: .neutral)
        #expect(vm.currentMood == .neutral)
    }

    // A crisis message never sets the header, even if its saved tag is not Neutral.
    @Test func aCrisisMessageNeverSetsTheHeaderAfterACorrection() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), (crisisText, .sad)], header: .angry)
        vm.correctMood(of: userMessages(vm)[0].id, to: .anxious)
        #expect(vm.currentMood == .anxious)
    }

    // 2. An older message with a newer feeling after it: the header stays on the newer feeling.
    @Test func correctingAnOlderMessageKeepsTheNewerFeelingInTheHeader() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I feel so anxious", .anxious)], header: .anxious)
        vm.correctMood(of: userMessages(vm)[0].id, to: .sad)
        #expect(userMessages(vm)[0].mood == .sad)
        #expect(vm.currentMood == .anxious)
    }

    // Picking the mood a message already has does nothing, not even to the header.
    @Test func pickingTheSameMoodChangesNothing() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        vm.correctMood(of: userMessages(vm)[1].id, to: .neutral)
        #expect(userMessages(vm).map(\.mood) == [.angry, .neutral])
        #expect(vm.currentMood == .angry)
    }

    // 3. Jabe's replies carry no tag and cannot be given one.
    @Test func aReplyCannotBeTagged() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry)], header: .angry)
        let reply = vm.messages[1]
        #expect(!reply.isUser)
        #expect(!vm.canCorrectMood(of: reply))
        vm.correctMood(of: reply.id, to: .happy)
        #expect(vm.messages[1].mood == nil)
        #expect(vm.currentMood == .angry)
    }

    // An id that is not in the chat (for example a message cleared a moment ago) changes nothing.
    @Test func anUnknownMessageChangesNothing() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = openChat(scratch, [("I'm so angry at work", .angry)], header: .angry)
        vm.correctMood(of: UUID(), to: .happy)
        #expect(userMessages(vm).map(\.mood) == [.angry])
        #expect(vm.currentMood == .angry)
    }

    // 4. A crisis message is not a mood data point (Joel, 2026-10-11): no choices are offered, it stays
    // Neutral, and the header stays as it was. Driven through the real send(), crisis path included.
    @Test func aCrisisMessageCannotBeCorrected() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let vm = JournalViewModel(draftStore: scratch.store, saveSession: { _ in }, recordCheckIn: {})
        vm.currentMood = .anxious
        vm.currentInput = crisisText
        await vm.send()
        let crisis = vm.messages[0]
        #expect(crisis.isUser && crisis.mood == .neutral)

        #expect(!vm.canCorrectMood(of: crisis))
        vm.correctMood(of: crisis.id, to: .sad)
        #expect(vm.messages[0].mood == .neutral)
        #expect(vm.messages[1].mood == nil)
        #expect(vm.currentMood == .anxious)
    }

    // 5. "+" after a correction files the chat under the corrected mood: History, the chart and the
    // Weekly Insight all read that saved overall mood.
    @Test func savingAfterACorrectionGivesTheCorrectedOverallMood() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        var saved: [ChatSession] = []
        scratch.store.save(ChatDraft(messages: [
            ChatMessage(content: "I'm so angry at work", isUser: true, mood: .angry, timestamp: base),
            ChatMessage(content: "He shouted at me again, I'm furious", isUser: true, mood: .angry, timestamp: base.addingTimeInterval(60)),
            ChatMessage(content: "I made pancakes", isUser: true, mood: .neutral, timestamp: base.addingTimeInterval(120)),
        ], headerMood: .angry))
        let vm = JournalViewModel(draftStore: scratch.store, saveSession: { saved.append($0) }, recordCheckIn: {})
        #expect(ChatSession(messages: vm.messages).dominantMood == .angry)

        vm.correctMood(of: vm.messages[0].id, to: .happy)
        vm.correctMood(of: vm.messages[1].id, to: .happy)
        vm.newChat()

        #expect(saved.first?.messages.map(\.mood) == [.happy, .happy, .neutral])
        #expect(saved.first?.dominantMood == .happy)
    }

    // 6. The saved format is unchanged (ChatMessage.mood is now `var`; `let` and `var` save the same way).
    // A chat saved in the 1.0.5 format still loads, and the new build writes exactly the same field names.
    // This is what makes a downgrade safe.
    @Test func theSavedFormatIsUnchanged() throws {
        let json = #"""
        {"id":"7F1D2B6E-2C4B-4F0A-9E57-1B2C3D4E5F60","date":788000100,"dominantMood":"Angry","messages":[
          {"id":"4A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I'm so angry at work","isUser":true,"mood":"Angry","timestamp":788000000},
          {"id":"5A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I'm here with you.","isUser":false,"timestamp":788000050}]}
        """#
        let session = try JSONDecoder().decode(ChatSession.self, from: Data(json.utf8))
        #expect(session.messages.map(\.mood) == [.angry, nil])
        #expect(session.dominantMood == .angry)

        var message = ChatMessage(content: "I made pancakes", isUser: true, mood: .angry, timestamp: base)
        message.mood = .neutral
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any]
        #expect(Set(object?.keys.map { $0 } ?? []) == ["id", "content", "isUser", "mood", "timestamp"])
        #expect(object?["mood"] as? String == "Neutral")

        let sessionObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any]
        #expect(Set(sessionObject?.keys.map { $0 } ?? []) == ["id", "date", "messages", "dominantMood"])
        let again = try JSONDecoder().decode(ChatSession.self, from: JSONEncoder().encode(session))
        #expect(again.messages.map(\.id) == session.messages.map(\.id))
        #expect(again.messages.map(\.mood) == [.angry, nil])
    }

    // The choices are the five moods, in the journal's order. No "Remove tag" (decision 5).
    @Test func theChoicesAreTheFiveMoodsInTheJournalsOrder() {
        #expect(MoodType.choices == [.happy, .neutral, .sad, .anxious, .angry])
    }

    // A correction is saved with the open chat, so it is still there after the app closes and reopens,
    // header included.
    @Test func aCorrectionSurvivesTheAppClosingAndReopening() {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let before = openChat(scratch, [("I'm so angry at work", .angry), ("I made pancakes", .neutral)], header: .angry)
        before.correctMood(of: userMessages(before)[0].id, to: .sad)
        before.correctMood(of: userMessages(before)[1].id, to: .happy)

        let after = JournalViewModel(draftStore: scratch.store, saveSession: { _ in }, recordCheckIn: {})
        #expect(after.messages.map(\.id) == before.messages.map(\.id))
        #expect(userMessages(after).map(\.mood) == [.sad, .happy])
        #expect(after.currentMood == .happy)
    }

    // After the app closes and reopens, a crisis message is still recognised and still cannot be
    // corrected; the user's other messages still can.
    @Test func aCrisisMessageStaysUncorrectableAfterReopening() async {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [InstantReplyURLProtocol.self]
        let before = JournalViewModel(draftStore: scratch.store, aiService: AIService(session: URLSession(configuration: cfg)),
                                      saveSession: { _ in }, recordCheckIn: {})
        for text in [crisisText, "I've been crying all night"] {
            before.currentInput = text
            await before.send()
        }
        #expect(userMessages(before).map(\.mood) == [.neutral, .sad])

        let after = JournalViewModel(draftStore: scratch.store, saveSession: { _ in }, recordCheckIn: {})
        let crisis = userMessages(after)[0], other = userMessages(after)[1]
        #expect(!after.canCorrectMood(of: crisis))
        after.correctMood(of: crisis.id, to: .sad)
        #expect(userMessages(after)[0].mood == .neutral)
        #expect(after.canCorrectMood(of: other))
    }

    // An open chat saved by an earlier 1.0.6 build (the format written since 74ce44d, before tag
    // correction) still loads unchanged, its crisis message is still not correctable, and its other
    // messages are.
    @Test func anOpenChatSavedBeforeThisChangeStillLoads() throws {
        let scratch = ScratchDefaults(); defer { scratch.remove() }
        let json = #"""
        {"headerMood":"Angry","messages":[
          {"id":"1A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I'm so angry at work","isUser":true,"mood":"Angry","timestamp":788000000},
          {"id":"2A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I'm here with you.","isUser":false,"timestamp":788000005},
          {"id":"3A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"I don’t want to live anymore","isUser":true,"mood":"Neutral","timestamp":788000060},
          {"id":"4A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9","content":"(crisis response)","isUser":false,"timestamp":788000061}]}
        """#
        scratch.defaults.set(Data(json.utf8), forKey: ChatDraftStore.key)

        let vm = JournalViewModel(draftStore: scratch.store, saveSession: { _ in }, recordCheckIn: {})
        #expect(vm.messages.count == 4)
        #expect(vm.messages.map(\.mood) == [.angry, nil, .neutral, nil])
        #expect(vm.currentMood == .angry)

        let crisis = vm.messages[2]
        #expect(!vm.canCorrectMood(of: crisis))
        vm.correctMood(of: crisis.id, to: .sad)
        #expect(vm.messages[2].mood == .neutral)

        // The first message holds the only feeling in the chat, so the header follows its correction; the
        // newer crisis message does not count.
        #expect(vm.canCorrectMood(of: vm.messages[0]))
        vm.correctMood(of: vm.messages[0].id, to: .anxious)
        #expect(vm.messages[0].mood == .anxious)
        #expect(vm.currentMood == .anxious)
        #expect(scratch.store.load()?.messages[0].mood == .anxious)
    }
}

// Every reader of saved chats assumes newest first: History within a day, the chart's latest 20 and
// the Weekly Insight's latest 7. A chat dated in the past must go in its date's place, not on top.
struct SessionOrderTests {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func session(daysAgo: Double) -> ChatSession {
        ChatSession(messages: [ChatMessage(content: "x", isUser: true, mood: .neutral, timestamp: base)],
                    date: base.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func aChatGoesInItsDatePlaceAndOthersKeepTheirOrderAndDates() {
        let existing = [session(daysAgo: 1), session(daysAgo: 3), session(daysAgo: 5)]
        let older = session(daysAgo: 4)
        let result = StorageManager.inserting(older, into: existing)
        #expect(result.map(\.id) == [existing[0].id, existing[1].id, older.id, existing[2].id])
        #expect(Array(result.map(\.date).filter { $0 != older.date }) == existing.map(\.date))
    }

    @Test func theNewestChatStillGoesOnTopAndTheOldestAtTheEnd() {
        let existing = [session(daysAgo: 1), session(daysAgo: 3)]
        let newest = session(daysAgo: 0)
        let oldest = session(daysAgo: 9)
        #expect(StorageManager.inserting(newest, into: existing).first?.id == newest.id)
        #expect(StorageManager.inserting(oldest, into: existing).last?.id == oldest.id)
        #expect(StorageManager.inserting(newest, into: []).map(\.id) == [newest.id])
    }
}

// MARK: - Microphone breath spike (DEBUG only, prototype)
// The spike screen (`-breathSpike mic`) turns microphone sound into one loudness number per 50 ms (RMS),
// smooths it (EMA, 0.1 s), and logs it against a 3 s in / 3 s out pacer. These pin the maths on made-up
// sound, so no microphone is needed.
#if DEBUG
struct MicBreathEnvelopeTests {
    static let rate = 48_000.0

    static func silence(seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * rate))
    }

    static func tone(seconds: Double, amplitude: Float, hz: Double = 1_000) -> [Float] {
        (0..<Int(seconds * rate)).map { i in
            amplitude * Float(sin(2 * .pi * hz * Double(i) / rate))
        }
    }

    /// A breath-like burst: a few mixed tones under a smooth swell that rises and falls over `seconds`.
    static func breath(seconds: Double, amplitude: Float) -> [Float] {
        (0..<Int(seconds * rate)).map { i in
            let t = Double(i) / rate
            let swell = sin(.pi * t / seconds)
            let mix = (sin(2 * .pi * 310 * t) + sin(2 * .pi * 730 * t) + sin(2 * .pi * 1_130 * t)) / 3
            return amplitude * Float(swell * mix)
        }
    }

    @Test func rmsOfASineIsItsAmplitudeOverRootTwoAndIgnoresAnOffset() {
        let sine = Self.tone(seconds: 0.05, amplitude: 0.5)
        #expect(abs(MicBreathEnvelope.rms(sine) - 0.5 / Float(2).squareRoot()) < 0.002)
        #expect(MicBreathEnvelope.rms([]) == 0)
        // A steady offset (DC) is not sound, so it must not read as loudness.
        #expect(MicBreathEnvelope.rms([Float](repeating: 0.3, count: 2_400)) < 1e-4)
        #expect(MicBreathEnvelope.rms([.nan, 0.1]) == 0)
    }

    @Test func silenceStaysNearZero() {
        let points = MicBreathEnvelopeFollower.envelope(of: Self.silence(seconds: 10), sampleRate: Self.rate)
        #expect(points.count == 200)                                   // one value per 50 ms
        #expect(points.allSatisfy { $0.envelope == 0 })
        // A faint hum, far below a breath, stays near zero too.
        let hum = MicBreathEnvelopeFollower.envelope(of: Self.tone(seconds: 10, amplitude: 1e-4, hz: 50),
                                                     sampleRate: Self.rate)
        #expect(!hum.isEmpty)
        #expect((hum.map(\.envelope).max() ?? 1) < 1e-3)
    }

    @Test func aFourSecondBreathBurstRaisesTheEnvelopeAndItFallsBackAfter() {
        let samples = Self.silence(seconds: 2) + Self.breath(seconds: 4, amplitude: 0.2) + Self.silence(seconds: 3)
        let points = MicBreathEnvelopeFollower.envelope(of: samples, sampleRate: Self.rate)
        let before = points.filter { $0.t <= 2 }.map(\.envelope)
        let during = points.filter { $0.t > 2 && $0.t <= 6 }.map(\.envelope)
        let after = points.filter { $0.t >= 8.5 }.map(\.envelope)
        let peak = during.max() ?? 0
        #expect(!before.isEmpty && !after.isEmpty)
        #expect(before.allSatisfy { $0 == 0 })
        #expect(peak > 0.05)
        // The loudest moment is in the middle of the burst (the swell's top at 4 s), not at an edge.
        let loudest = points.max { $0.envelope < $1.envelope }?.t ?? 0
        #expect(loudest > 3.5 && loudest < 4.8)
        #expect((after.max() ?? 1) < peak * 0.1)
    }

    @Test func theMovingAverageSmoothsASpikeButStillFollowsASteadySound() {
        // One 50 ms click, lined up with one window, between two quiet stretches.
        let click = Self.tone(seconds: 0.05, amplitude: 1)
        let samples = Self.silence(seconds: 3) + click + Self.silence(seconds: 3)
        let points = MicBreathEnvelopeFollower.envelope(of: samples, sampleRate: Self.rate)
        let rawPeak = points.map(\.rms).max() ?? 0
        let smoothPeak = points.map(\.envelope).max() ?? 1
        #expect(rawPeak > 0.7)                                          // the window itself is loud
        // With a 0.1 s time constant one 50 ms click moves the line about 39% of the way (1 - e^-0.5).
        #expect(smoothPeak < rawPeak * 0.5)                             // the smoothed line still only part-moves
        #expect(smoothPeak > rawPeak * 0.3)
        #expect((points.filter { $0.t > 5 }.map(\.envelope).max() ?? 1) < 0.01)

        // A steady 3 s sound is followed all the way up, so the smoothing is not just turning it down.
        let steady = MicBreathEnvelopeFollower.envelope(of: Self.tone(seconds: 3, amplitude: 1), sampleRate: Self.rate)
        let end = steady.last?.envelope ?? 0
        #expect(abs(end - 1 / Float(2).squareRoot()) < 0.01)
    }

    @Test func unevenMicrophoneBuffersGiveTheSameEnvelopeAsOneBlock() {
        let samples = Self.silence(seconds: 1) + Self.breath(seconds: 4, amplitude: 0.2)
        let whole = MicBreathEnvelopeFollower.envelope(of: samples, sampleRate: Self.rate)
        var follower = MicBreathEnvelopeFollower(sampleRate: Self.rate)
        var pieces: [MicBreathEnvelopeFollower.Point] = []
        var start = 0
        let sizes = [1_000, 4_800, 512, 4_096]
        var k = 0
        while start < samples.count {
            let end = min(samples.count, start + sizes[k % sizes.count])
            pieces += follower.add(Array(samples[start..<end]), startingAt: Int64(start))
            #expect(follower.lastGapSeconds == nil)
            start = end
            k += 1
        }
        #expect(whole.count == 100)
        #expect(pieces == whole)
    }

    @Test func aMissingStretchOfSoundIsReportedAsAGap() {
        var follower = MicBreathEnvelopeFollower(sampleRate: Self.rate)
        let first = follower.add(Self.tone(seconds: 0.1, amplitude: 0.1), startingAt: 1_000_000)
        #expect(first.first?.t == 0.05)                                 // times count from the first sample
        #expect(follower.lastGapSeconds == nil)
        let second = follower.add(Self.tone(seconds: 0.1, amplitude: 0.1), startingAt: 1_000_000 + 48_000)
        #expect(abs((follower.lastGapSeconds ?? 0) - 0.9) < 1e-9)
        #expect(abs((second.first?.t ?? 0) - 1.05) < 1e-9)
    }

    @Test func theSmoothingTimeConstantIsATenthOfASecond() {
        #expect(MicBreathEnvelope.smoothingSeconds == 0.1)
        #expect(abs(MicBreathEnvelope.alpha() - Float(1 - exp(-0.5))) < 1e-6)
    }

    @Test func thePacerIsFiveSecondsStillThenThreeCyclesOfThreeInThreeOut() {
        // 5 s still + 3 cycles × (3 s in + 3 s out) = 23 s.
        #expect(MicBreathPacer.stillSeconds == 5)
        #expect(MicBreathPacer.inSeconds == 3)
        #expect(MicBreathPacer.outSeconds == 3)
        #expect(MicBreathPacer.cycles == 3)
        #expect(MicBreathPacer.cycleSeconds == 6)
        #expect(MicBreathPacer.totalSeconds == 23)
        #expect(MicBreathPacer.phase(at: -1) == .still)
        #expect(MicBreathPacer.phase(at: 0) == .still)
        #expect(MicBreathPacer.phase(at: 4.99) == .still)
        #expect(MicBreathPacer.phase(at: 5) == .breatheIn(1))
        #expect(MicBreathPacer.phase(at: 7.99) == .breatheIn(1))
        #expect(MicBreathPacer.phase(at: 8) == .breatheOut(1))
        #expect(MicBreathPacer.phase(at: 10.99) == .breatheOut(1))
        #expect(MicBreathPacer.phase(at: 11) == .breatheIn(2))
        #expect(MicBreathPacer.phase(at: 14) == .breatheOut(2))
        #expect(MicBreathPacer.phase(at: 17) == .breatheIn(3))
        #expect(MicBreathPacer.phase(at: 20) == .breatheOut(3))
        #expect(MicBreathPacer.phase(at: 22.99) == .breatheOut(3))
        #expect(MicBreathPacer.phase(at: 23) == .done)            // no fourth cycle
        #expect(MicBreathPacer.phase(at: 26) == .done)
        #expect(MicBreathPacer.phase(at: 500) == .done)
        #expect(MicBreathPacer.Phase.breatheIn(3).label == "in")
        #expect(MicBreathPacer.Phase.breatheOut(3).cycle == 3)
        #expect(MicBreathPacer.Phase.still.cycle == nil)

        // The pacer bar fills over each 3 s in-breath and empties over each 3 s out-breath.
        #expect(MicBreathPacer.level(at: 2) == 0)
        #expect(abs(MicBreathPacer.level(at: 6.5) - 0.5) < 1e-9)
        #expect(abs(MicBreathPacer.level(at: 8) - 1) < 1e-9)
        #expect(abs(MicBreathPacer.level(at: 9.5) - 0.5) < 1e-9)
        #expect(abs(MicBreathPacer.level(at: 21.5) - 0.5) < 1e-9)     // last out-breath, halfway
        #expect(MicBreathPacer.level(at: 24) == 0)                    // past the end: no fourth in-breath
        #expect(MicBreathPacer.level(at: 60) == 0)

        // Pace marks: still at 0, then in/out every 3 s for three cycles, then the end mark at 23 s.
        let events = MicBreathPacer.events
        #expect(events.count == 8)
        #expect(events.map(\.t) == [0, 5, 8, 11, 14, 17, 20, 23])
        #expect(events.map(\.label) == ["pace still", "pace in", "pace out", "pace in", "pace out",
                                        "pace in", "pace out", "pace end"])
    }

    @Test func theRunStopsByItselfTwoSecondsAfterTheThirdOutBreath() {
        // Listening ends 2 s after the last out-breath: 23 + 2 = 25 s from the first sample.
        #expect(MicBreathSpikeModel.tailSeconds == 2)
        #expect(MicBreathPacer.totalSeconds + MicBreathSpikeModel.tailSeconds == 25)
    }

    @Test func theOnScreenTextSaysThreeCycles() {
        #expect(MicBreathSpike.instructions.contains("3 seconds in, 3 seconds out, 3 times."))
        #expect(!MicBreathSpike.instructions.contains("6 times"))
        #expect(MicBreathSpike.planDetail == "3 s in, 3 s out, 3 times")
        #expect(MicBreathSpike.finishedDetail == "3 of 3 cycles")
        #expect(MicBreathSpike.finishedStatus == "Done: 3 cycles logged. Press Share CSV, then do the second run.")
    }

    @Test func theCSVHoldsOnlyTimesLoudnessAndPhaseUnderItsOwnPrefix() {
        #expect(MicBreathSpike.isRequested(from: "mic"))
        #expect(!MicBreathSpike.isRequested(from: "marker"))
        #expect(!MicBreathSpike.isRequested(from: nil))
        #expect(MicBreathCSV.header == "clock,t,kind,rms,envelope,phase,cycle,note")
        let row = MicBreathCSV.envelopeRow(clock: "10:00:00.000",
                                           point: .init(t: 13.5, rms: 0.0123456, envelope: 0.0012346))
        #expect(row == "10:00:00.000,13.500,env,0.012346,0.001235,in,2,")
        #expect(MicBreathCSV.paceRow(clock: "c", t: 5, label: "pace in") == "c,5.000,pace,,,,,pace in")
        #expect(MicBreathCSV.eventRow(clock: "c", t: 1, note: "gap 0.9, s\nx") == "c,1.000,event,,,,,gap 0.9; s x")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = Date(timeIntervalSince1970: 1_796_000_000.25)
        let name = MicBreathCSV.fileName(date: date, calendar: utc)
        #expect(name.hasPrefix("breath-mic-"))
        #expect(name.hasSuffix("-250.csv"))
    }

    @MainActor @Test func theRecorderWritesTheCSVToTheGivenFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = MicBreathRecorder(directory: folder)
        let url = try #require(recorder.begin(at: Date()))
        recorder.write(MicBreathCSV.paceRow(clock: "c", t: 0, label: "pace still"))
        recorder.end()
        #expect(url.lastPathComponent.hasPrefix("breath-mic-"))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == MicBreathCSV.header + "\nc,0.000,pace,,,,,pace still\n")
        #expect(recorder.text == text)
        #expect(MicBreathRecorder(directory: nil).begin(at: Date()) == nil)
    }
}

/// The peak rows: when each breath phase ends, one "peak" row with the time and value of the loudest
/// 50 ms envelope value inside that phase. Pure logic on made-up values, so no microphone is needed.
struct MicBreathPeakLogTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    static func point(_ t: Double, _ envelope: Float) -> Point { Point(t: t, rms: envelope, envelope: envelope) }

    static func kind(of line: String) -> String {
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        return fields.count > 2 ? String(fields[2]) : ""
    }

    @Test func thePeakIsTheLoudestEnvelopeValueInsideThePhaseWindow() {
        let points = [Self.point(4.95, 0.9), Self.point(5, 0.1), Self.point(6.5, 0.4),
                      Self.point(7.95, 0.3), Self.point(8, 0.8)]
        #expect(MicBreathPeak.peak(of: points, from: 5, to: 8) == MicBreathPeak.Peak(t: 6.5, envelope: 0.4))
        // The start counts and the end does not: the same rule as the env rows' phase column.
        #expect(MicBreathPeak.peak(of: [Self.point(5, 0.2), Self.point(8, 0.9)], from: 5, to: 8)
                == MicBreathPeak.Peak(t: 5, envelope: 0.2))
        // Two equal values: the earlier one wins, so the result never depends on order of ties.
        #expect(MicBreathPeak.peak(of: [Self.point(6, 0.5), Self.point(7, 0.5)], from: 5, to: 8)?.t == 6)
    }

    @Test func theMeanIsTheAverageEnvelopeValueInsideThePhaseWindow() {
        let points = [Self.point(4.95, 0.9), Self.point(5, 0.1), Self.point(6.5, 0.4),
                      Self.point(7.95, 0.7), Self.point(8, 0.8)]
        // 4.95 and 8 are outside: (0.1 + 0.4 + 0.7) / 3.
        #expect(abs((MicBreathPeak.mean(of: points, from: 5, to: 8) ?? 0) - 0.4) < 1e-6)
        // The start counts and the end does not.
        #expect(MicBreathPeak.mean(of: [Self.point(5, 0.2), Self.point(8, 0.9)], from: 5, to: 8) == 0.2)
        // Not-a-number values are skipped, not averaged in.
        let withNaN = [Self.point(6, .nan), Self.point(7, 0.5)]
        #expect(MicBreathPeak.mean(of: withNaN, from: 5, to: 8) == 0.5)
    }

    @Test func aWindowWithNoSamplesHasNoMean() {
        #expect(MicBreathPeak.mean(of: [], from: 5, to: 8) == nil)
        #expect(MicBreathPeak.mean(of: [Self.point(1, 0.5), Self.point(9, 0.5)], from: 5, to: 8) == nil)
        #expect(MicBreathPeak.mean(of: [Self.point(6, 0.5)], from: 8, to: 5) == nil)      // a backwards window
        #expect(MicBreathPeak.mean(of: [Self.point(6, 0.5)], from: 6, to: 6) == nil)      // an empty window
        #expect(MicBreathPeak.mean(of: [Self.point(6, .nan)], from: 5, to: 8) == nil)     // not a number
    }

    @Test func theMeanRowKeepsTheEightColumnsAndUsesThePeakRowsNote() {
        let breatheIn = MicBreathPeak.Window(phase: .breatheIn(2), start: 11, end: 14)
        let row = MicBreathCSV.meanRow(clock: "c", window: breatheIn, mean: 0.0012346)
        #expect(row == "c,,mean,,0.001235,,,expected=in; start=11.000; end=14.000; cycle=2")
        #expect(row.split(separator: ",", omittingEmptySubsequences: false).count == MicBreathCSV.columns.count)
        let breatheOut = MicBreathPeak.Window(phase: .breatheOut(2), start: 14, end: 17)
        #expect(MicBreathCSV.meanRow(clock: "c", window: breatheOut, mean: nil)
                == "c,,mean,,,,,expected=out; start=14.000; end=17.000; cycle=2")
        // Same note as the peak row for the same window.
        let peak = MicBreathCSV.peakRow(clock: "c", window: breatheOut, peak: nil)
        #expect(peak.split(separator: ",", omittingEmptySubsequences: false).last
                == row.replacingOccurrences(of: "in; start=11.000; end=14.000; cycle=2", with: "out; start=14.000; end=17.000; cycle=2")
                    .split(separator: ",", omittingEmptySubsequences: false).last)
    }

    @Test func aWindowWithNoSamplesHasNoPeakAndDoesNotCrash() {
        #expect(MicBreathPeak.peak(of: [], from: 5, to: 8) == nil)
        #expect(MicBreathPeak.peak(of: [Self.point(1, 0.5), Self.point(9, 0.5)], from: 5, to: 8) == nil)
        #expect(MicBreathPeak.peak(of: [Self.point(6, 0.5)], from: 8, to: 5) == nil)      // a backwards window
        #expect(MicBreathPeak.peak(of: [Self.point(6, .nan)], from: 5, to: 8) == nil)     // not a number
    }

    @Test func thePhaseWindowsFollowThePacer() {
        let windows = MicBreathPeak.windows
        #expect(windows.count == MicBreathPacer.cycles * 2)
        #expect(windows.first == MicBreathPeak.Window(phase: .breatheIn(1), start: 5, end: 8))
        #expect(windows.count > 1 && windows[1] == MicBreathPeak.Window(phase: .breatheOut(1), start: 8, end: 11))
        #expect(windows.last?.phase == .breatheOut(MicBreathPacer.cycles))
        #expect(windows.last?.end == MicBreathPacer.totalSeconds)
        for window in windows {
            #expect(MicBreathPacer.phase(at: window.start) == window.phase)
            #expect(MicBreathPacer.phase(at: window.end - 0.001) == window.phase)
        }
    }

    @Test func threeCyclesGiveExactlySixPhaseWindowsThreeInAndThreeOut() {
        #expect(MicBreathPeak.windows == [
            MicBreathPeak.Window(phase: .breatheIn(1), start: 5, end: 8),
            MicBreathPeak.Window(phase: .breatheOut(1), start: 8, end: 11),
            MicBreathPeak.Window(phase: .breatheIn(2), start: 11, end: 14),
            MicBreathPeak.Window(phase: .breatheOut(2), start: 14, end: 17),
            MicBreathPeak.Window(phase: .breatheIn(3), start: 17, end: 20),
            MicBreathPeak.Window(phase: .breatheOut(3), start: 20, end: 23),
        ])
        #expect(MicBreathPeak.windows.filter { $0.phase.label == "in" }.count == 3)
        #expect(MicBreathPeak.windows.filter { $0.phase.label == "out" }.count == 3)
    }

    @Test func thePeakRowKeepsTheEightColumnsAndCarriesTheWindowInTheNote() {
        let breatheIn = MicBreathPeak.Window(phase: .breatheIn(2), start: 11, end: 14)
        let row = MicBreathCSV.peakRow(clock: "c", window: breatheIn,
                                       peak: MicBreathPeak.Peak(t: 12.35, envelope: 0.0012346))
        #expect(row == "c,12.350,peak,,0.001235,,,expected=in; start=11.000; end=14.000; cycle=2")
        #expect(row.split(separator: ",", omittingEmptySubsequences: false).count == MicBreathCSV.columns.count)
        // A phase with no 50 ms values (sound went missing) still gets its row, with t and envelope empty.
        let breatheOut = MicBreathPeak.Window(phase: .breatheOut(2), start: 14, end: 17)
        #expect(MicBreathCSV.peakRow(clock: "c", window: breatheOut, peak: nil)
                == "c,,peak,,,,,expected=out; start=14.000; end=17.000; cycle=2")
    }

    @Test func aFullRunWritesOnePeakRowPerPhaseAndLeavesTheOtherRowsAsTheyWere() {
        // 50 ms values from 0.05 s to 25 s (the 23 s run plus its 2 s tail). Quiet, except one loud value
        // 1 s into each in-breath and 2 s into each out-breath.
        let pacer = MicBreathPacer.self
        var loud: [Double: Float] = [:]
        for k in 0..<pacer.cycles {
            let start = pacer.stillSeconds + Double(k) * pacer.cycleSeconds
            loud[start + 1] = 0.5 + Float(k) / 100
            loud[start + pacer.inSeconds + 2] = 0.3 + Float(k) / 100
        }
        let count = Int((pacer.totalSeconds + MicBreathSpikeModel.tailSeconds) * 20)
        let points = (1...count).map { i in
            let t = Double(i) / 20
            return Self.point(t, loud[t] ?? 0.01)
        }

        // Fed in uneven batches, as the microphone delivers them (including an empty one).
        var logger = MicBreathLogger()
        var lines: [String] = []
        var start = 0
        let sizes = [1, 0, 3, 20, 7, 64]
        var k = 0
        while start < points.count {
            let end = min(points.count, start + sizes[k % sizes.count])
            lines += logger.lines(for: Array(points[start..<end]), clock: "c")
            start = end
            k += 1
        }

        // The existing rows are exactly what they were before peak rows existed.
        #expect(lines.filter { Self.kind(of: $0) == "env" } == points.map { MicBreathCSV.envelopeRow(clock: "c", point: $0) })
        #expect(lines.filter { Self.kind(of: $0) == "pace" }
                == MicBreathPacer.events.map { MicBreathCSV.paceRow(clock: "c", t: $0.t, label: $0.label) })

        // One peak row per phase, in order, each at its loud value.
        let peaks = lines.filter { Self.kind(of: $0) == "peak" }
        let expected = MicBreathPeak.windows.map { window -> String in
            let t = window.start + (window.phase.label == "in" ? 1 : 2)
            return MicBreathCSV.peakRow(clock: "c", window: window,
                                        peak: MicBreathPeak.Peak(t: t, envelope: loud[t] ?? 0))
        }
        #expect(peaks.count == 6)
        #expect(peaks == expected)
        #expect(peaks.first == "c,6.000,peak,,0.500000,,,expected=in; start=5.000; end=8.000; cycle=1")
        #expect(peaks.last == "c,22.000,peak,,0.320000,,,expected=out; start=20.000; end=23.000; cycle=3")
        #expect(lines.filter { Self.kind(of: $0) == "pace" }.last == "c,23.000,pace,,,,,pace end")

        // One mean row per phase, in order: the average of the phase's 60 values (one loud, 59 quiet).
        let means = lines.filter { Self.kind(of: $0) == "mean" }
        let expectedMeans = MicBreathPeak.windows.map { window -> String in
            let loudT = window.start + (window.phase.label == "in" ? 1 : 2)
            let inWindow = points.filter { $0.t >= window.start && $0.t < window.end }
            #expect(inWindow.count == 60)
            let mean = MicBreathPeak.mean(of: inWindow, from: window.start, to: window.end)
            #expect(abs((mean ?? 0) - (59 * 0.01 + (loud[loudT] ?? 0)) / 60) < 1e-5)
            return MicBreathCSV.meanRow(clock: "c", window: window, mean: mean)
        }
        #expect(means.count == 6)
        #expect(means == expectedMeans)

        // One onset row per phase: the still stretch is 0.01 everywhere, so the threshold is 0.012 and the
        // first value to reach it is the loud one.
        let onsets = lines.filter { Self.kind(of: $0) == "onset" }
        let expectedOnsets = MicBreathPeak.windows.map { window -> String in
            let t = window.start + (window.phase.label == "in" ? 1 : 2)
            return MicBreathCSV.onsetRow(clock: "c", window: window,
                                         onset: MicBreathPeak.Peak(t: t, envelope: loud[t] ?? 0), baseline: 0.01)
        }
        #expect(onsets.count == 6)
        #expect(onsets == expectedOnsets)
        #expect(onsets.first == "c,6.000,onset,,0.500000,,,expected=in; start=5.000; end=8.000; cycle=1; baseline=0.010000; threshold=0.012000")

        // Each peak row is written when its phase ends: after the phase's last env row, then its mean row,
        // then its onset row, then the next pace mark.
        for (window, (peakRow, (meanRow, onsetRow))) in zip(MicBreathPeak.windows, zip(peaks, zip(means, onsets))) {
            guard let i = lines.firstIndex(of: peakRow) else { Issue.record("missing \(peakRow)"); continue }
            #expect(i > 0 && lines[i - 1].hasPrefix(String(format: "c,%.3f,env,", window.end - 0.05)))
            #expect(i + 1 < lines.count && lines[i + 1] == meanRow)
            #expect(i + 2 < lines.count && lines[i + 2] == onsetRow)
            #expect(i + 3 < lines.count && lines[i + 3].hasPrefix(String(format: "c,%.3f,pace,", window.end)))
        }
    }

    @Test func aGapStillGivesEachEndedPhaseOneRowAndAnUnfinishedPhaseNone() {
        var logger = MicBreathLogger()
        // Sound from 0.05 s to 6 s, then nothing until 15 s: out-breath 1 and in-breath 2 got no values.
        var lines = logger.lines(for: (1...120).map { Self.point(Double($0) / 20, $0 == 110 ? 0.4 : 0.01) }, clock: "c")
        lines += logger.lines(for: [Self.point(15, 0.2), Self.point(15.05, 0.2)], clock: "c")
        let peaks = lines.filter { Self.kind(of: $0) == "peak" }
        #expect(peaks == ["c,5.500,peak,,0.400000,,,expected=in; start=5.000; end=8.000; cycle=1",
                          "c,,peak,,,,,expected=out; start=8.000; end=11.000; cycle=1",
                          "c,,peak,,,,,expected=in; start=11.000; end=14.000; cycle=2"])
        // Out-breath 2 (14 to 17 s) has not ended, so it has no row yet.
        #expect(!lines.contains { $0.contains("start=14.000") })
        let means = lines.filter { Self.kind(of: $0) == "mean" }
        #expect(means.count == 3)
        #expect(means[1] == "c,,mean,,,,,expected=out; start=8.000; end=11.000; cycle=1")
        #expect(means[2] == "c,,mean,,,,,expected=in; start=11.000; end=14.000; cycle=2")
        // Still stretch is 0.01 and in-breath 1 peaks at 0.4, so it has an onset; the two empty phases do not.
        let onsets = lines.filter { Self.kind(of: $0) == "onset" }
        #expect(onsets.count == 3)
        #expect(onsets[0].hasPrefix("c,5.500,onset,,0.400000,,,"))
        #expect(onsets[1] == "c,,onset,,,,,expected=out; start=8.000; end=11.000; cycle=1; baseline=0.010000; threshold=0.012000")
    }

    @Test func theBaselineIsTheAverageOfTheStillValues() {
        let points = [Self.point(0, 0.1), Self.point(2, 0.3), Self.point(4.95, 0.2),
                      Self.point(5, 0.9), Self.point(6, 0.9)]
        #expect(abs((MicBreathOnset.baseline(of: points, stillSeconds: 5) ?? 0) - 0.2) < 1e-6)
        #expect(MicBreathOnset.baseline(of: [], stillSeconds: 5) == nil)
        #expect(MicBreathOnset.baseline(of: [Self.point(6, 0.5)], stillSeconds: 5) == nil)
        #expect(MicBreathOnset.baseline(of: [Self.point(1, .nan), Self.point(2, .infinity)], stillSeconds: 5) == nil)
        #expect(MicBreathOnset.baseline(of: [Self.point(1, .nan), Self.point(2, 0.4)], stillSeconds: 5) == 0.4)
        #expect(MicBreathOnset.baseline(of: [Self.point(-1, 0.9), Self.point(1, 0.4)], stillSeconds: 5) == 0.4)
    }

    @Test func aFaintRiseAboveBaselineIsTheOnset() {
        // Option 2 (Joel, 2026-12-05): the onset is the first rise to 1.2 x the still baseline, not 2 x.
        #expect(MicBreathOnset.thresholdMultiple == 1.2)
        // A slow, faint breath: 1.3 x baseline after a quiet point.
        #expect(MicBreathOnset.onset(of: [Self.point(5.4, 0.10), Self.point(5.6, 0.13)], from: 5, to: 8, baseline: 0.1)?.t == 5.6)
    }

    @Test func theOnsetIsTheFirstValueAboveTheThreshold() {
        #expect(MicBreathOnset.thresholdMultiple == 1.2)
        // First crossing wins even though a later value is louder.
        let points = [Self.point(5.5, 0.1), Self.point(6, 0.25), Self.point(6.5, 0.9)]
        #expect(MicBreathOnset.onset(of: points, from: 5, to: 8, baseline: 0.1) == MicBreathPeak.Peak(t: 6, envelope: 0.25))
        // Exactly at the threshold counts.
        #expect(MicBreathOnset.onset(of: [Self.point(6, 0.25)], from: 5, to: 8, baseline: 0.125)?.t == 6)
        // Nothing reaches it, or no baseline.
        #expect(MicBreathOnset.onset(of: [Self.point(6, 0.11)], from: 5, to: 8, baseline: 0.1) == nil)
        #expect(MicBreathOnset.onset(of: points, from: 5, to: 8, baseline: nil) == nil)
        // Start included, end excluded.
        #expect(MicBreathOnset.onset(of: [Self.point(5, 0.5)], from: 5, to: 8, baseline: 0.1)?.t == 5)
        #expect(MicBreathOnset.onset(of: [Self.point(8, 0.5)], from: 5, to: 8, baseline: 0.1) == nil)
        // A loud value well before the window (outside the half-second lookback), already fallen, is ignored.
        #expect(MicBreathOnset.onset(of: [Self.point(4.0, 0.9), Self.point(4.2, 0.05), Self.point(7, 0.3)], from: 5, to: 8, baseline: 0.1)?.t == 7)
    }

    @Test func carryOverFromThePreviousBreathIsNotAnOnset() {
        // Threshold 0.2. Still loud at the start (previous breath's tail), falls, then a real rise at 6.5.
        let points = [Self.point(4.3, 0.5), Self.point(4.8, 0.5), Self.point(5, 0.4), Self.point(5.5, 0.1), Self.point(6.5, 0.3)]
        #expect(MicBreathOnset.onset(of: points, from: 5, to: 8, baseline: 0.1)?.t == 6.5)
        // Carry-over that never falls and rises again: not scored.
        let stuck = [Self.point(4.3, 0.5), Self.point(4.8, 0.5), Self.point(5, 0.4), Self.point(5.5, 0.45), Self.point(6.5, 0.3)]
        #expect(MicBreathOnset.onset(of: stuck, from: 5, to: 8, baseline: 0.1) == nil)
    }

    @Test func aBreathStartingJustBeforeThePhaseShowsAsNegativeLag() {
        let points = [Self.point(4.4, 0.05), Self.point(4.95, 0.3), Self.point(5, 0.35), Self.point(6, 0.4)]
        let onset = MicBreathOnset.onset(of: points, from: 5, to: 8, baseline: 0.1)
        #expect(onset?.t == 4.95)
        #expect(abs((onset?.t ?? 0) - 5 + 0.05) < 1e-9)
        // Further back than the lookback does not count.
        #expect(MicBreathOnset.onset(of: [Self.point(4.3, 0.05), Self.point(4.4, 0.3), Self.point(4.6, 0.05)],
                                     from: 5, to: 8, baseline: 0.1) == nil)
    }

    @Test func aCleanRiseAtThePhaseStartKeepsItsLag() {
        let points = [Self.point(4.9, 0.05), Self.point(5, 0.05), Self.point(5.05, 0.3), Self.point(5.1, 0.5)]
        #expect(MicBreathOnset.onset(of: points, from: 5, to: 8, baseline: 0.1)?.t == 5.05)
    }

    @Test func theTrackerKeepsTheHalfSecondBeforeEachPhaseForTheOnset() {
        var tracker = MicBreathPeakTracker()
        for i in 0..<40 {   // 0 ... 9.75 s at 0.25 s steps
            let t = Double(i) * 0.25
            tracker.add(Self.point(t, t >= 4.75 && t < 5.5 ? 0.3 : 0.01))
        }
        let ended = tracker.close(before: 8.0)
        #expect(ended.count == 1)
        #expect(ended.first?.onset?.t == 4.75)
    }

    @Test func aLoudTailAcrossTheLookbackEdgeIsNotMistakenForTheNextBreathsOnset() {
        // Device bug: the In 1 tail was still above threshold at 7.45 s, just before the lookback edge (7.5 s),
        // so the 7.5 s value looked like a fresh rise. The real Out 1 rise is at 8.25 s.
        var tracker = MicBreathPeakTracker()
        var ended: [MicBreathPeakTracker.Ended] = []
        for i in 0..<240 {   // 0 ... 11.95 s at 50 ms steps
            let t = Double(i) * 0.05
            let envelope: Float
            if t < 5 { envelope = 0.0025 }                    // still: baseline 0.0025, threshold 0.005
            else if t >= 7.0 && t < 7.55 { envelope = 0.006 } // In 1 tail, above threshold across 7.5 s
            else if t >= 8.25 && t < 9.0 { envelope = 0.02 }  // the real Out 1 rise
            else { envelope = 0.001 }
            ended += tracker.close(before: t)   // as the logger does: close finished phases, then add
            tracker.add(Self.point(t, envelope))
        }
        ended += tracker.close(before: 11.0)
        let out1 = ended.first { $0.window.phase == .breatheOut(1) }
        #expect(out1?.onset != nil)
        #expect(abs((out1?.onset?.t ?? 0) - 8.25) < 1e-6)
    }

    @Test func theOnsetRowKeepsTheEightColumnsAndAppendsBaselineAndThreshold() {
        let window = MicBreathPeak.Window(phase: .breatheIn(2), start: 11, end: 14)
        let row = MicBreathCSV.onsetRow(clock: "c", window: window,
                                        onset: MicBreathPeak.Peak(t: 12.35, envelope: 0.0312346), baseline: 0.0123)
        #expect(row == "c,12.350,onset,,0.031235,,,expected=in; start=11.000; end=14.000; cycle=2; baseline=0.012300; threshold=0.014760")
        #expect(row.split(separator: ",", omittingEmptySubsequences: false).count == MicBreathCSV.columns.count)
        #expect(MicBreathCSV.onsetRow(clock: "c", window: window, onset: nil, baseline: 0.0123)
                == "c,,onset,,,,,expected=in; start=11.000; end=14.000; cycle=2; baseline=0.012300; threshold=0.014760")
        // No baseline: the two extra note fields are left out.
        #expect(MicBreathCSV.onsetRow(clock: "c", window: window, onset: nil, baseline: nil)
                == "c,,onset,,,,,expected=in; start=11.000; end=14.000; cycle=2")
    }
}
#endif

// MARK: - Breathing with optional breathing activity detection (2026-12-05)
// The Breathing exercise runs on a fixed timer (3 s in / 3 s out, 4 s / 4 s slower, or natural breathing).
// The microphone is optional: it only lights a small "Breathing activity detected" sign and can never
// change, delay or stop the timer. These pin the pacing, the permission fallback, Reduce Motion and the wording.

struct BreathingPlanTests {

    /// Joel, 2026-12-07: Standard and Slower last about 10 seconds (was 2 minutes), always in whole in-and-out
    /// breaths so a session never stops halfway through one: the nearest whole number of breaths to 10 s.
    /// Standard: 2 breaths of 6 s = 12 s. The 3 s "Get comfortable" lead-in stays.
    @Test func standardPaceIsThreeInThreeOutForAboutTenSecondsAfterAThreeSecondLeadIn() {
        let plan = BreathingPlan(pace: .standard)
        #expect(BreathingPlan.leadInSeconds == 3)
        #expect(BreathingPlan.pacedSeconds == 10)
        #expect(plan.cycles == 2)
        #expect(plan.totalSeconds == 15)
        #expect(plan.phase(at: 0) == .gettingReady)
        #expect(plan.phase(at: 2.99) == .gettingReady)
        #expect(plan.phase(at: 3) == .breatheIn(1))
        #expect(plan.phase(at: 5.99) == .breatheIn(1))
        #expect(plan.phase(at: 6) == .breatheOut(1))
        #expect(plan.phase(at: 8.99) == .breatheOut(1))
        #expect(plan.phase(at: 9) == .breatheIn(2))
        #expect(plan.phase(at: 14.99) == .breatheOut(2))
        #expect(plan.phase(at: 15) == .finished)
        #expect(plan.phase(at: 500) == .finished)
    }

    /// Slower: 1 breath of 8 s (nearer to 10 s than 2 breaths, 16 s).
    @Test func slowerPaceIsFourInFourOutForAboutTenSeconds() {
        let plan = BreathingPlan(pace: .slower)
        #expect(plan.cycles == 1)
        #expect(plan.totalSeconds == 11)
        #expect(plan.phase(at: 3) == .breatheIn(1))
        #expect(plan.phase(at: 6.99) == .breatheIn(1))
        #expect(plan.phase(at: 7) == .breatheOut(1))
        #expect(plan.phase(at: 10.99) == .breatheOut(1))
        #expect(plan.phase(at: 11) == .finished)
    }

    @Test func theSetupScreenSaysAboutTenSecondsForStandardAndSlowerAndTwoMinutesForNatural() {
        #expect(BreathingPace.standard.summary == "3 seconds in, 3 seconds out, for about 10 seconds")
        #expect(BreathingPace.slower.summary == "4 seconds in, 4 seconds out, for about 10 seconds")
        #expect(BreathingPace.natural.summary == "Breathe at your own pace for 2 minutes, with no in and out cues")
        #expect(!BreathingCopy.finishedDetail.contains("minute"))
    }

    /// Natural keeps its own length: 2 minutes after the lead-in, unchanged by the 10-second rule.
    @Test func naturalBreathingHasNoPacedPhases() {
        let plan = BreathingPlan(pace: .natural)
        #expect(plan.cycles == nil)
        #expect(BreathingPlan.naturalSeconds == 120)
        #expect(plan.totalSeconds == 123)
        #expect(plan.phase(at: 1) == .gettingReady)
        #expect(plan.phase(at: 3) == .natural)
        #expect(plan.phase(at: 100) == .natural)
        #expect(plan.phase(at: 123) == .finished)
        // One cue only: the start.
        #expect(plan.cues.count == 1)
        #expect(plan.cues.first?.phase == .natural)
    }

    @Test func noPhaseIsEverAHoldAtAnyPace() {
        for pace in BreathingPace.allCases {
            let plan = BreathingPlan(pace: pace)
            var t = 0.0
            while t < plan.totalSeconds + 1 {
                let label = plan.phase(at: t).label.lowercased()
                #expect(!label.contains("hold"), "\(pace) at \(t): \(label)")
                t += 0.05
            }
        }
    }

    @Test func eachPhaseIsAnnouncedHalfASecondBeforeItStarts() {
        let plan = BreathingPlan(pace: .standard)
        #expect(BreathingPlan.cueLeadSeconds == 0.5)
        #expect(plan.cues.count == 4)
        #expect(plan.cues[0] == BreathingCue(t: 2.5, phase: .breatheIn(1), phaseStart: 3,
                                             announcement: "Breathe in, 3 seconds"))
        #expect(plan.cues[1] == BreathingCue(t: 5.5, phase: .breatheOut(1), phaseStart: 6,
                                             announcement: "Breathe out, 3 seconds"))
        #expect(plan.cues[2].t == 8.5)
        let slower = BreathingPlan(pace: .slower)
        #expect(slower.cues[0].announcement == "Breathe in, 4 seconds")
        #expect(slower.cues[1].t == 6.5)
        // Every cue comes before its phase, by the same lead.
        for cue in plan.cues + slower.cues {
            #expect(abs(cue.phaseStart - cue.t - BreathingPlan.cueLeadSeconds) < 1e-9)
            #expect(plan.phase(at: cue.phaseStart) == cue.phase || slower.phase(at: cue.phaseStart) == cue.phase)
        }
    }

    @Test func cuesBetweenTwoTicksAreReturnedOnceEach() {
        let plan = BreathingPlan(pace: .standard)
        #expect(plan.cues(after: 2.4, through: 2.6).map(\.phase) == [.breatheIn(1)])
        #expect(plan.cues(after: 2.5, through: 2.6).isEmpty)                // already given at 2.5
        #expect(plan.cues(after: 0, through: 6).map(\.phase) == [.breatheIn(1), .breatheOut(1)])
        #expect(plan.cues(after: 200, through: 300).isEmpty)
    }

    @Test func countdownsRoundUpAndNeverShowZeroMidPhase() {
        let plan = BreathingPlan(pace: .standard)
        #expect(plan.secondsLeftInPhase(at: 0.1) == 3)                     // lead-in
        #expect(plan.secondsLeftInPhase(at: 3.0) == 3)
        #expect(plan.secondsLeftInPhase(at: 4.2) == 2)
        #expect(plan.secondsLeftInPhase(at: 5.95) == 1)
        #expect(plan.secondsLeftInPhase(at: 15) == 0)
        #expect(plan.secondsLeftInSession(at: 0) == 12)                   // the lead-in is not counted
        #expect(plan.secondsLeftInSession(at: 3) == 12)
        #expect(plan.secondsLeftInSession(at: 14.5) == 1)
        #expect(plan.secondsLeftInSession(at: 30) == 0)
        // The time-left line under the circle opens at 0:12 (Standard) and 0:08 (Slower); Natural stays 2:00.
        #expect(BreathingDisplay.clock(seconds: plan.secondsLeftInSession(at: 0)) == "0:12")
        #expect(BreathingDisplay.clock(seconds: BreathingPlan(pace: .slower).secondsLeftInSession(at: 0)) == "0:08")
        #expect(BreathingDisplay.clock(seconds: BreathingPlan(pace: .natural).secondsLeftInSession(at: 0)) == "2:00")
    }

    @Test func detectionWindowsFollowThePhasesAndNaturalUsesFourSecondStretches() {
        let plan = BreathingPlan(pace: .standard)
        #expect(plan.detectionWindow(at: 1) == nil)
        #expect(plan.detectionWindow(at: 4) == BreathingWindow(start: 3, end: 6))
        #expect(plan.detectionWindow(at: 6) == BreathingWindow(start: 6, end: 9))
        #expect(plan.detectionWindow(at: 15) == nil)
        let natural = BreathingPlan(pace: .natural)
        #expect(natural.detectionWindow(at: 3) == BreathingWindow(start: 3, end: 7))
        #expect(natural.detectionWindow(at: 8) == BreathingWindow(start: 7, end: 11))
        #expect(natural.detectionWindow(at: 122) == BreathingWindow(start: 119, end: 123))
    }
}

struct BreathingClockTests {
    @Test func pausedTimeDoesNotCount() {
        let zero = Date(timeIntervalSince1970: 1_000)
        var clock = BreathingClock()
        #expect(clock.elapsed(at: zero) == 0)
        clock.start(at: zero)
        #expect(clock.elapsed(at: zero.addingTimeInterval(5)) == 5)
        clock.pause(at: zero.addingTimeInterval(5))
        #expect(clock.elapsed(at: zero.addingTimeInterval(60)) == 5)
        clock.start(at: zero.addingTimeInterval(60))
        #expect(clock.elapsed(at: zero.addingTimeInterval(62)) == 7)
        clock.pause(at: zero.addingTimeInterval(62))
        clock.pause(at: zero.addingTimeInterval(70))                       // a second pause changes nothing
        #expect(clock.elapsed(at: zero.addingTimeInterval(80)) == 7)
    }
}

struct BreathingDisplayTests {
    @Test func reduceMotionKeepsTheCircleStillAndShowsTheLabelAndCountdown() {
        for pace in BreathingPace.allCases {
            let plan = BreathingPlan(pace: pace)
            var t = 0.0
            while t < plan.totalSeconds {
                let still = BreathingDisplay(plan: plan, elapsed: t, reduceMotion: true)
                #expect(still.circleScale == 1, "\(pace) at \(t)")
                #expect(!still.label.isEmpty)
                #expect(still.countdown == plan.secondsLeftInPhase(at: t))
                t += 0.25
            }
        }
        let held = BreathingDisplay(plan: BreathingPlan(pace: .standard), elapsed: 4.5, reduceMotion: true)
        #expect(held.label == "Breathe in")
        #expect(held.countdown == 2)
    }

    @Test func withoutReduceMotionTheCircleGrowsOnTheWayInAndShrinksOnTheWayOut() {
        let plan = BreathingPlan(pace: .standard)
        func scale(_ t: Double) -> Double { BreathingDisplay(plan: plan, elapsed: t, reduceMotion: false).circleScale }
        #expect(abs(scale(3) - 1) < 1e-9)
        #expect(scale(4.5) > 1.2 && scale(4.5) < 1.3)
        #expect(abs(scale(5.999) - 1.5) < 0.01)
        #expect(abs(scale(6) - 1.5) < 1e-9)
        #expect(abs(scale(8.999) - 1) < 0.01)
        // Natural breathing is not paced, so the circle does not pace it either.
        let natural = BreathingPlan(pace: .natural)
        #expect(BreathingDisplay(plan: natural, elapsed: 50, reduceMotion: false).circleScale == 1)
    }

    @Test func phasesUseAShapeAndWordsNotColourAlone() {
        #expect(BreathingPhase.breatheIn(1).symbol != BreathingPhase.breatheOut(1).symbol)
        #expect(BreathingPhase.breatheIn(1).label == "Breathe in")
        #expect(BreathingPhase.breatheOut(1).label == "Breathe out")
    }

    @Test func voiceOverReadsThePhaseAndTimeLeft() {
        let plan = BreathingPlan(pace: .standard)
        #expect(BreathingDisplay(plan: plan, elapsed: 4.2, reduceMotion: false).accessibilityValue
                == "Breathe in, 2 seconds left")
        #expect(BreathingDisplay(plan: plan, elapsed: 8.5, reduceMotion: true).accessibilityValue
                == "Breathe out, 1 second left")
    }
}

struct BreathingActivityDetectorTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    static func point(_ t: Double, _ envelope: Float) -> Point { Point(t: t, rms: envelope, envelope: envelope) }

    /// 50 ms values: quiet (0.01) until `riseAt`, then 0.05.
    static func points(from: Double, to: Double, riseAt: Double? = nil) -> [Point] {
        stride(from: from, to: to, by: 0.05).map { t in point(t, (riseAt.map { t >= $0 } ?? false) ? 0.05 : 0.01) }
    }

    /// 2026-12-11: a breath rises and falls back; this one is 3.6 s to 5 s.
    @Test func aRiseAboveTheLeadInLevelIsBreathingActivity() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 6, riseAt: 3.6) { detector.add(p.t >= 5 ? Self.point(p.t, 0.01) : p) }
        #expect(detector.baseline != nil)
        #expect(detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
    }

    @Test func aQuietRoomIsNotBreathingActivity() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 9) { detector.add(p) }
        #expect(!detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
        #expect(!detector.activityDetected(in: BreathingWindow(start: 6, end: 9)))
    }

    @Test func withNoLeadInSoundThereIsNoFeedbackAtAll() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 3, to: 6, riseAt: 3.6) { detector.add(p) }
        #expect(detector.baseline == nil)
        #expect(!detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
    }

    /// Joel's device test, 2026-12-06 (screen recording 08-32-46): breathing in and straight out again kept the
    /// sound above the quiet level from one phase into the next, and the sign stayed off for whole phases
    /// (out 3 and 2 of cycle 1, all of in 2, most of the Natural stretch from 1:56). The old rule asked for a NEW
    /// rise in each phase, and continuous breathing never falls back below the threshold to rise again.
    /// 2026-12-11 (Joel: only breathing may light the sign): a sound that NEVER dips is a hum, not breathing
    /// (BreathShapeTests). Breathing in and straight out still dips briefly at the turn (the breathing run in
    /// BreathDetectFixtures dips below the threshold every half second or so); with a 0.2 s dip at each turn every
    /// phase has breathing.
    @Test func continuousBreathingIsActivityInEveryPhase() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        let dips = [(5.8, 6.0), (8.8, 9.0), (11.8, 12.0)]
        for p in Self.points(from: 0, to: 12.5, riseAt: 3.2) {
            detector.add(dips.contains { p.t >= $0.0 - 1e-9 && p.t < $0.1 - 1e-9 } ? Self.point(p.t, 0.01) : p)
        }
        #expect(detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
        #expect(detector.activityDetected(in: BreathingWindow(start: 6, end: 9)))
        #expect(detector.activityDetected(in: BreathingWindow(start: 9, end: 12)))
    }

    @Test func continuousBreathingIsActivityInEveryNaturalStretch() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        let dips = [(6.0, 6.2), (9.0, 9.2)]
        for p in Self.points(from: 0, to: 11, riseAt: 4) {
            detector.add(dips.contains { p.t >= $0.0 - 1e-9 && p.t < $0.1 - 1e-9 } ? Self.point(p.t, 0.01) : p)
        }
        #expect(detector.activityDetected(in: BreathingWindow(start: 3, end: 7)))
        #expect(detector.activityDetected(in: BreathingWindow(start: 7, end: 11)))
    }

    /// A single 50 ms click (a tap on the phone, a knock) is not breathing: the sound must last a little.
    @Test func aSingleClickIsNotBreathingActivity() {
        var clicked = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 6) {
            clicked.add(abs(p.t - 4) < 0.01 ? Self.point(p.t, 0.05) : p)
        }
        #expect(!clicked.activityDetected(in: BreathingWindow(start: 3, end: 6)))
    }

    /// Sound from the end of the previous phase only counts for that phase: the new phase needs its own.
    /// (2026-12-11: the breath must end inside its phase, so it stops at 5.5 s.)
    @Test func soundThatEndsBeforeThePhaseDoesNotCountForIt() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 9) {
            detector.add(p.t >= 4 && p.t < 5.5 ? Self.point(p.t, 0.05) : p)
        }
        #expect(detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
        #expect(!detector.activityDetected(in: BreathingWindow(start: 6, end: 9)))
    }

    @Test func oldValuesAreDropped() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 60) { detector.add(p) }
        #expect(detector.keptCount <= Int(BreathingActivityDetector.keepSeconds / 0.05) + 1)
        #expect(detector.baseline != nil)                                   // the lead-in level is kept
    }

    // MARK: Silent but noisy rooms (Joel's iPhone 11 test, 2026-12-07)
    // "Breathing activity detected" lit up while Joel was not breathing. Steady room noise does not do it (white,
    // or a fan's low hum: checked, zero phases lit). What does: real room noise is not steady. Its level wanders
    // by a dB or two over a few seconds (a fan, traffic, ventilation), and the quiet level is learned from only the
    // 3 s lead-in. The old rule, 1.2 times that level (+1.6 dB, too small to hear), sits inside the room's own
    // wander, so the room alone crossed it for 0.3 s in many phases. These run audio-like samples through the
    // app's own loudness follower (MicBreathEnvelopeFollower), with no breathing in them at all.

    /// Every phase window of 2 minutes at `pace` (natural: 4 s stretches), after the 3 s lead-in.
    static func windows(for pace: BreathingPace, seconds: Double = 120) -> [BreathingWindow] {
        let size = pace.phaseSeconds ?? BreathingPlan.naturalWindowSeconds
        return stride(from: 3.0, to: 3 + seconds - 1e-9, by: size).map { BreathingWindow(start: $0, end: $0 + size) }
    }

    /// How many of `pace`'s windows the detector lights for `samples`. Each window is judged when its sound has
    /// arrived, as in the app (the detector keeps only the last 10 s).
    static func litWindows(_ samples: [Float], _ pace: BreathingPace) -> Int {
        var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
        // The model skips the microphone's first 0.25 s (BreathingSessionModel.micWarmupSeconds); so do we.
        let points = follower.add(samples, startingAt: 0).filter { $0.t >= 0.25 }
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        var next = 0
        var lit = 0
        for window in windows(for: pace) {
            while next < points.count, points[next].t < window.end {
                detector.add(points[next])
                next += 1
            }
            if detector.activityDetected(in: window) { lit += 1 }
        }
        return lit
    }

    /// A fan or air conditioner whose hum slowly rises and falls by 2 dB every 7 s, and the 3 s lead-in happens to
    /// fall in its quiet moment. Before the fix: most phases lit with nobody breathing.
    @Test func aSlowlyCyclingFanIsNotBreathingActivityAtAnyPace() {
        let samples = RoomNoise.cyclingFan(seconds: 124, seed: 1)
        for pace in BreathingPace.allCases {
            #expect(Self.litWindows(samples, pace) == 0, "\(pace)")
        }
    }

    /// Ordinary room sound whose level wanders by about 1.5 dB (ventilation, distant traffic): never breathing.
    @Test func roomSoundThatWandersGentlyIsNotBreathingActivityAtAnyPace() {
        for seed in [UInt64(1), 2, 3] {
            let samples = RoomNoise.wandering(seconds: 124, sigmaDB: 1.5, seed: seed)
            for pace in BreathingPace.allCases {
                #expect(Self.litWindows(samples, pace) == 0, "\(pace), seed \(seed)")
            }
        }
    }

    /// A busier room, wandering by about 2 dB, so swings of 4 to 6 dB happen. The old rule lit 22 to 36 phases out
    /// of 30 or 40. 2x is not a cure for a room that gets that much louder on its own: it still lit up to 4 of 40
    /// (one of three seeds; none for the other two). The test pins "rare": at most 1 phase in 10, at every pace.
    @Test func aBusierRoomRarelyLightsTheSign() {
        for seed in [UInt64(1), 2, 3] {
            let samples = RoomNoise.wandering(seconds: 124, sigmaDB: 2, seed: seed)
            for pace in BreathingPace.allCases {
                let lit = Self.litWindows(samples, pace), total = Self.windows(for: pace).count
                #expect(lit * 10 <= total, "\(pace), seed \(seed): \(lit) of \(total)")
            }
        }
    }

    /// The fix must not lose real breathing: a breath sound 3 times the room's level (about +10 dB, a soft breath
    /// near the phone) for 1.5 s of each phase, over the same wandering room, is found in every phase.
    @Test func breathingOverAWanderingRoomIsStillFoundInEveryPhase() {
        for pace in BreathingPace.allCases {
            let windows = Self.windows(for: pace)
            let breaths = windows.map { ($0.start + 0.5, $0.start + 2.0) }
            let samples = RoomNoise.wandering(seconds: 124, sigmaDB: 2, seed: 7, breaths: breaths, breathGain: 3)
            #expect(Self.litWindows(samples, pace) == windows.count, "\(pace)")
        }
    }

    /// A lead-in of pure digital silence (level 0) would make ANY later sound count. The quiet level has a floor,
    /// so faint room hiss after a silent lead-in is not breathing.
    @Test func faintHissAfterASilentLeadInIsNotBreathingActivity() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 3) { detector.add(Self.point(p.t, 0)) }
        for p in Self.points(from: 3, to: 9) { detector.add(Self.point(p.t, 0.0002)) }
        #expect(!detector.activityDetected(in: BreathingWindow(start: 3, end: 6)))
        #expect(!detector.activityDetected(in: BreathingWindow(start: 6, end: 9)))
    }

    /// Joel's test of 5756859, 2026-12-07: the sign stayed on even when he was not breathing. Once a phase had
    /// heard breathing, the sign stayed lit to the end of that phase. Now the sign follows the sound: it goes off
    /// within `holdSeconds` of the breathing stopping, even mid-phase. The phase still counts as having had
    /// breathing (for the not-detected message).
    @Test func theSignGoesOffSoonAfterBreathingStopsMidPhase() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in Self.points(from: 0, to: 6) {
            detector.add(p.t >= 3.2 && p.t < 4.2 ? Self.point(p.t, 0.05) : p)    // a breath from 3.2 s to 4.2 s
        }
        let window = BreathingWindow(start: 3, end: 6)
        #expect(detector.isActive(in: window, at: 4.2))                              // just after the breath
        #expect(!detector.isActive(in: window, at: 4.2 + BreathingActivityDetector.holdSeconds + 0.1))
        #expect(!detector.isActive(in: window, at: 5.9))
        #expect(detector.activityDetected(in: window))                               // the phase had breathing
        #expect(BreathingActivityDetector.holdSeconds <= 1)
    }

    /// A steady sound (a fan, a fridge) from the lead-in on is the quiet level itself: the sign never lights.
    @Test func steadyNoiseNeverLightsTheSign() {
        var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
        var generator = RoomNoise.Generator(state: 11)
        let samples = (0..<Int(30 * RoomNoise.sampleRate)).map { _ in Float(generator.normal() * 0.003) }
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in follower.add(samples, startingAt: 0) where p.t >= 0.25 {
            detector.add(p)
            let window = BreathingWindow(start: 3 + ((p.t - 3) / 3).rounded(.down) * 3,
                                         end: 6 + ((p.t - 3) / 3).rounded(.down) * 3)
            if p.t >= 3 { #expect(!detector.isActive(in: window, at: p.t), "at \(p.t)") }
        }
    }

    /// Breathing only: the spike keeps its own 1.2x rule for timing breaths (MicBreathOnset). The breath needs 0.25 s
    /// above the threshold since revision 2 (2026-12-11, Joel's 17:56 run; was 0.3 s).
    @Test func breathingUsesTwiceTheQuietLevelAndTheSpikeKeepsItsOwnRule() {
        #expect(BreathingActivityDetector.thresholdMultiple == 2)
        #expect(MicBreathOnset.thresholdMultiple == 1.2)
        #expect(BreathingActivityDetector.sustainSeconds == 0.25)
        #expect(BreathingActivityDetector.quietFloor == 0.000_316)
    }

    // MARK: Real breaths missed (Joel's iPhone 11 test of 175deb4, 2026-12-08)
    // With the 2x rule the sign stopped lighting in a silent room, but it now missed real breaths: some sessions lit,
    // some did not. People keep breathing during the 3 s "Get comfortable". The quiet level was the AVERAGE of the
    // lead-in, so a breath there raised it, and 2x that average sits above the breaths themselves. These breaths are
    // soft (3 times the room's level, about +10 dB) over a steady room, built the same way as the tests above.

    /// One breath-like sound per stretch of `windows`, from 0.3 s after it starts to `tail` (0.5 s) before it ends,
    /// plus whatever `leadIn` breaths are given, over a steady room hiss (0.001, the iPhone 11's quiet room).
    /// With the coach speaking (Joel, 2026-12-11), use a tail of 1 s: the next cue's line starts 0.5 s before the phase
    /// ends, and a breath whose end the coach covers is not counted (BreathShapeTests).
    static func softBreathing(_ windows: [BreathingWindow], leadIn: [(Double, Double)], seconds: Double,
                              tail: Double = 0.5) -> [Float] {
        let breaths = leadIn + windows.map { ($0.start + 0.3, $0.end - tail) }
        return RoomNoise.wandering(seconds: seconds, sigmaDB: 0, seed: 5, breaths: breaths, breathGain: 3)
    }

    /// The quiet level `samples` give the detector (the lead-in only), as `litWindows` feeds it.
    static func quietLevel(_ samples: [Float]) -> Float? {
        var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for p in follower.add(samples, startingAt: 0) where p.t >= 0.25 && p.t < 3 { detector.add(p) }
        return detector.baseline
    }

    /// One settling breath during "Get comfortable" (0.3 s to 2.5 s), then a soft breath in every phase.
    /// Before the fix: no phase lit at any pace, because the quiet level came out at about 2.7 times the room.
    @Test func aSettlingBreathInTheLeadInDoesNotHideTheSoftBreathsAfterIt() {
        for pace in BreathingPace.allCases {
            let windows = Self.windows(for: pace)
            let samples = Self.softBreathing(windows, leadIn: [(0.3, 2.5)], seconds: 124)
            let quiet = Self.quietLevel(samples) ?? 0
            #expect(Self.litWindows(samples, pace) == windows.count,
                    "\(pace): \(Self.litWindows(samples, pace)) of \(windows.count) lit, quiet level \(quiet / 0.001)x the room")
        }
    }

    /// Already breathing when Start is tapped: the microphone opens mid-breath, then a whole breath, with only two
    /// short pauses (about a second in all) at the turns, straight on into the Standard phases.
    @Test func breathingAlreadyGoingWhenTheMicrophoneOpensIsFoundInEveryPhase() {
        let windows = Self.windows(for: .standard)
        let leadIn = [(0.0, 0.9), (1.4, 2.6)]                      // the end of one breath, then a whole one
        let samples = Self.softBreathing(windows, leadIn: leadIn, seconds: 124)
        #expect(Self.litWindows(samples, .standard) == windows.count,
                "\(Self.litWindows(samples, .standard)) of \(windows.count) lit")
    }

    /// The quiet level is the room, not the breathing: with a breath in the lead-in it stays within 1.3 times the
    /// room's own level (before the fix: about 2.7 times), and with no breath it is the room's level as before.
    @Test func theQuietLevelIsTheRoomEvenWhenTheLeadInHasABreath() {
        let windows = Self.windows(for: .standard)
        let withBreath = Self.quietLevel(Self.softBreathing(windows, leadIn: [(0.3, 2.5)], seconds: 6)) ?? 0
        let without = Self.quietLevel(Self.softBreathing(windows, leadIn: [], seconds: 6)) ?? 0
        #expect(withBreath < 0.0013, "quiet level \(withBreath / 0.001)x the room")
        #expect(abs(without - 0.001) < 0.0001, "quiet level \(without / 0.001)x the room")
    }

    /// The earlier fix stays: digital silence, faint hiss, a steady room and a loud steady fan, from the lead-in on,
    /// never light the sign at any pace, and no phase counts as having breathing.
    @Test func aSilentRoomAndSteadyNoiseStillNeverLightTheSign() {
        for level in [0.0, 0.0002, 0.001, 0.01] {
            var generator = RoomNoise.Generator(state: 21)
            let samples = (0..<Int(124 * RoomNoise.sampleRate)).map { _ in Float(generator.normal() * level) }
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let points = follower.add(samples, startingAt: 0).filter { $0.t >= 0.25 }
            for pace in BreathingPace.allCases {
                #expect(Self.litWindows(samples, pace) == 0, "\(pace), level \(level)")
                var detector = BreathingActivityDetector(leadInSeconds: 3)
                let plan = BreathingPlan(pace: pace)
                var signOn = 0
                for p in points where p.t < plan.totalSeconds {
                    detector.add(p)
                    if let window = plan.detectionWindow(at: p.t), detector.isActive(in: window, at: p.t) { signOn += 1 }
                }
                #expect(signOn == 0, "\(pace), level \(level): the sign lit \(signOn) times")
            }
        }
    }

    /// The quiet level now leans on the lead-in's quietest moments, so one odd dip there (a glitch, a door closing
    /// off a sound) must not make an ordinary room count as breathing.
    @Test func oneDipInTheLeadInDoesNotMakeTheRoomCountAsBreathing() {
        for seed in [UInt64(1), 2, 3] {
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let room = RoomNoise.wandering(seconds: 124, sigmaDB: 1.5, seed: seed)
            var detector = BreathingActivityDetector(leadInSeconds: 3)
            var lit = 0
            var next = 0
            let points = follower.add(room, startingAt: 0).filter { $0.t >= 0.25 }
            for window in Self.windows(for: .standard) {
                while next < points.count, points[next].t < window.end {
                    let p = points[next]
                    detector.add(abs(p.t - 1.5) < 0.01 ? Point(t: p.t, rms: 0, envelope: p.envelope * 0.3) : p)
                    next += 1
                }
                if detector.activityDetected(in: window) { lit += 1 }
            }
            #expect(lit == 0, "seed \(seed): \(lit) of 40 lit")
        }
    }
}

/// Audio-like samples for a room with nobody breathing, made from a fixed seed so every run is the same.
nonisolated enum RoomNoise {
    static let sampleRate = 8_000.0

    /// SplitMix64: small, fast and the same on every machine.
    struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func uniform() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
        /// Standard normal (Box-Muller).
        mutating func normal() -> Double {
            let u = max(uniform(), 1e-12), v = uniform()
            return (-2 * log(u)).squareRoot() * cos(2 * Double.pi * v)
        }
    }

    /// Hiss at 0.001 (about -60 dB, the iPhone 11's quiet level in the spike) times a level that rises and falls by
    /// 2 dB every 7 s, starting at its quietest.
    static func cyclingFan(seconds: Double, seed: UInt64) -> [Float] {
        var generator = Generator(state: seed)
        let count = Int(seconds * sampleRate)
        return (0..<count).map { i in
            let t = Double(i) / sampleRate
            let gain = pow(10, -2 * cos(2 * Double.pi * t / 7) / 20)
            return Float(generator.normal() * 0.001 * gain)
        }
    }

    /// Hiss at 0.001 whose level in dB wanders at random (spread `sigmaDB`, changing over about a second). In each
    /// (start, end) of `breaths` a breath-like sound `breathGain` times 0.001 is added.
    static func wandering(seconds: Double, sigmaDB: Double, seed: UInt64,
                          breaths: [(Double, Double)] = [], breathGain: Double = 0) -> [Float] {
        var generator = Generator(state: seed)
        let count = Int(seconds * sampleRate)
        let block = Int(sampleRate / 100)                                   // the level moves every 10 ms
        let step = 0.01, tau = 1.0
        let keep = exp(-step / tau), push = sigmaDB * (1 - keep * keep).squareRoot()
        var levelDB = 0.0
        var samples = [Float]()
        samples.reserveCapacity(count)
        var i = 0
        while i < count {
            levelDB = keep * levelDB + push * generator.normal()
            let gain = pow(10, levelDB / 20)
            for _ in 0..<block where i < count {
                let t = Double(i) / sampleRate
                let breathing = breaths.contains { t >= $0.0 && t < $0.1 }
                let room = generator.normal() * 0.001 * gain
                let breath = breathing ? generator.normal() * 0.001 * breathGain : 0
                samples.append(Float(room + breath))
                i += 1
            }
        }
        return samples
    }
}

/// A microphone that never touches the hardware.
final class FakeBreathingMicrophone: BreathingMicrophoneControlling {
    var startCount = 0
    var stopCount = 0
    var failToStart = false
    var isOn = false
    func start(onPoints: @escaping @Sendable ([MicBreathEnvelopeFollower.Point]) -> Void) throws {
        startCount += 1
        if failToStart { throw MicBreathMicrophone.Failure.noInput }
        isOn = true
    }
    func stop() {
        stopCount += 1
        isOn = false
    }
}

final class FakeBreathingPermission: BreathingMicPermissionProviding {
    var current: BreathingMicPermission
    var answer: Bool
    var requestCount = 0
    init(_ current: BreathingMicPermission, answer: Bool = false) {
        self.current = current
        self.answer = answer
    }
    func request() async -> Bool {
        requestCount += 1
        current = answer ? .granted : .denied
        return answer
    }
}

final class FakeBreathingNow {
    var date = Date(timeIntervalSince1970: 10_000)
    func advance(_ seconds: Double) { date = date.addingTimeInterval(seconds) }
}

@MainActor
struct BreathingSessionModelTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    static func make(_ permission: FakeBreathingPermission, _ mic: FakeBreathingMicrophone? = nil,
                     _ now: FakeBreathingNow = FakeBreathingNow()) -> BreathingSessionModel {
        BreathingSessionModel(microphone: mic ?? FakeBreathingMicrophone(), permission: permission, now: { now.date })
    }

    @Test func micIsOffByDefaultAndTheTimerRunsWithoutAnyPermission() {
        let mic = FakeBreathingMicrophone()
        let permission = FakeBreathingPermission(.undetermined)
        let now = FakeBreathingNow()
        let model = Self.make(permission, mic, now)
        #expect(!model.micAssistOn)
        model.start()
        #expect(model.status == .running)
        now.advance(4); _ = model.tick()
        #expect(model.phase == .breatheIn(1))
        #expect(mic.startCount == 0)
        #expect(permission.requestCount == 0)                               // never asked unless chosen
    }

    @Test func choosingDetectionFirstShowsTheExplanationNotTheSystemPrompt() async {
        let permission = FakeBreathingPermission(.undetermined, answer: true)
        let model = Self.make(permission)
        model.setMicAssist(true)
        #expect(model.showMicExplainer)
        #expect(!model.micAssistOn)
        #expect(permission.requestCount == 0)
        await model.confirmMicExplainer()
        #expect(permission.requestCount == 1)
        #expect(model.micAssistOn)
        #expect(!model.showMicExplainer)
    }

    @Test func notNowLeavesTheMicrophoneOffAndNeverAsks() {
        let permission = FakeBreathingPermission(.undetermined, answer: true)
        let model = Self.make(permission)
        model.setMicAssist(true)
        model.declineMicExplainer()
        #expect(!model.micAssistOn)
        #expect(!model.showMicExplainer)
        #expect(permission.requestCount == 0)
    }

    @Test func deniedPermissionFallsBackToTheTimerWithAGentleNote() async {
        let mic = FakeBreathingMicrophone()
        let now = FakeBreathingNow()
        // Refused at the system prompt.
        let refused = FakeBreathingPermission(.undetermined, answer: false)
        let model = Self.make(refused, mic, now)
        model.setMicAssist(true)
        await model.confirmMicExplainer()
        #expect(!model.micAssistOn)
        #expect(model.micNotice == .denied)
        model.start()
        now.advance(7); _ = model.tick()
        #expect(model.status == .running)
        #expect(model.phase == .breatheOut(1))
        #expect(mic.startCount == 0)
        // Already denied earlier: no explanation, no prompt, same note.
        let denied = FakeBreathingPermission(.denied)
        let second = Self.make(denied)
        second.setMicAssist(true)
        #expect(!second.showMicExplainer)
        #expect(!second.micAssistOn)
        #expect(second.micNotice == .denied)
        #expect(denied.requestCount == 0)
    }

    @Test func theMicrophoneRunsOnlyWhileTheExerciseRuns() {
        let mic = FakeBreathingMicrophone()
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), mic, now)
        model.setMicAssist(true)
        #expect(model.micAssistOn)
        #expect(mic.startCount == 0)                                         // not before Start
        model.start()
        #expect(mic.isOn && model.micActive)
        model.pause()
        #expect(!mic.isOn && !model.micActive)
        model.resume()
        #expect(mic.isOn && model.micActive)
        #expect(mic.startCount == 2)
        model.end()
        #expect(!mic.isOn && !model.micActive)
        #expect(model.status == .setup)
        // Running to the end stops it too.
        model.start()
        #expect(mic.isOn)
        now.advance(200); _ = model.tick()
        #expect(model.status == .finished)
        #expect(!mic.isOn && !model.micActive)
    }

    @Test func turningDetectionOffMidExerciseStopsTheMicrophoneAndKeepsTheTimer() {
        let mic = FakeBreathingMicrophone()
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), mic, now)
        model.setMicAssist(true)
        model.start()
        now.advance(4); _ = model.tick()
        model.setMicAssist(false)
        #expect(!mic.isOn && !model.micActive)
        #expect(model.status == .running)
        now.advance(3); _ = model.tick()
        #expect(model.phase == .breatheOut(1))
    }

    @Test func aMicrophoneThatCannotStartLeavesTheTimerRunning() {
        let mic = FakeBreathingMicrophone()
        mic.failToStart = true
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), mic, now)
        model.setMicAssist(true)
        model.start()
        #expect(model.status == .running)
        #expect(!model.micActive)
        #expect(model.micNotice == .unavailable)
        now.advance(4); _ = model.tick()
        #expect(model.phase == .breatheIn(1))
    }

    /// 2026-12-11: nothing judged no longer counts, but a microphone that could not start is a different case. The
    /// screen told the user "The microphone isn't available right now, so Breathing uses the timer only.", so the
    /// session counts on the timer, as with detection off.
    @Test func aMicrophoneThatCannotStartCountsOnTheTimerAsTheNoticeSays() {
        let mic = FakeBreathingMicrophone()
        mic.failToStart = true
        let now = FakeBreathingNow(), defaults = BreathingCompletionTests.defaults()
        let model = BreathingSessionModel(microphone: mic, permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: FakeBreathingCoachVoice(), defaults: defaults, now: { now.date })
        model.setMicAssist(true)
        model.start()
        #expect(model.micNotice == .unavailable)
        now.advance(model.plan.totalSeconds + 1); _ = model.tick()
        #expect(model.status == .finished)
        #expect(model.sessionCounted)
        #expect(model.streakDays == 1)
    }

    @Test func soundNeverChangesTheTimer() {
        // Same clock, one model hears loud breathing all the way, one hears nothing: same phases, same cues.
        let quietNow = FakeBreathingNow(), loudNow = FakeBreathingNow()
        let quiet = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), quietNow)
        let loud = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), loudNow)
        loud.setMicAssist(true)
        quiet.start(); loud.start()
        var micT = 0.0
        var step = 0
        while quiet.status == .running {
            quietNow.advance(0.1); loudNow.advance(0.1); step += 1
            let points = (0..<2).map { i -> Point in
                let t = micT + Double(i) * 0.05
                return Point(t: t, rms: 0, envelope: step % 30 < 15 ? 0.2 : 0.001)
            }
            micT += 0.1
            loud.receive(points)
            let a = quiet.tick(), b = loud.tick()
            #expect(a == b)
            #expect(quiet.phase == loud.phase)
            #expect(quiet.elapsed == loud.elapsed)
        }
        #expect(loud.status == .finished)
        #expect(step >= 150)                                                 // 15 s: 3 s lead-in, 12 s of breaths
    }

    @Test func breathingActivityIsShownOnlyWhileTheMicrophoneIsOnAndForASecondAfterEachBreath() {
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        var micT = 0.0
        func feed(seconds: Double, envelope: Float) {
            var left = seconds
            while left > 1e-9 {
                now.advance(0.05)
                model.receive([Point(t: micT, rms: envelope, envelope: envelope)])
                micT += 0.05
                left -= 0.05
                _ = model.tick()
            }
        }
        feed(seconds: 3.05, envelope: 0.01)                                  // the lead-in: quiet
        #expect(model.phase == .breatheIn(1))
        #expect(!model.activityDetected)
        feed(seconds: 1, envelope: 0.01)
        #expect(!model.activityDetected)                                     // nothing yet, and no complaint
        feed(seconds: 1, envelope: 0.05)                                     // breathing sound
        #expect(!model.activityDetected)                                     // 2026-12-11: not until it ends
        feed(seconds: 0.1, envelope: 0.01)                                   // the breath ends
        #expect(model.activityDetected)
        feed(seconds: 0.9, envelope: 0.01)                                   // into "Breathe out"
        #expect(model.phase == .breatheOut(1))
        // 2026-12-21 (Joel's 231402): the sign stays on for its second across the turn (it was cut off here before)...
        #expect(model.activityDetected)
        feed(seconds: 0.2, envelope: 0.01)
        #expect(!model.activityDetected)                                     // ...and then goes off
        feed(seconds: 0.8, envelope: 0.05)                                   // a breath out
        feed(seconds: 0.1, envelope: 0.01)
        #expect(model.phase == .breatheOut(1))
        #expect(model.activityDetected)
        model.pause()
        #expect(!model.activityDetected)
    }

    // MARK: "Sorry, your breathing was not detected properly, please try again." (Joel, 2026-12-07)
    // When: detection on, Standard or Slower, and a whole Breathe in or Breathe out phase passed with the
    // microphone on and no breathing activity in it. It shows from the end of that phase. It clears the moment
    // breathing activity is noticed again, and on Pause, End, the end of the session, a new Start, or turning
    // detection off. Never mid-phase (the phase may still bring a breath), never for Natural (no in and out).

    /// Feeds one 50 ms microphone value per clock step and ticks, as the screen does.
    static func feeder(_ model: BreathingSessionModel, _ now: FakeBreathingNow) -> (Double, Float) -> Void {
        var micT = 0.0
        return { seconds, envelope in
            var left = seconds
            while left > 1e-9 {
                now.advance(0.05)
                model.receive([Point(t: micT, rms: envelope, envelope: envelope)])
                micT += 0.05
                left -= 0.05
                _ = model.tick()
            }
        }
    }

    @Test func theNotDetectedMessageShowsAfterAPhaseWithNoBreathingAndClearsWhenBreathingIsNoticed() {
        #expect(BreathingCopy.notDetected == "Sorry, your breathing was not detected properly, please try again.")
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        let feed = Self.feeder(model, now)
        feed(3.05, 0.01)                                                     // quiet lead-in
        #expect(model.phase == .breatheIn(1))
        #expect(!model.breathNotDetected)
        feed(2.5, 0.01)                                                      // still inside Breathe in: no message yet
        #expect(model.phase == .breatheIn(1))
        #expect(!model.breathNotDetected)
        feed(0.5, 0.01)                                                      // Breathe in ended with nothing heard
        #expect(model.phase == .breatheOut(1))
        #expect(model.breathNotDetected)
        feed(0.5, 0.05)                                                      // a breath (2026-12-11: noticed once it ends)
        feed(0.1, 0.01)
        #expect(model.activityDetected)                                      // breathing noticed: the message goes
        #expect(!model.breathNotDetected)
        feed(2.4, 0.01)                                                      // Breathe out had breathing
        #expect(model.phase == .breatheIn(2))
        #expect(!model.breathNotDetected)
        feed(3, 0.01)                                                        // Breathe in 2: nothing heard
        #expect(model.phase == .breatheOut(2))
        #expect(model.breathNotDetected)
        model.pause()
        #expect(!model.breathNotDetected)
    }

    /// Joel, 2026-12-07: the sign must clear when breathing stops, not stay on to the end of the phase. A phase
    /// that had breathing still brings no message at its end.
    @Test func theSignClearsWhenBreathingStopsAndThatPhaseBringsNoMessage() {
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        let feed = Self.feeder(model, now)
        feed(3.25, 0.01)                                                     // quiet lead-in, into Breathe in 1
        feed(1, 0.05)                                                        // a breath
        feed(0.1, 0.01)                                                      // it ends: the sign lights (2026-12-11)
        #expect(model.activityDetected)
        feed(1.15, 0.01)                                                     // breathing stopped, same phase
        #expect(model.phase == .breatheIn(1))
        #expect(!model.activityDetected)
        feed(0.6, 0.01)                                                      // Breathe in 1 ends
        #expect(model.phase == .breatheOut(1))
        #expect(!model.breathNotDetected)                                    // it had breathing
    }

    // MARK: The coach's voice in the microphone (option B, Joel 2026-12-08)
    // The coach speaks with detection on, so the microphone hears the speaker. While the coach speaks (from the
    // engine's "speaking" to its "done" plus a short echo tail), what the microphone hears is ignored: it can't light
    // the sign and doesn't count towards the quiet level. The speech engine's callbacks are driven by hand here.

    static func feedWithCoach(_ model: BreathingSessionModel, _ now: FakeBreathingNow, _ micT: inout Double,
                              seconds: Double, envelope: Float, check: (BreathingSessionModel) -> Void = { _ in }) {
        var left = seconds
        while left > 1e-9 {
            now.advance(0.05)
            model.receive([Point(t: micT, rms: envelope, envelope: envelope)])
            micT += 0.05
            left -= 0.05
            _ = model.tick()
            check(model)
        }
    }

    @Test func theCoachsVoiceAloneNeverLightsTheSign() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: BreathingCoachTests.defaults(), now: { now.date })
        model.setMicAssist(true)
        model.start()
        var micT = 0.0
        let neverLit: (BreathingSessionModel) -> Void = { #expect(!$0.activityDetected, "lit at \($0.elapsed)") }
        Self.feedWithCoach(model, now, &micT, seconds: 2.5, envelope: 0.01, check: neverLit)   // quiet lead-in
        voice.onSpeakingChange?(true)                                                     // "Breathe in, 3 seconds"
        Self.feedWithCoach(model, now, &micT, seconds: 1.5, envelope: 0.2, check: neverLit)    // loud in the mic
        voice.onSpeakingChange?(false)
        Self.feedWithCoach(model, now, &micT, seconds: 1.5, envelope: 0.01, check: neverLit)
        voice.onSpeakingChange?(true)                                                     // "Breathe out, 3 seconds"
        Self.feedWithCoach(model, now, &micT, seconds: 1.5, envelope: 0.2, check: neverLit)
        voice.onSpeakingChange?(false)
        Self.feedWithCoach(model, now, &micT, seconds: 2.1, envelope: 0.01, check: neverLit)
        #expect(model.phase == .breatheIn(2))
    }

    /// The voice during the lead-in doesn't raise the quiet level, so a soft breath (3x the room) right after a short
    /// coach line still lights the sign.
    @Test func aRealBreathJustAfterAShortCoachLineStillLightsTheSign() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: BreathingCoachTests.defaults(), now: { now.date })
        model.setMicAssist(true)
        model.start()
        var micT = 0.0
        Self.feedWithCoach(model, now, &micT, seconds: 2.5, envelope: 0.01)          // quiet lead-in
        voice.onSpeakingChange?(true)                                            // a short line, 2.5 s to 3.5 s
        Self.feedWithCoach(model, now, &micT, seconds: 1, envelope: 0.2)
        voice.onSpeakingChange?(false)
        Self.feedWithCoach(model, now, &micT, seconds: 0.5, envelope: 0.01)          // the echo tail and a moment
        #expect(!model.activityDetected)
        Self.feedWithCoach(model, now, &micT, seconds: 0.6, envelope: 0.03)          // a soft breath, 4.0 s to 4.6 s
        Self.feedWithCoach(model, now, &micT, seconds: 0.1, envelope: 0.01)          // it ends (2026-12-11)
        #expect(model.phase == .breatheIn(1))
        #expect(model.activityDetected)
    }

    /// Joel's iPhone 11 run, 2026-12-10 (Standard, Alex, detection on, breathing): "not detected" after the first
    /// Breathe out, gone by the third phase. The first Breathe in and Breathe out are announced with long lines
    /// ("Breathe in, 3 seconds", about 1.9 s), and what the microphone hears while the coach speaks is ignored, so
    /// most of those two 3 s phases was never listened to; the later lines are short. A breath in the ignored part
    /// must not bring the message: a phase that was mostly not listened to is not judged.
    @Test func aPhaseMostlyUnderTheCoachsLongFirstLineIsNotJudgedAsNoBreathing() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: BreathingCoachTests.defaults(), now: { now.date })
        model.setMicAssist(true)
        model.start()
        // Coach lines on the session clock: long first two, short after. Breaths: soft (3x the room), 1.5 s from
        // each phase's start in the first two (under the long lines); in the last two, 1.5 s from just after the
        // short line and its echo (2026-12-11: a breath whose start the coach covered is not counted; see
        // BreathShapeTests and aBreathStartingUnderEveryCoachLineIsNotCounted).
        let speech: [(Double, Double)] = [(2.5, 4.4), (5.5, 7.4), (8.5, 9.3), (11.5, 12.3)]
        let breaths: [(Double, Double)] = [(3, 4.5), (6, 7.5), (9.8, 11.3), (12.8, 14.3)]
        var sawMessage = false
        var step = 0
        while model.status == .running {
            let t = Double(step) * 0.05
            for (start, end) in speech {
                if abs(t - start) < 0.025 { voice.onSpeakingChange?(true) }
                if abs(t - end) < 0.025 { voice.onSpeakingChange?(false) }
            }
            let soft = breaths.contains { t >= $0.0 && t < $0.1 }
            now.advance(0.05)
            let level: Float = soft ? 0.03 : 0.01
            model.receive([BreathingSessionModelTests.Point(t: t + 0.05, rms: level, envelope: level)])
            _ = model.tick()
            if model.breathNotDetected && model.status == .running { sawMessage = true }
            step += 1
        }
        #expect(!sawMessage)
        #expect(model.sessionCounted)
    }

    /// The known cost of breath-only detection (Joel, 2026-12-11), pinned so it is a choice, not an accident: a steady
    /// breath that starts while the coach is speaking and never dips can't be told from the coach's own echo (Joel's
    /// no-breathing run had exactly such a tail after a coach line), so it is not counted. Real breathing dips and
    /// rises again within a phase (BreathDetectFixtures' breathing run), which is what lets it through on the device.
    @Test func aBreathStartingUnderEveryCoachLineIsNotCounted() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: BreathingCoachTests.defaults(), now: { now.date })
        model.setMicAssist(true)
        model.start()
        let speech: [(Double, Double)] = [(2.5, 4.4), (5.5, 7.4), (8.5, 9.3), (11.5, 12.3)]
        let breaths: [(Double, Double)] = [(3, 4.5), (6, 7.5), (9, 10.5), (12, 13.5)]
        var step = 0
        while model.status == .running {
            let t = Double(step) * 0.05
            for (start, end) in speech {
                if abs(t - start) < 0.025 { voice.onSpeakingChange?(true) }
                if abs(t - end) < 0.025 { voice.onSpeakingChange?(false) }
            }
            let soft = breaths.contains { t >= $0.0 && t < $0.1 }
            now.advance(0.05)
            let level: Float = soft ? 0.03 : 0.01
            model.receive([BreathingSessionModelTests.Point(t: t + 0.05, rms: level, envelope: level)])
            _ = model.tick()
            step += 1
        }
        #expect(model.heardPhases == 2)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
    }

    @Test func theNotDetectedMessageNeverShowsWithDetectionOffOrForNatural() {
        for (pace, micOn) in [(BreathingPace.standard, false), (.slower, false), (.natural, true), (.natural, false)] {
            let now = FakeBreathingNow()
            let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
            model.pace = pace
            model.setMicAssist(micOn)
            model.start()
            let feed = Self.feeder(model, now)
            while model.status == .running {
                feed(0.5, 0.01)                                              // nothing but a quiet room
                if model.status == .running {
                    #expect(!model.breathNotDetected, "\(pace), mic \(micOn), at \(model.elapsed)")
                }
            }
            // Option A (2026-12-08): at the end, a silent session with detection on does not count and the message
            // shows on the finished screen, Natural included. With detection off it never shows.
            #expect(model.breathNotDetected == micOn, "\(pace), mic \(micOn), finished")
        }
    }

    @Test func theNotDetectedMessageClearsOnTurningDetectionOffEndFinishAndANewStart() {
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        var feed = Self.feeder(model, now)
        feed(6.05, 0.01)
        #expect(model.breathNotDetected)
        model.setMicAssist(false)                                            // detection off mid-session
        #expect(!model.breathNotDetected)
        model.end()
        model.setMicAssist(true)
        model.start()
        feed = Self.feeder(model, now)
        feed(6.05, 0.01)
        #expect(model.breathNotDetected)
        model.end()                                                          // End
        #expect(!model.breathNotDetected)
        model.start()
        feed = Self.feeder(model, now)
        while model.status == .running { feed(0.05, 0.01) }                  // a whole silent session
        #expect(model.status == .finished)
        #expect(!model.sessionCounted)                                       // Option A (2026-12-08): it does not count
        #expect(model.breathNotDetected)                                     // and the message stays on the end screen
        model.start()                                                        // a new Start begins clear
        #expect(!model.breathNotDetected)
    }

    /// A phase the microphone did not hear from its start (Resume mid-phase) is not judged.
    @Test func aPhaseInterruptedByPauseIsNotJudged() {
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        let feed = Self.feeder(model, now)
        feed(4, 0.01)                                                        // into Breathe in 1
        model.pause()
        now.advance(5)
        model.resume()
        feed(2.05, 0.01)                                                     // Breathe in 1 ends
        #expect(model.phase == .breatheOut(1))
        #expect(!model.breathNotDetected)
        feed(3, 0.01)                                                        // Breathe out 1: heard in full, nothing
        #expect(model.phase == .breatheIn(2))
        #expect(model.breathNotDetected)
    }

    /// The same silent-but-noisy room as BreathingActivityDetectorTests, through a whole session at each pace:
    /// the sign never lights, and for Standard and Slower the message says the breathing was not detected.
    @Test func aSilentButNoisyRoomNeverLightsTheSignAtAnyPace() {
        for pace in BreathingPace.allCases {
            let now = FakeBreathingNow()
            let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
            model.pace = pace
            model.setMicAssist(true)
            model.start()
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let points = follower.add(RoomNoise.cyclingFan(seconds: model.plan.totalSeconds + 1, seed: 1), startingAt: 0)
            var lit = 0
            var sawMessage = false
            for point in points where model.status == .running {
                now.advance(0.05)
                model.receive([point])
                _ = model.tick()
                if model.activityDetected { lit += 1 }
                if model.breathNotDetected && model.status == .running { sawMessage = true }
            }
            #expect(model.status == .finished, "\(pace)")
            #expect(lit == 0, "\(pace): lit for \(lit) ticks with nobody breathing")
            #expect(sawMessage == (pace != .natural), "\(pace): during the session")
            // Option A (2026-12-08): nobody breathed, so the session does not count and the message ends it.
            #expect(!model.sessionCounted, "\(pace)")
            #expect(model.breathNotDetected, "\(pace): at the end")
        }
    }

    /// Joel's iPhone 11 test of 175deb4, 2026-12-08, through the whole model as the screen runs it: someone breathing
    /// softly (3x the room) from "Get comfortable" on. The sign lights in every Breathe in and Breathe out, and the
    /// "not detected" message never shows. Before the fix: the sign never lit and the message showed after each phase.
    @Test func softBreathingFromTheLeadInLightsTheSignInEveryPhase() {
        let now = FakeBreathingNow()
        let model = Self.make(FakeBreathingPermission(.granted), FakeBreathingMicrophone(), now)
        model.setMicAssist(true)
        model.start()
        let windows = BreathingActivityDetectorTests.windows(for: .standard, seconds: 12)
        let samples = BreathingActivityDetectorTests.softBreathing(windows, leadIn: [(0.3, 2.5)],
                                                                   seconds: model.plan.totalSeconds + 1)
        var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
        var litPhases: [BreathingPhase] = []
        var sawMessage = false
        for point in follower.add(samples, startingAt: 0) where model.status == .running {
            now.advance(0.05)
            model.receive([point])
            _ = model.tick()
            if model.activityDetected, litPhases.last != model.phase { litPhases.append(model.phase) }
            if model.breathNotDetected { sawMessage = true }
        }
        #expect(model.status == .finished)
        #expect(litPhases == [.breatheIn(1), .breatheOut(1), .breatheIn(2), .breatheOut(2)])
        #expect(!sawMessage)
    }

    /// Joel, 2026-12-07: the detection change must not touch anything else. Three models on the same clock with
    /// Alex picked and the voice on: detection off, detection on in a silent-but-noisy room, and detection on with
    /// loud breathing all the way. The timer and its phases, the cues, the session clock, the circle, the airflow,
    /// the 3D lungs and the video are identical in all three; the coach says exactly the same in the two
    /// detection-on models (silent with the microphone on, as before). Only the sign and the message differ.
    /// 2026-12-08 (quiet level from the lead-in's quiet moments): a fourth model hears soft breathing from the
    /// lead-in on, the case that fix changed, and its sign does light; everything else still matches.
    @Test func detectionNeverChangesTheTimerCuesCoachVideoLungsOrFigure() {
        #expect(BreathingPlan.leadInSeconds == 3)
        #expect(BreathingPlan.cueLeadSeconds == 0.5)
        #expect([BreathingPlan(pace: .standard), BreathingPlan(pace: .slower), BreathingPlan(pace: .natural)]
                    .map(\.totalSeconds) == [15, 11, 123])
        #expect(BreathingFigure.videoFileName == "Jabe_breath_cloud.mp4")
        for pace in BreathingPace.allCases {
            let nows = [FakeBreathingNow(), FakeBreathingNow(), FakeBreathingNow(), FakeBreathingNow()]
            let voices = [FakeBreathingCoachVoice(), FakeBreathingCoachVoice(), FakeBreathingCoachVoice(),
                          FakeBreathingCoachVoice()]
            let models = (0..<4).map { i in
                BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                      route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                      coachVoice: voices[i],
                                      defaults: UserDefaults(suiteName: "detection-invariance-\(UUID().uuidString)") ?? .standard,
                                      now: { nows[i].date })
            }
            for (i, model) in models.enumerated() {
                model.pace = pace
                model.pickCoach(.alex)
                model.setMicAssist(i > 0)
                model.start()
            }
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let room = follower.add(RoomNoise.cyclingFan(seconds: models[0].plan.totalSeconds + 1, seed: 1), startingAt: 0)
            var breathFollower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let size = pace.phaseSeconds ?? BreathingPlan.naturalWindowSeconds
            let breathing = breathFollower.add(BreathingActivityDetectorTests.softBreathing(
                BreathingActivityDetectorTests.windows(for: pace, seconds: models[0].plan.totalSeconds - 3)
                    .filter { $0.end - $0.start == size }, leadIn: [(0.3, 2.5)],
                seconds: models[0].plan.totalSeconds + 1, tail: 1), startingAt: 0)
            var breathingLit = 0
            var step = 0
            while models[0].status == .running {
                nows.forEach { $0.advance(0.05) }
                let t = Double(step + 1) * 0.05
                if step < room.count { models[1].receive([room[step]]) }
                models[2].receive([Point(t: t, rms: 0.2, envelope: 0.2)])
                if step < breathing.count { models[3].receive([breathing[step]]) }
                step += 1
                let due = models.map { $0.tick() }
                voices[3].onSpeakingChange?(false)          // the fake never finishes a line; end each one at once
                if models[3].activityDetected { breathingLit += 1 }
                #expect(due[0] == due[1] && due[1] == due[2] && due[2] == due[3], "\(pace) cues at \(t)")
                for model in models.dropFirst() {
                    #expect(model.status == models[0].status)
                    #expect(model.elapsed == models[0].elapsed)
                    #expect(model.phase == models[0].phase)
                    #expect(BreathingDisplay(plan: model.plan, elapsed: model.elapsed, reduceMotion: false)
                            == BreathingDisplay(plan: models[0].plan, elapsed: models[0].elapsed, reduceMotion: false))
                    #expect(model.airflow(reduceMotion: false) == models[0].airflow(reduceMotion: false))
                    #expect(model.lungsAir(reduceMotion: false) == models[0].lungsAir(reduceMotion: false))
                    #expect(BreathingFigure.videoTime(plan: model.plan, elapsed: model.elapsed)
                            == BreathingFigure.videoTime(plan: models[0].plan, elapsed: models[0].elapsed))
                    #expect(BreathingFigure.videoPlays(plan: model.plan, elapsed: model.elapsed,
                                                       running: model.status == .running, reduceMotion: false)
                            == BreathingFigure.videoPlays(plan: models[0].plan, elapsed: models[0].elapsed,
                                                          running: models[0].status == .running, reduceMotion: false))
                }
            }
            #expect(models.allSatisfy { $0.status == .finished }, "\(pace)")
            // Models 1 and 2's fake coach never ends a line, so after the first cue everything they hear is set aside
            // as the coach's voice and nothing is judged. Until 2026-12-11 the timer then decided and they counted;
            // now nothing judged means no breathing heard (Joel), so they do not. Detection off always counts.
            // (Silent vs breathing sessions: BreathingCompletionTests.)
            #expect(models[0].sessionCounted, "\(pace)")
            #expect(!models[1].sessionCounted && !models[2].sessionCounted, "\(pace)")
            // The coach says the same cue lines in all three; only a session that counts adds the closing line.
            let cueLines = voices.map { $0.said.filter { $0 != BreathingCoachScript.closingLine } }
            #expect(cueLines[1] == cueLines[2] && cueLines[2] == cueLines[3], "\(pace): the coach")
            #expect(!voices[0].said.isEmpty, "\(pace): with detection off the coach speaks the cues")
            #expect(breathingLit > 0, "\(pace): the soft breathing never lit the sign")
        }
    }
}

// MARK: - Breathing streak (restored from round 3, 2026-12-08)
// One completed session per calendar day; the next day adds one; a missed day starts again at 1. Separate from the
// mood check-in streak (StreakManager, mm_ keys). Saved on the device only, under four plain keys of its own.

struct BreathingStreakTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .current
        return c
    }

    private func day(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso + "T10:00:00Z") ?? .distantPast
    }

    @Test func firstSessionStartsAtOne() {
        let s = BreathingStreak.record(.empty, on: day("2026-11-16"), calendar: calendar)
        #expect(s == BreathingStreak.State(current: 1, longest: 1, totalDays: 1, lastDay: "2026-11-16"))
    }

    @Test func secondSessionSameDayCountsOnce() {
        let first  = BreathingStreak.record(.empty, on: day("2026-11-16"), calendar: calendar)
        let second = BreathingStreak.record(first, on: day("2026-11-16"), calendar: calendar)
        #expect(second == first)
    }

    @Test func nextDayAddsOne() {
        let first  = BreathingStreak.record(.empty, on: day("2026-11-16"), calendar: calendar)
        let next   = BreathingStreak.record(first, on: day("2026-11-17"), calendar: calendar)
        #expect(next.current == 2)
        #expect(next.longest == 2)
        #expect(next.totalDays == 2)
    }

    @Test func missedDayResetsToOneButKeepsLongestAndTotal() {
        let state = BreathingStreak.State(current: 5, longest: 5, totalDays: 9, lastDay: "2026-11-16")
        let after = BreathingStreak.record(state, on: day("2026-11-18"), calendar: calendar)
        #expect(after == BreathingStreak.State(current: 1, longest: 5, totalDays: 10, lastDay: "2026-11-18"))
    }

    @Test func monthBoundaryIsStillTheNextDay() {
        let state = BreathingStreak.State(current: 3, longest: 3, totalDays: 3, lastDay: "2026-11-30")
        #expect(BreathingStreak.record(state, on: day("2026-12-01"), calendar: calendar).current == 4)
    }

    @Test func aClockThatWentBackwardsCountsNothing() {
        let state = BreathingStreak.State(current: 3, longest: 3, totalDays: 3, lastDay: "2026-11-30")
        #expect(BreathingStreak.record(state, on: day("2026-11-28"), calendar: calendar) == state)
    }

    @Test func streakShownBeforeASession() {
        let state = BreathingStreak.State(current: 5, longest: 8, totalDays: 12, lastDay: "2026-11-16")
        #expect(BreathingStreak.displayed(state, on: day("2026-11-16"), calendar: calendar) == 5)
        #expect(BreathingStreak.displayed(state, on: day("2026-11-17"), calendar: calendar) == 5)
        #expect(BreathingStreak.displayed(state, on: day("2026-11-18"), calendar: calendar) == 0)
        #expect(BreathingStreak.displayed(.empty, on: day("2026-11-18"), calendar: calendar) == 0)
    }

    @Test func milestonesAt7_14_21_30() {
        #expect(BreathingStreak.milestones == [7, 14, 21, 30])
        let six = BreathingStreak.State(current: 6, longest: 6, totalDays: 6, lastDay: "2026-11-16")
        let seven = BreathingStreak.record(six, on: day("2026-11-17"), calendar: calendar)
        #expect(BreathingStreak.newMilestone(before: six, after: seven) == 7)
        #expect(BreathingStreak.newMilestone(before: seven, after: seven) == nil)
    }

    /// Storage check (2026-12-08): four plain values (three Ints and one "yyyy-MM-dd" String), no Codable data, under
    /// keys that main never uses. main's saved data is mm_sessions and mm_journal (Codable), the mood streak
    /// (mm_currentStreak, mm_longestStreak, mm_lastCheckIn), mm_isPurchased, mm_firstLaunch and a few settings.
    @Test func savesUnderItsOwnKeysNotTheMoodStreakKeys() throws {
        let suite = "breathing-streak-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = BreathingStreak.State(current: 3, longest: 8, totalDays: 12, lastDay: "2026-11-16")
        BreathingStreak.save(state, to: defaults)
        #expect(BreathingStreak.load(from: defaults) == state)
        let written = defaults.persistentDomain(forName: suite)?.keys.sorted() ?? []
        #expect(written == ["breathingStreakCurrent", "breathingStreakLastDay", "breathingStreakLongest", "breathingStreakTotalDays"])
        #expect(written.allSatisfy { !$0.hasPrefix("mm_") })
        #expect(defaults.object(forKey: "breathingStreakCurrent") is Int)
        #expect(defaults.object(forKey: "breathingStreakLastDay") is String)
    }

    @Test func theStreakLineReadsLikeRoundThree() {
        #expect(BreathingCopy.streakLine(days: 0, badge: nil) == "🔥 Start your breathing streak today")
        #expect(BreathingCopy.streakLine(days: 1, badge: nil) == "🔥 1-day breathing streak")
        #expect(BreathingCopy.streakLine(days: 7, badge: 7) == "🔥 7-day breathing streak · 🏅 7-day badge")
    }
}

/// A completed Paced Breathing session counts for the streak (it was dropped when Paced Breathing replaced round 3).
@MainActor
struct BreathingStreakSessionTests {

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "BreathingStreakSessionTests-\(UUID().uuidString)") ?? .standard
    }

    static func make(_ now: FakeBreathingNow, _ defaults: UserDefaults, mic: Bool = false) -> BreathingSessionModel {
        // Fake voice, route and sound: the real speech voice is not needed here, and many of them created at once
        // in parallel tests crashed the simulator's TextToSpeech framework (2026-12-08).
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: FakeBreathingCoachVoice(), defaults: defaults, now: { now.date })
        model.setMicAssist(mic)
        return model
    }

    static func runToTheEnd(_ model: BreathingSessionModel, _ now: FakeBreathingNow) {
        model.start()
        now.advance(model.plan.totalSeconds + 1)
        _ = model.tick()
    }

    static func today(_ now: FakeBreathingNow) -> String { BreathingStreak.dayKey(now.date, calendar: .current) }

    @Test func aCompletedSessionCountsAndIsSavedOnTheDevice() {
        let now = FakeBreathingNow(), defaults = Self.defaults()
        let model = Self.make(now, defaults)
        #expect(model.streakDays == 0)
        Self.runToTheEnd(model, now)
        #expect(model.status == .finished)
        #expect(model.streakDays == 1)
        #expect(BreathingStreak.load(from: defaults)
                == BreathingStreak.State(current: 1, longest: 1, totalDays: 1, lastDay: Self.today(now)))
    }

    @Test func endingEarlyDoesNotCount() {
        let now = FakeBreathingNow(), defaults = Self.defaults()
        let model = Self.make(now, defaults)
        model.start()
        now.advance(5); _ = model.tick()
        model.end()
        #expect(model.streakDays == 0)
        #expect(BreathingStreak.load(from: defaults) == .empty)
    }

    @Test func twoSessionsTheSameDayCountOnceAndTheNextDayAddsOne() {
        let now = FakeBreathingNow(), defaults = Self.defaults()
        let model = Self.make(now, defaults)
        Self.runToTheEnd(model, now)
        Self.runToTheEnd(model, now)
        #expect(model.streakDays == 1)
        now.advance(86_400)
        let tomorrow = Self.make(now, defaults)                              // a new visit reads the saved streak
        #expect(tomorrow.streakDays == 1)
        Self.runToTheEnd(tomorrow, now)
        #expect(tomorrow.streakDays == 2)
        #expect(BreathingStreak.load(from: defaults).totalDays == 2)
    }

    /// With detection on, since 2026-12-11 (Joel) a session counts only if breathing was heard, so that model hears
    /// soft breathing in every phase.
    @Test func everyPaceCountsWithOrWithoutDetection() {
        for pace in BreathingPace.allCases {
            let now = FakeBreathingNow(), defaults = Self.defaults()
            let model = Self.make(now, defaults, mic: false)
            model.pace = pace
            Self.runToTheEnd(model, now)
            #expect(model.streakDays == 1, "\(pace), mic false")

            let onNow = FakeBreathingNow(), onDefaults = Self.defaults(), voice = FakeBreathingCoachVoice()
            let on = BreathingCompletionTests.make(onNow, onDefaults, voice, mic: true)
            on.pace = pace
            BreathingCompletionTests.run(on, onNow, voice,
                                         samples: BreathingCompletionTests.breathing(pace, inPhases: Set(0..<30)))
            #expect(on.streakDays == 1, "\(pace), mic true")
        }
    }

    @Test func reachingSevenDaysShowsTheSevenDayBadge() {
        let now = FakeBreathingNow(), defaults = Self.defaults()
        let yesterday = BreathingStreak.dayKey(now.date.addingTimeInterval(-86_400), calendar: .current)
        BreathingStreak.save(BreathingStreak.State(current: 6, longest: 6, totalDays: 6, lastDay: yesterday), to: defaults)
        let model = Self.make(now, defaults)
        #expect(model.streakDays == 6)
        #expect(model.newBadge == nil)
        Self.runToTheEnd(model, now)
        #expect(model.streakDays == 7)
        #expect(model.newBadge == 7)
        model.start()                                                        // the badge is for the session that earned it
        #expect(model.newBadge == nil)
    }

    @Test func aMissedDayShowsNoStreakUntilTheNextSession() {
        let now = FakeBreathingNow(), defaults = Self.defaults()
        let twoDaysAgo = BreathingStreak.dayKey(now.date.addingTimeInterval(-2 * 86_400), calendar: .current)
        BreathingStreak.save(BreathingStreak.State(current: 4, longest: 4, totalDays: 4, lastDay: twoDaysAgo), to: defaults)
        let model = Self.make(now, defaults)
        #expect(model.streakDays == 0)
        Self.runToTheEnd(model, now)
        #expect(model.streakDays == 1)
        #expect(BreathingStreak.load(from: defaults).longest == 4)
    }
}

struct BreathingCopyTests {
    /// Words the agreed design rules out: no deep or forced breathing, no holds, no scores or numbers on the
    /// sound, no telling anyone they breathed wrong, no inhale/exhale claims about what the mic heard, no
    /// medical claims.
    static let banned = ["deep", "hold", "score", "%", "wrong", "incorrect", "missed", "fail", "inhale", "exhale",
                         "loud", "decibel", "db ", "accura", "lag", "anxiety", "heart", "nervous system", "treat",
                         "therap", "diagnos", "cure", "medical", "lung"]

    @Test func noCopyBreaksTheWordingRules() {
        var all = BreathingCopy.all
        all += BreathingPace.allCases.flatMap { [$0.title, $0.summary] }
        all += [BreathingPhase.gettingReady, .breatheIn(1), .breatheOut(1), .natural, .finished].map(\.label)
        all += BreathingPlan(pace: .standard).cues.map(\.announcement)
        all += BreathingPlan(pace: .natural).cues.map(\.announcement)
        for text in all {
            for word in Self.banned {
                #expect(!text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }

    @Test func theSafetyLineSaysStopAnyTimeAndStopIfDizzy() {
        #expect(BreathingCopy.safety.contains("stop at any time"))
        #expect(BreathingCopy.safety.contains("dizzy"))
        #expect(BreathingCopy.explainerBody.contains("never saved or sent"))
        #expect(BreathingCopy.explainerBody.contains("on your iPhone"))
        #expect(BreathingCopy.detected == "Breathing activity detected")
    }

    /// Joel, 2026-12-07: the not-detected message is on screen only. It is never a cue, a VoiceOver announcement
    /// (those are the cues' announcements) or anything the coach says.
    @Test func theNotDetectedMessageIsNeverACueAnAnnouncementOrACoachLine() {
        #expect(BreathingCopy.all.contains(BreathingCopy.notDetected))          // so the wording rules check it
        for pace in BreathingPace.allCases {
            for cue in BreathingPlan(pace: pace).cues {
                #expect(!cue.announcement.contains(BreathingCopy.notDetected))
                #expect(!BreathingCoachScript.line(for: cue).contains(BreathingCopy.notDetected))
            }
        }
        #expect(!BreathingCoachScript.closingLine.contains(BreathingCopy.notDetected))
    }
}

// MARK: - Breathing rewards (Joel, 2026-12-08)
// 1. A milestone badge on the finished screen when a session reaches 7, 14, 21 or 30 days (BreathingStreak, unchanged).
// 2. A before-and-after mood check on the app's mood scale (MoodType and its 1-5 score), shown as a neutral line.
// Nothing new is saved, and neither changes the timer, cues, coach, video, figure, session length or detection.

@MainActor
struct BreathingRewardsTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    static func defaults() -> (UserDefaults, String) {
        let suite = "BreathingRewardsTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite) ?? .standard, suite)
    }

    static func make(_ now: FakeBreathingNow, _ defaults: UserDefaults,
                     voice: FakeBreathingCoachVoice? = nil) -> BreathingSessionModel {
        BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                              route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                              coachVoice: voice ?? FakeBreathingCoachVoice(), defaults: defaults, now: { now.date })
    }

    /// A streak of `days` whose last session was yesterday, so today's session adds one.
    static func streak(_ days: Int, _ now: FakeBreathingNow, _ defaults: UserDefaults) {
        let yesterday = BreathingStreak.dayKey(now.date.addingTimeInterval(-86_400), calendar: .current)
        BreathingStreak.save(BreathingStreak.State(current: days, longest: days, totalDays: days, lastDay: yesterday),
                             to: defaults)
    }

    // MARK: Badge

    @Test func theBadgeWordsNameTheMilestone() {
        #expect(BreathingCopy.milestoneBadge(7) == "7-day badge")
        #expect(BreathingCopy.milestoneLine(7) == "7 days of breathing in a row")
        #expect(BreathingCopy.milestoneLine(30) == "30 days of breathing in a row")
        for days in BreathingStreak.milestones {                              // so the wording rules check them
            #expect(BreathingCopy.all.contains(BreathingCopy.milestoneBadge(days)))
            #expect(BreathingCopy.all.contains(BreathingCopy.milestoneLine(days)))
        }
    }

    /// The badge uses the existing milestone value: it shows when a finished session reaches 7, 14, 21 or 30, and
    /// not on the days between. The streak rule is untouched (BreathingStreakTests still pin it).
    @Test func aFinishedSessionShowsTheBadgeOnlyOnAMilestone() {
        #expect(BreathingStreak.milestones == [7, 14, 21, 30])
        for reached in 2...31 {
            let now = FakeBreathingNow(), (defaults, _) = Self.defaults()
            Self.streak(reached - 1, now, defaults)
            let model = Self.make(now, defaults)
            model.start()
            now.advance(model.plan.totalSeconds + 1); _ = model.tick()
            #expect(model.status == .finished)
            #expect(model.streakDays == reached)
            let expected: Int? = BreathingStreak.milestones.contains(reached) ? reached : nil
            #expect(model.newBadge == expected, "day \(reached)")
        }
    }

    /// The badge is on the finished screen only: not on setup, not while running, and not after Start again.
    @Test func theBadgeIsOnTheFinishedScreenOnly() {
        let now = FakeBreathingNow(), (defaults, _) = Self.defaults()
        Self.streak(6, now, defaults)
        let model = Self.make(now, defaults)
        #expect(model.newBadge == nil)
        model.start()
        now.advance(5); _ = model.tick()
        #expect(model.newBadge == nil)
        now.advance(model.plan.totalSeconds); _ = model.tick()
        #expect(model.newBadge == 7)
        model.start()                                                       // Start again, same day: no new badge
        #expect(model.newBadge == nil)
        now.advance(model.plan.totalSeconds + 1); _ = model.tick()
        #expect(model.newBadge == nil)
    }

    // MARK: Mood change

    /// The app's mood scale: Happy 5, Neutral 3, Sad 2, Anxious 2, Angry 1 (MoodType.score, the mood chart's).
    @Test func theMoodChangeFollowsTheAppsMoodScale() {
        #expect(BreathingMoodChange.between(.neutral, .happy) == .better)
        #expect(BreathingMoodChange.between(.angry, .happy) == .better)
        #expect(BreathingMoodChange.between(.anxious, .neutral) == .aLittleBetter)
        #expect(BreathingMoodChange.between(.angry, .sad) == .aLittleBetter)
        #expect(BreathingMoodChange.between(.neutral, .neutral) == .same)
        #expect(BreathingMoodChange.between(.anxious, .anxious) == .same)
        #expect(BreathingMoodChange.between(.anxious, .sad) == .different)       // same point on the scale, other mood
        #expect(BreathingMoodChange.between(.neutral, .sad) == .aLittleLower)
        #expect(BreathingMoodChange.between(.happy, .neutral) == .lower)
        #expect(BreathingMoodChange.between(.happy, .angry) == .lower)
    }

    /// Neutral words about how the user says they feel. Nothing about the body, and the wording rules apply.
    /// Joel, 2026-12-08: the improved lines say "better and calmer" as one phrase; only those two say "calmer".
    @Test func theMoodChangeLinesAreNeutral() {
        #expect(BreathingMoodChange.better.line == "You feel better and calmer than before.")
        #expect(BreathingMoodChange.aLittleBetter.line == "You feel a little better and calmer than before.")
        for change in BreathingMoodChange.allCases {
            let improved = change == .better || change == .aLittleBetter
            #expect(change.line.contains("better and calmer") == improved, "\(change)")
            #expect(change.line.lowercased().contains("calm") == improved, "\(change)")
        }
        #expect(BreathingMoodChange.same.line == "You feel about the same as before.")
        #expect(BreathingMoodChange.different.line == "You feel different from before.")
        #expect(BreathingMoodChange.aLittleLower.line == "You feel a little lower than before. That's okay.")
        #expect(BreathingMoodChange.lower.line == "You feel lower than before. That's okay.")
        let texts = BreathingMoodChange.allCases.map(\.line)
            + [BreathingCopy.moodBeforeQuestion, BreathingCopy.moodAfterQuestion, BreathingCopy.moodHint]
        for text in texts {
            #expect(BreathingCopy.all.contains(text), "\(text) is checked by the wording rules")
            for word in ["relax", "body", "stress", "breathing made", "because", "lung", "heart", "nervous"] {
                #expect(!text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        #expect(BreathingSessionModel.moodChoices == [.happy, .neutral, .sad, .anxious, .angry])   // the journal's order
    }

    /// Before is asked on the setup screen, after on the finished screen and only if before was answered. Both are
    /// optional: Start works without them. Tapping the picked mood again clears it.
    @Test func theMoodCheckAsksBeforeAndAfterAndIsOptional() {
        let now = FakeBreathingNow(), (defaults, _) = Self.defaults()
        let model = Self.make(now, defaults)
        #expect(model.asksMoodBefore)
        #expect(!model.asksMoodAfter)
        model.pickMoodAfter(.happy)                                         // not asked yet: ignored
        #expect(model.moodAfter == nil)
        model.pickMoodBefore(.anxious)
        #expect(model.moodBefore == .anxious)
        model.pickMoodBefore(.anxious)                                      // tapped again: cleared
        #expect(model.moodBefore == nil)
        model.pickMoodBefore(.anxious)

        model.start()
        #expect(!model.asksMoodBefore && !model.asksMoodAfter)
        model.pickMoodBefore(.happy)                                        // not while running
        #expect(model.moodBefore == .anxious)
        now.advance(model.plan.totalSeconds + 1); _ = model.tick()
        #expect(model.status == .finished)
        #expect(model.asksMoodAfter)
        #expect(model.moodChange == nil)
        model.pickMoodAfter(.neutral)
        #expect(model.moodChange == .aLittleBetter)
        model.pickMoodAfter(.happy)                                         // can be changed
        #expect(model.moodChange == .better)

        // Start again: the answer just given is how they feel before the next one.
        model.start()
        #expect(model.moodBefore == .happy)
        #expect(model.moodAfter == nil)
        #expect(model.moodChange == nil)

        // No answer before: nothing is asked after, and Start still works.
        let quiet = Self.make(now, defaults)
        quiet.start()
        #expect(quiet.status == .running)
        now.advance(quiet.plan.totalSeconds + 1); _ = quiet.tick()
        #expect(!quiet.asksMoodAfter)
        quiet.pickMoodAfter(.happy)
        #expect(quiet.moodChange == nil)
    }

    /// Nothing new is saved: after a session with a badge and both mood answers, the only saved values are the
    /// breathing streak's four keys, which were already saved before this change.
    @Test func neitherRewardSavesAnything() throws {
        let now = FakeBreathingNow(), (defaults, suite) = Self.defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        Self.streak(6, now, defaults)
        let model = Self.make(now, defaults)
        model.pickMoodBefore(.sad)
        model.start()
        now.advance(model.plan.totalSeconds + 1); _ = model.tick()
        model.pickMoodAfter(.neutral)
        #expect(model.newBadge == 7)
        #expect(model.moodChange == .aLittleBetter)
        let written = defaults.persistentDomain(forName: suite)?.keys.sorted() ?? []
        #expect(written == ["breathingStreakCurrent", "breathingStreakLastDay", "breathingStreakLongest", "breathingStreakTotalDays"])
        let reopened = Self.make(now, defaults)                             // a new visit remembers no mood
        #expect(reopened.moodBefore == nil && reopened.moodAfter == nil)
    }

    // MARK: Invariance

    /// Joel, 2026-12-08: the rewards must not touch anything else. Four models on the same clock, Alex picked, voice
    /// and detection on, hearing the same soft breathing: no rewards; a mood answered before; a streak about to earn
    /// the 7-day badge; and both. The timer and its phases, the cues, the session length, the circle, the airflow, the
    /// 3D lungs, the video, the coach's words, and the detection sign and message are identical in all four.
    @Test func rewardsNeverChangeTheTimerCuesCoachVideoLungsFigureOrDetection() {
        #expect([BreathingPlan(pace: .standard), BreathingPlan(pace: .slower), BreathingPlan(pace: .natural)]
                    .map(\.totalSeconds) == [15, 11, 123])
        #expect(BreathingFigure.videoFileName == "Jabe_breath_cloud.mp4")
        for pace in BreathingPace.allCases {
            let nows = (0..<4).map { _ in FakeBreathingNow() }
            let voices = (0..<4).map { _ in FakeBreathingCoachVoice() }
            let models = (0..<4).map { i -> BreathingSessionModel in
                let (defaults, _) = Self.defaults()
                if i >= 2 { Self.streak(6, nows[i], defaults) }
                return Self.make(nows[i], defaults, voice: voices[i])
            }
            for (i, model) in models.enumerated() {
                model.pace = pace
                model.pickCoach(.alex)
                model.setMicAssist(true)
                if i == 1 || i == 3 { model.pickMoodBefore(.anxious) }
                model.start()
            }
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            let size = pace.phaseSeconds ?? BreathingPlan.naturalWindowSeconds
            let breathing = follower.add(BreathingActivityDetectorTests.softBreathing(
                BreathingActivityDetectorTests.windows(for: pace, seconds: models[0].plan.totalSeconds - 3)
                    .filter { $0.end - $0.start == size }, leadIn: [(0.3, 2.5)],
                seconds: models[0].plan.totalSeconds + 1, tail: 1), startingAt: 0)
            var step = 0
            while models[0].status == .running {
                nows.forEach { $0.advance(0.05) }
                if step < breathing.count { models.forEach { $0.receive([breathing[step]]) } }
                step += 1
                let due = models.map { $0.tick() }
                voices.forEach { $0.onSpeakingChange?(false) }          // the fake never finishes a line; end each at once
                for (i, model) in models.enumerated().dropFirst() {
                    #expect(due[i] == due[0], "\(pace) cues")
                    #expect(model.status == models[0].status)
                    #expect(model.elapsed == models[0].elapsed)
                    #expect(model.phase == models[0].phase)
                    #expect(model.plan == models[0].plan)
                    #expect(model.activityDetected == models[0].activityDetected)
                    #expect(model.breathNotDetected == models[0].breathNotDetected)
                    #expect(model.micActive == models[0].micActive)
                    #expect(BreathingDisplay(plan: model.plan, elapsed: model.elapsed, reduceMotion: false)
                            == BreathingDisplay(plan: models[0].plan, elapsed: models[0].elapsed, reduceMotion: false))
                    #expect(model.airflow(reduceMotion: false) == models[0].airflow(reduceMotion: false))
                    #expect(model.lungsAir(reduceMotion: false) == models[0].lungsAir(reduceMotion: false))
                    #expect(BreathingFigure.videoTime(plan: model.plan, elapsed: model.elapsed)
                            == BreathingFigure.videoTime(plan: models[0].plan, elapsed: models[0].elapsed))
                    #expect(BreathingFigure.videoPlays(plan: model.plan, elapsed: model.elapsed,
                                                       running: model.status == .running, reduceMotion: false)
                            == BreathingFigure.videoPlays(plan: models[0].plan, elapsed: models[0].elapsed,
                                                          running: models[0].status == .running, reduceMotion: false))
                }
            }
            #expect(models.allSatisfy { $0.status == .finished }, "\(pace)")
            #expect(voices.allSatisfy { $0.said == voices[0].said }, "\(pace): the coach")
            #expect(!voices[0].said.isEmpty)
            // The rewards themselves differ, and only them.
            models[1].pickMoodAfter(.neutral); models[3].pickMoodAfter(.neutral)
            #expect(models.map(\.newBadge) == [nil, nil, 7, 7], "\(pace)")
            #expect(models.map(\.moodChange) == [nil, .aLittleBetter, nil, .aLittleBetter], "\(pace)")
        }
    }
}

// MARK: - Completion with detection on (Joel, Option A, 2026-12-08)
// With breathing activity detection on, a session that runs to the end counts as completed only if breathing was
// noticed in at least half of the breath phases the microphone heard (Breathe in / Breathe out; for Natural, its
// 4-second stretches). Otherwise: no "Well done", no streak, and "Sorry, your breathing was not detected properly,
// please try again." With detection off nothing changes. The timer and everything on it stay the same.

@MainActor
struct BreathingCompletionTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    static func make(_ now: FakeBreathingNow, _ defaults: UserDefaults, _ voice: FakeBreathingCoachVoice,
                     mic: Bool) -> BreathingSessionModel {
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: defaults, now: { now.date })
        model.pickCoach(.alex)
        model.setMicAssist(mic)
        return model
    }

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "BreathingCompletionTests-\(UUID().uuidString)") ?? .standard
    }

    /// Runs a session to the end in 50 ms ticks, the microphone hearing `samples` (nil: it delivers nothing).
    static func run(_ model: BreathingSessionModel, _ now: FakeBreathingNow, _ voice: FakeBreathingCoachVoice,
                    samples: [Float]?) {
        var points: [Point] = []
        if let samples {
            var follower = MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)
            points = follower.add(samples, startingAt: 0)
        }
        model.start()
        var step = 0
        while model.status == .running {
            now.advance(0.05)
            if step < points.count { model.receive([points[step]]) }
            step += 1
            _ = model.tick()
            voice.onSpeakingChange?(false)                  // the fake never finishes a line; end each one at once
        }
    }

    /// A quiet room, no breathing at all.
    static func silence(_ pace: BreathingPace) -> [Float] {
        BreathingActivityDetectorTests.softBreathing([], leadIn: [], seconds: BreathingPlan(pace: pace).totalSeconds + 1)
    }

    /// Soft breathing in the breath phases whose index (from 0) is in `phases`, nothing in the others.
    static func breathing(_ pace: BreathingPace, inPhases phases: Set<Int>) -> [Float] {
        let plan = BreathingPlan(pace: pace)
        let windows = BreathingActivityDetectorTests.windows(for: pace, seconds: plan.totalSeconds - 3)
            .filter { $0.end <= plan.totalSeconds + 1e-9 }
        let chosen = windows.enumerated().filter { phases.contains($0.offset) }.map(\.element)
        // Each breath ends 1 s before its phase does, before the coach's next line (2026-12-11).
        return BreathingActivityDetectorTests.softBreathing(chosen, leadIn: [], seconds: plan.totalSeconds + 1, tail: 1)
    }

    /// Changed 2026-12-11 (Joel, after his 19:14 run): half of ALL breath phases and at least 2, no longer half of
    /// the heard ones (BreathingRevisionTwoTests.theCountRuleNeedsHalfOfAllPhasesAndAtLeastTwo has the rest).
    @Test func theRuleIsAtLeastHalfOfAllTheBreathPhasesAndAtLeastTwo() {
        #expect(BreathingSessionModel.completionShare == 0.5)
        #expect(BreathingSessionModel.minimumPhasesWithBreathing == 2)
        #expect(!BreathingSessionModel.counts(breathPhases: 0, withBreathing: 0))
        #expect(BreathingSessionModel.counts(breathPhases: 4, withBreathing: 4))
        #expect(BreathingSessionModel.counts(breathPhases: 4, withBreathing: 2))       // Standard: 2 of 4
        #expect(!BreathingSessionModel.counts(breathPhases: 4, withBreathing: 1))
        #expect(!BreathingSessionModel.counts(breathPhases: 2, withBreathing: 1))       // Slower: both
        #expect(BreathingSessionModel.counts(breathPhases: 2, withBreathing: 2))
        #expect(!BreathingSessionModel.counts(breathPhases: 3, withBreathing: 1))       // half rounds up
        #expect(BreathingSessionModel.counts(breathPhases: 3, withBreathing: 2))
    }

    /// The case Joel named: detection on, nobody breathing. No "Well done", no streak, no badge, no closing line, no
    /// "How do you feel now?", and the not-detected message shows. At every pace.
    @Test func aSilentSessionWithDetectionOnDoesNotCount() {
        for pace in BreathingPace.allCases {
            let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
            let yesterday = BreathingStreak.dayKey(now.date.addingTimeInterval(-86_400), calendar: .current)
            BreathingStreak.save(BreathingStreak.State(current: 6, longest: 6, totalDays: 6, lastDay: yesterday), to: defaults)
            let model = Self.make(now, defaults, voice, mic: true)
            model.pace = pace
            model.pickMoodBefore(.sad)
            Self.run(model, now, voice, samples: Self.silence(pace))
            #expect(model.status == .finished, "\(pace)")
            #expect(model.heardPhases > 0, "\(pace): the microphone heard the room")
            #expect(model.phasesWithBreathing == 0, "\(pace)")
            #expect(!model.sessionCounted, "\(pace)")
            #expect(model.finishTitle == BreathingCopy.sessionEnded, "\(pace)")
            #expect(model.finishTitle != "Well done", "\(pace)")
            #expect(model.breathNotDetected, "\(pace): the message shows")
            #expect(BreathingStreak.load(from: defaults).current == 6, "\(pace): not counted, not saved")
            #expect(model.streakDays == 6, "\(pace)")
            #expect(model.newBadge == nil, "\(pace): the 7th day was not earned")
            #expect(!voice.said.contains(BreathingCoachScript.closingLine), "\(pace)")
            #expect(!model.asksMoodAfter, "\(pace)")
        }
    }

    /// Breathing noticed in half of all the breath phases, and in at least 2, counts; less does not. Slower has 2
    /// phases, so it needs both (Joel, 2026-12-11; 1 of 2 counted until then).
    @Test func breathingInAtLeastHalfThePhasesCounts() {
        let cases: [(BreathingPace, Set<Int>, Bool)] = [
            (.standard, [0, 1, 2, 3], true), (.standard, [1, 3], true), (.standard, [1], false),
            (.slower, [0, 1], true), (.slower, [1], false),
            (.natural, Set(0..<30), true), (.natural, Set(0..<15), true), (.natural, Set(0..<10), false),
        ]
        for (pace, phases, counts) in cases {
            let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
            let model = Self.make(now, defaults, voice, mic: true)
            model.pace = pace
            Self.run(model, now, voice, samples: Self.breathing(pace, inPhases: phases))
            let label = "\(pace) breathing in \(phases.count) phases"
            #expect(model.status == .finished, "\(label)")
            #expect(model.heardPhases == (pace == .natural ? 30 : pace == .standard ? 4 : 2), "\(label)")
            #expect(model.phasesWithBreathing == phases.count, "\(label)")
            #expect(model.sessionCounted == counts, "\(label)")
            #expect(model.streakDays == (counts ? 1 : 0), "\(label)")
            #expect(model.finishTitle == (counts ? "Well done" : BreathingCopy.sessionEnded), "\(label)")
            #expect(model.breathNotDetected == !counts, "\(label)")
            #expect(voice.said.contains(BreathingCoachScript.closingLine) == counts, "\(label)")
        }
    }

    /// Detection off: a session that runs to the end completes and counts, exactly as before.
    @Test func withDetectionOffEverySessionThatRunsToTheEndCounts() {
        for pace in BreathingPace.allCases {
            let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
            let model = Self.make(now, defaults, voice, mic: false)
            model.pace = pace
            Self.run(model, now, voice, samples: Self.silence(pace))     // the microphone is off: nothing arrives
            #expect(model.sessionCounted, "\(pace)")
            #expect(model.heardPhases == 0, "\(pace)")
            #expect(model.finishTitle == "Well done", "\(pace)")
            #expect(!model.breathNotDetected, "\(pace)")
            #expect(model.streakDays == 1, "\(pace)")
            #expect(voice.said.last == BreathingCoachScript.closingLine, "\(pace)")
        }
    }

    /// Joel, 2026-12-11: with detection on, a session in which no phase could be judged (the microphone delivered
    /// nothing) heard no breathing, so it does not count: "Session ended", no streak saved, no closing line. It used to
    /// fall back to the timer and count.
    @Test func aSessionWithNothingJudgedDoesNotCount() {
        let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
        let model = Self.make(now, defaults, voice, mic: true)
        Self.run(model, now, voice, samples: nil)
        #expect(model.status == .finished)
        #expect(model.heardPhases == 0)
        #expect(!model.sessionCounted)
        #expect(model.finishTitle == BreathingCopy.sessionEnded)
        #expect(model.streakDays == 0)
        #expect(BreathingStreak.load(from: defaults).current == 0, "nothing saved")
        #expect(!voice.said.contains(BreathingCoachScript.closingLine))
    }

    /// Natural has no pacer, so breaths don't line up with its 4 s stretches: soft breaths of 1.5 s about every 4, 5
    /// or 6 s (10 to 15 a minute, an everyday resting pace), each a little early or late as real breathing is (a fixed
    /// pattern, up to 0.6 s either way), still make the session count. (A perfectly even 6 s rhythm, every second fall
    /// landing in the first 0.3 s of a stretch, would light only 10 of 30: a limit, in the task log.)
    @Test func naturalBreathingAtAnEverydayPaceCounts() {
        let jitter = [0.0, 0.4, -0.3, 0.6, -0.5, 0.2, -0.1, 0.5, -0.6, 0.3]
        for period in [4.0, 5.0, 6.0] {
            let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
            let model = Self.make(now, defaults, voice, mic: true)
            model.pace = .natural
            let total = BreathingPlan(pace: .natural).totalSeconds
            let starts = stride(from: 3.7, to: total - 2, by: period).enumerated().map { $0.element + jitter[$0.offset % jitter.count] }
            let breaths = starts.map { ($0, $0 + 1.5) }
            let samples = RoomNoise.wandering(seconds: total + 1, sigmaDB: 0, seed: 5, breaths: breaths, breathGain: 3)
            Self.run(model, now, voice, samples: samples)
            #expect(model.sessionCounted, "every \(period) s: \(model.phasesWithBreathing) of \(model.heardPhases)")
        }
    }

    /// Joel, 2026-12-11: a session with detection on that did not count brings a pop-up (BreathingCopy.notCounted),
    /// as well as the "Session ended" screen. A session that counts, or one with detection off, never does. Closing
    /// the pop-up leaves the finished screen as it is; Start again clears it.
    @Test func aSessionThatDidNotCountShowsThePopUp() {
        let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
        let model = Self.make(now, defaults, voice, mic: true)
        #expect(!model.showNotCountedNotice)
        Self.run(model, now, voice, samples: Self.silence(.standard))
        #expect(!model.sessionCounted)
        #expect(model.showNotCountedNotice)
        model.showNotCountedNotice = false                      // OK on the pop-up
        #expect(model.status == .finished && !model.sessionCounted)
        #expect(model.finishTitle == BreathingCopy.sessionEnded)
        #expect(BreathingStreak.load(from: defaults).current == 0)
        model.start()
        #expect(!model.showNotCountedNotice)

        for (mic, samples) in [(true, Self.breathing(.standard, inPhases: Set(0..<4))), (false, Self.silence(.standard))] {
            let n = FakeBreathingNow(), v = FakeBreathingCoachVoice()
            let counted = Self.make(n, Self.defaults(), v, mic: mic)
            Self.run(counted, n, v, samples: samples)
            #expect(counted.sessionCounted, "mic \(mic)")
            #expect(!counted.showNotCountedNotice, "mic \(mic)")
        }
    }

    /// Start again after a session that did not count: the message clears, the session runs, and the mood answered
    /// before is kept for the new one.
    @Test func startAgainAfterAnUncountedSessionStartsClean() {
        let now = FakeBreathingNow(), defaults = Self.defaults(), voice = FakeBreathingCoachVoice()
        let model = Self.make(now, defaults, voice, mic: true)
        model.pickMoodBefore(.anxious)
        Self.run(model, now, voice, samples: Self.silence(.standard))
        #expect(!model.sessionCounted && model.breathNotDetected)
        model.start()
        #expect(model.status == .running)
        #expect(!model.breathNotDetected)
        #expect(model.heardPhases == 0 && model.phasesWithBreathing == 0)
        #expect(model.moodBefore == .anxious)
    }

    /// The new title follows the wording rules.
    @Test func theSessionEndedTitleFollowsTheWordingRules() {
        #expect(BreathingCopy.sessionEnded == "Session ended")
        #expect(BreathingCopy.all.contains(BreathingCopy.sessionEnded))
    }

    /// Joel, 2026-12-11: a session that did not count says so calmly, in a pop-up and on the finished screen, in his
    /// exact words. In BreathingCopy.all, so the wording rules check it (no "fail", "missed", "wrong").
    @Test func theNotCountedNoteIsCalmAndFollowsTheWordingRules() {
        #expect(BreathingCopy.notCounted == "This one didn't count, because we didn't hear you breathe during the activity. Finish a session with breathing and your streak will count.")
        #expect(BreathingCopy.all.contains(BreathingCopy.notCounted))
        for word in BreathingCopyTests.banned {
            #expect(!BreathingCopy.notCounted.lowercased().contains(word), "\"\(word)\"")
        }
    }

    /// The timer, cues, coach's cue lines, session length, circle, airflow, lungs and video are the same whether the
    /// session counts or not: a silent session and a breathing one, side by side at every pace.
    @Test func completionNeverChangesTheTimerCuesCoachVideoLungsOrFigure() {
        for pace in BreathingPace.allCases {
            let nows = [FakeBreathingNow(), FakeBreathingNow()]
            let voices = [FakeBreathingCoachVoice(), FakeBreathingCoachVoice()]
            let models = (0..<2).map { Self.make(nows[$0], Self.defaults(), voices[$0], mic: true) }
            models.forEach { $0.pace = pace; $0.start() }
            var followers = [MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate),
                             MicBreathEnvelopeFollower(sampleRate: RoomNoise.sampleRate)]
            let points = [followers[0].add(Self.silence(pace), startingAt: 0),
                          followers[1].add(Self.breathing(pace, inPhases: Set(0..<30)), startingAt: 0)]
            var step = 0
            while models[0].status == .running {
                nows.forEach { $0.advance(0.05) }
                for i in 0..<2 where step < points[i].count { models[i].receive([points[i][step]]) }
                step += 1
                let due = models.map { $0.tick() }
                voices.forEach { $0.onSpeakingChange?(false) }
                #expect(due[0] == due[1], "\(pace)")
                #expect(models[0].status == models[1].status)
                #expect(models[0].elapsed == models[1].elapsed)
                #expect(models[0].plan == models[1].plan)
                #expect(BreathingDisplay(plan: models[0].plan, elapsed: models[0].elapsed, reduceMotion: false)
                        == BreathingDisplay(plan: models[1].plan, elapsed: models[1].elapsed, reduceMotion: false))
                #expect(models[0].airflow(reduceMotion: false) == models[1].airflow(reduceMotion: false))
                #expect(models[0].lungsAir(reduceMotion: false) == models[1].lungsAir(reduceMotion: false))
                #expect(BreathingFigure.videoTime(plan: models[0].plan, elapsed: models[0].elapsed)
                        == BreathingFigure.videoTime(plan: models[1].plan, elapsed: models[1].elapsed))
            }
            #expect(models.allSatisfy { $0.status == .finished }, "\(pace)")
            #expect([models[0].sessionCounted, models[1].sessionCounted] == [false, true], "\(pace)")
            // The cue lines are identical; only the counted session adds the closing line.
            #expect(voices[0].said == Array(voices[1].said.dropLast()), "\(pace)")
            #expect(voices[1].said.last == BreathingCoachScript.closingLine, "\(pace)")
        }
    }
}

// MARK: - Breath-only detection (Joel, 2026-12-11)
// "The microphone must focus on my breathing and ignore background noise. When I am NOT breathing the sign must not
// light, and the session must not count." Two device runs on his iPhone 11 (BreathDetectFixtures.swift, numbers only):
// one breathing, one NOT breathing with a fan behind him. The old rule (any 0.3 s above twice the quiet level) found
// breathing in the no-breathing run and counted it. A breath has a shape: the sound rises from the quiet, stays up a
// little, and falls back, inside the phase. A sound that never falls (a hum that starts, a noise still going when the
// phase ends) or whose start the coach's voice covered (it can't be told from the coach's own echo) is not a breath.

@MainActor
struct BreathDetectFixtureTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row

    /// Standard pace: Breathe in 3-6, Breathe out 6-9, Breathe in 9-12, Breathe out 12-15.
    static let windows = [BreathingWindow(start: 3, end: 6), BreathingWindow(start: 6, end: 9),
                          BreathingWindow(start: 9, end: 12), BreathingWindow(start: 12, end: 15)]

    /// As the app does it: what the coach covered never reaches the detector, and each phase is judged when it ends.
    static func judge(_ rows: [Row]) -> [(heard: Bool, detected: Bool)] {
        var detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
        var next = 0
        return windows.map { window in
            while next < rows.count, rows[next].t < window.end {
                let row = rows[next]
                let point = Point(t: row.t, rms: row.rms, envelope: row.envelope, hiss: row.hiss)
                if !row.coachIgnored {
                    detector.add(point)
                } else {
                    detector.skipCoachValue(heard: point)      // as the app does (minimumHissAfterCoach, background)
                }
                next += 1
            }
            return (detector.heard(in: window), detector.activityDetected(in: window))
        }
    }

    /// The whole run through the session model (Standard, detection on), the clock moved to each value's time. Returns
    /// the times the sign was lit. The coach's stretches are replayed as the phone logged them (2026-12-13): the voice
    /// starts half a value before a stretch's first value and stops `coachEchoSeconds` (less half a value) before its
    /// last, so the model itself ignores exactly the values the phone marked as the coach and tells the detector, as on
    /// the phone. Runs with no value marked as the coach are delivered exactly as before.
    static func run(_ rows: [Row], pace: BreathingPace = .standard,
                    defaults: UserDefaults) -> (model: BreathingSessionModel, lit: [Double]) {
        let now = FakeBreathingNow()
        let voice = FakeBreathingCoachVoice()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: defaults, now: { now.date })
        model.pace = pace
        model.setMicAssist(true)
        model.start()
        let halfValue = MicBreathEnvelope.windowSeconds / 2
        var stops: [Double] = []                                   // when each stretch's voice stops
        for (index, row) in rows.enumerated() where row.coachIgnored {
            let isLast = index + 1 == rows.count || !rows[index + 1].coachIgnored
            if isLast { stops.append(row.t - BreathingSessionModel.coachEchoSeconds + halfValue) }
        }
        var clock = 0.0
        var lit: [Double] = []
        for (index, row) in rows.enumerated() where model.status == .running {
            if let stop = stops.first, stop <= row.t {
                now.advance(stop - clock)
                clock = stop
                voice.onSpeakingChange?(false)
                stops.removeFirst()
            }
            if row.coachIgnored, index == 0 || !rows[index - 1].coachIgnored {
                let start = max(clock, row.t - halfValue)          // half a value early, clear of rounding
                now.advance(start - clock)
                clock = start
                voice.onSpeakingChange?(true)
            }
            now.advance(row.t - clock)
            clock = row.t
            model.receive([Point(t: row.t, rms: row.rms, envelope: row.envelope, hiss: row.hiss)])
            _ = model.tick()
            if model.activityDetected { lit.append(row.t) }
        }
        while model.status == .running {
            now.advance(0.05)
            _ = model.tick()
        }
        return (model, lit)
    }

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "BreathDetectFixtureTests-\(UUID().uuidString)") ?? .standard
    }

    /// The fixtures are the two device runs, and the coach covered the same first two phases in both.
    @Test func theFixturesAreJoelsTwoDeviceRuns() {
        #expect(BreathDetectFixtures.breathing.count == 290)
        #expect(BreathDetectFixtures.noBreathing.count == 290)
        #expect(Self.judge(BreathDetectFixtures.breathing).map(\.heard) == [false, false, true, true])
        #expect(Self.judge(BreathDetectFixtures.noBreathing).map(\.heard) == [false, false, true, true])
    }

    /// Joel NOT breathing, a fan behind him: no phase has breathing, judged or not.
    @Test func theNoBreathingRunHasNoPhaseWithBreathing() {
        let detected = Self.judge(BreathDetectFixtures.noBreathing).map(\.detected)
        #expect(detected == [false, false, false, false], "\(detected)")
    }

    /// Joel breathing: both judged phases (Breathe in 9-12, Breathe out 12-15) still have breathing.
    @Test func theBreathingRunStillFindsBothJudgedPhases() {
        let judged = Self.judge(BreathDetectFixtures.breathing)
        #expect(judged[2].heard && judged[2].detected)
        #expect(judged[3].heard && judged[3].detected)
    }

    /// The no-breathing run, end to end: "Session ended", no streak saved, and the sign never lit.
    @Test func theNoBreathingRunDoesNotCountSavesNoStreakAndNeverLightsTheSign() {
        let defaults = Self.defaults()
        let (model, lit) = Self.run(BreathDetectFixtures.noBreathing, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.heardPhases == 2)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
        #expect(model.finishTitle == BreathingCopy.sessionEnded)
        #expect(model.showNotCountedNotice, "the pop-up")
        #expect(BreathingStreak.load(from: defaults).current == 0, "nothing saved")
        #expect(model.newBadge == nil)
        #expect(lit.isEmpty, "the sign lit at \(lit)")
    }

    // MARK: The three later runs (08:23-08:24, revision 2)

    /// Every phase (Natural: 4 s stretch) that ended by the last value, each judged once its sound has arrived and
    /// the `fallGraceSeconds` after it, as the app does. Values the coach covered never reach the detector.
    static func judge(_ rows: [Row], pace: BreathingPace) -> [(heard: Bool, detected: Bool)] {
        let plan = BreathingPlan(pace: pace)
        let last = rows.last?.t ?? 0
        var detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
        var next = 0
        var judged: [(heard: Bool, detected: Bool)] = []
        var t = BreathingPlan.leadInSeconds
        while let window = plan.detectionWindow(at: t), window.end <= last + 0.05 {
            // As the app does: add values until the phase is settled (a sound still going may yet count for it) or
            // the session is over: since revision 5 (decision 12) `fallGraceSeconds` after the timer.
            while next < rows.count {
                let row = rows[next]
                if row.t >= window.end, detector.isSettled(window, at: row.t)
                    || row.t >= plan.totalSeconds + BreathingActivityDetector.fallGraceSeconds { break }
                let point = Point(t: row.t, rms: row.rms, envelope: row.envelope, hiss: row.hiss)
                if !row.coachIgnored {
                    detector.add(point)
                } else {
                    detector.skipCoachValue(heard: point)      // as the app does (minimumHissAfterCoach, background)
                }
                next += 1
            }
            judged.append((detector.heard(in: window), detector.activityDetected(in: window)))
            t = window.end
        }
        return judged
    }

    /// Joel NOT breathing (fan on, Standard; and Slower): the slow-breath fix (revision 2) finds nothing in them, the
    /// sessions do not count, and the sign never lights.
    @Test func theSilentRunsStillHaveNoBreathingAfterTheSlowBreathFix() {
        let fan = Self.judge(BreathDetectFixtures.silentFanStandard, pace: .standard)
        #expect(fan.map(\.heard) == [false, false, true, true])
        #expect(fan.map(\.detected) == [false, false, false, false], "\(fan.map(\.detected))")
        let slower = Self.judge(BreathDetectFixtures.silentSlower, pace: .slower)
        #expect(slower.map(\.heard) == [false, true])
        #expect(slower.map(\.detected) == [false, false], "\(slower.map(\.detected))")
        for (rows, pace) in [(BreathDetectFixtures.silentFanStandard, BreathingPace.standard),
                             (BreathDetectFixtures.silentSlower, .slower)] {
            let defaults = Self.defaults()
            let (model, lit) = Self.run(rows, pace: pace, defaults: defaults)
            #expect(model.status == .finished, "\(pace)")
            #expect(model.phasesWithBreathing == 0, "\(pace)")
            #expect(!model.sessionCounted, "\(pace)")
            #expect(BreathingStreak.load(from: defaults).current == 0, "\(pace): nothing saved")
            #expect(lit.isEmpty, "\(pace): the sign lit at \(lit)")
        }
    }

    /// Joel's three 22:40-22:41 runs (build 52ceb45, Standard, breathing in EVERY phase). On the phone: 3, 3 and 2 of
    /// 4. Revision 4: a breath that runs straight into the next one now counts for both phases, so the first run is 4
    /// of 4 and the second finds its Breathe in 1. The second's last breath out fell back 0.05 s AFTER the session
    /// ended; the phone counted it only because one more value arrived before its last 10 Hz tick. Revision 5
    /// (decision 12): the app now waits up to 1 s after the timer for it, so the second is 4 of 4 too (was 3, changed
    /// on purpose). The third stays 2 of 4 and still counts:
    /// its breaths out stayed under a quiet level learned while he was breathing during "Get comfortable" (decision 11).
    @Test func joelsEveryPhaseRunsAreFoundInEveryPhaseWhereTheSoundAllowsIt() {
        let expected: [([Row], [Bool], Int)] = [
            (BreathDetectFixtures.everyPhaseBreathedOutOneMissed, [true, true, true, true], 4),
            (BreathDetectFixtures.everyPhaseBreathedInOneMissed, [true, true, true, true], 4),
            (BreathDetectFixtures.everyPhaseBreathedQuietOuts, [true, false, true, false], 2),
        ]
        for (index, (rows, detected, count)) in expected.enumerated() {
            let judged = Self.judge(rows, pace: .standard)
            #expect(judged.map(\.heard) == [true, true, true, true], "run \(index)")
            #expect(judged.map(\.detected) == detected, "run \(index): \(judged.map(\.detected))")
            let defaults = Self.defaults()
            let (model, lit) = Self.run(rows, pace: .standard, defaults: defaults)
            #expect(model.status == .finished, "run \(index)")
            #expect(model.phasesWithBreathing == count, "run \(index): \(model.phasesWithBreathing)")
            #expect(model.sessionCounted, "run \(index)")
            #expect(!lit.isEmpty, "run \(index)")
        }
    }

    /// Joel's 17:56 run (revision 2): single gentle breaths with long pauses, a fan on behind him, coach off. On the
    /// phone Breathe out 1 had no breath: its breaths were 0.25 s and 0.2 s above the threshold (peaks 3.4x and 2.6x
    /// the quiet level). The breath now needs 0.25 s above it (was 0.3 s), so every phase has breathing; the silent
    /// runs above stay at zero.
    @Test func gentleBreathsOverAFanAreFoundInEveryPhase() {
        let judged = Self.judge(BreathDetectFixtures.breathingFanCoachOff, pace: .standard)
        #expect(judged.map(\.heard) == [true, true, true, true])
        #expect(judged.map(\.detected) == [true, true, true, true], "\(judged.map(\.detected))")
        let defaults = Self.defaults()
        let (model, lit) = Self.run(BreathDetectFixtures.breathingFanCoachOff, pace: .standard, defaults: defaults)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 4)
        #expect(model.sessionCounted)
        #expect(!lit.isEmpty)
        #expect(BreathingActivityDetector.sustainSeconds == 0.25)
    }

    /// Joel's 19:14 run, coach Alex on: the coach's first two lines cover Breathe in 1 and Breathe out 1 almost
    /// entirely, so only 2 of 4 phases are judged, and 1 breath in them is enough to count under "half of the heard
    /// phases" (decision 7 in the revision 2 log). This pinned what the phone did, phase by phase.
    /// Changed on purpose by step 1 of the fan fix (2026-12-12): Breathe out 2's breath (13.6 s) is no longer found.
    /// The room around it never went back to the quiet "Get comfortable" learned (its background was 1.76x that), and
    /// the breath peaked at 0.76x the raised bar. The run did not count before and does not count now.
    @Test func withTheCoachOnOnlyTheSecondCycleIsJudged() {
        let judged = Self.judge(BreathDetectFixtures.coachOnFirstTest, pace: .standard)
        #expect(judged.map(\.heard) == [false, false, true, true])
        #expect(judged.map(\.detected) == [false, false, false, false], "\(judged.map(\.detected))")
    }

    /// Joel breathing, Natural: breathing in at least 9 of the 10 judged stretches, as on the phone.
    @Test func theNaturalBreathingRunStillFindsBreathingInNineOfTenStretches() {
        let judged = Self.judge(BreathDetectFixtures.naturalBreathing, pace: .natural).filter(\.heard)
        #expect(judged.count == 10)
        #expect(judged.filter(\.detected).count >= 9, "\(judged.filter(\.detected).count) of \(judged.count)")
    }

    /// The breathing run, end to end: it counts, the streak is saved, and the sign lit.
    @Test func theBreathingRunCountsAndSavesTheStreak() {
        let defaults = Self.defaults()
        let (model, lit) = Self.run(BreathDetectFixtures.breathing, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.heardPhases == 2)
        #expect(model.phasesWithBreathing == 2)
        #expect(model.sessionCounted)
        #expect(model.finishTitle == "Well done")
        #expect(BreathingStreak.load(from: defaults).current == 1)
        #expect(!lit.isEmpty)
    }

    // MARK: Coach on, 2026-12-13 (eight runs; which were breathing is not yet known)

    /// Joel's eight coach-on runs (00:51-01:03): what the phone found in each phase (CSV `detected`), and what the app
    /// finds since a hissy sound already going when the coach's stretch ends can count
    /// (`BreathingActivityDetector.minimumHissAfterCoach`).
    static let coachOnRuns: [(name: String, rows: [Row], phone: [Bool], now: [Bool])] = [
        ("005137 AirPods fan on", BreathDetectFixtures.coachOnAirPodsFanOnA,
         [true, true, true, true], [true, true, true, true]),
        // 005843: Breathe in 1 added by the 2026-12-21 fix (its breath began under the coach; hissy core).
        ("005843 AirPods fan on", BreathDetectFixtures.coachOnAirPodsFanOnB,
         [false, false, true, false], [true, false, true, false]),
        ("005915 AirPods fan on", BreathDetectFixtures.coachOnAirPodsFanOnC,
         [false, false, false, false], [false, false, false, false]),
        ("010033 AirPods fan off", BreathDetectFixtures.coachOnAirPodsFanOff,
         [false, false, true, false], [true, true, true, true]),
        ("010115 speaker fan off", BreathDetectFixtures.coachOnSpeakerFanOffA,
         [false, false, false, false], [true, true, true, true]),
        ("010153 speaker fan off", BreathDetectFixtures.coachOnSpeakerFanOffB,
         [false, false, false, true], [true, true, true, true]),
        ("010233 speaker fan on", BreathDetectFixtures.coachOnSpeakerFanOnA,
         [true, true, true, true], [true, true, true, true]),
        ("010300 speaker fan on", BreathDetectFixtures.coachOnSpeakerFanOnB,
         [false, true, false, false], [false, true, false, false]),
        // 17:19 run (coach on, breathing, fan on): Breathe out 1's fall is covered by the coach's next line.
        // 17:19 run: Breathe out 1 now counts (its fall is covered by the coach's next line, `minimumHissAfterCoach`
        // judged at that gap). Breathe out 2 is still missed (whole-sound hiss about 0.12, under the after-coach bar).
        // 17:28 regression guard (coach on, fan on, breathing): all four phases counted on the phone and must stay so.
        ("172812 speaker fan on", BreathDetectFixtures.coachOnBreathingSpeakerFanOnD,
         [true, true, true, true], [true, true, true, true]),
        // 23:57 run: both breaths out added by the 2026-12-21 fix. Breathe out 1 (began under the coach, whole-sound
        // hiss 0.08) on its hissy core; Breathe out 2 (hiss 0.48) because the room's background now reads the quiet
        // heard under the coach's lines too, so it no longer climbs to 1.83x.
        ("235740 speaker fan on", BreathDetectFixtures.coachOnBreathingSpeakerFanOnF,
         [true, false, true, false], [true, true, true, true]),
        // 17:19 run: Breathe out 2 (began under the coach, whole-sound hiss 0.126) added by the 2026-12-21 fix.
        ("171906 speaker fan on", BreathDetectFixtures.coachOnBreathingSpeakerFanOnC,
         [true, false, true, false], [true, true, true, true]),
    ]

    /// Before the change the numbers gave back exactly what the phone did (32 of 32 phases). Since it, the only
    /// changes are additions: every phase of the three fan-off runs, each a breath-shaped sound with a hiss of about
    /// 0.5 (like Joel's breaths in with the coach off) that began under the coach's line. Nothing the phone counted is
    /// lost, so 005137 and 010233 still count 4 of 4. Which of these runs Joel breathed in is not yet known.
    @Test func joelsCoachOnRunsKeepThePhonesResultsPlusBreathsThatBeganUnderTheCoach() {
        var added: [String] = []
        for run in Self.coachOnRuns {
            let judged = Self.judge(run.rows, pace: .standard)
            #expect(judged.map(\.heard) == [true, true, true, true], "\(run.name)")
            #expect(judged.map(\.detected) == run.now, "\(run.name): \(judged.map(\.detected))")
            for phase in 0..<4 where run.phone[phase] != run.now[phase] {
                #expect(!run.phone[phase] && run.now[phase], "\(run.name) phase \(phase + 1): only additions")
                added.append("\(run.name.prefix(6)) phase \(phase + 1)")
            }
            let (model, _) = Self.run(run.rows, pace: .standard, defaults: Self.defaults())
            let found = run.now.filter { $0 }.count
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.phasesWithBreathing == found, "\(run.name): \(model.phasesWithBreathing)")
            #expect(model.sessionCounted == (found >= 2), "\(run.name)")
        }
        #expect(added == ["005843 phase 1", "010033 phase 1", "010033 phase 2", "010033 phase 4", "010115 phase 1",
                          "010115 phase 2", "010115 phase 3", "010115 phase 4", "010153 phase 1", "010153 phase 2",
                          "010153 phase 3", "235740 phase 2", "235740 phase 4", "171906 phase 2", "171906 phase 4"],
                "\(added)")
    }

    /// Where the counted sounds sit. In 11 of the 12 phases counted across the eight runs, a sound that counted rose
    /// within 0.35 s after the last value the coach covered: it was already going under the coach's stretch, dipped
    /// to the threshold for a value or a few just after it, and rose again, which the detector takes as "heard from
    /// its start". Only 010233's Breathe in 2 rests on a sound that rose later. Joel's 2026-12-11 coach-on breathing
    /// run (`breathing`) counted the same way, so this alone can't tell a breath from a non-breath. This loop never
    /// tells the detector about the coach (`skipCoachValue()`), so it shows the detector as it was on the phone: it pins
    /// the finding, not today's rule.
    @Test func withTheCoachOnTheCountedSoundsRoseJustAfterTheCoach() {
        let plan = BreathingPlan(pace: .standard)
        var notJustAfterCoach: [String] = []
        for run in Self.coachOnRuns {
            var detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
            var next = 0
            var lastCoach = -Double.infinity
            var t = BreathingPlan.leadInSeconds
            var phase = 0
            let last = run.rows.last?.t ?? 0
            while let window = plan.detectionWindow(at: t), window.end <= last + 0.05 {
                while next < run.rows.count {
                    let row = run.rows[next]
                    if row.t >= window.end, detector.isSettled(window, at: row.t)
                        || row.t >= plan.totalSeconds + BreathingActivityDetector.fallGraceSeconds { break }
                    if row.coachIgnored {
                        lastCoach = row.t
                    } else {
                        detector.add(Point(t: row.t, rms: row.rms, envelope: row.envelope, hiss: row.hiss))
                    }
                    next += 1
                }
                let breaths = detector.breaths(in: window)
                if !breaths.isEmpty {
                    let coachEnds = run.rows.filter(\.coachIgnored).map(\.t)
                    let justAfter = breaths.contains { breath in
                        let coachBefore = coachEnds.last { $0 < breath.start } ?? -Double.infinity
                        return breath.start - coachBefore <= 0.35
                    }
                    if !justAfter { notJustAfterCoach.append("\(run.name) phase \(phase + 1)") }
                }
                phase += 1
                t = window.end
            }
            #expect(lastCoach > 0, "\(run.name): the coach spoke")
        }
        #expect(notJustAfterCoach == ["010233 speaker fan on phase 3"], "\(notJustAfterCoach)")
    }

    // MARK: Coach on, BREATHING (Joel, 2026-12-13 04:00-04:02)

    /// Joel's three coach-on runs he BREATHED in. None counted on the phone. His breath in starts on the cue, under the
    /// coach's line, so when the coach's stretch ends the breath is already going: it was never "heard from its start"
    /// and could not count, however breath-like. Since the change a sound already going when the coach's stretch ends
    /// counts if it is hissy enough (`minimumHissAfterCoach`). 040059 now counts (Breathe out 1 added). 040136 and
    /// 040209 (AirPods, the fan loud: quiet level 0.0065 and 0.0057, three times 040059's) still find nothing: their
    /// sounds over the threshold are short (at most 4 values over the bar) or fan-like (hiss 0.013), so nothing in them
    /// can be told from the fan.
    static let coachOnBreathingRuns: [(name: String, rows: [Row], heard: [Bool], phone: [Bool], now: [Bool])] = [
        // 040059: Breathe in 2 (began under the coach, hissy core of 20 values, whole-sound hiss 0.11) added by the
        // 2026-12-21 fix; so is a breath in Breathe in 1, which was not heard (the coach covered most of it), so it
        // does not count.
        ("040059 speaker fan on", BreathDetectFixtures.coachOnBreathingSpeakerFanOn,
         [false, true, true, true], [false, false, false, true], [true, true, true, true]),
        ("040136 AirPods fan on", BreathDetectFixtures.coachOnBreathingAirPodsFanOnA,
         [true, true, true, true], [false, false, false, false], [false, false, false, false]),
        ("040209 AirPods fan on", BreathDetectFixtures.coachOnBreathingAirPodsFanOnB,
         [false, true, true, true], [false, false, false, false], [false, false, false, false]),
        // 05:09:44, built with the after-coach rule: the phone counted Breathe in 2 only, as this replay did. Breathe in
        // 1's breath rose from the quiet at 4.3 s and was still going when the next coach line began at 5.57 s; it
        // now counts (`hissyCoreHiss`), so the session counts. Breathe out 1 (low rumble right after the coach, hiss
        // 0.04) and Breathe out 2 (a soft breath out, mostly under the loudness bar, hiss 0.02) are still missed.
        ("050944 speaker fan on", BreathDetectFixtures.coachOnBreathingSpeakerFanOnB,
         [true, true, true, true], [false, false, true, false], [true, false, true, false]),
    ]

    /// Joel's 2026-12-13 17:19 run (coach on, speaker, fan on, breathing): Breathe out 1 (phase 2) rose under the coach's
    /// line and was still going when the coach's next line covered its fall. The detector dropped it, because a sound
    /// that began under the coach was never counted at a coach gap. Its whole-sound hiss (about 0.23) is breath-like.
    /// Breathe out 2 (phase 4) is not asserted here: its hiss (about 0.12) is under the after-coach bar, which is open.
    @Test func aBreathOutWhoseFallTheCoachCoversStillCounts() {
        let judged = Self.judge(BreathDetectFixtures.coachOnBreathingSpeakerFanOnC, pace: .standard)
        #expect(judged.map(\.heard) == [true, true, true, true])
        #expect(judged[1].detected, "Breathe out 1 should count: \(judged.map(\.detected))")
        #expect(judged[0].detected && judged[2].detected, "Breathe in 1 and 2 keep counting: \(judged.map(\.detected))")
    }

    /// Joel's 2026-12-13 23:57 run (coach on, speaker, fan on, breathing): Breathe out 1 (phase 2) rises under the coach's
    /// line, and the coach's next line covers its fall. Its middle is hissy (0.1 to 0.45); its whole-sound hiss, weighted
    /// by loudness, is 0.08, because its loudest values are low-hiss. Breathe out 2 is not asserted (quiet, held).
    /// Was a known issue until the 2026-12-21 fix (Joel labelled every 00:51-01:03 and later coach-on run as breathing on
    /// 2026-12-16). It now counts on its hissy core: 19 values with a hiss of at least `hissyCoreHiss` (0.1).
    @Test func aBreathOutUnderTheCoachWhoseFallTheCoachCoversStillCounts() {
        let judged = Self.judge(BreathDetectFixtures.coachOnBreathingSpeakerFanOnF, pace: .standard)
        #expect(judged.map(\.heard) == [true, true, true, true])
        #expect(judged[1].detected, "Breathe out 1 should count: \(judged.map(\.detected))")
    }

    @Test func joelsCoachOnBreathsThatBeganUnderTheCoachNowCount() {
        for run in Self.coachOnBreathingRuns {
            let judged = Self.judge(run.rows, pace: .standard)
            #expect(judged.map(\.heard) == run.heard, "\(run.name): \(judged.map(\.heard))")
            #expect(judged.map(\.detected) == run.now, "\(run.name): \(judged.map(\.detected)), phone \(run.phone)")
            let (model, _) = Self.run(run.rows, pace: .standard, defaults: Self.defaults())
            let found = zip(run.heard, run.now).filter { $0 && $1 }.count   // only heard phases count
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.phasesWithBreathing == found, "\(run.name): \(model.phasesWithBreathing)")
            #expect(model.sessionCounted == (found >= 2), "\(run.name)")
        }
    }

    // MARK: Coach off, NOT breathing, fan on (Joel, 2026-12-13 00:02-00:04)

    /// Standard, Slower and Natural with a fan and nobody breathing: no phase has breathing, no session counts, and the
    /// sign never lights. The coach was off, so the change can't touch them.
    @Test func joelsSilentFanRunsWithTheCoachOffStillFindNothing() {
        let runs: [(name: String, rows: [Row], pace: BreathingPace)] = [
            ("000245 Standard", BreathDetectFixtures.silentFanCoachOffStandard, .standard),
            ("000319 Slower", BreathDetectFixtures.silentFanCoachOffSlower, .slower),
            ("000420 Natural", BreathDetectFixtures.silentFanCoachOffNatural, .natural),
        ]
        for run in runs {
            let coachOff = !run.rows.contains { $0.coachIgnored }
            #expect(coachOff, "\(run.name): coach off")
            let judged = Self.judge(run.rows, pace: run.pace)
            #expect(!judged.isEmpty, "\(run.name)")
            #expect(judged.allSatisfy { !$0.detected }, "\(run.name): \(judged.map(\.detected))")
            let (model, lit) = Self.run(run.rows, pace: run.pace, defaults: Self.defaults())
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.phasesWithBreathing == 0, "\(run.name)")
            #expect(!model.sessionCounted, "\(run.name)")
            #expect(lit.isEmpty, "\(run.name): the sign lit at \(lit)")
        }
    }
}

/// A breath that began under the coach's line (Joel's coach-on runs, 2026-12-13): it counts only when it is hissy like
/// a breath, never when it sounds like the coach's voice, and never after values dropped for any other reason.
struct BreathUnderTheCoachTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    /// A quiet lead-in (0.01, the room's own hiss 0.1) to 2.5 s, values from 2.5 s to 3.8 s dropped (for the coach, or
    /// not), then a sound at 0.05 with `hiss` already going at 3.8 s, back to the quiet at 4.8 s.
    static func breaths(hiss: Float, droppedForCoach: Bool) -> [BreathingWindow] {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for step in 0..<120 {
            let t = Double(step) * 0.05
            if t >= 2.5 - 1e-9 && t < 3.8 - 1e-9 {
                if droppedForCoach { detector.skipCoachValue() }
                continue
            }
            let loud = t >= 3.8 - 1e-9 && t < 4.8 - 1e-9
            let level: Float = loud ? 0.05 : 0.01
            detector.add(Point(t: t, rms: level, envelope: level, hiss: loud ? hiss : 0.1))
        }
        return detector.breaths()
    }

    @Test func aHissySoundGoingWhenTheCoachStopsIsABreath() {
        #expect(Self.breaths(hiss: 0.5, droppedForCoach: true).count == 1)
    }

    @Test func theCoachsOwnVoiceGoingOnAfterItsStretchIsNot() {
        #expect(Self.breaths(hiss: 0.03, droppedForCoach: true).isEmpty, "a voice is low hiss")
    }

    /// Values dropped without the coach (Pause and Resume): the old rule, so the coach-off path can't change.
    @Test func withoutTheCoachASoundWhoseStartWasNotHeardStillIsNot() {
        #expect(Self.breaths(hiss: 0.5, droppedForCoach: false).isEmpty)
    }
}

struct BreathShapeTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    /// A quiet room (0.01) from 0 s to `to`, with `loud` stretches at 0.05.
    static func detector(to: Double, loud: [(Double, Double)], missing: [(Double, Double)] = []) -> BreathingActivityDetector {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for t in stride(from: 0.0, to: to, by: 0.05) where !missing.contains(where: { t >= $0.0 - 1e-9 && t < $0.1 - 1e-9 }) {
            let level: Float = loud.contains { t >= $0.0 - 1e-9 && t < $0.1 - 1e-9 } ? 0.05 : 0.01
            detector.add(Point(t: t, rms: level, envelope: level))
        }
        return detector
    }

    static let breatheIn = BreathingWindow(start: 3, end: 6)
    static let breatheOut = BreathingWindow(start: 6, end: 9)

    /// A fan or a hum that comes on mid-session and stays on is not breathing, and never lights the sign.
    @Test func aHumThatComesOnAndStaysOnIsNotBreathing() {
        let detector = Self.detector(to: 15, loud: [(4, 15)])
        for start in stride(from: 3.0, to: 15, by: 3) {
            let window = BreathingWindow(start: start, end: start + 3)
            #expect(!detector.activityDetected(in: window), "\(window)")
            for t in stride(from: start, to: start + 3, by: 0.05) {
                #expect(!detector.isActive(in: window, at: t), "lit at \(t)")
            }
        }
    }

    /// A breath: the sound rises from the quiet, stays up, and falls back inside the phase.
    @Test func aSoundThatRisesAndFallsInsideThePhaseIsABreath() {
        let detector = Self.detector(to: 9, loud: [(3.5, 5)])
        #expect(detector.activityDetected(in: Self.breatheIn))
        #expect(!detector.activityDetected(in: Self.breatheOut))
    }

    /// The sign lights once the breath has fallen back (a sound still going may be noise), and goes off again within
    /// `holdSeconds`.
    @Test func theSignLightsAfterTheBreathNotDuringIt() {
        let detector = Self.detector(to: 9, loud: [(3.5, 5)])
        #expect(!detector.isActive(in: Self.breatheIn, at: 4.5))
        #expect(detector.isActive(in: Self.breatheIn, at: 5.05))
        #expect(!detector.isActive(in: Self.breatheIn, at: 5 + BreathingActivityDetector.holdSeconds + 0.1))
    }

    /// Changed 2026-12-11 (revision 2, Joel on the iPhone 11: one slow, gentle breath was never noticed). This test
    /// used to say a sound still going when its phase ends is not a breath for either phase. But one slow breath that
    /// follows the cue lasts the whole phase and ends just after it, so it was lost both ways. Now a breath belongs to
    /// the phase that holds its middle, as long as it falls back within `fallGraceSeconds` (1 s) of that phase's end.
    /// What stays out: a sound that has not fallen by then, and one that never falls (the 0230 run's noise, a hum).
    @Test func aSoundThatHasNotFallenWithinASecondOfItsPhaseIsNotABreath() {
        // 4.5 s to 7.5 s: its middle (6.0 s) is in Breathe out, and it falls inside Breathe out: a breath there. Since
        // revision 4 it also counts for Breathe in, which holds 1.5 s of it (a breath in straight into the breath out).
        let crossing = Self.detector(to: 12, loud: [(4.5, 7.5)])
        #expect(crossing.activityDetected(in: Self.breatheIn))
        #expect(crossing.activityDetected(in: Self.breatheOut))
        // 4.5 s to 7.2 s: its middle (5.85 s) is in Breathe in, which ended at 6 s, but it was still going at 7 s.
        let tooLate = Self.detector(to: 12, loud: [(4.5, 7.2)])
        #expect(!tooLate.activityDetected(in: Self.breatheIn))
        #expect(!tooLate.activityDetected(in: Self.breatheOut))
        // From 4.5 s on and never falling: nothing, in any phase.
        let never = Self.detector(to: 12, loud: [(4.5, 12)])
        #expect(!never.activityDetected(in: Self.breatheIn))
        #expect(!never.activityDetected(in: Self.breatheOut))
        #expect(BreathingActivityDetector.fallGraceSeconds == 1)
    }

    /// Joel, 2026-12-11 (iPhone 11): a single gentle breath in, then a long pause, was not noticed. Following the
    /// "Breathe in" cue, it runs the whole phase and ends just after it (here 3.2 s to 6.4 s). It is a breath for
    /// Breathe in (it holds its middle), and only for Breathe in.
    @Test func aSingleSlowBreathThatEndsJustAfterItsPhaseCountsForThatPhase() {
        let detector = Self.detector(to: 12, loud: [(3.2, 6.4)])
        #expect(detector.activityDetected(in: Self.breatheIn))
        #expect(!detector.activityDetected(in: Self.breatheOut))
        // A slow breath out on the cue (5.7 s) that ends just after Breathe out (9.3 s): Breathe out only.
        let out = Self.detector(to: 15, loud: [(5.7, 9.3)])
        #expect(!out.activityDetected(in: Self.breatheIn))
        #expect(out.activityDetected(in: Self.breatheOut))
        #expect(!out.activityDetected(in: BreathingWindow(start: 9, end: 12)))
    }

    /// Joel's 22:40 runs (build 52ceb45, breathing in every phase): a breath in that runs straight into the breath out,
    /// with no quiet between, is ONE sound to the detector (here 3.9 s to 8.0 s). It counted only for the phase holding
    /// its middle, so Breathe in was missed. Revision 4: it also counts for the neighbouring phase when at least a third
    /// of that phase (`sharedPhaseShare`, 1 s here) lies inside it. Never for a third phase. (The detector keeps 10 s,
    /// so these stop at 12 s to keep the rise.)
    @Test func aBreathInThatRunsStraightIntoTheBreathOutCountsForBoth() {
        let detector = Self.detector(to: 12, loud: [(3.95, 8.05)])         // middle 6.0 s: Breathe out
        #expect(detector.activityDetected(in: Self.breatheIn))
        #expect(detector.activityDetected(in: Self.breatheOut))
        #expect(!detector.activityDetected(in: BreathingWindow(start: 9, end: 12)))
        #expect(BreathingActivityDetector.sharedPhaseShare == 1.0 / 3.0)
        // The other way round: a breath out straight into the next breath in (7.3 s to 11.2 s, middle in 9-12).
        let outThenIn = Self.detector(to: 15, loud: [(7.3, 11.2)])
        #expect(!outThenIn.activityDetected(in: Self.breatheIn))
        #expect(outThenIn.activityDetected(in: Self.breatheOut))
        #expect(outThenIn.activityDetected(in: BreathingWindow(start: 9, end: 12)))
    }

    /// One sound counts for at most two phases: its middle's, and the neighbour holding more of it. 3.5 s to 9.9 s:
    /// middle 6.7 s (Breathe out); 2.5 s in Breathe in, 0.9 s in 9-12, so Breathe in and Breathe out only.
    @Test func oneSoundCountsForAtMostTwoPhases() {
        let detector = Self.detector(to: 12, loud: [(3.5, 9.9)])
        #expect(detector.activityDetected(in: Self.breatheIn))
        #expect(detector.activityDetected(in: Self.breatheOut))
        #expect(!detector.activityDetected(in: BreathingWindow(start: 9, end: 12)))
    }

    /// The share rule never rescues a sound that is not a breath for its own middle's phase: one that has not fallen
    /// 1 s after that phase, or never falls (a hum), still counts nowhere. A short spill (under a third) counts once.
    @Test func theSharedPhaseRuleNeedsAWholeBreath() {
        let tooLate = Self.detector(to: 12, loud: [(4.5, 7.2)])            // middle in Breathe in, still going at 7 s
        #expect(!tooLate.activityDetected(in: Self.breatheIn))
        #expect(!tooLate.activityDetected(in: Self.breatheOut))
        let never = Self.detector(to: 12, loud: [(3.5, 12)])
        #expect(!never.activityDetected(in: Self.breatheIn))
        #expect(!never.activityDetected(in: Self.breatheOut))
        let spill = Self.detector(to: 12, loud: [(3.2, 6.9)])              // 0.9 s into Breathe out: under 1 s
        #expect(spill.activityDetected(in: Self.breatheIn))
        #expect(!spill.activityDetected(in: Self.breatheOut))
    }

    /// The sign lights when that slow breath ends, even though the next phase has begun (it used to stay off).
    @Test func theSignLightsWhenASlowBreathEndsInTheNextPhase() {
        let detector = Self.detector(to: 12, loud: [(3.2, 6.4)])
        #expect(!detector.isActive(in: Self.breatheIn, at: 5.9))                  // still going: not yet
        #expect(detector.isActive(in: Self.breatheOut, at: 6.45))                 // it ended at 6.4 s
        #expect(!detector.isActive(in: Self.breatheOut, at: 6.4 + BreathingActivityDetector.holdSeconds + 0.1))
    }

    /// The coach's voice covered the start (those values never reach the detector): what follows can't be told from
    /// the coach's own echo, so it is not a breath. The next breath, heard from its start, is.
    @Test func aSoundWhoseStartTheCoachCoveredIsNotABreath() {
        let covered = Self.detector(to: 9, loud: [(3.5, 4.6)], missing: [(3, 4)])
        #expect(!covered.activityDetected(in: Self.breatheIn))
        let thenABreath = Self.detector(to: 9, loud: [(3.5, 4.6), (4.9, 5.6)], missing: [(3, 4)])
        #expect(thenABreath.activityDetected(in: Self.breatheIn))
    }

    /// The cue comes half a second early, so a breath may start just before its phase: it counts for the phase it
    /// ends in, and only that one.
    @Test func aBreathStartingOnTheCueCountsOnceForThePhaseItEndsIn() {
        let detector = Self.detector(to: 12, loud: [(5.6, 7)])
        #expect(!detector.activityDetected(in: Self.breatheIn))
        #expect(detector.activityDetected(in: Self.breatheOut))
    }
}

// MARK: - The fan false positive, step 1: a quiet level that follows the room (Joel, 2026-12-12)
// Joel's 005428 run (Slower, a fan on, NOT breathing) counted 2 of 2. Its CSV was deleted before it could become a
// fixture; what survives is its summary: in "Get comfortable" the fan's loudness line ran 0.0018 to 0.0038 and the
// quiet level learned there was 0.000854 (threshold 0.001707), so the level came from a few dips, not from the fan.
// The fan below is SYNTHETIC, built from those numbers only: it wobbles between 0.0018 and `top`, with one value in
// twelve dipping to 0.000854. Step 1: a breath found by the old rise-and-fall rule must also be above twice the
// room's background (the lowest 0.4 s average of the 8 s before it rose), never less than "Get comfortable"
// asked for. It only adds a condition, so the silent device runs can't find anything new (their tests still pin 0).

@MainActor
struct BreathAdaptiveQuietLevelTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row

    /// The synthetic fan, one value per 50 ms from 0.5 s to 13 s (Slower ends at 11 s, plus its 1 s allowance).
    static func fan(top: Float, period: Double = 2, dipEvery: Int = 12) -> [Row] {
        let low: Float = 0.0018
        return (0..<250).map { i in
            let t = 0.5 + Double(i) * 0.05
            let turn = t.truncatingRemainder(dividingBy: period) / period
            var level = low + (top - low) * Float(0.5 - 0.5 * cos(2 * Double.pi * turn))
            if i % dipEvery == 0 { level = 0.000_854 }
            return Row(t: t, rms: level, envelope: level, coachIgnored: false)
        }
    }

    /// The fan, wobbling between 0.0018 and 0.0034 (just under twice its own low point): before step 1 each wobble
    /// rose from a dip above the 0.0017 threshold and fell back, so both Slower phases counted and the sign lit.
    @Test func aFanThatStaysAboveTheQuietLevelLearnedFromItsDipsIsNotBreathing() {
        let rows = Self.fan(top: 0.0034)
        let judged = BreathDetectFixtureTests.judge(rows, pace: .slower)
        #expect(judged.map(\.heard) == [true, true])
        #expect(judged.map(\.detected) == [false, false], "\(judged.map(\.detected))")
        let defaults = BreathDetectFixtureTests.defaults()
        let (model, lit) = BreathDetectFixtureTests.run(rows, pace: .slower, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
        #expect(BreathingStreak.load(from: defaults).current == 0, "nothing saved")
        #expect(lit.isEmpty, "the sign lit at \(lit)")
    }

    /// Quiet (0.001) until `from`, then a noise at `noise` that dips back to 0.001 for one value in `dipEvery` (nil:
    /// steady), with `loud` stretches at 0.012.
    static func detector(to: Double, noise: Float, from: Double = 3, dipEvery: Int? = nil,
                         loud: [(Double, Double)] = []) -> BreathingActivityDetector {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for i in 0..<Int((to / 0.05).rounded()) {
            let t = Double(i) * 0.05
            var level: Float = t < from - 1e-9 ? 0.001 : noise
            if let dipEvery, i % dipEvery == 0 { level = 0.001 }
            if loud.contains(where: { t >= $0.0 - 1e-9 && t < $0.1 - 1e-9 }) { level = 0.012 }
            detector.add(Point(t: t, rms: level, envelope: level))
        }
        return detector
    }

    /// A noise that comes on after "Get comfortable" and stays: the threshold follows it up to twice its level.
    @Test func theThresholdFollowsANoiseThatStaysOn() {
        let detector = Self.detector(to: 15, noise: 0.004)
        let threshold = detector.threshold ?? 0
        #expect(abs(threshold - 0.008) < 0.000_1, "\(threshold)")
    }

    /// The threshold never goes below what "Get comfortable" learned (decision 11 is still open): a room that gets
    /// quieter keeps the first level.
    @Test func theThresholdNeverGoesBelowGetComfortable() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for i in 0..<300 {
            let t = Double(i) * 0.05
            let level: Float = t < 3 ? 0.002 : 0.000_8
            detector.add(Point(t: t, rms: level, envelope: level))
        }
        let threshold = detector.threshold ?? 0
        #expect(abs(threshold - 0.004) < 0.000_01, "\(threshold)")
    }

    /// A room with a noise from the start (0.004) that dips to the quiet (0.001) now and then, so "Get comfortable"
    /// learns 0.001 from the dips. Before step 1 every stretch of the noise between two dips rose and fell like a
    /// breath, in every phase. Now the noise is the room's background and counts nowhere, and a breath (3x the noise)
    /// over it still counts.
    @Test func aBreathOverANoiseThatDipsCountsAndTheNoiseDoesNot() {
        let detector = Self.detector(to: 16, noise: 0.004, from: 0, dipEvery: 12, loud: [(12.2, 13.2)])
        #expect(detector.activityDetected(in: BreathingWindow(start: 12, end: 15)))
        for start in [6.0, 9.0] {
            #expect(!detector.activityDetected(in: BreathingWindow(start: start, end: start + 3)), "\(start)")
        }
    }

    /// A hum that comes on just after "Get comfortable" and stays (Slower, 4 s phases): once the threshold has caught
    /// up with it, the hum is under the raised bar, which must not read as the hum "falling back" like the end of a
    /// breath: the rise and fall are still judged against the "Get comfortable" threshold.
    @Test func aHumThatComesOnNeverCountsEvenOnceTheThresholdHasCaughtUp() {
        let detector = Self.detector(to: 13, noise: 0.006, from: 3.2)
        for window in [BreathingWindow(start: 3, end: 7), BreathingWindow(start: 7, end: 11)] {
            #expect(!detector.activityDetected(in: window), "\(window)")
            for t in stride(from: window.start, to: window.end + 1, by: 0.05) {
                #expect(!detector.isActive(in: window, at: t), "lit at \(t)")
            }
        }
    }
}

// MARK: - The fan false positive, step 2: a breath must sound like a breath (Joel, 2026-12-12)
// Joel's 04:10 run (Standard, a fan ON, NOT breathing, build 27ea825) counted 2 of 4. Between two bursts the room was
// as quiet as with the fan off; each burst rose from that quiet, stayed up about 2 s and fell back, so loudness, the
// room background (step 1) and the 1 s allowance all let it through. What gave it away is its hiss: about 0.01 for
// the whole sound, where the quiet room's own hiss is about 0.06 to 0.1. A breath is a hiss (decision 6); a fan's air
// on the microphone is low rumble. The replay helpers now pass each value's hiss to the detector. Runs from before the
// hiss column have hiss 0 ("not measured") and are judged by loudness only, exactly as before: that is NOT a check
// of the hiss rule against real breaths. No breathing run with hiss values exists yet.

@MainActor
struct BreathHissGateTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row

    /// The fan-on run: it must not count, no phase has breathing, and the sign never lights. On the phone (and
    /// before step 2) Breathe out 1 and Breathe out 2 had breathing and the session counted.
    @Test func joelsFanGustsAreNotBreathing() {
        let rows = BreathDetectFixtures.silentFanGustsStandard
        #expect(rows.count == 294)
        #expect(rows.allSatisfy { !$0.coachIgnored }, "no value was the coach")
        #expect(rows.allSatisfy { $0.hiss > 0 }, "every value carries its hiss")
        let judged = BreathDetectFixtureTests.judge(rows, pace: .standard)
        #expect(judged.map(\.heard) == [true, true, true, true])
        #expect(judged.map(\.detected) == [false, false, false, false], "\(judged.map(\.detected))")
        let defaults = BreathDetectFixtureTests.defaults()
        let (model, lit) = BreathDetectFixtureTests.run(rows, pace: .standard, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 0, "\(model.phasesWithBreathing)")
        #expect(!model.sessionCounted)
        #expect(model.showNotCountedNotice)
        #expect(BreathingStreak.load(from: defaults).current == 0, "nothing saved")
        #expect(lit.isEmpty, "the sign lit at \(lit)")
    }

    /// The two fan-off runs just before it: 0 of 4 and not counted, on the phone and here.
    @Test func joelsFanOffRunsStayAtZero() {
        for (index, rows) in [BreathDetectFixtures.silentNoFanStandardA,
                              BreathDetectFixtures.silentNoFanStandardB].enumerated() {
            let judged = BreathDetectFixtureTests.judge(rows, pace: .standard)
            #expect(judged.map(\.heard) == [true, true, true, true], "run \(index)")
            #expect(judged.map(\.detected) == [false, false, false, false], "run \(index): \(judged.map(\.detected))")
            let defaults = BreathDetectFixtureTests.defaults()
            let (model, lit) = BreathDetectFixtureTests.run(rows, pace: .standard, defaults: defaults)
            #expect(model.status == .finished, "run \(index)")
            #expect(model.heardPhases == 4, "run \(index)")
            #expect(model.phasesWithBreathing == 0, "run \(index)")
            #expect(!model.sessionCounted, "run \(index)")
            #expect(lit.isEmpty, "run \(index): the sign lit at \(lit)")
        }
    }

    /// Joel's nine runs of 2026-12-12 04:42-04:46 on the hiss-gate build (17b87b6), each with what the phone showed:
    /// which phases had breathing (In 1, Out 1, In 2, Out 2) and whether the session counted. The replay must match
    /// the phone. Breathing: 2, 3, 4, 4 and 4 of 4 (17 of 20 phases), all five counted. NOT breathing: 0, 1, 0 and 1
    /// of 4 (2 false phases of 16: 044432 Out 1, a hissy 0.19 sound; 044546 In 2, hiss 0.059), none counted. Without the
    /// hiss gate the two fan-on silent runs (044511, 044546) would have counted (3 and 2 of 4: the fan's sounds have a
    /// hiss of 0.007 to 0.023).
    static let joelsNineRuns: [(name: String, rows: [Row], detected: [Bool], counted: Bool)] = [
        ("044210 breathing, fan off", BreathDetectFixtures.breathingFanOffTwoOfFour, [true, false, true, false], true),
        ("044243 breathing, fan off", BreathDetectFixtures.breathingFanOffThreeOfFour, [true, false, true, true], true),
        ("044313 breathing, fan off", BreathDetectFixtures.breathingFanOffFourOfFour, [true, true, true, true], true),
        ("044356 NOT breathing, fan off", BreathDetectFixtures.silentNoFanStandardC, [false, false, false, false], false),
        ("044432 NOT breathing, fan off", BreathDetectFixtures.silentNoFanStandardD, [false, true, false, false], false),
        ("044511 NOT breathing, fan on", BreathDetectFixtures.silentFanGustsStandardB, [false, false, false, false], false),
        ("044546 NOT breathing, fan on", BreathDetectFixtures.silentFanGustsStandardC, [false, false, true, false], false),
        ("044621 breathing, fan on", BreathDetectFixtures.breathingFanOnA, [true, true, true, true], true),
        ("044649 breathing, fan on", BreathDetectFixtures.breathingFanOnB, [true, true, true, true], true),
    ]

    @Test func joelsNineRunsReplayAsOnThePhone() {
        for run in Self.joelsNineRuns {
            #expect(run.rows.count >= 278, "\(run.name)")
            #expect(run.rows.allSatisfy { !$0.coachIgnored && $0.hiss > 0 }, "\(run.name): no coach, hiss on every value")
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: .standard)
            #expect(judged.map(\.heard) == [true, true, true, true], "\(run.name)")
            #expect(judged.map(\.detected) == run.detected, "\(run.name): \(judged.map(\.detected))")
            let defaults = BreathDetectFixtureTests.defaults()
            let (model, lit) = BreathDetectFixtureTests.run(run.rows, pace: .standard, defaults: defaults)
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.heardPhases == 4, "\(run.name)")
            #expect(model.phasesWithBreathing == run.detected.filter { $0 }.count, "\(run.name)")
            #expect(model.sessionCounted == run.counted, "\(run.name)")
            #expect(lit.isEmpty == !run.detected.contains(true), "\(run.name): the sign lit at \(lit)")
        }
    }

    /// Why three breaths out were missed (044210 Out 1 and Out 2, 044243 Out 1): NOT the hiss gate. Each is plain to
    /// see in the hiss (0.30 to 0.34 over the phase, 8.6x to 9.8x the 0.035 limit), but it reached the loudness bar
    /// (twice the "Get comfortable" quiet level) for one value at most, short of the 5 a breath needs, so no sound
    /// ever reached the hiss gate. Lowering the breath-out hiss limit to 0.030 or 0.025 changed none of the twelve
    /// 2026-12-12 runs (replayed 2026-12-12, revision 8 experiment; not shipped).
    @Test func joelsMissedBreathOutsWereHissyButUnderTheLoudnessBar() {
        let missed: [(name: String, rows: [Row], phase: BreathingWindow)] = [
            ("044210 Out 1", BreathDetectFixtures.breathingFanOffTwoOfFour, BreathingWindow(start: 6, end: 9)),
            ("044210 Out 2", BreathDetectFixtures.breathingFanOffTwoOfFour, BreathingWindow(start: 12, end: 15)),
            ("044243 Out 1", BreathDetectFixtures.breathingFanOffThreeOfFour, BreathingWindow(start: 6, end: 9)),
        ]
        for miss in missed {
            let points = miss.rows.map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
            let quiet = BreathingActivityDetector.quietLevel(of: points, leadInSeconds: BreathingPlan.leadInSeconds) ?? 1
            let bar = max(quiet, BreathingActivityDetector.quietFloor) * BreathingActivityDetector.thresholdMultiple
            let inPhase = points.filter { $0.t >= miss.phase.start && $0.t < miss.phase.end }
            let hiss = BreathingActivityDetector.hiss(of: inPhase[...]) ?? 0
            #expect(hiss > 0.29, "\(miss.name): \(hiss)")
            #expect(hiss > BreathingActivityDetector.minimumHiss * 8, "\(miss.name): far above the hiss limit")
            let loud = inPhase.filter { $0.envelope > bar }.count
            #expect(loud < BreathingActivityDetector.sustainCount, "\(miss.name): \(loud) values over the bar \(bar)")
        }
    }

    /// A quiet room (0.001, hiss 0.08) with one loud sound (0.012) from 6.5 s to 7.5 s, inside Breathe out (6-9 s).
    static func detector(soundHiss: Float, roomHiss: Float = 0.08) -> BreathingActivityDetector {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for i in 0..<200 {
            let t = Double(i) * 0.05
            let loud = t >= 6.5 - 1e-9 && t < 7.5 - 1e-9
            let level: Float = loud ? 0.012 : 0.001
            detector.add(Point(t: t, rms: level, envelope: level, hiss: loud ? soundHiss : roomHiss))
        }
        return detector
    }

    static let breatheOut = BreathingWindow(start: 6, end: 9)

    /// The same rise and fall: a hissy sound is a breath, a low rumble (the fan's 0.01) is not, and the sign lights
    /// only for the breath.
    @Test func aLoudLowRumbleIsNotABreathButAHissIs() {
        let rumble = Self.detector(soundHiss: 0.01)
        #expect(!rumble.activityDetected(in: Self.breatheOut))
        #expect(!rumble.isActive(in: Self.breatheOut, at: 7.55))
        let hiss = Self.detector(soundHiss: 0.2)
        #expect(hiss.activityDetected(in: Self.breatheOut))
        #expect(hiss.isActive(in: Self.breatheOut, at: 7.55))
    }

    /// The limit (provisional until Joel records breathing with this build): 0.035 for the whole sound. Just under it
    /// is not a breath; at it is.
    @Test func theLimitIsTheWholeSoundsHiss() {
        #expect(BreathingActivityDetector.minimumHiss == 0.035)
        #expect(!Self.detector(soundHiss: 0.034).activityDetected(in: Self.breatheOut))
        #expect(Self.detector(soundHiss: 0.036).activityDetected(in: Self.breatheOut))
    }

    /// The whole sound's hiss weighs each value by its loudness: a loud rumbling value outweighs a quiet hissy one.
    @Test func theWholeSoundsHissWeighsTheLoudValuesMost() {
        let points = [Point(t: 0, rms: 0.01, envelope: 0.01, hiss: 0.01),
                      Point(t: 0.05, rms: 0.0005, envelope: 0.005, hiss: 0.3)]
        // sqrt((0.01² × 0.01² + 0.0005² × 0.3²) / (0.01² + 0.0005²)) = 0.018
        let hiss = BreathingActivityDetector.hiss(of: points[...]) ?? 1
        #expect(abs(hiss - 0.018) < 0.001, "\(hiss)")
        #expect(hiss < BreathingActivityDetector.minimumHiss)
        #expect(BreathingActivityDetector.hiss(of: [Point(t: 0, rms: 0.01, envelope: 0.01)][...]) == nil,
                "hiss 0 is not measured")
    }

    /// Values with no hiss measured (0: the runs before the hiss column, and the synthetic tests) are judged by
    /// loudness only, as before step 2. This keeps the older fixtures' results; it does not test breaths' hiss.
    @Test func aSoundWithNoHissMeasuredIsJudgedByLoudnessOnly() {
        #expect(Self.detector(soundHiss: 0, roomHiss: 0).activityDetected(in: Self.breatheOut))
    }
}

// MARK: - Six unread coach-off runs, 2026-12-12 23:51 to 2026-12-13 00:19 (analysed 2026-12-17)
// Joel breathing, coach OFF in all six (no value marked as the coach), recorded on the hiss-gate build: three with
// AirPods for the sound (fan on: Standard, Natural, Slower), three on the speaker (fan on: Standard, Slower; fan off:
// Slower). The microphone was the iPhone's own in every run (route row). The replay must give back exactly what the
// phone wrote in its `phase` and `end` rows. Analysis: docs/agent-logs/2026-12-17-six-unread-breath-runs.md.

@MainActor
struct SixUnreadBreathRunsTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row

    /// Each run with the phone's `phase` rows (heard, detected) and its `end` row (nil: no end row, he ended it early).
    static let runs: [(name: String, rows: [Row], pace: BreathingPace, values: Int,
                       heard: [Bool], detected: [Bool], counted: Bool?)] = [
        ("235129 AirPods fan on", BreathDetectFixtures.breathingAirPodsFanOnStandard, .standard, 278,
         [true, true, true, true], [true, true, true, true], true),
        ("235342 AirPods fan on", BreathDetectFixtures.breathingAirPodsFanOnNatural, .natural, 420,
         [true, true, true, true], [true, false, true, true], nil),
        ("235431 AirPods fan on", BreathDetectFixtures.breathingAirPodsFanOnSlower, .slower, 198,
         [true, true], [true, true], true),
        ("000018 speaker fan on", BreathDetectFixtures.breathingSpeakerFanOnStandard, .standard, 280,
         [true, true, true, true], [true, true, true, true], true),
        ("000102 speaker fan on", BreathDetectFixtures.breathingSpeakerFanOnSlower, .slower, 212,
         [true, true], [true, true], true),
        ("001947 speaker fan off", BreathDetectFixtures.breathingSpeakerFanOffSlower, .slower, 212,
         [true, true], [true, true], true),
    ]

    @Test func joelsSixCoachOffRunsReplayAsOnThePhone() {
        for run in Self.runs {
            #expect(run.rows.count == run.values, "\(run.name)")
            #expect(run.rows.allSatisfy { !$0.coachIgnored && $0.hiss > 0 }, "\(run.name): no coach, hiss on every value")
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: run.pace)
            #expect(judged.map(\.heard) == run.heard, "\(run.name): \(judged.map(\.heard))")
            #expect(judged.map(\.detected) == run.detected, "\(run.name): \(judged.map(\.detected))")
            guard let counted = run.counted else { continue }   // no end row: the replay would run on to the timer
            let defaults = BreathDetectFixtureTests.defaults()
            let (model, lit) = BreathDetectFixtureTests.run(run.rows, pace: run.pace, defaults: defaults)
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.heardPhases == run.heard.filter { $0 }.count, "\(run.name): \(model.heardPhases)")
            #expect(model.phasesWithBreathing == run.detected.filter { $0 }.count,
                    "\(run.name): \(model.phasesWithBreathing)")
            #expect(model.sessionCounted == counted, "\(run.name)")
            #expect(BreathingStreak.load(from: defaults).current == (counted ? 1 : 0), "\(run.name)")
            #expect(lit.isEmpty == !run.detected.contains(true), "\(run.name): the sign lit at \(lit)")
        }
    }

    /// Two real breaths these runs show under the loudness bar (twice the "Get comfortable" quiet level, which the fan
    /// raised), both plainly hissy: 235342's breath out from 6.99 s to 9.09 s (the 7-11 s stretch the phone missed),
    /// and 000102's breath in from 4.46 s to 5.56 s (Breathe in 1 still counted, but on a louder, low-hiss sound right
    /// after it, 5.66-5.91 s, whole-sound hiss 0.037). Neither is a hiss problem. In 235342 the one piece over the
    /// "Get comfortable" bar long enough (7.14-7.44 s, 6 values) was blocked by the room-background bar, which the
    /// fan had lifted to 1.31x it: its loudest value is 0.010611 against a bar of 0.010618.
    @Test func joelsSoftBreathsWithTheFanOnAreHissyButUnderTheLoudnessBar() {
        let cases: [(name: String, rows: [Row], from: Double, to: Double, overBar: Int)] = [
            ("235342 stretch 2", BreathDetectFixtures.breathingAirPodsFanOnNatural, 6.98, 9.09, 8),
            ("000102 Breathe in 1", BreathDetectFixtures.breathingSpeakerFanOnSlower, 4.46, 5.57, 2),
        ]
        for c in cases {
            let points = c.rows.map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
            let quiet = BreathingActivityDetector.quietLevel(of: points, leadInSeconds: BreathingPlan.leadInSeconds) ?? 1
            let bar = max(quiet, BreathingActivityDetector.quietFloor) * BreathingActivityDetector.thresholdMultiple
            let breath = points.filter { $0.t >= c.from && $0.t <= c.to }
            let hiss = BreathingActivityDetector.hiss(of: breath[...]) ?? 0
            #expect(hiss > 0.2, "\(c.name): \(hiss)")
            #expect(hiss > BreathingActivityDetector.minimumHiss * 5, "\(c.name): far above the hiss bar")
            #expect(breath.filter { $0.envelope > bar }.count == c.overBar, "\(c.name): over the bar \(bar)")
        }
        // 235342: the 7.14-7.44 s piece clears the "Get comfortable" bar for 6 values, the background bar for none.
        let points = BreathDetectFixtures.breathingAirPodsFanOnNatural
            .map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
        let quiet = BreathingActivityDetector.quietLevel(of: points, leadInSeconds: BreathingPlan.leadInSeconds) ?? 1
        let rise = 7.138                                         // the piece's first value
        let background = BreathingActivityDetector.background(before: rise, in: points.filter { $0.t < rise }) ?? 0
        let gcBar = max(quiet, BreathingActivityDetector.quietFloor) * BreathingActivityDetector.thresholdMultiple
        let raisedBar = max(quiet, BreathingActivityDetector.quietFloor, background)
            * BreathingActivityDetector.thresholdMultiple
        let piece = points.filter { $0.t >= rise && $0.t < 7.43 }
        #expect(piece.count == 6)
        #expect(piece.filter { $0.envelope > gcBar }.count == 6, "\(gcBar)")
        #expect(piece.filter { $0.envelope > raisedBar }.isEmpty, "\(raisedBar)")
        #expect(raisedBar / gcBar > 1.3 && raisedBar / gcBar < 1.32, "\(raisedBar / gcBar)")
    }
}

// MARK: - Joel's 2026-12-21 15:27 run (coach on, speaker, breathing)

// Joel's iPhone 11 run of 2026-12-21 15:27:08 (presumably the build of 3f8e367; the CSV has no build stamp): Standard, coach ON, out: Speaker (no AirPods),
// in: the iPhone's own microphone, breathing in every phase. On the phone: 3 of 4, counted; Breathe out 1 showed "not
// detected". His 12-17 retest (075622: the same, but AirPods for the sound) found 4 of 4. The replay must give back
// exactly what the phone wrote. Analysis: docs/agent-logs/2026-12-21-paced-breathing-152708-sim-run.md.

@MainActor
struct CoachOnSpeakerRunDecember21Tests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row
    static let rows = BreathDetectFixtures.coachOnBreathingSpeakerDecember21

    /// On the phone (build of 3f8e367): 3 of 4, Breathe out 1 missed. Since the 2026-12-21 fix: 4 of 4 (Breathe out 1
    /// counts on its hissy core, below).
    @Test func joelsDecember21RunNowFindsAllFourPhases() {
        #expect(Self.rows.count == 280)
        #expect(Self.rows.filter(\.coachIgnored).count == 113)
        let judged = BreathDetectFixtureTests.judge(Self.rows, pace: .standard)
        #expect(judged.map(\.heard) == [true, true, true, true], "\(judged.map(\.heard))")
        #expect(judged.map(\.detected) == [true, true, true, true], "\(judged.map(\.detected))")
        let defaults = BreathDetectFixtureTests.defaults()
        let (model, lit) = BreathDetectFixtureTests.run(Self.rows, pace: .standard, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 4)
        #expect(model.sessionCounted)
        #expect(BreathingStreak.load(from: defaults).current == 1)
        #expect(!lit.isEmpty)
    }

    /// Why Breathe out 1 was missed. The breath out rose under the coach's "Breathe out" line (over the bar at 6.405 s,
    /// inside the coach's stretch), so the first value the detector kept (6.955 s) was already over the bar; it was still
    /// over it at 8.555 s, when the coach's next line ("Breathe in") began. Such a sound is judged by the after-coach bar
    /// (`minimumHissAfterCoach`, 0.2) instead of the normal one (`minimumHiss`, 0.035). Its whole-sound hiss is about
    /// 0.12: its first part is breath-like (about 0.2), but its louder last part (from 7.8 s) is low rumble (under 0.08),
    /// like air hitting the microphone. Breathe out 2 is even less hissy than the 0.2 bar (about 0.17) and counted,
    /// because it rose from a quiet value the detector heard, so only the 0.035 bar applied.
    /// Since the 2026-12-21 fix such a sound also counts when it has a hissy core (`hissyCoreHiss`, `sustainCount` values),
    /// the same test the coach-gap rule already used: this one has 18 hissy values, so Breathe out 1 now counts.
    @Test func breathOutOneBeganUnderTheCoachAndNowCountsOnItsHissyCore() {
        let points = Self.rows.map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
        let quiet = BreathingActivityDetector.quietLevel(of: points, leadInSeconds: BreathingPlan.leadInSeconds) ?? 1
        let bar = max(quiet, BreathingActivityDetector.quietFloor) * BreathingActivityDetector.thresholdMultiple
        // The coach's stretch just before: its last value is already over the bar.
        let coachTail = Self.rows.filter { $0.t > 6.88 && $0.t < 6.93 }
        #expect(coachTail.count == 1 && coachTail.allSatisfy { $0.coachIgnored && $0.envelope > bar })
        // What the detector kept of Breathe out 1: 6.955 s to 8.555 s, all over the bar, the coach on either side.
        let kept = Self.rows.filter { $0.t > 6.93 && $0.t < 8.58 }
        #expect(kept.count == 33)
        #expect(kept.allSatisfy { !$0.coachIgnored && $0.envelope > bar }, "\(bar)")
        #expect(Self.rows.first { $0.t > 8.58 }?.coachIgnored == true, "the coach's next line covers its fall")
        let keptPoints = points.filter { $0.t > 6.93 && $0.t < 8.58 }
        let whole = BreathingActivityDetector.hiss(of: keptPoints[...]) ?? 0
        #expect(whole > 0.11 && whole < 0.14, "\(whole)")
        #expect(whole < BreathingActivityDetector.minimumHissAfterCoach)
        #expect(whole > BreathingActivityDetector.minimumHiss * 3, "it would pass the normal bar easily")
        let first = BreathingActivityDetector.hiss(of: keptPoints.filter { $0.t < 7.78 }[...]) ?? 0
        let last = BreathingActivityDetector.hiss(of: keptPoints.filter { $0.t >= 7.78 }[...]) ?? 0
        #expect(first > 0.19 && first < 0.22, "\(first)")
        #expect(last < 0.08, "\(last)")
        let loudestFirst = keptPoints.filter { $0.t < 7.78 }.map(\.rms).max() ?? 0
        let loudestLast = keptPoints.filter { $0.t >= 7.78 }.map(\.rms).max() ?? 0
        #expect(loudestLast > loudestFirst * 1.5, "the rumble is the louder part: \(loudestLast) vs \(loudestFirst)")
        let core = keptPoints.filter { $0.hiss >= BreathingActivityDetector.hissyCoreHiss }.count
        #expect(core == 18, "\(core)")
        #expect(core >= BreathingActivityDetector.sustainCount)
        #expect(BreathDetectFixtureTests.judge(Self.rows, pace: .standard)[1].detected, "the fix: it counts")
        // Breathe out 2: from the quiet (13.505 s) to its fall (15.105 s); whole-sound hiss about 0.17, and it counted.
        let outTwo = points.filter { $0.t > 13.48 && $0.t < 15.08 }
        let outTwoHiss = BreathingActivityDetector.hiss(of: outTwo[...]) ?? 0
        #expect(outTwoHiss > 0.15 && outTwoHiss < BreathingActivityDetector.minimumHissAfterCoach, "\(outTwoHiss)")
        #expect(BreathDetectFixtureTests.judge(Self.rows, pace: .standard)[3].detected)
    }

    /// A second way the coach costs a breath, seen in the simulator runs of 2026-12-21 and then found in Joel's 23:57 run
    /// (2026-12-13, coach on, speaker, fan on, breathing). The room-background bar (step 1 of the fan fix) is twice the
    /// quietest 0.4 s of the 8 s before a sound rose, from the values the detector kept. With the coach on, the quiet
    /// moments between breaths fall under the coach's lines (the coach speaks at the turns), so what is left is mostly
    /// breath and the bar climbs. 23:57's Breathe out 2 (12.904 s to 13.654 s, under the coach's line at its start) is
    /// over the "Get comfortable" bar for 15 values and very hissy (about 0.48), but the background had climbed to 1.83x
    /// that bar, and it clears the raised bar for under 5 values, so it is missed. ROADMAP item 21 had it as "too quiet".
    /// The 2026-12-21 fix: the coach's voice can only add sound, so the quietest stretch heard UNDER a coach line still says
    /// how quiet the room is. The background now reads every value heard (kept or under the coach), so here it is the
    /// room's own quiet (about 1x) and Breathe out 2 counts.
    @Test func withTheCoachOnTheRoomBackgroundBarNoLongerClimbsOverABreath() {
        let rows = BreathDetectFixtures.coachOnBreathingSpeakerFanOnF
        let kept = rows.filter { !$0.coachIgnored }.map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
        let quiet = BreathingActivityDetector.quietLevel(of: kept, leadInSeconds: BreathingPlan.leadInSeconds) ?? 1
        let gcBar = max(quiet, BreathingActivityDetector.quietFloor) * BreathingActivityDetector.thresholdMultiple
        let rise = 12.904
        #expect(rows.first { $0.t > 12.85 && $0.t < 12.9 }?.coachIgnored == true, "it began under the coach's line")
        let background = BreathingActivityDetector.background(before: rise, in: kept.filter { $0.t < rise }) ?? 0
        let raisedBar = max(quiet, BreathingActivityDetector.quietFloor, background)
            * BreathingActivityDetector.thresholdMultiple
        let piece = kept.filter { $0.t >= rise && $0.t < 13.66 }
        #expect(piece.count == 16)
        #expect(piece.filter { $0.envelope > gcBar }.count == 15, "\(gcBar)")
        #expect(piece.filter { $0.envelope > raisedBar }.count < BreathingActivityDetector.sustainCount, "\(raisedBar)")
        #expect(raisedBar / gcBar > 1.8 && raisedBar / gcBar < 1.86, "\(raisedBar / gcBar)")
        #expect((BreathingActivityDetector.hiss(of: piece[...]) ?? 0) > 0.45)
        // Every value heard, the coach's stretches included (11.6 s to 12.85 s is the room at about 1.05x the quiet).
        let heard = rows.map { Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
        let roomBackground = BreathingActivityDetector.background(before: rise, in: heard.filter { $0.t < rise }) ?? 0
        let roomBar = max(quiet, BreathingActivityDetector.quietFloor, roomBackground)
            * BreathingActivityDetector.thresholdMultiple
        #expect(roomBar / gcBar < 1.15, "\(roomBar / gcBar)")
        #expect(piece.filter { $0.envelope > roomBar }.count >= BreathingActivityDetector.sustainCount, "\(roomBar)")
        #expect(BreathDetectFixtureTests.judge(rows, pace: .standard)[3].detected, "the fix: it counts")
    }
}

// MARK: - Coach-on fix (Joel, 2026-12-21: detect his breaths in and out with the coach on and off)

/// Two changes, both only for sounds heard around the coach's lines, and both can only ADD breaths (with the coach off
/// nothing changes): (1) a sound that began under the coach's line also counts when it has a hissy core of its own
/// (`sustainCount` values with a hiss of at least `hissyCoreHiss`, each louder than the room's quiet level itself), not
/// only with a whole-sound hiss of `minimumHissAfterCoach`; (2) the
/// room's background reads the values heard under the coach's lines too (`skipCoachValue(heard:)`), so it no longer
/// climbs when the quiet moments fall under them. Analysis: docs/agent-logs/2026-12-21-paced-breathing-coach-on-off-fix.md.
@MainActor
struct BreathCoachOnFixDecember21Tests {
    typealias Point = MicBreathEnvelopeFollower.Point
    typealias Row = BreathDetectFixtures.Row

    /// A quiet room (0.01, hiss 0.1) with a 3 s lead-in; the coach's line covers 2.5 s to 3.8 s; a sound already going
    /// when it ends: `head` values at 0.03 with hiss `headHiss`, then 16 values at 0.08 with hiss 0.03 (a loud low
    /// rumble, like breath air on the microphone), then the quiet again.
    static func underTheCoach(headHiss: Float, head: Int = 8) -> [BreathingWindow] {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for step in 0..<160 {
            let t = Double(step) * 0.05
            let quiet = Point(t: t, rms: 0.01, envelope: 0.01, hiss: 0.1)
            if t >= 2.5 - 1e-9 && t < 3.8 - 1e-9 {
                detector.skipCoachValue(heard: quiet)
                continue
            }
            let into = Int(((t - 3.8) / 0.05).rounded())
            if into >= 0 && into < head {
                detector.add(Point(t: t, rms: 0.03, envelope: 0.03, hiss: headHiss))
            } else if into >= head && into < head + 16 {
                detector.add(Point(t: t, rms: 0.08, envelope: 0.08, hiss: 0.03))
            } else {
                detector.add(quiet)
            }
        }
        return detector.breaths()
    }

    /// Like Joel's 152708 and 23:57 Breathe out 1: breath-like at its start, a louder rumble at its end. Its whole-sound
    /// hiss (weighted by loudness) is about 0.08, under the after-coach bar, but it has a hissy core of 8 values.
    @Test func aBreathUnderTheCoachWithARumblingEndCountsOnItsHissyCore() {
        #expect(Self.underTheCoach(headHiss: 0.3).count == 1)
    }

    /// The coach's own voice and air on the microphone are low hiss throughout (0.01 to 0.06 on the iPhone 11): no
    /// hissy core, so such a sound going on after the coach's line still never counts.
    @Test func aLowHissSoundUnderTheCoachStillDoesNot() {
        #expect(Self.underTheCoach(headHiss: 0.08).isEmpty)
        #expect(Self.underTheCoach(headHiss: 0.3, head: 4).isEmpty, "4 hissy values are not a core")
    }

    /// A loud coach line ends and the app starts listening while the smoothed loudness is still falling from it: each
    /// 50 ms value's own sound is just the room (0.01, the room's own hiss 0.12, at the hissy-core bar), but the smoothed
    /// line stays over the bar for 8 values. Found by BreathAudioPathTests (coach bleed at 30x and 100x the room, the
    /// coach's end reported 0.2 to 0.35 s early). Not a breath: the values of a hissy core must be louder than the room
    /// themselves, not only through the smoothing's memory of the coach.
    @Test func theSmoothingsFallAfterALoudCoachLineIsNotAHissyCore() {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        var envelope: Float = 0.01
        for step in 0..<160 {
            let t = Double(step) * 0.05
            if t >= 2.5 - 1e-9 && t < 3.8 - 1e-9 {
                envelope = 0.3                                                // the coach's line, loud
                detector.skipCoachValue(heard: Point(t: t, rms: 0.3, envelope: 0.3, hiss: 0.03))
                continue
            }
            envelope += MicBreathEnvelope.alpha() * (0.01 - envelope)        // falls back to the room
            detector.add(Point(t: t, rms: 0.01, envelope: envelope, hiss: 0.12))
        }
        #expect(detector.breaths().isEmpty, "\(detector.breaths())")
    }

    /// Breaths of 0.05 kept, the quiet between them always under the coach's lines (heard at `coachLevel`), then a quiet
    /// moment of 0.3 s heard and a softer breath (0.03, hiss 0.4) at 13.3 s to 14.5 s. Whether that breath counts.
    static func softBreathAfterCoachCoveredQuiet(coachLevel: Float, tellsTheDetector: Bool = true) -> Bool {
        var detector = BreathingActivityDetector(leadInSeconds: 3)
        for step in 0..<320 {
            let t = Double(step) * 0.05 + 1e-6
            let quiet = Point(t: t, rms: 0.01, envelope: 0.01, hiss: 0.1)
            if t < 3 {
                detector.add(quiet)
                continue
            }
            if t < 13 {
                let inCycle = (t - 3).truncatingRemainder(dividingBy: 2.5)
                if inCycle < 1.5 {
                    detector.add(Point(t: t, rms: 0.05, envelope: 0.05, hiss: 0.4))
                } else if tellsTheDetector {
                    detector.skipCoachValue(heard: Point(t: t, rms: coachLevel, envelope: coachLevel, hiss: 0.03))
                } else {
                    detector.skipCoachValue()
                }
                continue
            }
            let soft = t >= 13.3 && t < 14.5
            detector.add(soft ? Point(t: t, rms: 0.03, envelope: 0.03, hiss: 0.4) : quiet)
        }
        return detector.breaths().contains { $0.start > 13.2 && $0.start < 13.4 }
    }

    /// The room's background now reads the quiet heard under the coach's lines, so it stays at the room (0.01) and the
    /// soft breath (3x the room) counts. Told only "a value was dropped" (as before the fix), the background is the
    /// breaths' own 0.05, its bar 0.1, and the breath is missed: the 23:57 Breathe out 2 case.
    @Test func quietHeardUnderTheCoachKeepsTheRoomBackgroundDown() {
        #expect(Self.softBreathAfterCoachCoveredQuiet(coachLevel: 0.01))
        #expect(!Self.softBreathAfterCoachCoveredQuiet(coachLevel: 0.01, tellsTheDetector: false))
    }

    /// The coach's voice can only add sound. A loud voice under the coach's lines (0.2) never lowers the background
    /// below what the kept values already gave, so it changes nothing.
    @Test func aLoudCoachVoiceChangesNothing() {
        #expect(!Self.softBreathAfterCoachCoveredQuiet(coachLevel: 0.2))
    }

    /// Every device run, before (a7698d6) and after the fix: phases with breathing (Y) per Breathe in / Breathe out
    /// (Natural: per 4 s stretch). Only additions, all in coach-on runs Joel breathed in; no run where he was NOT breathing
    /// changes (the two false phases there, 044432 and 044546, were there before and their sessions did not count).
    static let allRuns: [(name: String, rows: [Row], pace: BreathingPace, before: String, after: String)] = [
        ("breathing", BreathDetectFixtures.breathing, .standard, "--YY", "--YY"),
        ("noBreathing", BreathDetectFixtures.noBreathing, .standard, "----", "----"),
        ("silentFanStandard", BreathDetectFixtures.silentFanStandard, .standard, "----", "----"),
        ("silentSlower", BreathDetectFixtures.silentSlower, .slower, "--", "--"),
        ("naturalBreathing", BreathDetectFixtures.naturalBreathing, .natural, "-YYYYYYYYYY", "-YYYYYYYYYY"),
        ("breathingFanCoachOff", BreathDetectFixtures.breathingFanCoachOff, .standard, "YYYY", "YYYY"),
        ("coachOnFirstTest", BreathDetectFixtures.coachOnFirstTest, .standard, "----", "----"),
        ("everyPhaseBreathedOutOneMissed", BreathDetectFixtures.everyPhaseBreathedOutOneMissed, .standard, "YYYY", "YYYY"),
        ("everyPhaseBreathedInOneMissed", BreathDetectFixtures.everyPhaseBreathedInOneMissed, .standard, "YYYY", "YYYY"),
        ("everyPhaseBreathedQuietOuts", BreathDetectFixtures.everyPhaseBreathedQuietOuts, .standard, "Y-Y-", "Y-Y-"),
        ("silentNoFanStandardA", BreathDetectFixtures.silentNoFanStandardA, .standard, "----", "----"),
        ("silentNoFanStandardB", BreathDetectFixtures.silentNoFanStandardB, .standard, "----", "----"),
        ("silentFanGustsStandard", BreathDetectFixtures.silentFanGustsStandard, .standard, "----", "----"),
        ("breathingFanOffTwoOfFour", BreathDetectFixtures.breathingFanOffTwoOfFour, .standard, "Y-Y-", "Y-Y-"),
        ("breathingFanOffThreeOfFour", BreathDetectFixtures.breathingFanOffThreeOfFour, .standard, "Y-YY", "Y-YY"),
        ("breathingFanOffFourOfFour", BreathDetectFixtures.breathingFanOffFourOfFour, .standard, "YYYY", "YYYY"),
        ("silentNoFanStandardC", BreathDetectFixtures.silentNoFanStandardC, .standard, "----", "----"),
        ("silentNoFanStandardD", BreathDetectFixtures.silentNoFanStandardD, .standard, "-Y--", "-Y--"),
        ("silentFanGustsStandardB", BreathDetectFixtures.silentFanGustsStandardB, .standard, "----", "----"),
        ("silentFanGustsStandardC", BreathDetectFixtures.silentFanGustsStandardC, .standard, "--Y-", "--Y-"),
        ("breathingFanOnA", BreathDetectFixtures.breathingFanOnA, .standard, "YYYY", "YYYY"),
        ("breathingFanOnB", BreathDetectFixtures.breathingFanOnB, .standard, "YYYY", "YYYY"),
        ("coachOnAirPodsFanOnA", BreathDetectFixtures.coachOnAirPodsFanOnA, .standard, "YYYY", "YYYY"),
        ("coachOnAirPodsFanOnB", BreathDetectFixtures.coachOnAirPodsFanOnB, .standard, "--Y-", "Y-Y-"),
        ("coachOnAirPodsFanOnC", BreathDetectFixtures.coachOnAirPodsFanOnC, .standard, "----", "----"),
        ("coachOnAirPodsFanOff", BreathDetectFixtures.coachOnAirPodsFanOff, .standard, "YYYY", "YYYY"),
        ("coachOnSpeakerFanOffA", BreathDetectFixtures.coachOnSpeakerFanOffA, .standard, "YYYY", "YYYY"),
        ("coachOnSpeakerFanOffB", BreathDetectFixtures.coachOnSpeakerFanOffB, .standard, "YYYY", "YYYY"),
        ("coachOnSpeakerFanOnA", BreathDetectFixtures.coachOnSpeakerFanOnA, .standard, "YYYY", "YYYY"),
        ("coachOnSpeakerFanOnB", BreathDetectFixtures.coachOnSpeakerFanOnB, .standard, "-Y--", "-Y--"),
        ("coachOnBreathingSpeakerFanOn", BreathDetectFixtures.coachOnBreathingSpeakerFanOn, .standard, "-Y-Y", "YYYY"),
        ("coachOnBreathingAirPodsFanOnA", BreathDetectFixtures.coachOnBreathingAirPodsFanOnA, .standard, "----", "----"),
        ("coachOnBreathingAirPodsFanOnB", BreathDetectFixtures.coachOnBreathingAirPodsFanOnB, .standard, "----", "----"),
        ("silentFanCoachOffStandard", BreathDetectFixtures.silentFanCoachOffStandard, .standard, "----", "----"),
        ("silentFanCoachOffSlower", BreathDetectFixtures.silentFanCoachOffSlower, .slower, "--", "--"),
        ("silentFanCoachOffNatural", BreathDetectFixtures.silentFanCoachOffNatural, .natural, "------", "------"),
        ("coachOnBreathingSpeakerFanOnB", BreathDetectFixtures.coachOnBreathingSpeakerFanOnB, .standard, "Y-Y-", "Y-Y-"),
        ("coachOnBreathingSpeakerFanOnC", BreathDetectFixtures.coachOnBreathingSpeakerFanOnC, .standard, "YYY-", "YYYY"),
        ("coachOnBreathingSpeakerFanOnD", BreathDetectFixtures.coachOnBreathingSpeakerFanOnD, .standard, "YYYY", "YYYY"),
        ("coachOnBreathingSpeakerFanOnE", BreathDetectFixtures.coachOnBreathingSpeakerFanOnE, .standard, "YYY-", "YYYY"),
        ("coachOnBreathingSpeakerFanOnF", BreathDetectFixtures.coachOnBreathingSpeakerFanOnF, .standard, "Y-Y-", "YYYY"),
        ("breathingAirPodsFanOnStandard", BreathDetectFixtures.breathingAirPodsFanOnStandard, .standard, "YYYY", "YYYY"),
        ("breathingAirPodsFanOnNatural", BreathDetectFixtures.breathingAirPodsFanOnNatural, .natural, "Y-YY", "Y-YY"),
        ("breathingAirPodsFanOnSlower", BreathDetectFixtures.breathingAirPodsFanOnSlower, .slower, "YY", "YY"),
        ("breathingSpeakerFanOnStandard", BreathDetectFixtures.breathingSpeakerFanOnStandard, .standard, "YYYY", "YYYY"),
        ("breathingSpeakerFanOnSlower", BreathDetectFixtures.breathingSpeakerFanOnSlower, .slower, "YY", "YY"),
        ("breathingSpeakerFanOffSlower", BreathDetectFixtures.breathingSpeakerFanOffSlower, .slower, "YY", "YY"),
        ("coachOnBreathingSpeakerDecember21", BreathDetectFixtures.coachOnBreathingSpeakerDecember21, .standard, "Y-YY", "YYYY"),
    ]

    @Test func everyDeviceRunOnlyGainsPhasesAndNoSilentRunChanges() {
        #expect(Self.allRuns.count == 48)
        var gained: [String] = []
        var silentFalse = 0
        for run in Self.allRuns {
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: run.pace)
            let now = String(judged.map { $0.detected ? "Y" : "-" })
            #expect(now == run.after, "\(run.name): \(now)")
            for (index, (b, a)) in zip(run.before, run.after).enumerated() where b != a {
                #expect(b == "-" && a == "Y", "\(run.name) phase \(index + 1): only additions")
                gained.append("\(run.name) \(index + 1)")
            }
            if run.name.hasPrefix("silent") || run.name == "noBreathing" {
                #expect(run.before == run.after, "\(run.name): a no-breathing run must not change")
                silentFalse += run.after.filter { $0 == "Y" }.count
            }
        }
        #expect(gained.count == 8, "\(gained)")
        #expect(silentFalse == 2, "the two known false phases (044432, 044546); neither session counted")
    }

    /// Three simulator runs of the fixed build (synthetic sound through the Mac's speakers into its microphone, so NOT a
    /// person and NOT an iPhone). The only coach-on runs with nobody breathing that have the hiss column: the coach's
    /// voice comes back into the microphone, alone and over a fan, and nothing counts. And the 152708 case made again
    /// (a breath out with a rumbling end, still going when the next line starts): every heard phase counts.
    @Test func theSimulatorRunsOfTheFixedBuildReplayAsTheyRan() {
        let silent: [(String, [Row])] = [("s01 coach on, silence", BreathDetectFixtures.simCoachOnSilence),
                                         ("s06 coach on, fan", BreathDetectFixtures.simCoachOnFanSilence)]
        for (name, rows) in silent {
            #expect(rows.contains { $0.coachIgnored } && rows.contains { $0.hiss > 0 }, "\(name)")
            let judged = BreathDetectFixtureTests.judge(rows, pace: .standard)
            #expect(judged.map(\.heard) == [false, true, true, true], "\(name): \(judged.map(\.heard))")
            #expect(judged.allSatisfy { !$0.detected }, "\(name): \(judged.map(\.detected))")
            let (model, lit) = BreathDetectFixtureTests.run(rows, pace: .standard, defaults: BreathDetectFixtureTests.defaults())
            #expect(model.phasesWithBreathing == 0 && !model.sessionCounted, "\(name)")
            #expect(lit.isEmpty, "\(name): lit at \(lit)")
        }
        let rumble = BreathDetectFixtures.simCoachOnRumbleBreathing
        let judged = BreathDetectFixtureTests.judge(rumble, pace: .standard)
        #expect(judged.map(\.heard) == [false, true, true, true])
        #expect(judged.map(\.detected) == [true, true, true, true], "\(judged.map(\.detected))")
        let (model, _) = BreathDetectFixtureTests.run(rumble, pace: .standard, defaults: BreathDetectFixtureTests.defaults())
        #expect(model.heardPhases == 3 && model.phasesWithBreathing == 3 && model.sessionCounted)
    }
}

// MARK: - Joel's four evening runs, 2026-12-21 (fan on; "sometimes it detects, sometimes not")

/// Joel's iPhone 11 runs of the evening of 2026-12-21 (Debug build of 34cca91, speaker, coach on, breathing): 220115
/// (late breaths), 220143 (mouth breaths out), 220219 (Slower) and 231402 (a fan on behind him). He reported the
/// exercise as inconsistent with the fan on. The detector was not: 231402 found a breath in every phase, every one 4 to 32
/// times the bar, and the fan never raised it. What he saw was the sign: it lit for 0, 0.55, 1.05 and 0.1 s in the four
/// phases, because a breath noticed only when the coach's line ended (more than 1 s after it ended) never lit it, and the
/// phase turn cut off one that ended near it. Analysis: docs/agent-logs/2026-12-21-paced-breathing-fan-noise.md.
@MainActor
struct BreathEveningRunsDecember21Tests {
    typealias Row = BreathDetectFixtures.Row

    static let runs: [(name: String, rows: [Row], pace: BreathingPace, heard: [Bool], detected: [Bool], withBreathing: Int)] = [
        ("220115 late", BreathDetectFixtures.coachOnSpeakerLateDecember21, .standard,
         [false, true, true, true], [true, false, true, true], 2),
        ("220143 mouth", BreathDetectFixtures.coachOnSpeakerMouthDecember21, .standard,
         [true, true, true, true], [true, true, true, true], 4),
        ("220219 Slower", BreathDetectFixtures.coachOnSpeakerSlowerDecember21, .slower, [true, true], [true, true], 2),
        ("231402 fan", BreathDetectFixtures.coachOnSpeakerFanDecember21, .standard,
         [true, true, true, true], [true, true, true, true], 4),
    ]

    /// The replay gives exactly what the phone logged: every phase's "heard" and "detected", and the session result.
    @Test func joelsFourEveningRunsReplayAsOnThePhone() {
        for run in Self.runs {
            #expect(run.rows.contains { $0.coachIgnored } && run.rows.contains { $0.hiss > 0 }, "\(run.name)")
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: run.pace)
            #expect(judged.map(\.heard) == run.heard, "\(run.name): \(judged.map(\.heard))")
            #expect(judged.map(\.detected) == run.detected, "\(run.name): \(judged.map(\.detected))")
            let (model, _) = BreathDetectFixtureTests.run(run.rows, pace: run.pace,
                                                         defaults: BreathDetectFixtureTests.defaults())
            #expect(model.heardPhases == run.heard.filter { $0 }.count, "\(run.name)")
            #expect(model.phasesWithBreathing == run.withBreathing && model.sessionCounted, "\(run.name)")
        }
    }

    static func quietLevel(_ rows: [Row]) -> Float? {
        var detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
        for row in rows where row.t < BreathingPlan.leadInSeconds && !row.coachIgnored {
            detector.add(MicBreathEnvelopeFollower.Point(t: row.t, rms: row.rms, envelope: row.envelope, hiss: row.hiss))
        }
        return detector.baseline
    }

    /// The loudest value the detector kept in `from..<to`, over the "Get comfortable" bar (twice the quiet level).
    static func peakOverBar(_ rows: [Row], from: Double, to: Double) -> Float {
        let bar = (quietLevel(rows) ?? 1) * BreathingActivityDetector.thresholdMultiple
        let peak = rows.filter { $0.t >= from && $0.t < to && !$0.coachIgnored }.map(\.envelope).max() ?? 0
        return peak / bar
    }

    /// 231402: the fan barely reached the iPhone's microphone (quiet level 0.00106, a quarter of 220115's 0.0047) and
    /// every breath was at least 4 times the bar, so with this fan the loudness bar was not what made it look uneven.
    @Test func withTheFanOfRun231402EveryBreathWasFarOverTheBar() {
        let fan = BreathDetectFixtures.coachOnSpeakerFanDecember21
        let quiet = Self.quietLevel(fan) ?? 0
        #expect(abs(quiet - 0.001064) < 0.00002, "\(quiet)")
        #expect((Self.quietLevel(BreathDetectFixtures.coachOnSpeakerLateDecember21) ?? 0) > 4 * quiet)
        for (from, to) in [(3.0, 6.0), (6.0, 9.0), (9.0, 12.0), (12.0, 15.0)] {
            #expect(Self.peakOverBar(fan, from: from, to: to) > 4, "\(from)-\(to): \(Self.peakOverBar(fan, from: from, to: to))")
        }
    }

    /// The known limit, on the phone: 220115's Breathe out 1 was a real, hissy breath out (7.6-8.6 s) that stayed under
    /// the bar: 83% of it in its hissy part, 93% with a short low-hiss bump at 8.46 s (the room was louder that time:
    /// quiet level 0.0047). Nothing in this task changes it (see the log, decision 1).
    @Test func theSoftBreathOutOf220115StaysUnderTheBar() {
        let late = BreathDetectFixtures.coachOnSpeakerLateDecember21
        let hissyPart = Self.peakOverBar(late, from: 7.6, to: 8.45)
        #expect(hissyPart > 0.8 && hissyPart < 0.86, "\(hissyPart)")
        let peak = Self.peakOverBar(late, from: 7.6, to: 8.65)
        #expect(peak > 0.9 && peak < 1, "\(peak)")
        #expect(BreathDetectFixtureTests.judge(late, pace: .standard)[1].detected == false)
    }

    /// 220143's mouth breath out 1 began under the coach and, as a whole, is low hiss (about 0.067): it counts only on
    /// the 12-21 hissy core.
    @Test func theMouthBreathOutOf220143CountsThoughItIsLowHissAsAWhole() {
        let mouth = BreathDetectFixtures.coachOnSpeakerMouthDecember21
        let points = mouth.filter { $0.t >= 6.89 && $0.t < 7.74 && !$0.coachIgnored }
            .map { MicBreathEnvelopeFollower.Point(t: $0.t, rms: $0.rms, envelope: $0.envelope, hiss: $0.hiss) }
        let hiss = BreathingActivityDetector.hiss(of: points[...]) ?? 1
        #expect(hiss < BreathingActivityDetector.minimumHissAfterCoach, "\(hiss)")
        #expect(BreathDetectFixtureTests.judge(mouth, pace: .standard)[1].detected)
    }

    /// How many of the values in `from..<to` had the sign lit.
    static func litValues(_ lit: [Double], from: Double, to: Double) -> Int {
        lit.filter { $0 >= from && $0 < to }.count
    }

    /// The fix (2026-12-21): every breath that counts lights the sign for `holdSeconds` from the moment the app notices
    /// it, across the turn into the next phase. 231402: the breath in noticed at 6.90 s when the coach's line ended (it
    /// ended at 5.60 s, under the line) used to light nothing; the breath out that ended at 8.45 s was cut off at the turn
    /// (9.0 s). 152708 (12-21 afternoon, same build) had the same two. The last breath out of a session still lights only
    /// until the session ends: "Well done" takes over.
    @Test func everyBreathThatCountsLightsTheSignForASecond() {
        let fan = BreathDetectFixtures.coachOnSpeakerFanDecember21
        let (fanModel, fanLit) = BreathDetectFixtureTests.run(fan, pace: .standard,
                                                             defaults: BreathDetectFixtureTests.defaults())
        #expect(fanModel.phasesWithBreathing == 4)
        for (from, to) in [(6.9, 7.9), (8.45, 9.45), (10.65, 11.65)] {
            #expect(Self.litValues(fanLit, from: from, to: to) >= 18, "231402 \(from)-\(to): \(fanLit)")
        }
        #expect(fanLit.allSatisfy { $0 >= 6.9 }, "nothing before the first breath was noticed: \(fanLit)")
        let afternoon = BreathDetectFixtures.coachOnBreathingSpeakerDecember21
        let (model, lit) = BreathDetectFixtureTests.run(afternoon, pace: .standard,
                                                       defaults: BreathDetectFixtureTests.defaults())
        #expect(model.phasesWithBreathing == 4)
        // Breathe in 1 (4.41-5.55 s) noticed at 6.96 s; Breathe out 1 (6.96-8.61 s) noticed at 10.01 s; Breathe in 2.
        for (from, to) in [(6.96, 7.96), (10.01, 11.0), (11.3, 12.3)] {
            #expect(Self.litValues(lit, from: from, to: to) >= 18, "152708 \(from)-\(to): \(lit)")
        }
    }

    /// The sign still means "this counted" (decision 13 (b)) and never lights with nobody breathing: Joel's not-breathing
    /// device runs that have a coach or a fan, and the simulator's coach-on silence and fan runs.
    @Test func theSignStillNeverLightsWithNobodyBreathing() {
        let silent: [(String, [Row], BreathingPace)] = [
            ("noBreathing", BreathDetectFixtures.noBreathing, .standard),
            ("silentFanStandard", BreathDetectFixtures.silentFanStandard, .standard),
            ("silentSlower", BreathDetectFixtures.silentSlower, .slower),
            ("silentFanGustsStandard", BreathDetectFixtures.silentFanGustsStandard, .standard),
            ("silentFanGustsStandardB", BreathDetectFixtures.silentFanGustsStandardB, .standard),
            ("silentNoFanStandardA", BreathDetectFixtures.silentNoFanStandardA, .standard),
            ("silentFanCoachOffStandard", BreathDetectFixtures.silentFanCoachOffStandard, .standard),
            ("silentFanCoachOffSlower", BreathDetectFixtures.silentFanCoachOffSlower, .slower),
            ("simCoachOnSilence", BreathDetectFixtures.simCoachOnSilence, .standard),
            ("simCoachOnFanSilence", BreathDetectFixtures.simCoachOnFanSilence, .standard),
        ]
        for (name, rows, pace) in silent {
            let (model, lit) = BreathDetectFixtureTests.run(rows, pace: pace, defaults: BreathDetectFixtureTests.defaults())
            #expect(model.phasesWithBreathing == 0, "\(name)")
            #expect(lit.isEmpty, "\(name): lit at \(lit)")
        }
    }
}

/// Joel's release retest on the iPhone 11, 2026-12-22 03:33-03:34 (Debug build of f3335ec, speaker, coach on, a fan on,
/// breathing): 033350 and 033420, both 4 of 4 and counted. Paced Breathing detection was accepted for release on these two
/// (docs/agent-logs/2026-12-22-paced-breathing-release-ready.md). They pin what the phone did, so a later change that
/// loses a phase of either shows up here.
@MainActor
struct BreathReleaseRetestDecember22Tests {
    typealias Row = BreathDetectFixtures.Row

    static let runs: [(name: String, rows: [Row])] = [
        ("033350 fan", BreathDetectFixtures.coachOnSpeakerFanDecember22A),
        ("033420 fan", BreathDetectFixtures.coachOnSpeakerFanDecember22B),
    ]

    /// Through the session model, as on the phone: all 4 phases heard and with breathing, and the session counted.
    /// The per-phase judge agrees on every phase it can see: 033420's last value is at 14.93 s, before the end of its last
    /// phase (15 s), so the judge stops at 3; the model finishes the phase as the app does and finds its breath.
    @Test func joelsTwoReleaseRunsReplayAsOnThePhone() {
        for run in Self.runs {
            #expect(run.rows.count == 278 && run.rows.contains { $0.coachIgnored } && run.rows.contains { $0.hiss > 0 },
                    "\(run.name)")
            let (model, _) = BreathDetectFixtureTests.run(run.rows, pace: .standard,
                                                         defaults: BreathDetectFixtureTests.defaults())
            #expect(model.heardPhases == 4 && model.phasesWithBreathing == 4 && model.sessionCounted, "\(run.name)")
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: .standard)
            #expect(judged.count >= 3 && judged.allSatisfy { $0.heard && $0.detected }, "\(run.name): \(judged)")
        }
        #expect(BreathDetectFixtureTests.judge(BreathDetectFixtures.coachOnSpeakerFanDecember22A, pace: .standard).count == 4)
    }

    /// The fan was louder at the microphone in 033350 (quiet level 0.0025, about 2.3 times 231402's) than in 033420
    /// (0.0011). Every breath still cleared the bar: the closest was 033350's Breathe in 2, at about 1.46 times it.
    @Test func everyBreathClearedTheBarWithTheFanOn() {
        let windows = [(3.0, 6.0), (6.0, 9.0), (9.0, 12.0), (12.0, 15.0)]
        let a = BreathDetectFixtures.coachOnSpeakerFanDecember22A
        let b = BreathDetectFixtures.coachOnSpeakerFanDecember22B
        #expect(abs((BreathEveningRunsDecember21Tests.quietLevel(a) ?? 0) - 0.00248) < 0.00002)
        #expect(abs((BreathEveningRunsDecember21Tests.quietLevel(b) ?? 0) - 0.00115) < 0.00002)
        for (name, rows, floor) in [("033350", a, Float(1.4)), ("033420", b, Float(2.3))] {
            for (from, to) in windows {
                let peak = BreathEveningRunsDecember21Tests.peakOverBar(rows, from: from, to: to)
                #expect(peak > floor, "\(name) \(from)-\(to): \(peak)")
            }
        }
    }

    /// The sign (fixed in f3335ec) lit once for each of the four breaths, never before the first breath was noticed:
    /// four separate lit stretches in each run, the first after Breathe in began (3 s).
    @Test func theSignLitOnceForEachOfTheFourBreaths() {
        for run in Self.runs {
            let (_, lit) = BreathDetectFixtureTests.run(run.rows, pace: .standard,
                                                       defaults: BreathDetectFixtureTests.defaults())
            var stretches = 0
            var previous = -1.0
            for t in lit {
                if t - previous > 0.075 { stretches += 1 }
                previous = t
            }
            #expect(stretches == 4, "\(run.name): \(lit)")
            #expect((lit.first ?? 0) > BreathingPlan.leadInSeconds, "\(run.name): \(lit)")
        }
    }
}

// MARK: - The real audio path, offline (Joel, 2026-12-21: "find more ways")

/// Sound, not numbers: 48 kHz samples made here (a quiet room, a voice-like coach line, breaths), turned into 50 ms values
/// by the app's own MicBreathEnvelopeFollower (loudness, smoothing, hiss) and fed to the real session model, with the
/// coach's lines spoken at the model's own cues and ignored exactly as the app does. Good evidence that the pieces fit
/// together and that a coach voice coming back into the microphone (coach bleed) is not taken for breathing at any
/// level; weak evidence for the bars themselves (made-up sounds, no real microphone or room: those need the iPhone).
/// Nothing here is recorded or saved. Python twin with the Mac's own voices: docs/agent-logs/2026-12-21-paced-breathing-
/// coach-on-off-fix/offline/.
@MainActor
struct BreathAudioPathTests {
    typealias Point = MicBreathEnvelopeFollower.Point
    static let rate = 48_000.0
    static let seconds = 16.5
    static let room: Float = 0.0008          // the iPhone 11's quiet room (BreathDetectFixtures: 0.0005 to 0.002)

    /// Seeded noise, so every run is the same.
    struct Noise {
        var state: UInt64
        mutating func uniform() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        mutating func gauss() -> Float {
            Float((-2 * log(uniform())).squareRoot() * cos(2 * Double.pi * uniform()))
        }
    }

    /// Noise through a one-pole low-pass (`smooth`), scaled to rms `level`: 0.98 gives a room's hiss (about 0.1), 0.55
    /// a breath's (about 0.47, like Joel's breaths in: 0.45 to 0.53).
    static func noise(count: Int, smooth: Float, level: Float, seed: UInt64) -> [Float] {
        var rng = Noise(state: seed)
        var y: Float = 0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            y = smooth * y + (1 - smooth) * rng.gauss()
            out[i] = y
        }
        let rms = MicBreathEnvelope.rms(out)
        return rms > 0 ? out.map { $0 * level / rms } : out
    }

    /// A voice-like line (0.7 s): a 160 Hz buzz with 20 harmonics in three syllable swells, with a short hissy "th" at
    /// its start and a hissy "t" at its end (as in "Breathe out"), scaled to rms `level`.
    static func coachLine(level: Float, seed: UInt64) -> [Float] {
        let count = Int(0.7 * rate)
        var rng = Noise(state: seed)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / rate
            var v = 0.0
            for n in 1...20 { v += sin(2 * Double.pi * 160 * Double(n) * t * (1 + 0.01 * sin(2 * Double.pi * 5 * t))) / Double(n) }
            let swell = pow(abs(sin(Double.pi * t / 0.7 * 3)), 0.6)
            out[i] = Float(v * swell)
            if t < 0.06 || t > 0.66 { out[i] += rng.gauss() * 0.5 }      // "th", "t": noise bursts
        }
        let rms = MicBreathEnvelope.rms(out)
        return out.map { $0 * level / rms }
    }

    /// Breaths as in the simulator's tracks: in 3.3-5.6 and 9.3-11.6 s, out 6.3-8.7 and 12.3-14.7 s, each a smooth rise
    /// and fall peaking at `peak` (rms).
    static func breaths(count: Int, peak: Float) -> [Float] {
        let hiss = noise(count: count, smooth: 0.55, level: 1, seed: 11)
        let spans = [(3.3, 5.6), (6.3, 8.7), (9.3, 11.6), (12.3, 14.7)]
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / rate
            for (a, b) in spans where t >= a && t < b {
                out[i] = hiss[i] * peak * Float(pow(sin(Double.pi * (t - a) / (b - a)), 0.8))
            }
        }
        return out
    }

    /// One Standard session, detection on, through the real envelope follower and session model. With `coachLevel`
    /// the coach (Alex) speaks each cue: the line's sound starts 0.1 s after the cue, and the model is told it stopped
    /// `reportedEarly` seconds before its sound really ends (so the end of the voice reaches the detector).
    static func session(coachLevel: Float?, breathPeak: Float?, reportedEarly: Double = 0)
        -> (model: BreathingSessionModel, lit: [Double]) {
        let count = Int(seconds * rate)
        var samples = noise(count: count, smooth: 0.98, level: room, seed: 3)
        if let breathPeak {
            for (i, v) in breaths(count: count, peak: breathPeak).enumerated() { samples[i] += v }
        }
        let now = FakeBreathingNow()
        let voice = FakeBreathingCoachVoice()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: BreathDetectFixtureTests.defaults(), now: { now.date })
        model.pace = .standard
        if coachLevel != nil { model.pickCoach(.alex) }
        model.setMicAssist(true)
        model.start()
        // Where the model's own cues fall: each line said at a cue, its sound from cue + 0.1 s for 0.7 s.
        var lineEnds: [Double] = []
        var follower = MicBreathEnvelopeFollower(sampleRate: rate)
        var points: [Point] = []
        var clock = 0.0
        var spoken = 0
        let buffer = 1_024
        var start = 0
        var lit: [Double] = []
        while start < count, model.status == .running {
            // Coach lines said so far (the model calls say() on its tick): put their sound into what is still to come.
            while spoken < voice.said.count, let coachLevel {
                let cue = clock
                let line = coachLine(level: coachLevel * room, seed: UInt64(100 + spoken))
                let from = Int((cue + 0.1) * rate)
                for (i, v) in line.enumerated() where from + i < count { samples[from + i] += v }
                lineEnds.append(cue + 0.1 + 0.7 - reportedEarly)
                spoken += 1
            }
            let end = min(count, start + buffer)
            points = follower.add(Array(samples[start..<end]), startingAt: Int64(start))
            start = end
            for point in points {
                if let stop = lineEnds.first, stop <= point.t {
                    now.advance(stop - clock)
                    clock = stop
                    voice.onSpeakingChange?(false)
                    lineEnds.removeFirst()
                }
                now.advance(point.t - clock)
                clock = point.t
                model.receive([point])
                _ = model.tick()
                if model.activityDetected { lit.append(point.t) }
            }
        }
        while model.status == .running {
            now.advance(0.05)
            _ = model.tick()
        }
        return (model, lit)
    }

    /// Coach on, nobody breathing, the coach's voice coming back into the microphone from as loud as the room's own
    /// sound (3x) to far louder than any of Joel's runs (100x; his loudest coach stretch was 30x), with the coach's
    /// end reported on time, 0.2 s early or 0.35 s early (the voice and its echo then reach the detector): no phase has
    /// breathing, no session counts, the sign never lights.
    @Test(arguments: [3, 10, 30, 100] as [Float])
    func coachBleedAloneIsNeverBreathing(level: Float) {
        for early in [0.0, 0.2, 0.35] {
            let (model, lit) = Self.session(coachLevel: level, breathPeak: nil, reportedEarly: early)
            #expect(model.status == .finished, "\(level)x, \(early) s early")
            #expect(model.heardPhases >= 3, "\(level)x, \(early) s early: \(model.heardPhases)")
            #expect(model.phasesWithBreathing == 0, "\(level)x, \(early) s early: \(model.phasesWithBreathing)")
            #expect(!model.sessionCounted, "\(level)x, \(early) s early")
            #expect(lit.isEmpty, "\(level)x, \(early) s early: lit at \(lit)")
        }
    }

    /// Coach off, nobody breathing: nothing.
    @Test func aQuietRoomAloneIsNeverBreathing() {
        let (model, lit) = Self.session(coachLevel: nil, breathPeak: nil)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
        #expect(lit.isEmpty)
    }

    /// Coach off, breathing (8x the room at the peak): every phase.
    @Test func breathsWithTheCoachOffAreFoundInEveryPhase() {
        let (model, lit) = Self.session(coachLevel: nil, breathPeak: 8 * Self.room)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 4)
        #expect(model.sessionCounted)
        #expect(!lit.isEmpty)
    }

    /// Coach on (10x the room, like Joel's speaker runs), breathing: each breath in and out begins under the coach's
    /// line, so this is the path the fix changed. Every phase.
    @Test func breathsWithTheCoachOnAreFoundInEveryPhase() {
        let (model, lit) = Self.session(coachLevel: 10, breathPeak: 8 * Self.room)
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 4, "\(model.phasesWithBreathing)")
        #expect(model.sessionCounted)
        #expect(!lit.isEmpty)
    }
}

// MARK: - Seven more breathing runs: six coach-off from 2026-12-13 00:01-00:21 and Joel's 2026-12-17 07:56 retest
// Joel breathing in all seven. Six coach OFF (Natural, Standard, Slower; AirPods or speaker; fan in or off); the seventh
// is his 2026-12-17 iPhone retest (Standard, coach ON, AirPods for the sound, iPhone microphone; the phone showed 4 of 4,
// counted). The replay must give back exactly what the phone wrote in its `phase` and `end` rows. Analysis:
// docs/agent-logs/2026-12-17-six-unread-breath-runs.md (question 4) and docs/agent-logs/2026-12-17-seven-breath-run-fixtures.md.

@MainActor
struct SevenBreathRunsTests {
    typealias Row = BreathDetectFixtures.Row

    /// Each run with the phone's `phase` rows (heard, detected) and its `end` row (nil: no end row, he ended it early).
    static let runs: [(name: String, rows: [Row], pace: BreathingPace, values: Int, coachValues: Int,
                       heard: [Bool], detected: [Bool], counted: Bool?)] = [
        ("000015 Natural, fan in", BreathDetectFixtures.breathingNaturalAirPodsOff000015, .natural, 260, 0,
         [true, true], [true, true], nil),
        ("001655 AirPods fan off", BreathDetectFixtures.breathingAirPodsFanOffStandard, .standard, 278, 0,
         [true, true, true, true], [true, true, true, true], true),
        ("001738 AirPods fan off", BreathDetectFixtures.breathingAirPodsFanOffSlower, .slower, 198, 0,
         [true, true], [true, true], true),
        ("001817 AirPods fan off", BreathDetectFixtures.breathingAirPodsFanOffNatural, .natural, 440, 0,
         [true, true, true, true], [true, true, false, true], nil),
        ("001912 speaker fan off", BreathDetectFixtures.breathingSpeakerFanOffStandard, .standard, 280, 0,
         [true, true, true, true], [true, true, true, true], true),
        ("002117 speaker fan off", BreathDetectFixtures.breathingSpeakerFanOffNatural, .natural, 164, 0,
         [true], [true], nil),
        ("075622 AirPods coach on", BreathDetectFixtures.breathingAirPodsCoachOnStandard, .standard, 288, 103,
         [true, true, true, true], [true, true, true, true], true),
    ]

    @Test func joelsSevenBreathingRunsReplayAsOnThePhone() {
        for run in Self.runs {
            #expect(run.rows.count == run.values, "\(run.name)")
            #expect(run.rows.filter(\.coachIgnored).count == run.coachValues, "\(run.name): coach values")
            #expect(run.rows.allSatisfy { $0.hiss > 0 }, "\(run.name): hiss on every value")
            let judged = BreathDetectFixtureTests.judge(run.rows, pace: run.pace)
            #expect(judged.map(\.heard) == run.heard, "\(run.name): \(judged.map(\.heard))")
            #expect(judged.map(\.detected) == run.detected, "\(run.name): \(judged.map(\.detected))")
            guard let counted = run.counted else { continue }   // no end row: the replay would run on to the timer
            let defaults = BreathDetectFixtureTests.defaults()
            // The coach's stretches (075622) are replayed as the phone logged them: the model ignores those values.
            let (model, lit) = BreathDetectFixtureTests.run(run.rows, pace: run.pace, defaults: defaults)
            #expect(model.status == .finished, "\(run.name)")
            #expect(model.heardPhases == run.heard.filter { $0 }.count, "\(run.name): \(model.heardPhases)")
            #expect(model.phasesWithBreathing == run.detected.filter { $0 }.count,
                    "\(run.name): \(model.phasesWithBreathing)")
            #expect(model.sessionCounted == counted, "\(run.name)")
            #expect(BreathingStreak.load(from: defaults).current == (counted ? 1 : 0), "\(run.name)")
            #expect(lit.isEmpty == !run.detected.contains(true), "\(run.name): the sign lit at \(lit)")
        }
    }
}

// MARK: - Paced Breathing fixes, revision 2 (Joel, 2026-12-11)

@MainActor
struct BreathingRevisionTwoTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    static func model(_ now: FakeBreathingNow, mic: Bool = true) -> BreathingSessionModel {
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: FakeBreathingCoachVoice(),
                                          defaults: BreathingCompletionTests.defaults(), now: { now.date })
        model.pace = .standard
        model.setMicAssist(mic)
        return model
    }

    /// Joel's device test: Standard, coach off, one gentle breath in that follows the cue for the whole phase (3.2 s
    /// to 6.4 s), then a long pause; the same again from 9.2 s. Before: no phase had breathing, the "not detected"
    /// message came up at 6 s while he was still breathing in, the sign never lit, and the session did not count.
    @Test func aSingleSlowBreathWithALongPauseCountsAndIsNotCalledMissingWhileItIsStillGoing() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(3.2, 0.01)                                     // quiet lead-in, into Breathe in 1
        feed(2.9, 0.05)                                     // breathing in, to 6.1 s: Breathe out has begun
        #expect(model.phase == .breatheOut(1))
        #expect(!model.breathNotDetected, "the message must not show while the breath is still going")
        feed(0.3, 0.05)                                     // to 6.4 s
        feed(0.1, 0.01)                                     // the breath ends
        #expect(model.activityDetected, "the sign lights when the slow breath ends")
        #expect(model.phasesWithBreathing == 1)
        feed(2.7, 0.01)                                     // a long pause: Breathe out 1 has nothing
        #expect(model.phase == .breatheIn(2))
        #expect(model.breathNotDetected)
        feed(3.2, 0.05)                                     // 9.2 s to 12.4 s, the second slow breath in
        feed(2.7, 0.01)
        while model.status == .running { feed(0.05, 0.01) }
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 2)
        #expect(model.sessionCounted)
        #expect(model.finishTitle == "Well done")
    }

    /// A phase waiting for a breath to end is judged once it ends, or at the latest when the NEXT phase is over plus
    /// 1 s (revision 4: a breath in may run straight into the breath out and count for both; a sound that never stops
    /// is not a breath), and never later than the end of the session. Before revision 4 the wait was 1 s.
    @Test func aPhaseWaitingForABreathIsJudgedByTheNextPhasesEndOrAtTheEnd() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(3.2, 0.01)
        feed(3.6, 0.05)                                     // a sound from 3.2 s, still going at 6.8 s
        #expect(model.heardPhases == 0)                     // Breathe in waits: it may be a breath in straight into out
        feed(3.3, 0.05)                                     // to 10.1 s: next phase over plus 1 s, and still going
        #expect(model.heardPhases == 1)
        #expect(model.phasesWithBreathing == 0)
        #expect(model.breathNotDetected)
        while model.status == .running { feed(0.05, 0.05) } // and never stops: nothing counts
        #expect(model.heardPhases == 4)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
    }

    /// The longer wait only applies when it could change the answer: a phase that already has a breath, or whose
    /// open sound holds less than a third of it, is judged as before (at its end, or 1 s after).
    @Test func aPhaseThatAlreadyHasABreathIsJudgedOnTime() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(3.3, 0.01)
        feed(1.0, 0.05)                                     // a breath 3.3 s to 4.3 s
        feed(1.2, 0.01)
        feed(1.0, 0.05)                                     // then a sound from 5.5 s, still going at 6.5 s
        #expect(model.heardPhases == 1)
        #expect(model.phasesWithBreathing == 1)
    }

    /// The circle: the screen draws it every frame from the session clock, not from the last 10 Hz tick, so it
    /// grows and shrinks smoothly over each whole phase. Same clock as the cues; Reduce Motion keeps it still.
    @Test func theCircleFollowsTheClockBetweenTicks() {
        let now = FakeBreathingNow()
        let model = Self.model(now, mic: false)
        model.start()
        now.advance(4.0); _ = model.tick()
        let atTick = model.circleScale(at: now.date, reduceMotion: false)
        // 1e-6: the fake clock's dates are far from zero, so a Date difference is only good to about 1e-8 s.
        #expect(abs(atTick - BreathingDisplay(plan: model.plan, elapsed: 4.0, reduceMotion: false).circleScale) < 1e-6)
        now.advance(0.05)                                   // a frame later, before the next tick
        let between = model.circleScale(at: now.date, reduceMotion: false)
        #expect(abs(between - BreathingDisplay(plan: model.plan, elapsed: 4.05, reduceMotion: false).circleScale) < 1e-6)
        #expect(between > atTick)
        #expect(model.circleScale(at: now.date, reduceMotion: true) == 1)
        model.pause()                                       // paused: it stays where it is
        let paused = model.circleScale(at: now.date, reduceMotion: false)
        now.advance(2)
        #expect(model.circleScale(at: now.date, reduceMotion: false) == paused)
        model.end()
        #expect(model.circleScale(at: now.date, reduceMotion: false) == 1)
    }

    /// Joel, 2026-12-11 (after his 19:14 run counted on 1 breath): a session with detection on counts only when
    /// breathing was found in at least half of ALL its breath phases, and in at least 2. Standard 2 of 4, Slower 2 of
    /// 2, Natural 15 of its 30 stretches. Phases the microphone could not hear count as phases without breathing.
    @Test func theCountRuleNeedsHalfOfAllPhasesAndAtLeastTwo() {
        #expect(BreathingPlan(pace: .standard).breathPhaseCount == 4)
        #expect(BreathingPlan(pace: .slower).breathPhaseCount == 2)
        #expect(BreathingPlan(pace: .natural).breathPhaseCount == 30)
        #expect(BreathingSessionModel.counts(breathPhases: 4, withBreathing: 2))
        #expect(!BreathingSessionModel.counts(breathPhases: 4, withBreathing: 1))
        #expect(!BreathingSessionModel.counts(breathPhases: 2, withBreathing: 1))
        #expect(BreathingSessionModel.counts(breathPhases: 2, withBreathing: 2))
        #expect(BreathingSessionModel.counts(breathPhases: 30, withBreathing: 15))
        #expect(!BreathingSessionModel.counts(breathPhases: 30, withBreathing: 14))
        #expect(!BreathingSessionModel.counts(breathPhases: 4, withBreathing: 0))
    }

    /// Joel's 19:14 run (coach on): 1 breath found in 4 phases. It counted under the old rule; it does not now. The
    /// first two phases were under the coach's voice the whole time, so the app had nothing to judge there; the fix
    /// for that is the short coach lines below, which a new device run must show. Since step 1 of the fan fix
    /// (2026-12-12) its one breath is not found either (withTheCoachOnOnlyTheSecondCycleIsJudged): 0, changed on purpose.
    @Test func joelsCoachOnRunWithOneBreathFoundNoLongerCounts() {
        let defaults = BreathDetectFixtureTests.defaults()
        let (model, _) = BreathDetectFixtureTests.run(BreathDetectFixtures.coachOnFirstTest, defaults: defaults)
        #expect(model.status == .finished)
        #expect(model.phasesWithBreathing == 0)
        #expect(!model.sessionCounted)
        #expect(model.showNotCountedNotice)
        #expect(BreathingStreak.load(from: defaults).current == 0)
    }

    /// With detection on the coach says only "Breathe in" / "Breathe out" from the very first cue. The first cycle's
    /// "Breathe in, 3 seconds" took about 2.7 s and covered whole phases (19:14 run: coach heard from 2.6 s to 8.0 s
    /// without a break). With detection off the lines are unchanged.
    @Test func withDetectionOnTheCoachUsesTheShortLinesFromTheFirstCue() {
        for micOn in [true, false] {
            let now = FakeBreathingNow()
            let voice = FakeBreathingCoachVoice()
            let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                                              route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                              coachVoice: voice, defaults: BreathingCompletionTests.defaults(),
                                              now: { now.date })
            model.pickCoach(.alex)
            model.setMicAssist(micOn)
            model.start()
            while model.status == .running {
                now.advance(0.05); _ = model.tick()
                voice.onSpeakingChange?(false)
            }
            let cues = Array(voice.said.prefix(2))
            #expect(cues == (micOn ? ["Breathe in", "Breathe out"]
                                   : ["Breathe in, 3 seconds", "Breathe out, 3 seconds"]), "mic \(micOn): \(cues)")
        }
    }

    /// The airflow line over the figure follows the same clock every frame (it used to step at 10 Hz too).
    @Test func theAirflowFollowsTheClockBetweenTicks() {
        let now = FakeBreathingNow()
        let model = Self.model(now, mic: false)
        model.start()
        now.advance(4.0); _ = model.tick()
        now.advance(0.05)
        let frame = model.airflow(at: now.date, reduceMotion: false)
        let expected = BreathingAirflow(plan: model.plan, elapsed: 4.05, reduceMotion: false)
        #expect(frame.phase == expected.phase)
        #expect(abs(frame.progress - expected.progress) < 1e-6)
        #expect(abs(frame.trimEnd - expected.trimEnd) < 1e-6)
        #expect(frame.progress > model.airflow(reduceMotion: false).progress)
    }

    /// Joel, 2026-12-11: the phone goes 20 to 30 cm from the face, screen up, its microphone toward him; never on
    /// the chest. The line says so, and keeps to the Breathing wording rules (BreathingCopy.all is checked there).
    @Test func thePlacementLineSaysNearTheFaceNotOnTheBody() {
        #expect(BreathingCopy.all.contains(BreathingCopy.micPlacement))
        #expect(BreathingCopy.micPlacement.contains("20 to 30 cm from your face"))
        #expect(BreathingCopy.micPlacement.contains("screen up"))
        for word in ["chest", "body", "stomach", "belly"] {
            #expect(!BreathingCopy.micPlacement.lowercased().contains(word))
        }
    }
}

// MARK: - Breathing cue sound, timer mode only (Joel, option A, 2026-12-05)
// Optional and off by default. Plays only with the microphone off AND headphones connected, so the speaker can
// never feed the microphone. No sound file ships yet (BreathingSound.sourceReady is false).

final class FakeBreathingRoute: BreathingAudioRouteProviding {
    var headphonesConnected: Bool
    /// Which microphone is in use (revision 5, decision 5); nil when there is none.
    var inputPortID: String?
    init(_ connected: Bool) { headphonesConnected = connected }
}

final class FakeBreathingSoundPlayer: BreathingSoundPlaying {
    var played: [BreathingCue] = []
    func play(_ cue: BreathingCue) { played.append(cue) }
}

@MainActor
struct BreathingSoundTests {

    static func defaults() -> UserDefaults {
        let name = "BreathingSoundTests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name) ?? .standard
    }

    static func make(headphones: Bool, now: FakeBreathingNow, defaults: UserDefaults,
                     player: FakeBreathingSoundPlayer) -> BreathingSessionModel {
        BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                              route: FakeBreathingRoute(headphones), soundPlayer: player,
                              defaults: defaults, now: { now.date })
    }

    /// Runs a whole session in 0.1 s ticks and returns every cue the ticks gave back (the VoiceOver text).
    static func run(_ model: BreathingSessionModel, _ now: FakeBreathingNow) -> [BreathingCue] {
        model.start()
        var cues: [BreathingCue] = []
        while model.status == .running {
            now.advance(0.1)
            cues += model.tick()
        }
        return cues
    }

    @Test func theGatePlaysOnlyWithSoundOnNoMicrophoneAndHeadphones() {
        #expect(BreathingSound.shouldPlay(soundOn: true, micAssistOn: false, headphonesConnected: true))
        #expect(!BreathingSound.shouldPlay(soundOn: false, micAssistOn: false, headphonesConnected: true))
        #expect(!BreathingSound.shouldPlay(soundOn: true, micAssistOn: true, headphonesConnected: true))
        #expect(!BreathingSound.shouldPlay(soundOn: true, micAssistOn: false, headphonesConnected: false))
        #expect(!BreathingSound.shouldPlay(soundOn: true, micAssistOn: true, headphonesConnected: false))
    }

    @Test func soundIsOffByDefaultAndSavedAsOneBool() {
        let defaults = Self.defaults()
        let player = FakeBreathingSoundPlayer()
        let model = Self.make(headphones: true, now: FakeBreathingNow(), defaults: defaults, player: player)
        #expect(BreathingSound.defaultsKey == "breathingCueSoundOn")
        #expect(!model.soundOn)
        #expect(defaults.object(forKey: BreathingSound.defaultsKey) == nil)
        model.soundOn = true
        #expect(defaults.bool(forKey: BreathingSound.defaultsKey))
        let reopened = Self.make(headphones: true, now: FakeBreathingNow(), defaults: defaults, player: player)
        #expect(reopened.soundOn)
    }

    @Test func noSoundFileShipsYet() {
        #expect(!BreathingSound.sourceReady)
        #expect(BreathingSound.makePlayer() is PlaceholderBreathingSoundPlayer)
    }

    @Test func timerModeWithHeadphonesPlaysOneSoundPerCue() {
        let now = FakeBreathingNow(), player = FakeBreathingSoundPlayer()
        let model = Self.make(headphones: true, now: now, defaults: Self.defaults(), player: player)
        model.soundOn = true
        let cues = Self.run(model, now)
        #expect(cues.count == 4)                                     // 2 breaths in the 10-second session
        #expect(player.played == cues)
    }

    @Test func microphoneModeIsAlwaysSilent() {
        let now = FakeBreathingNow(), player = FakeBreathingSoundPlayer()
        let model = Self.make(headphones: true, now: now, defaults: Self.defaults(), player: player)
        model.soundOn = true
        model.setMicAssist(true)
        #expect(model.micAssistOn)
        _ = Self.run(model, now)
        #expect(player.played.isEmpty)
    }

    @Test func noHeadphonesIsAlwaysSilent() {
        let now = FakeBreathingNow(), player = FakeBreathingSoundPlayer()
        let model = Self.make(headphones: false, now: now, defaults: Self.defaults(), player: player)
        model.soundOn = true
        _ = Self.run(model, now)
        #expect(player.played.isEmpty)
    }

    @Test func soundOnOrOffLeavesTimerCuesAndVoiceOverUnchanged() {
        for pace in BreathingPace.allCases {
            let offNow = FakeBreathingNow(), onNow = FakeBreathingNow()
            let off = Self.make(headphones: true, now: offNow, defaults: Self.defaults(), player: FakeBreathingSoundPlayer())
            let on = Self.make(headphones: true, now: onNow, defaults: Self.defaults(), player: FakeBreathingSoundPlayer())
            off.pace = pace; on.pace = pace
            on.soundOn = true
            off.start(); on.start()
            while off.status == .running || on.status == .running {
                offNow.advance(0.1); onNow.advance(0.1)
                let a = off.tick(), b = on.tick()
                #expect(a == b)                                             // same cues, same VoiceOver text
                #expect(a.map(\.announcement) == b.map(\.announcement))
                #expect(off.phase == on.phase)
                #expect(off.elapsed == on.elapsed)
                #expect(off.status == on.status)
            }
        }
    }
}

// MARK: - Breathing airflow overlay (Joel, 2026-12-05)
// The airflow is drawn by the app over the figure (the video shows no airflow). It follows the fixed cue timer
// only: in through the nose into both lungs, out from the lungs through the mouth. Under Reduce Motion nothing
// animates: still arrows and a phase label. The microphone never changes it.

struct BreathingAirflowTests {

    static let pacedPaces: [BreathingPace] = [.standard, .slower]

    @Test func theOverlayPhaseAndProgressMatchTheCuesInTimerMode() {
        for pace in Self.pacedPaces {
            let plan = BreathingPlan(pace: pace)
            let length = pace.phaseSeconds ?? 0
            for cue in plan.cues {
                var t = cue.phaseStart
                while t < cue.phaseStart + length - 1e-9 {
                    let airflow = BreathingAirflow(plan: plan, elapsed: t, reduceMotion: false)
                    #expect(airflow.phase == cue.phase, "\(pace) at \(t)")
                    if case .breatheIn = cue.phase {
                        #expect(airflow.direction == .inward)
                    } else {
                        #expect(airflow.direction == .outward)
                    }
                    #expect(abs(airflow.progress - (t - cue.phaseStart) / length) < 1e-9, "\(pace) at \(t)")
                    t += 0.25
                }
            }
        }
    }

    @Test func nothingIsDrawnBeforeTheFirstBreathAfterTheLastOrInNaturalBreathing() {
        let plan = BreathingPlan(pace: .standard)
        for t in [0, 1, 2.5, 2.99] {                               // "Get comfortable", including the cue's 0.5 s lead
            #expect(BreathingAirflow(plan: plan, elapsed: t, reduceMotion: false).direction == nil)
            #expect(BreathingAirflow(plan: plan, elapsed: t, reduceMotion: true).direction == nil)
        }
        #expect(BreathingAirflow(plan: plan, elapsed: plan.totalSeconds, reduceMotion: false).direction == nil)
        let natural = BreathingPlan(pace: .natural)
        for t in stride(from: 0.0, to: natural.totalSeconds, by: 1) {
            #expect(BreathingAirflow(plan: natural, elapsed: t, reduceMotion: false).direction == nil)
        }
    }

    @Test func thePathDrawsDuringThePhaseAndFadesOutAtItsEnd() {
        for pace in Self.pacedPaces {
            let plan = BreathingPlan(pace: pace)
            let length = pace.phaseSeconds ?? 0
            for start in [3.0, 3.0 + length] {                      // the first in-breath and the first out-breath
                func airflow(_ dt: Double) -> BreathingAirflow {
                    BreathingAirflow(plan: plan, elapsed: start + dt, reduceMotion: false)
                }
                #expect(airflow(0).animatesPath)
                #expect(airflow(0).trimEnd == 0)
                var last = -1.0
                for dt in stride(from: 0.0, to: length, by: 0.1) {
                    #expect(airflow(dt).trimEnd >= last)            // only ever grows within the phase
                    last = airflow(dt).trimEnd
                }
                #expect(abs(airflow(length * BreathingAirflow.drawFraction).trimEnd - 1) < 1e-6)   // fully drawn
                #expect(airflow(length / 2).opacity == 1)
                #expect(airflow(length - 0.001).opacity < 0.01)      // faded out by the end of the phase
                #expect(airflow(length / 2).caption == nil)          // moving path, no extra label
            }
        }
    }

    @Test func arrowsAppearAsThePathReachesThem() {
        let plan = BreathingPlan(pace: .standard)
        let early = BreathingAirflow(plan: plan, elapsed: 3.05, reduceMotion: false)
        let late = BreathingAirflow(plan: plan, elapsed: 5.3, reduceMotion: false)
        #expect(!early.showsArrow(at: 0.5))
        #expect(late.showsArrow(at: 0.5))
        #expect(late.showsArrow(at: 0.95))
    }

    @Test func reduceMotionGivesNoAnimatedPathOnlyStillArrowsAndThePhaseLabel() {
        for pace in BreathingPace.allCases {
            let plan = BreathingPlan(pace: pace)
            var previous: BreathingAirflow?
            for t in stride(from: 0.0, to: plan.totalSeconds, by: 0.1) {
                let still = BreathingAirflow(plan: plan, elapsed: t, reduceMotion: true)
                #expect(!still.animatesPath, "\(pace) at \(t)")
                guard let direction = still.direction else { previous = nil; continue }
                #expect(still.trimEnd == 1)
                #expect(still.opacity == 1)                          // no fade either
                for fraction in stride(from: 0.0, through: 1.0, by: 0.05) {
                    #expect(still.showsArrow(at: fraction))
                }
                #expect(still.caption == (direction == .inward ? BreathingCopy.airflowIn : BreathingCopy.airflowOut))
                // Within a phase nothing on screen changes over time.
                if let previous, previous.phase == still.phase {
                    #expect(previous.trimEnd == still.trimEnd && previous.opacity == still.opacity
                            && previous.caption == still.caption && previous.animatesPath == still.animatesPath)
                }
                previous = still
            }
        }
        #expect(BreathingCopy.airflowIn == "Breathe in through your nose")
        #expect(BreathingCopy.airflowOut == "Breathe out through your mouth")
        #expect(BreathingCopy.all.contains(BreathingCopy.airflowIn))     // so the wording rules check them
        #expect(BreathingCopy.all.contains(BreathingCopy.airflowOut))
    }

    @Test func theAirflowIsBrighterAndThickerThanTheLungVessels() {
        let style = BreathingAirflowStyle.self
        #expect(style.luminance(style.pathRGB) > style.luminance(style.vesselRGB) * 3)
        #expect(style.pathWidth > style.vesselWidth * 2)
    }

    @Test func theRoutesGoNoseToLungsAndLungsToMouth() {
        let geometry = BreathingAirflowGeometry.self
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 0.02 }
        let inRoute = geometry.route(.inward)
        let outRoute = geometry.route(.outward)
        #expect(inRoute.contains { near($0, geometry.nose) })
        #expect(geometry.leftLung.contains(inRoute.last ?? .zero))
        #expect(geometry.leftLung.contains(outRoute.first ?? .zero))
        #expect(outRoute.contains { near($0, geometry.mouth) })
        #expect(!geometry.head.contains(outRoute.last ?? .zero))           // the air leaves the face
        #expect(!geometry.head.contains(inRoute.first ?? .zero))           // and comes from outside it
        // The second lung's route shares the nose, windpipe and mouth, and only branches into the other lung.
        let rightIn = geometry.route(.inward, rightLung: true)
        let rightOut = geometry.route(.outward, rightLung: true)
        #expect(geometry.rightLung.contains(rightIn.last ?? .zero))
        #expect(geometry.rightLung.contains(rightOut.first ?? .zero))
        #expect(rightIn.first == inRoute.first)
        #expect(rightOut.last == outRoute.last)
    }

    // MARK: The real-breathing video in the figure (Joel, 2026-12-07)
    // Jabe_breath_cloud.mp4: 6 s, breathing in for 0-3 s and out for 3-6 s. Standard plays it at normal speed in step
    // with the cues; Slower at 0.75x so its 6 s breath fills the 8 s cycle; Natural loops it at normal speed. The
    // video's place comes from the session clock only, never from the microphone.

    @Test func theFigureUsesTheRealBreathingVideoAndTheDrawnFigureIsTheFallback() {
        #expect(BreathingFigure.videoFileName == "Jabe_breath_cloud.mp4")
        #expect(BreathingFigure.videoLoopSeconds == 6)
        #expect(BreathingFigure.videoURL(named: nil) == nil)
        #expect(BreathingFigure.videoURL(named: "") == nil)
        #expect(BreathingFigure.videoURL(named: "no-such-figure.mp4") == nil)          // missing: drawn figure
        #expect(BreathingFigure.videoURL(in: Bundle(for: BreathingLoopingVideoView.self)) != nil)
    }

    @Test func theVideoSpeedFitsEachPaceSoOneVideoBreathIsOneCueBreath() {
        #expect(BreathingFigure.videoRate(for: .standard) == 1)
        #expect(BreathingFigure.videoRate(for: .slower) == 0.75)
        #expect(BreathingFigure.videoRate(for: .natural) == 1)
        // The cycle maths: the video's 6 s breath, played at the pace's speed, lasts exactly one in-and-out cycle.
        for pace in [BreathingPace.standard, .slower] {
            let cycle = BreathingPlan(pace: pace).cycleSeconds ?? 0
            #expect(abs(BreathingFigure.videoLoopSeconds / BreathingFigure.videoRate(for: pace) - cycle) < 1e-9, "\(pace)")
        }
        #expect(abs(6.0 / 0.75 - 8.0) < 1e-9)
    }

    @Test func theVideoBreathesInDuringBreatheInAndOutDuringBreatheOut() {
        let standard = BreathingPlan(pace: .standard)
        #expect(BreathingFigure.videoTime(plan: standard, elapsed: 0) == 0)          // lead-in: first frame
        #expect(BreathingFigure.videoTime(plan: standard, elapsed: 3) == 0)          // Breathe in 1 starts
        #expect(abs(BreathingFigure.videoTime(plan: standard, elapsed: 6) - 3) < 1e-9) // Breathe out 1 starts
        #expect(abs(BreathingFigure.videoTime(plan: standard, elapsed: 9)) < 1e-9)     // Breathe in 2: loop again
        let slower = BreathingPlan(pace: .slower)
        #expect(abs(BreathingFigure.videoTime(plan: slower, elapsed: 5) - 1.5) < 1e-9)  // 2 s into 4 s in
        #expect(abs(BreathingFigure.videoTime(plan: slower, elapsed: 7) - 3) < 1e-9)    // Breathe out starts
        for plan in [standard, slower] {
            for t in stride(from: 3.0, to: plan.totalSeconds, by: 0.1) {
                let videoIn = BreathingFigure.videoTime(plan: plan, elapsed: t) < 3 - 1e-6
                if case .breatheIn = plan.phase(at: t + 1e-6) {
                    #expect(videoIn, "\(plan.pace) at \(t)")
                } else {
                    #expect(!videoIn, "\(plan.pace) at \(t)")
                }
            }
        }
    }

    @Test func naturalLoopsTheVideoAtNormalSpeedFromTheClockAlone() {
        let natural = BreathingPlan(pace: .natural)
        #expect(BreathingFigure.videoTime(plan: natural, elapsed: 3) == 0)
        #expect(abs(BreathingFigure.videoTime(plan: natural, elapsed: 4.5) - 1.5) < 1e-9)
        #expect(abs(BreathingFigure.videoTime(plan: natural, elapsed: 10) - 1) < 1e-9)  // 7 s in: one loop + 1 s
        #expect(BreathingFigure.videoPlays(plan: natural, elapsed: 50, running: true, reduceMotion: false))
    }

    @Test func theVideoPlaysOnlyWhileBreathingRunsAndStandsStillUnderReduceMotion() {
        let plan = BreathingPlan(pace: .standard)
        #expect(!BreathingFigure.videoPlays(plan: plan, elapsed: 1, running: true, reduceMotion: false))   // lead-in
        #expect(BreathingFigure.videoPlays(plan: plan, elapsed: 4, running: true, reduceMotion: false))
        #expect(!BreathingFigure.videoPlays(plan: plan, elapsed: 4, running: false, reduceMotion: false))  // paused
        #expect(!BreathingFigure.videoPlays(plan: plan, elapsed: 4, running: true, reduceMotion: true))
        #expect(!BreathingFigure.videoPlays(plan: plan, elapsed: plan.totalSeconds, running: true, reduceMotion: false))
        // Reduce Motion: a still frame that shows the phase (the guide's frames: cloud going in, cloud coming out).
        #expect(BreathingFigure.videoTime(plan: plan, elapsed: 4, reduceMotion: true) == BreathingGuide.stillSeconds[0])
        #expect(BreathingFigure.videoTime(plan: plan, elapsed: 7, reduceMotion: true) == BreathingGuide.stillSeconds[1])
    }
}

@MainActor
struct BreathingAirflowSessionTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    @Test func theOverlayFollowsTheCuesTickByTickInTimerMode() {
        let now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                          permission: FakeBreathingPermission(.undetermined), now: { now.date })
        model.start()
        var pending: [BreathingCue] = []
        var current: BreathingCue?
        while model.status == .running {
            now.advance(0.1)
            pending += model.tick()
            while let next = pending.first, next.phaseStart <= model.elapsed + 1e-9 {
                current = next
                pending.removeFirst()
            }
            let airflow = model.airflow(reduceMotion: false)
            if model.status == .finished {
                #expect(airflow.direction == nil)
            } else if let current {
                #expect(airflow.phase == current.phase, "at \(model.elapsed)")
                #expect(abs(airflow.progress - (model.elapsed - current.phaseStart) / 3) < 1e-6)
            } else {
                #expect(airflow.direction == nil)                    // before the first breath
            }
        }
        #expect(current?.phase == .breatheOut(2))                     // the last breath of the 10-second session
    }

    @Test func microphoneModeDoesNotChangeTheOverlayTiming() {
        for pace in BreathingPace.allCases {
            let offNow = FakeBreathingNow(), onNow = FakeBreathingNow()
            let off = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                            permission: FakeBreathingPermission(.granted), now: { offNow.date })
            let on = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                           permission: FakeBreathingPermission(.granted), now: { onNow.date })
            off.pace = pace; on.pace = pace
            on.setMicAssist(true)
            #expect(on.micAssistOn)
            off.start(); on.start()
            #expect(on.micActive && !off.micActive)
            var micT = 0.0, step = 0
            while off.status == .running || on.status == .running {
                offNow.advance(0.1); onNow.advance(0.1)
                // Loud, quiet, loud: plenty of "breathing activity" for the microphone side only.
                let envelope: Float = (step / 15) % 2 == 0 ? 0.01 : 0.2
                on.receive([Point(t: micT, rms: envelope, envelope: envelope),
                            Point(t: micT + 0.05, rms: envelope, envelope: envelope)])
                micT += 0.1; step += 1
                _ = off.tick(); _ = on.tick()
                #expect(off.airflow(reduceMotion: false) == on.airflow(reduceMotion: false), "\(pace) at \(off.elapsed)")
                #expect(off.airflow(reduceMotion: true) == on.airflow(reduceMotion: true))
            }
            #expect(off.status == .finished && on.status == .finished)
        }
    }
}

// MARK: - Breathing coaches on the paced timer (Joel, 2026-12-06)
// Alex and Jabe came back from round 3 (fix/breathing-voice-round-3) without the holds. They only say the cues
// the fixed timer already produces (BreathingPlan.cues), plus the closing line. Neither the voice nor the
// microphone can move the timer.

/// 2026-12-08: a unit-test run crashed inside Apple's TextToSpeech thread (AXSpeech, an over-release in
/// _swift_release_dealloc). Each opening of Breathing made a new coach voice with its own AVSpeechSynthesizer, freed
/// on close right after stopSpeaking while the speech thread could still be finishing the cut-off line. Now one
/// speech engine lives for the whole app and is never freed; every coach voice uses it.
@MainActor
struct BreathingSpeechEngineTests {
    @Test func everyCoachVoiceSharesOneSpeechEngineThatIsNeverFreed() {
        let first = SystemBreathingCoachVoice()
        let second = SystemBreathingCoachVoice()
        #expect(first.engine === second.engine)
        #expect(first.engine === BreathingSpeechEngine.shared)
        weak var dropped: SystemBreathingCoachVoice?
        do {
            let voice = SystemBreathingCoachVoice()
            dropped = voice
            voice.stop()
        }
        #expect(dropped == nil)                                              // the coach voice goes away...
        #expect(first.engine === BreathingSpeechEngine.shared)               // ...the engine stays
    }
}

/// A coach voice that never touches the speaker.
final class FakeBreathingCoachVoice: BreathingCoachSpeaking {
    var said: [String] = []
    var stopCount = 0
    var used: [BreathingVoiceChoice] = []
    var basic = false
    var onSpeakingChange: ((Bool) -> Void)?
    func use(_ coach: BreathingVoiceChoice) -> Bool { used.append(coach); return basic }
    func say(_ line: String) { said.append(line); onSpeakingChange?(true) }
    func stop() { stopCount += 1; onSpeakingChange?(false) }
}

@MainActor
struct BreathingCoachTests {

    static func defaults() -> UserDefaults {
        let name = "BreathingCoachTests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name) ?? .standard
    }

    static func make(voice: FakeBreathingCoachVoice, now: FakeBreathingNow,
                     defaults: UserDefaults? = nil) -> BreathingSessionModel {
        BreathingSessionModel(microphone: FakeBreathingMicrophone(), permission: FakeBreathingPermission(.granted),
                              route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                              coachVoice: voice, defaults: defaults ?? Self.defaults(), now: { now.date })
    }

    /// Runs the whole session in 0.1 s ticks and returns the cues of each tick that had any.
    static func run(_ model: BreathingSessionModel, _ now: FakeBreathingNow) -> [[BreathingCue]] {
        var dueTicks: [[BreathingCue]] = []
        model.start()
        while model.status == .running {
            now.advance(0.1)
            let due = model.tick()
            if !due.isEmpty { dueTicks.append(due) }
        }
        return dueTicks
    }

    @Test func theCoachSaysEveryCueOfTheTimerAndThenTheClosingLine() {
        for pace in BreathingPace.allCases {
            let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
            let model = Self.make(voice: voice, now: now)
            model.pace = pace
            model.pickCoach(.alex)
            let dueTicks = Self.run(model, now)
            let expected = dueTicks.compactMap(\.last).map(BreathingCoachScript.line(for:))
                + [BreathingCoachScript.closingLine]
            #expect(voice.said == expected, "pace \(pace)")
            #expect(dueTicks.flatMap { $0 } == BreathingPlan(pace: pace).cues, "pace \(pace)")
        }
    }

    @Test func noCoachLineTeachesAHold() {
        for pace in BreathingPace.allCases {
            let lines = BreathingPlan(pace: pace).cues.map(BreathingCoachScript.line(for:))
                + [BreathingCoachScript.closingLine]
            for line in lines {
                #expect(!line.lowercased().contains("hold"), "\(line)")
            }
        }
    }

    @Test func coachWordsFollowTheBreathingWordingRules() {
        var all = BreathingCoachScript.all
        all += BreathingVoiceChoice.allCases.flatMap {
            [$0.coachName, $0.voiceDescription, BreathingCoachScript.betterVoiceTip(for: $0)]
        }
        for pace in BreathingPace.allCases {
            all += BreathingPlan(pace: pace).cues.map(BreathingCoachScript.line(for:))
        }
        for text in all {
            for word in BreathingCopyTests.banned {
                #expect(!text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }

    /// Joel, Option A, 2026-12-08: the coach's (and VoiceOver's) closing line thanks the user. The screen keeps its
    /// own detail line under "Well done".
    @Test func theClosingLineThanksTheUser() {
        #expect(BreathingCoachScript.closingLine == "Well done. Thank you for taking a moment for yourself.")
        #expect(BreathingCoachScript.all.contains(BreathingCoachScript.closingLine))    // checked by the wording rules
        #expect(BreathingCopy.finishedDetail == "You took a moment for yourself.")
        #expect(BreathingPhase.finished.label == "Well done")
    }

    /// The first in and out say how long; after that the coach keeps it short, so the voice is done well
    /// before the next cue.
    @Test func theFirstCycleSaysTheLengthAndLaterCyclesKeepItShort() {
        let cues = BreathingPlan(pace: .standard).cues
        #expect(BreathingCoachScript.line(for: cues[0]) == "Breathe in, 3 seconds")
        #expect(BreathingCoachScript.line(for: cues[1]) == "Breathe out, 3 seconds")
        #expect(BreathingCoachScript.line(for: cues[2]) == "Breathe in")
        #expect(BreathingCoachScript.line(for: cues[3]) == "Breathe out")
        let natural = BreathingPlan(pace: .natural).cues
        #expect(natural.map(BreathingCoachScript.line(for:)) == ["Breathe naturally, at your own pace"])
    }

    @Test func theVoiceNeverMovesTheTimer() {
        let silentNow = FakeBreathingNow(), coachedNow = FakeBreathingNow()
        let silent = Self.make(voice: FakeBreathingCoachVoice(), now: silentNow)
        let coached = Self.make(voice: FakeBreathingCoachVoice(), now: coachedNow)
        coached.pickCoach(.jabe)
        silent.start(); coached.start()
        while silent.status == .running {
            silentNow.advance(0.1); coachedNow.advance(0.1)
            let a = silent.tick(), b = coached.tick()
            #expect(a == b)
            #expect(silent.phase == coached.phase)
            #expect(silent.elapsed == coached.elapsed)
        }
        #expect(coached.status == .finished)
    }

    /// Joel, option B (2026-12-08): the coach speaks with detection on too, with or without headphones, and the
    /// microphone stays on all session. (The detector ignores what it hears while the coach speaks:
    /// BreathingSessionModelTests.theCoachsVoiceAloneNeverLightsTheSign.) The timer is the same.
    @Test func withDetectionOnTheCoachStillSpeaksAndTheMicrophoneStaysOn() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow(), mic = FakeBreathingMicrophone()
        let model = BreathingSessionModel(microphone: mic, permission: FakeBreathingPermission(.granted),
                                          route: FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: voice, defaults: Self.defaults(), now: { now.date })
        model.pickCoach(.alex)
        model.setMicAssist(true)
        #expect(model.micAssistOn)
        #expect(model.coachVoiceActive)
        #expect(BreathingCoachScript.shouldSpeak(voiceOn: true, coach: .alex, micAssistOn: true))
        model.start()
        var due: [BreathingCue] = []
        while model.status == .running {
            #expect(mic.isOn && model.micActive, "at \(model.elapsed)")
            now.advance(0.1)
            due += model.tick()
        }
        let cues = BreathingPlan(pace: .standard).cues
        #expect(due == cues)
        // The fake microphone delivers nothing, so no breathing was heard and the session does not count: no closing
        // line (Joel, 2026-12-11; it used to count on the timer).
        // With detection on the lines are the short ones from the first cue (Joel, 2026-12-11, 19:14 run).
        #expect(voice.said == cues.map { BreathingCoachScript.line(for: $0, short: true) })
    }

    @Test func noCoachOrVoiceOffMeansSilence() {
        let noCoach = FakeBreathingCoachVoice(), nowA = FakeBreathingNow()
        _ = Self.run(Self.make(voice: noCoach, now: nowA), nowA)
        #expect(noCoach.said.isEmpty)

        let muted = FakeBreathingCoachVoice(), nowB = FakeBreathingNow()
        let model = Self.make(voice: muted, now: nowB)
        model.pickCoach(.alex)
        model.voiceOn = false
        _ = Self.run(model, nowB)
        #expect(muted.said.isEmpty)
    }

    @Test func pauseEndAndVoiceOffCutTheVoiceAtOnce() {
        let voice = FakeBreathingCoachVoice(), now = FakeBreathingNow()
        let model = Self.make(voice: voice, now: now)
        model.pickCoach(.alex)
        model.start()
        now.advance(2.6); _ = model.tick()
        #expect(voice.said == ["Breathe in, 3 seconds"])
        #expect(model.coachSpeaking)
        let stopsBefore = voice.stopCount
        model.pause()
        #expect(voice.stopCount == stopsBefore + 1)
        #expect(!model.coachSpeaking)
        model.resume()
        model.voiceOn = false
        #expect(voice.stopCount == stopsBefore + 2)
        model.end()
        #expect(voice.stopCount == stopsBefore + 3)
    }

    /// Pick first (Joel, 2026-11-21): nothing is preselected on a visit; last visit's coach is only a hint.
    @Test func nothingIsPreselectedAndThePickIsRemembered() {
        let store = Self.defaults()
        store.set("alex", forKey: BreathingVoiceChoice.storageKey)
        let voice = FakeBreathingCoachVoice()
        let model = Self.make(voice: voice, now: FakeBreathingNow(), defaults: store)
        #expect(model.coach == nil)
        #expect(model.lastCoach == .alex)
        model.pickCoach(.jabe)
        #expect(model.coach == .jabe)
        #expect(voice.used == [.jabe])
        #expect(store.string(forKey: BreathingVoiceChoice.storageKey) == "jabe")
        model.pickCoach(.jabe)                                              // tap again: no coach
        #expect(model.coach == nil)
        #expect(store.string(forKey: BreathingVoiceChoice.storageKey) == "jabe")   // the hint stays
    }

    @Test func theCoachCannotBeChangedDuringASession() {
        let model = Self.make(voice: FakeBreathingCoachVoice(), now: FakeBreathingNow())
        model.pickCoach(.alex)
        model.start()
        model.pickCoach(.jabe)
        #expect(model.coach == .alex)
    }

    @Test func aSavedMenValueIsJabe() {
        #expect(BreathingVoiceChoice.storageKey == "breathingVoiceGender")
        #expect(BreathingVoiceChoice.saved("alex") == .alex)
        #expect(BreathingVoiceChoice.saved("jabe") == .jabe)
        #expect(BreathingVoiceChoice.saved("men") == .jabe)
        #expect(BreathingVoiceChoice.saved(nil) == nil)
        #expect(BreathingVoiceChoice.saved("nonsense") == nil)
    }

    @Test func aBasicVoiceShowsTheTip() {
        let voice = FakeBreathingCoachVoice()
        voice.basic = true
        let model = Self.make(voice: voice, now: FakeBreathingNow())
        model.pickCoach(.jabe)
        #expect(model.coachVoiceIsBasic)
        voice.basic = false
        model.pickCoach(.alex)
        #expect(!model.coachVoiceIsBasic)
    }
}

/// Ported from round 3 (fix/breathing-voice-round-3) unchanged: which installed voice each coach uses.
struct BreathingVoicePickerTests {

    private func voice(_ name: String, gender: AVSpeechSynthesisVoiceGender, quality: AVSpeechSynthesisVoiceQuality = .default,
                       language: String = "en-US", legacy: Bool = false, eloquence: Bool = false, superCompact: Bool = false,
                       novelty: Bool = false, personal: Bool = false) -> BreathingVoiceCandidate {
        let id = legacy ? "com.apple.speech.synthesis.voice.\(name)"
            : eloquence ? "com.apple.eloquence.\(language).\(name)"
            : superCompact ? "com.apple.voice.super-compact.\(language).\(name)"
            : "com.apple.voice.compact.\(language).\(name)"
        return BreathingVoiceCandidate(identifier: id, name: name, language: language, gender: gender,
                                       quality: quality, isNovelty: novelty, isPersonal: personal)
    }

    private var stockSet: [BreathingVoiceCandidate] {
        [voice("Samantha", gender: .female, superCompact: true),
         voice("Fred", gender: .male, legacy: true),
         voice("Junior", gender: .unspecified, legacy: true), voice("Kathy", gender: .unspecified, legacy: true),
         voice("Ralph", gender: .unspecified, legacy: true),
         voice("Daniel", gender: .male, language: "en-GB", superCompact: true),
         voice("Karen", gender: .female, language: "en-AU", superCompact: true),
         voice("Moira", gender: .female, language: "en-IE", superCompact: true),
         voice("Rishi", gender: .male, language: "en-IN", superCompact: true),
         voice("Tessa", gender: .female, language: "en-ZA", superCompact: true)]
    }

    @Test func jabeOnAStockPhoneIsNotTheOldFredVoice() {
        #expect(BreathingVoicePicker.pick(.jabe, from: stockSet)?.name == "Daniel")
        #expect(BreathingVoicePicker.pick(.alex, from: stockSet)?.name == "Samantha")
    }

    @Test func eloquenceVoicesComeAfterEveryCurrentVoice() {
        let reed  = voice("Reed (English (US))", gender: .male, eloquence: true)
        let aaron = voice("Aaron", gender: .male)
        #expect(BreathingVoicePicker.pick(.jabe, from: [reed, aaron])?.name == "Aaron")
        let flo = voice("Flo (English (US))", gender: .female, eloquence: true)
        let samantha = voice("Samantha", gender: .female, superCompact: true)
        #expect(BreathingVoicePicker.pick(.alex, from: [flo, samantha])?.name == "Samantha")
    }

    @Test func aCurrentUSVoiceIsKeptBeforeAnotherAccentForAlex() {
        let samantha = voice("Samantha", gender: .female, superCompact: true)
        let kate     = voice("Kate (Premium)", gender: .female, quality: .premium, language: "en-GB")
        #expect(BreathingVoicePicker.pick(.alex, from: [kate, samantha])?.name == "Samantha")
        #expect(BreathingVoicePicker.pick(.alex, from: [voice("Amélie", gender: .female, language: "fr-FR")]) == nil)
    }

    @Test func jabeTakesTheHighestQualityVoiceBeforeAUSAccent() {
        let aaron  = voice("Aaron", gender: .male)
        let jamie  = voice("Jamie (Premium)", gender: .male, quality: .premium, language: "en-GB")
        #expect(BreathingVoicePicker.pick(.jabe, from: [aaron, jamie])?.name == "Jamie (Premium)")
        let fred = voice("Fred", gender: .male, quality: .premium, legacy: true)
        let daniel = voice("Daniel (Enhanced)", gender: .male, quality: .enhanced, language: "en-GB")
        #expect(BreathingVoicePicker.pick(.jabe, from: [fred, daniel])?.name == "Daniel (Enhanced)")
    }

    @Test func neverANoveltyPersonalOrChildVoice() {
        #expect(BreathingVoicePicker.pick(.alex, from: [
            voice("Bubbles", gender: .female, quality: .premium, novelty: true),
            voice("Me", gender: .female, quality: .premium, personal: true)]) == nil)
        #expect(BreathingVoicePicker.pick(.jabe, from: [voice("Junior", gender: .male)]) == nil)
    }

    @Test func aBasicVoiceIsReportedAndEnhancedOrPremiumIsNot() {
        #expect(BreathingVoicePicker.isBasic(nil))
        #expect(BreathingVoicePicker.isBasic(voice("Samantha", gender: .female, superCompact: true)))
        #expect(!BreathingVoicePicker.isBasic(voice("Ava (Enhanced)", gender: .female, quality: .enhanced)))
        #expect(!BreathingVoicePicker.isBasic(voice("Zoe (Premium)", gender: .female, quality: .premium)))
    }
}

/// Ported from round 3 unchanged: the portrait glow while a coach speaks.
struct AlexPortraitGlowTests {
    @Test func glowIsSettledWhenTheCoachIsNotSpeaking() {
        for time in [0.0, 0.4, 1.3, 97.2] {
            #expect(AlexPortraitGlow.level(speaking: false, reduceMotion: false, time: time) == 0)
            #expect(AlexPortraitGlow.level(speaking: false, reduceMotion: true, time: time) == 0)
        }
    }

    @Test func reduceMotionGivesAStaticGlowWhileSpeaking() {
        let levels = [0.0, 0.5, 1.7, 42.0].map { AlexPortraitGlow.level(speaking: true, reduceMotion: true, time: $0) }
        #expect(Set(levels).count == 1)
        #expect(levels[0] == AlexPortraitGlow.staticSpeakingLevel)
    }

    @Test func brokenTimeFallsBackToTheStaticGlow() {
        #expect(AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: .nan) == AlexPortraitGlow.staticSpeakingLevel)
    }
}

// MARK: - 3D lungs inside the airflow figure (Joel, 2026-12-07)
// The round-3 3D lungs (fix/breathing-voice-round-3) come back inside the airflow figure, in place of its flat
// drawn lungs. They fill over "Breathe in" and empty over "Breathe out", in step with the circle, from the plan
// and the timer only. Nothing about them can move the timer, and the microphone never changes them.

struct BreathingFigureLungsTests {

    static let pacedPaces: [BreathingPace] = [.standard, .slower]

    @Test func theAirFillsOverBreatheInAndEmptiesOverBreatheOutInStepWithTheCircle() {
        for pace in Self.pacedPaces {
            let plan = BreathingPlan(pace: pace)
            let length = pace.phaseSeconds ?? 0
            for cue in plan.cues {
                var previous: Double?
                var t = cue.phaseStart
                while t < cue.phaseStart + length - 1e-9 {
                    let air = BreathingFigureLungs.air(plan: plan, elapsed: t, reduceMotion: false)
                    let circle = BreathingDisplay(plan: plan, elapsed: t, reduceMotion: false).circleScale
                    #expect(abs(air - (circle - 1) / (BreathingPlan.fullScale - 1)) < 1e-9, "\(pace) at \(t)")
                    #expect(air >= 0 && air <= 1)
                    if let previous {
                        if case .breatheIn = cue.phase { #expect(air >= previous) } else { #expect(air <= previous) }
                    }
                    previous = air
                    t += 0.1
                }
            }
            // Empty at the start of each in-breath, full at the start of each out-breath.
            #expect(BreathingFigureLungs.air(plan: plan, elapsed: 3, reduceMotion: false) == 0)
            #expect(abs(BreathingFigureLungs.air(plan: plan, elapsed: 3 + length, reduceMotion: false) - 1) < 1e-9)
        }
    }

    @Test func theLungsRestBeforeTheFirstBreathAfterTheLastAndOnBrokenTime() {
        let plan = BreathingPlan(pace: .standard)
        for t in [0, 1, 2.5, 2.99, plan.totalSeconds, plan.totalSeconds + 10, -1, .nan] {
            #expect(BreathingFigureLungs.air(plan: plan, elapsed: t, reduceMotion: false) == 0, "at \(t)")
        }
    }

    // Reduce Motion: a steady half-full look that never changes (round 3's rule), so nothing moves.
    @Test func reduceMotionKeepsTheLungsSteady() {
        for pace in BreathingPace.allCases {
            let plan = BreathingPlan(pace: pace)
            for t in stride(from: 0.0, to: plan.totalSeconds + 1, by: 0.25) {
                #expect(BreathingFigureLungs.air(plan: plan, elapsed: t, reduceMotion: true) == 0.5)
            }
        }
    }

    // The 3D lungs sit where the figure's lungs are, so the airflow line lands inside them: the windpipe splits at
    // the route's split point, each lobe's centre is inside the figure's lung, and the end of each in-route (and
    // the start of each out-route) is inside the lobe it belongs to.
    @Test func theLungsSitWhereTheAirflowRouteGoes() {
        let g = BreathingAirflowGeometry.self
        let carina = BreathingFigureLungs.normalized(Lungs3D.carina)
        #expect(abs(carina.x - 0.5) < 0.005)
        #expect(abs(carina.y - BreathingFigureLungs.splitY) < 0.005)
        #expect(g.route(.inward).contains { hypot($0.x - carina.x, $0.y - carina.y) < 0.01 })
        let left = BreathingFigureLungs.normalized(SIMD3(-Lungs3D.lobeCentreX, Lungs3D.lobeCentreY, 0))
        let right = BreathingFigureLungs.normalized(SIMD3(Lungs3D.lobeCentreX, Lungs3D.lobeCentreY, 0))
        #expect(g.leftLung.contains(left))
        #expect(g.rightLung.contains(right))
        for rightLung in [false, true] {
            let side: Lungs3D.Side = rightLung ? .viewerRight : .viewerLeft
            let box = BreathingFigureLungs.normalizedBounds(of: Lungs3D.lobeMesh(side))
            #expect(box.contains(g.route(.inward, rightLung: rightLung).last ?? .zero))
            #expect(box.contains(g.route(.outward, rightLung: rightLung).first ?? .zero))
        }
    }

    // Even at a full breath the lobes stay inside the figure and above the phone the figure holds.
    @Test func fullLungsStayInsideTheFigureAndAboveThePhone() {
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        for side in Lungs3D.Side.allCases {
            for p in Lungs3D.lobeMesh(side).positions {
                let grown = Lungs3D.carina + (p - Lungs3D.carina) * full
                let q = BreathingFigureLungs.normalized(grown)
                #expect(q.x > 0.1 && q.x < 0.9, "x \(q.x)")
                #expect(q.y > 0.3 && q.y < BreathingFigureLungs.phoneTopY, "y \(q.y)")
            }
        }
        let frame = BreathingFigureLungs.frame(in: CGSize(width: 234, height: 260))
        #expect(frame.minX >= 0 && frame.maxX <= 234 && frame.minY >= 0 && frame.maxY <= 260)
    }

    // Joel, 2026-12-07: the figure's airflow and 3D lungs stay exactly as they are on Standard and Slower, now on top
    // of the real-breathing video. Natural has no in and out phases, so it shows the video alone.
    // Joel, 2026-12-08: the Paced Breathing lungs must look the same as the "How it works" guide's. The guide shows
    // the video and its own lungs, and the 3D lungs only when the video file is missing. The figure now does the
    // same: over the video, no 3D lungs (the video's lungs fill and empty on the cue timer, since the video follows
    // it); on the drawn fallback, the same 3D lungs the guide falls back to. None for Natural.
    @Test func theFigureShowsTheSameLungsAsTheHowItWorksGuide() {
        #expect(BreathingFigure.videoFileName == BreathingGuide.videoFileName)          // the same video and lungs
        for pace in [BreathingPace.standard, .slower] {
            #expect(!BreathingFigureLungs.shown(pace: pace, figureIsVideo: true), "\(pace)")
            #expect(BreathingFigureLungs.shown(pace: pace, figureIsVideo: false), "\(pace)")
        }
        #expect(!BreathingFigureLungs.shown(pace: .natural, figureIsVideo: true))
        #expect(!BreathingFigureLungs.shown(pace: .natural, figureIsVideo: false))
        // The video's lungs are fullest at 3.0 s (BreathingGuide), the end of its breath in; on the figure that is
        // the end of "Breathe in" at Standard and Slower.
        for pace in [BreathingPace.standard, .slower] {
            let plan = BreathingPlan(pace: pace)
            let endOfIn = BreathingPlan.leadInSeconds + (pace.phaseSeconds ?? 0)
            #expect(abs(BreathingFigure.videoTime(plan: plan, elapsed: endOfIn) - BreathingGuide.stepSeconds) < 1e-9)
        }
    }
}

@MainActor
struct BreathingFigureLungsSessionTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    // A whole session in 0.1 s ticks with the microphone on (fed loud and quiet sound) and one with it off: the
    // lungs are the same at every tick, with and without Reduce Motion, and so is the timer.
    @Test func theMicrophoneNeverChangesTheLungs() {
        for pace in BreathingPace.allCases {
            let offNow = FakeBreathingNow(), onNow = FakeBreathingNow()
            let off = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                            permission: FakeBreathingPermission(.granted), now: { offNow.date })
            let on = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                           permission: FakeBreathingPermission(.granted), now: { onNow.date })
            off.pace = pace; on.pace = pace
            on.setMicAssist(true)
            off.start(); on.start()
            var micT = 0.0, step = 0
            while off.status == .running || on.status == .running {
                offNow.advance(0.1); onNow.advance(0.1)
                let envelope: Float = (step / 15) % 2 == 0 ? 0.01 : 0.2
                on.receive([Point(t: micT, rms: envelope, envelope: envelope),
                            Point(t: micT + 0.05, rms: envelope, envelope: envelope)])
                micT += 0.1; step += 1
                _ = off.tick(); _ = on.tick()
                #expect(off.lungsAir(reduceMotion: false) == on.lungsAir(reduceMotion: false), "\(pace) at \(off.elapsed)")
                #expect(off.lungsAir(reduceMotion: true) == on.lungsAir(reduceMotion: true))
                #expect(off.elapsed == on.elapsed)
                #expect(off.lungsAir(reduceMotion: false)
                        == BreathingFigureLungs.air(plan: off.plan, elapsed: off.elapsed, reduceMotion: false))
            }
            #expect(off.status == .finished && on.status == .finished)
        }
    }

    // Paused, the lungs stay exactly where they were.
    @Test func pausingFreezesTheLungs() {
        let now = FakeBreathingNow()
        let model = BreathingSessionModel(microphone: FakeBreathingMicrophone(),
                                          permission: FakeBreathingPermission(.undetermined), now: { now.date })
        model.start()
        for _ in 0..<45 { now.advance(0.1); _ = model.tick() }               // 1.5 s into the first in-breath
        let before = model.lungsAir(reduceMotion: false)
        #expect(before > 0.2 && before < 0.8)
        model.pause()
        for _ in 0..<30 { now.advance(0.1); _ = model.tick() }
        #expect(model.lungsAir(reduceMotion: false) == before)
    }
}

// Ported from round 3 (fix/breathing-voice-round-3, Lungs3DTests and LungsAirFillTests), without the holds and
// without the round-3 timer: the model and the air shader are unchanged.
struct Lungs3DTests {

    private let rest = SIMD3<Float>(1, 1, 1)

    @Test func restIsUnscaledAndFullIsWiderAndTaller() {
        #expect(Lungs3D.lobeScale(for: LungsMotion.restScale) == rest)
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        #expect(full.x == 1.5)
        #expect(full.y == 1.25)
        #expect(full.z > 1 && full.z < full.x)
    }

    @Test func scaleIsClampedBetweenRestAndFull() {
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        #expect(Lungs3D.lobeScale(for: 0.2) == rest)
        #expect(Lungs3D.lobeScale(for: -3) == rest)
        #expect(Lungs3D.lobeScale(for: 9) == full)
        #expect(Lungs3D.lobeScale(for: .nan) == rest)
        #expect(Lungs3D.lobeScale(for: .infinity) == full)
    }

    @Test func eachLobeIsAClosedOutwardFacingMesh() {
        for side in Lungs3D.Side.allCases {
            let mesh = Lungs3D.lobeMesh(side)
            #expect(mesh.indices.count % 3 == 0)
            #expect(mesh.positions.count == mesh.normals.count)
            #expect(mesh.positions.count < Int(UInt16.max))
            #expect(mesh.indices.allSatisfy { Int($0) < mesh.positions.count })
            #expect(mesh.signedVolume > 0.1)
            #expect(mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 0.001 })
        }
        #expect(Lungs3D.lobeMesh(.viewerLeft).positions.allSatisfy { $0.x < 0 })
        #expect(Lungs3D.lobeMesh(.viewerRight).positions.allSatisfy { $0.x > 0 })
    }

    @Test func airwayBranchesEndInsideTheirLobe() {
        for side in Lungs3D.Side.allCases {
            let segments = Lungs3D.airwaySegments(side)
            #expect(segments.first?.start == Lungs3D.carina)
            let points = Lungs3D.lobeMesh(side).positions
            let lo = points.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
            let hi = points.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
            for segment in segments.dropFirst() {
                #expect(all(segment.end .> lo) && all(segment.end .< hi))
            }
        }
    }

    @Test func theAirSurfaceRisesSmoothlyFromTheBottomToTheTop() {
        let bottom: Float = -0.94, top: Float = 0.65, edge = LungsAir.edgeWidth
        #expect(LungsAir.surfaceHeight(level: 0, bottom: bottom, top: top) + edge <= bottom)
        #expect(LungsAir.surfaceHeight(level: 1, bottom: bottom, top: top) - edge >= top)
        let levels = stride(from: 0.0, through: 1.0, by: 0.01).map { LungsAir.surfaceHeight(level: $0, bottom: bottom, top: top) }
        for (a, b) in zip(levels, levels.dropFirst()) { #expect(b > a && b - a < 0.03) }
        #expect(LungsAir.surfaceHeight(level: .nan, bottom: bottom, top: top) == LungsAir.surfaceHeight(level: 0, bottom: bottom, top: top))
    }

    @Test func theShownLevelGlidesWithoutOvershootAndHoldsStillWhenTheTargetDoes() {
        var shown = 0.0
        for _ in 0..<12 {
            let next = LungsAir.shown(previous: shown, target: 1, dt: 1.0 / 30, reduceMotion: false)
            #expect(next > shown && next <= 1)
            shown = next
        }
        #expect(shown > 0.95)
        #expect(LungsAir.shown(previous: 0.4, target: 0.4, dt: 1.0 / 30, reduceMotion: false) == 0.4)
        #expect(LungsAir.shown(previous: 0.1, target: 0.5, dt: 1.0 / 30, reduceMotion: true) == 0.5)
        #expect(LungsAir.shown(previous: 0.3, target: 0.6, dt: .nan, reduceMotion: false) == 0.3)
        #expect(LungsAir.shown(previous: 0.3, target: .nan, dt: 1.0 / 30, reduceMotion: false) == 0.3)
        #expect(LungsAir.advance(clock: 4, dt: 1.0 / 30, moving: false) == 4)
        #expect(LungsAir.advance(clock: 4, dt: 60, moving: true) <= 4 + LungsAir.maximumStep)
        #expect(!LungsAir.airMoves(previous: 0.4, shown: 0.4))
        #expect(LungsAir.airMoves(previous: 0.4, shown: 0.45))
    }

    @Test func theShaderDeclaresEveryValueTheAppSets() {
        for key in LungsAir.shaderKeys { #expect(LungsAir.surfaceShader.contains("float \(key);")) }
        #expect(LungsAir.surfaceShader.contains("#pragma arguments"))
        #expect(LungsAir.surfaceShader.contains("#pragma body"))
    }
}

// MARK: - "How it works" guide with Joel's breathing video (Joel, 2026-12-07)
// The guide from round 3 (fix/breathing-voice-round-3, bff0de6 and 7dd535d) comes to Paced Breathing. Joel:
// "replace the Stickman with Human 3D Animation", so the 3D stick figure is gone and Joel's video
// (Jabe_breath_cloud.mp4: 3 s in through the nose, 3 s out through the mouth) plays in its place. If the file is
// missing, the 3D lungs fill and empty instead. No holds; nothing here touches the timer.

@MainActor
struct BreathingGuideTests {

    @Test func theStepsAreBreatheInAndBreatheOut() {
        #expect(BreathingGuide.steps.map(\.title) == ["Breathe in", "Breathe out"])
        for step in BreathingGuide.steps {
            #expect(step.sentence.hasSuffix("."))
            #expect(step.sentence.count > 20)
            #expect(step.spoken.hasPrefix(step.title))
        }
        #expect(BreathingGuide.steps[0].sentence.lowercased().contains("nose"))
        #expect(BreathingGuide.steps[1].sentence.lowercased().contains("mouth"))
    }

    // The guide's words keep the Breathing wording rules (no "lung", no holds, no deep breathing, no medical or
    // body claims) and claim nothing is sensed: the microphone is optional and explained elsewhere.
    @Test func theGuideWordsKeepTheBreathingWordingRules() {
        #expect(!BreathingGuide.allCopy.isEmpty)
        #expect(BreathingGuide.allCopy.contains(BreathingGuide.intro))
        for text in BreathingGuide.allCopy {
            for word in BreathingCopyTests.banned {
                #expect(!text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
            for claim in ["microphone", "detect", "measur", "listen", "hear", "sense", "feel your", "tilt", "camera",
                          "chest", "stomach", "body", "calm", "relax", "stress", "lower", "health", "oxygen"] {
                #expect(!text.lowercased().contains(claim), "\"\(claim)\" in: \(text)")
            }
        }
    }

    @Test func theGuideShowsOnTheFirstOpenOnly() throws {
        let suite = "BreathingGuideTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(BreathingGuide.seenKey == "breathingGuideSeen")
        #expect(BreathingGuide.showsOnOpen(in: defaults))
        BreathingGuide.markSeen(in: defaults)
        #expect(!BreathingGuide.showsOnOpen(in: defaults))
        #expect(defaults.persistentDomain(forName: suite)?.keys.sorted() == ["breathingGuideSeen"])   // one Bool, nothing else
    }

    // The "How it works" button only shows while nothing is running, so the guide can never interrupt a session.
    @Test func theButtonOnlyShowsWhileNoSessionRuns() {
        #expect(BreathingGuide.buttonShown(status: .setup, guideShowing: false))
        #expect(BreathingGuide.buttonShown(status: .finished, guideShowing: false))
        #expect(!BreathingGuide.buttonShown(status: .running, guideShowing: false))
        #expect(!BreathingGuide.buttonShown(status: .paused, guideShowing: false))
        #expect(!BreathingGuide.buttonShown(status: .setup, guideShowing: true))
    }

    @Test func reduceMotionAndVoiceOverGetTheStillSteps() {
        #expect(BreathingGuide.presentation(reduceMotion: false, voiceOver: false) == .animated)
        #expect(BreathingGuide.presentation(reduceMotion: true, voiceOver: false) == .still)
        #expect(BreathingGuide.presentation(reduceMotion: false, voiceOver: true) == .still)
    }

    // The video is 3 s in and 3 s out (measured: the lungs in it are fullest at 3.0 s), so the step words follow
    // the video's own clock: step 1 for its first 3 s, step 2 for the next 3 s, then again.
    @Test func theStepWordsFollowTheVideosBreath() {
        #expect(BreathingGuide.stepSeconds == 3)
        #expect(BreathingGuide.loopSeconds == 6)
        #expect([0.0, 1.5, 2.99, 3.0, 4.5, 5.99, 6.0, 9.5].map(BreathingGuide.step(at:)) == [0, 0, 0, 1, 1, 1, 0, 1])
        #expect(BreathingGuide.step(at: -1) == 0 && BreathingGuide.step(at: .nan) == 0)
        // The still panels are frames from inside each step.
        #expect(BreathingGuide.stillSeconds.count == BreathingGuide.steps.count)
        for (i, t) in BreathingGuide.stillSeconds.enumerated() { #expect(BreathingGuide.step(at: t) == i) }
    }

    // Without the video, the 3D lungs fill over step 1 and empty over step 2, smoothly, including the loop.
    @Test func theFallbackLungsFillAndEmptySmoothly() {
        #expect(BreathingGuide.air(at: 0) == 0)
        #expect(BreathingGuide.air(at: BreathingGuide.stepSeconds - 0.001) > 0.99)
        #expect(BreathingGuide.air(at: BreathingGuide.loopSeconds - 0.001) < 0.01)
        var previous = BreathingGuide.air(at: 0)
        for frame in 1...Int(3 * BreathingGuide.loopSeconds * 30) {
            let air = BreathingGuide.air(at: Double(frame) / 30)
            #expect(air >= 0 && air <= 1 && abs(air - previous) < 0.1)
            previous = air
        }
        #expect(BreathingGuide.air(at: .nan) == 0)
        #expect(BreathingGuide.stillAir(0) == 1 && BreathingGuide.stillAir(1) == 0)
    }

    @Test func theVideoIsBundledAndAMissingFileFallsBack() async throws {
        #expect(BreathingGuide.videoFileName == "Jabe_breath_cloud.mp4")
        #expect(BreathingGuide.videoURL(named: nil) == nil)
        #expect(BreathingGuide.videoURL(named: "") == nil)
        #expect(BreathingGuide.videoURL(named: "no-such-guide.mp4") == nil)
        let url = try #require(BreathingGuide.videoURL(in: Bundle(for: BreathingLoopingVideoView.self)))
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - BreathingGuide.loopSeconds) < 0.05)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)     // silent: it can't stop music
    }
}

// MARK: - Paced Breathing fixes, revision 5 (Joel's decisions 12, 13 and 5, 2026-12-12)

@MainActor
struct BreathingRevisionFiveTests {
    typealias Point = MicBreathEnvelopeFollower.Point

    /// Standard, detection on, the fakes: Breathe in 3-6, Breathe out 6-9, Breathe in 9-12, Breathe out 12-15.
    static func model(_ now: FakeBreathingNow, route: FakeBreathingRoute? = nil,
                      mic: FakeBreathingMicrophone? = nil) -> BreathingSessionModel {
        let model = BreathingSessionModel(microphone: mic ?? FakeBreathingMicrophone(),
                                          permission: FakeBreathingPermission(.granted),
                                          route: route ?? FakeBreathingRoute(false), soundPlayer: FakeBreathingSoundPlayer(),
                                          coachVoice: FakeBreathingCoachVoice(),
                                          defaults: BreathingCompletionTests.defaults(), now: { now.date })
        model.pace = .standard
        model.setMicAssist(true)
        return model
    }

    // MARK: Decision 12: the last phase gets its 1 s too

    /// Joel's 22:40:47 run: the last breath out ended 0.05 s after the timer, so whether it counted depended on when
    /// the phone's last update came. After the timer ends the app now keeps listening, up to 1 s, while a sound that
    /// may be that breath is still going, and only then shows "Well done" or "Session ended". The circle keeps the
    /// last phase's word while it waits, never "Well done" early.
    @Test func theLastBreathOutThatEndsJustAfterTheTimerCounts() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(9.5, 0.01)                                     // nothing in the first two phases
        feed(1.5, 0.05)                                     // a breath in, 9.5-11 s
        feed(1.5, 0.01)
        feed(2.9, 0.05)                                     // the last breath out, from 12.5 s, still going at 15 s
        #expect(model.status == .running, "it waits for the breath")
        #expect(model.awaitingLastBreath)
        #expect(BreathingDisplay(plan: model.plan, elapsed: model.displayElapsed, reduceMotion: false).label
                == BreathingPhase.breatheOut(2).label)
        feed(0.1, 0.01)                                     // it ends at about 15.4 s
        #expect(model.status == .finished)
        #expect(!model.awaitingLastBreath)
        #expect(model.phasesWithBreathing == 2)
        #expect(model.sessionCounted)
        #expect(model.finishTitle == BreathingPhase.finished.label)
    }

    /// The wait is at most 1 s: a sound still going then is not a breath, and the session ends there.
    @Test func theWaitAfterTheTimerIsAtMostOneSecond() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(9.5, 0.01)
        feed(1.5, 0.05)
        feed(1.5, 0.01)
        var clock = 12.5
        while model.status == .running && clock < 20 {
            feed(0.05, 0.05)                                // a sound that never ends
            clock += 0.05
        }
        #expect(model.status == .finished)
        #expect(clock >= BreathingPlan(pace: .standard).totalSeconds + BreathingActivityDetector.fallGraceSeconds - 0.01)
        #expect(clock <= BreathingPlan(pace: .standard).totalSeconds + BreathingActivityDetector.fallGraceSeconds + 0.1)
        #expect(model.phasesWithBreathing == 1)
        #expect(!model.sessionCounted)
    }

    /// Nothing still going at the end: no wait at all, as before.
    @Test func withNothingStillGoingTheSessionEndsOnTheTimer() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(15.1, 0.01)                                    // to just past 15 s (the steps add up to a hair under)
        #expect(model.status == .finished)
        // Detection off: never waits.
        let offNow = FakeBreathingNow()
        let off = Self.model(offNow)
        off.setMicAssist(false)
        off.start()
        offNow.advance(15); _ = off.tick()
        #expect(off.status == .finished)
    }

    /// Revision 5 (Joel, 2026-12-12): Pause, End and Done still work while it waits.
    @Test func pauseAndEndStillWorkWhileItWaits() {
        let now = FakeBreathingNow()
        let model = Self.model(now)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(12.5, 0.01)
        feed(2.7, 0.05)
        #expect(model.awaitingLastBreath)
        model.pause()
        #expect(model.status == .paused && !model.awaitingLastBreath)
        model.end()
        #expect(model.status == .setup)
    }

    // MARK: Decision 14: say why the session paused when the microphone changed

    /// The line shows only for a pause caused by a microphone change: not for a phone call or a manual Pause, and it
    /// clears on Resume. Untested on a real headphone run (see the task log).
    @Test func theMicrophoneChangedLineShowsOnlyForThatPause() {
        let now = FakeBreathingNow(), route = FakeBreathingRoute(false), mic = FakeBreathingMicrophone()
        route.inputPortID = "built-in"
        let model = Self.model(now, route: route, mic: mic)
        model.start()
        BreathingSessionModelTests.feeder(model, now)(4, 0.01)
        #expect(!model.micChangedWhilePaused)
        model.pause()                                       // manual or a phone call: no line
        #expect(model.status == .paused && !model.micChangedWhilePaused)
        model.resume()
        route.inputPortID = "wired-headset"
        model.audioRouteChanged()                           // EarPods plugged in: paused, with the line
        #expect(model.status == .paused && model.micChangedWhilePaused)
        model.resume()
        #expect(model.status == .running && !model.micChangedWhilePaused)
        model.pause()                                       // paused by hand later: the line stays away
        #expect(!model.micChangedWhilePaused)
    }

    /// If the old microphone is back before Resume, nothing is learned again, so the line (which promises 3 seconds of
    /// listening) must go away. A new session never starts with it.
    @Test func theMicrophoneChangedLineGoesWhenTheOldMicrophoneIsBack() {
        let now = FakeBreathingNow(), route = FakeBreathingRoute(false), mic = FakeBreathingMicrophone()
        route.inputPortID = "built-in"
        let model = Self.model(now, route: route, mic: mic)
        model.start()
        BreathingSessionModelTests.feeder(model, now)(4, 0.01)
        route.inputPortID = "wired-headset"
        model.audioRouteChanged()
        #expect(model.micChangedWhilePaused)
        route.inputPortID = "built-in"
        model.audioRouteChanged()
        #expect(model.status == .paused && !model.micChangedWhilePaused)
        route.inputPortID = "wired-headset"
        model.audioRouteChanged()
        #expect(model.micChangedWhilePaused)
        model.end()
        #expect(!model.micChangedWhilePaused)
    }

    @Test func theMicrophoneChangedLineSaysWhatReallyHappens() {
        #expect(BreathingCopy.micChanged == "Your microphone changed. When you resume, Jabe will listen to the room for 3 seconds first.")
        #expect(BreathingPlan.leadInSeconds == 3)
    }

    // MARK: Decision 13 (b): the sign lights only for a sound that counts

    static let breatheIn = BreathShapeTests.breatheIn
    static let breatheOut = BreathShapeTests.breatheOut

    /// Joel, 2026-12-11: the sign lit near the phone with no breathing. It lit for ANY breath-shaped sound that ended in
    /// the phase, even one that counts for no phase, so he could see it with nothing counted. Now it lights only for a
    /// sound that counts: for this phase, or for the phase just before (a slow breath that ends just after its cue).
    @Test func aBreathShapedSoundThatCountsForNoPhaseDoesNotLightTheSign() {
        // 5.8 s to 6.15 s across the turn: 0.35 s long, but under 0.25 s on each side, so it counts nowhere.
        let straddle = BreathShapeTests.detector(to: 9, loud: [(5.8, 6.15)])
        #expect(!straddle.activityDetected(in: Self.breatheIn) && !straddle.activityDetected(in: Self.breatheOut))
        for t in stride(from: 6.0, to: 7.5, by: 0.05) {
            #expect(!straddle.isActive(in: Self.breatheOut, at: t), "lit at \(t)")
        }
        // 4.5 s to 7.2 s: its middle is in Breathe in, but it was still going 1 s after it, so it counts nowhere.
        let tooLate = BreathShapeTests.detector(to: 12, loud: [(4.5, 7.2)])
        #expect(!tooLate.activityDetected(in: Self.breatheIn) && !tooLate.activityDetected(in: Self.breatheOut))
        for t in stride(from: 6.0, to: 9, by: 0.05) {
            #expect(!tooLate.isActive(in: Self.breatheOut, at: t), "lit at \(t)")
        }
        // A sound in "Get comfortable" that ends just inside Breathe in 1: "Get comfortable" is never judged.
        let leadIn = BreathShapeTests.detector(to: 6, loud: [(1.5, 3.3)])
        #expect(!leadIn.activityDetected(in: Self.breatheIn))
        for t in stride(from: 3.0, to: 6, by: 0.05) {
            #expect(!leadIn.isActive(in: Self.breatheIn, at: t), "lit at \(t)")
        }
    }

    /// What counts still lights it: a breath inside the phase, a slow breath ending just after its phase (it counts for
    /// that phase), and a breath in straight into the breath out (it counts for both).
    @Test func aBreathThatCountsStillLightsTheSign() {
        let inside = BreathShapeTests.detector(to: 9, loud: [(3.5, 5)])
        #expect(inside.isActive(in: Self.breatheIn, at: 5.05))
        let slow = BreathShapeTests.detector(to: 12, loud: [(3.2, 6.4)])
        #expect(slow.isActive(in: Self.breatheOut, at: 6.45))
        let straight = BreathShapeTests.detector(to: 12, loud: [(3.95, 8.05)])
        #expect(straight.isActive(in: Self.breatheOut, at: 8.1))
    }

    // MARK: Decision 5: the microphone changes mid-session

    /// Wired headphones with a microphone (EarPods) plugged in or out mid-session switch the microphone, and the quiet
    /// level learned in "Get comfortable" belongs to the old one. The session pauses, as for a phone call. AirPods
    /// don't switch it (Breathing asks for their sound only), so connecting them changes nothing.
    @Test func aNewMicrophoneMidSessionPausesTheSession() {
        let now = FakeBreathingNow(), route = FakeBreathingRoute(false), mic = FakeBreathingMicrophone()
        route.inputPortID = "built-in"
        let model = Self.model(now, route: route, mic: mic)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(4, 0.01)
        model.audioRouteChanged()                           // AirPods connected: same microphone
        #expect(model.status == .running)
        route.inputPortID = "wired-headset"                 // EarPods plugged in: their microphone takes over
        model.audioRouteChanged()
        #expect(model.status == .paused)
        #expect(!mic.isOn && !model.micActive)
        route.inputPortID = "built-in"
        model.audioRouteChanged()                           // already paused: nothing more
        #expect(model.status == .paused)
        // Detection off: the microphone is not in use, so nothing pauses.
        let offNow = FakeBreathingNow(), offRoute = FakeBreathingRoute(false)
        offRoute.inputPortID = "built-in"
        let off = Self.model(offNow, route: offRoute)
        off.setMicAssist(false)
        off.start()
        offNow.advance(4); _ = off.tick()
        offRoute.inputPortID = "wired-headset"
        off.audioRouteChanged()
        #expect(off.status == .running)
        // No microphone known at Start (the route settles just after the microphone starts): the first one seen is
        // the one the level is learned from, not a change.
        let lateNow = FakeBreathingNow(), lateRoute = FakeBreathingRoute(false)
        let late = Self.model(lateNow, route: lateRoute)
        late.start()
        BreathingSessionModelTests.feeder(late, lateNow)(1, 0.01)
        lateRoute.inputPortID = "built-in"
        late.audioRouteChanged()
        #expect(late.status == .running)
        lateRoute.inputPortID = "wired-headset"
        late.audioRouteChanged()
        #expect(late.status == .paused)
    }

    /// On Resume with a different microphone (changed mid-session, or while paused), the quiet level is learned again
    /// from the new one over `leadInSeconds`. Here the new microphone is quieter (0.004): breaths at 0.012 are 3x its
    /// quiet but under the old threshold (0.02), so with the old level they would never count.
    @Test func onResumeWithADifferentMicrophoneTheQuietLevelIsLearnedAgain() {
        for changeWhilePaused in [false, true] {
            let now = FakeBreathingNow(), route = FakeBreathingRoute(false)
            route.inputPortID = "built-in"
            let model = Self.model(now, route: route)
            model.start()
            let feed = BreathingSessionModelTests.feeder(model, now)
            feed(4, 0.01)
            #expect(abs((model.quietLevel ?? 0) - 0.01) < 0.0005)
            if changeWhilePaused {
                model.pause()
                route.inputPortID = "wired-headset"
            } else {
                route.inputPortID = "wired-headset"
                model.audioRouteChanged()
            }
            #expect(model.status == .paused)
            now.advance(5)                                  // paused time does not count
            model.resume()
            #expect(model.status == .running)
            #expect(model.quietLevel == nil, "learning again")
            feed(3.1, 0.004)                                // the new microphone's quiet, to about 7.1 s
            #expect(abs((model.quietLevel ?? 0) - 0.004) < 0.0005, "\(String(describing: model.quietLevel))")
            feed(2.4, 0.004)                                // to 9.5 s
            feed(1.0, 0.012)                                // a breath in
            feed(2.0, 0.004)
            feed(1.0, 0.012)                                // a breath out
            feed(1.7, 0.004)                                // past the end
            #expect(model.status == .finished, "changeWhilePaused \(changeWhilePaused)")
            #expect(model.phasesWithBreathing == 2, "changeWhilePaused \(changeWhilePaused)")
            #expect(model.sessionCounted, "changeWhilePaused \(changeWhilePaused)")
        }
    }

    /// A phone call, or any pause on the same microphone, keeps the quiet level, as before.
    @Test func aPauseOnTheSameMicrophoneKeepsTheQuietLevel() {
        let now = FakeBreathingNow(), route = FakeBreathingRoute(false)
        route.inputPortID = "built-in"
        let model = Self.model(now, route: route)
        model.start()
        let feed = BreathingSessionModelTests.feeder(model, now)
        feed(4, 0.01)
        model.pause()
        now.advance(5)
        model.resume()
        #expect(abs((model.quietLevel ?? 0) - 0.01) < 0.0005)
    }
}

/// Revision 5 (Joel's close-to-the-face runs, 2026-12-11: sounds that were not his breathing rose and fell like a
/// breath, and loudness alone could not tell them apart). Each 50 ms value now also says how hissy it was: a breath is a
/// hiss, mostly high sounds; a fan's hum, wind on the microphone or the phone being handled is mostly low. Recorded in
/// the test-build CSV so a rule can be set from device runs; since 2026-12-12 (BreathHissGateTests) a breath must be
/// hissy enough.
struct BreathHissTests {
    /// Repeatable noise, standing in for a breath's hiss: every sample independent, so changes are as big as the sound.
    static func noise(_ count: Int, level: Float = 0.01) -> [Float] {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Float(state >> 40) / Float(1 << 24) * 2 - 1) * level * 1.732
        }
    }

    /// A low hum: 100 Hz at 48 kHz.
    static func hum(_ count: Int, level: Float = 0.01) -> [Float] {
        (0..<count).map { level * 1.414 * Float(sin(2 * Double.pi * 100 * Double($0) / 48_000)) }
    }

    @Test func aHissScoresHighAndALowHumScoresLow() {
        let hiss = MicBreathEnvelope.hiss(Self.noise(2400))
        #expect(hiss > 0.6 && hiss < 0.8, "\(hiss)")                         // white noise: about 0.71
        let hum = MicBreathEnvelope.hiss(Self.hum(2400))
        #expect(hum < 0.05, "\(hum)")
        #expect(MicBreathEnvelope.hiss([]) == 0)
        #expect(MicBreathEnvelope.hiss([0.2]) == 0)
        #expect(MicBreathEnvelope.hiss([Float](repeating: 0.3, count: 100)) == 0)   // a steady offset is not sound
        #expect(MicBreathEnvelope.hiss([0, .nan, 0.1]) == 0)
        // Loudness does not change it: a quiet hiss is as hissy as a loud one.
        #expect(abs(MicBreathEnvelope.hiss(Self.noise(2400, level: 0.001)) - hiss) < 0.01)
    }

    @Test func eachFiftyMillisecondValueCarriesItsHiss() {
        var follower = MicBreathEnvelopeFollower(sampleRate: 48_000)
        let points = follower.add(Self.noise(2400) + Self.hum(2400), startingAt: 0)
        #expect(points.count == 2)
        #expect((points.first?.hiss ?? 0) > 0.6)
        #expect((points.last?.hiss ?? 1) < 0.05)
    }
}

#if DEBUG
/// The `-breathDetectLog` CSV (test builds only): numbers only, one fixed column count, no stray commas.
struct BreathingDetectLogTests {
    private func columns(_ row: String) -> Int { row.split(separator: ",", omittingEmptySubsequences: false).count }

    @Test func everyRowHasTheHeadersColumnsAndOnlyNumbersAndPhaseNames() {
        let width = columns(BreathingDetectLog.header)
        let value = BreathingDetectLog.valueRow(t: 4.05, rms: 0.0123, envelope: 0.03, baseline: 0.01, threshold: 0.02,
                                                coachIgnored: false, phase: "Breathe in")
        let ignored = BreathingDetectLog.valueRow(t: 3.0, rms: 0.2, envelope: 0.2, baseline: nil, threshold: nil,
                                                  coachIgnored: true, phase: "Breathe in, 3")
        let phase = BreathingDetectLog.phaseRow(kind: "phase", phase: "Breathe out", windowStart: 6, windowEnd: 9,
                                                heard: true, detected: false, notDetectedMessage: nil,
                                                heardPhases: 2, phasesWithBreathing: 1)
        let end = BreathingDetectLog.endRow(counted: false, heardPhases: 4, phasesWithBreathing: 1)
        for row in [value, ignored, phase, end] { #expect(columns(row) == width, "\(row)") }
        #expect(value == "value,4.050,0.012300,0.030000,0.010000,0.020000,1,0,Breathe in,,,,,,,,")
        #expect(ignored.hasPrefix("value,3.000,0.200000,0.200000,,,0,1,"))
        #expect(phase == "phase,,,,,,,,Breathe out,6.000,9.000,1,0,,2,1,")
        #expect(end == "end,,,,,,,,not counted,,,,,,4,1,")
        // Revision 5: how hissy each value was, in the last column (numbers only).
        #expect(BreathingDetectLog.header.hasSuffix(",phases_with_breathing,hiss"))
        let hissy = BreathingDetectLog.valueRow(t: 4.1, rms: 0.01, envelope: 0.02, baseline: 0.01, threshold: 0.02,
                                                coachIgnored: false, phase: "Breathe in", hiss: 0.71)
        #expect(columns(hissy) == width)
        #expect(hissy.hasSuffix(",0.710000"))
    }

    /// Joel, 2026-12-11: which microphone and speaker the session used (iPhone, AirPods, wired), as names only, so a
    /// headphone run can be checked. One row each time the microphone starts (Start and every Resume).
    @Test func theRouteRowNamesTheMicrophoneAndOutputOnly() {
        let row = BreathingDetectLog.routeRow(t: 0.5,
                                              inputs: [(name: "iPhone Microphone", type: "MicrophoneBuiltIn")],
                                              outputs: [(name: "Jabe's AirPods, Pro", type: "BluetoothA2DPOutput")])
        #expect(columns(row) == columns(BreathingDetectLog.header), "\(row)")
        #expect(row == "route,0.500,,,,,,,in: iPhone Microphone (MicrophoneBuiltIn); out: Jabe's AirPods; Pro (BluetoothA2DPOutput),,,,,,,,")
        let none = BreathingDetectLog.routeRow(t: 1, inputs: [], outputs: [])
        #expect(none.contains("in: none; out: none"))
    }

    @Test func theFileNameIsStampedAndEndsInCSV() {
        let date = Date(timeIntervalSince1970: 0)
        let name = BreathingDetectLog.fileName(date: date)
        #expect(name.hasPrefix("breath-detect-") && name.hasSuffix(".csv"))
    }
}
#endif

// MARK: - Rating prompt delay

@MainActor
struct ReviewPromptDelayTests {

    /// Leaving Breathing or starting again cancels the wait, so the rating dialog never appears over something else.
    @Test func aCancelledWaitNeverAsks() async {
        var asked = 0
        let task = ReviewPromptDelay.start(afterNanoseconds: 50_000_000, stillWanted: { true }) { asked += 1 }
        task.cancel()
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(asked == 0)
    }

    @Test func aWaitThatIsStillWantedAsksOnce() async {
        var asked = 0
        _ = ReviewPromptDelay.start(afterNanoseconds: 20_000_000, stillWanted: { true }) { asked += 1 }
        for _ in 0..<100 where asked == 0 { try? await Task.sleep(nanoseconds: 100_000_000) }   // slow runners
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(asked == 1)
    }

    @Test func aWaitThatIsNoLongerWantedDoesNotAsk() async {
        var asked = 0
        _ = ReviewPromptDelay.start(afterNanoseconds: 20_000_000, stillWanted: { false }) { asked += 1 }
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(asked == 0)
    }
}
