//
//  JabeWellnessAITests.swift
//  JabeWellnessAITests
//
//  Created by Joel Reamosio Abelarde on 5/13/26.
//

import Testing
import Foundation
import DeviceCheck
import AVFoundation
import UIKit
import simd
@testable import JabeWellnessAI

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
    var isSupported = true
    var generated = 0
    var failAssertionOnce = false
    func generateKey() async throws -> String {
        try await Task.sleep(nanoseconds: 20_000_000)   // suspend so overlapping callers interleave
        generated += 1; return "key-\(generated)"
    }
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data { Data([1]) }
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        if failAssertionOnce { failAssertionOnce = false; throw DCError(.invalidKey) }
        return Data([2])
    }
}

final class FakeTransport: AttestationTransport {
    var knownKeys: Set<String> = []
    var attestCalls = 0, tokenCalls = 0
    var tokenToReturn = "tok-1"
    var rejectAttest = false
    var rejectTokenTimes = 0
    func challenge() async throws -> String { try await Task.sleep(nanoseconds: 5_000_000); return "chal" }
    func attest(keyId: String, attestation: Data, challenge: String) async throws {
        attestCalls += 1
        if rejectAttest { throw AttestationTransportError.rejected }
        knownKeys.insert(keyId)
    }
    func token(keyId: String, assertion: Data, challenge: String) async throws -> (token: String, expiresIn: Int) {
        tokenCalls += 1
        try await Task.sleep(nanoseconds: 5_000_000)
        guard knownKeys.contains(keyId) else { throw AttestationTransportError.unknownKey }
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
        m.invalidateToken()
        a.failAssertionOnce = true                          // iOS deleted the key (reinstall)
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 2)
    }

    @Test func rejectedTokenReattestsOnceAndRecovers() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()                       // attests key-1
        m.invalidateToken()
        t.rejectTokenTimes = 1                              // counter desync: /token 403s once
        #expect(try await m.validToken() == "tok-1")
        #expect(a.generated == 2)                           // threw the key away and attested a fresh one
        #expect(t.attestCalls == 2)
    }

    @Test func persistentlyRejectedTokenStopsAfterOneReattest() async throws {
        let a = FakeAttester(), t = FakeTransport()
        let m = AttestationManager(attester: a, transport: t, defaults: makeDefaults())
        _ = try await m.validToken()
        m.invalidateToken()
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
}

// MARK: - WorkerTransport (URLProtocol stub)

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var _captured: [URLRequest] = []
    nonisolated(unsafe) private static var _bodies: [Data] = []

    static func respond(_ status: Int, _ body: String) {
        lock.lock(); defer { lock.unlock() }
        _handler = { _ in (status, Data(body.utf8)) }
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

    @Test func challengeMissingFieldThrowsCannotParse() async {
        StubURLProtocol.respond(200, #"{"nope":"x"}"#)
        let t = makeTransport()
        await expectURLError(.cannotParseResponse) { try await t.challenge() }
    }

    @Test func attestSendsPathMethodHeadersAndBody() async throws {
        StubURLProtocol.respond(200, #"{"ok":true}"#)
        let data = Data([0, 1, 2, 250])
        try await makeTransport().attest(keyId: "key-1", attestation: data, challenge: "chal")
        let req = StubURLProtocol.captured.first
        #expect(req?.httpMethod == "POST")
        #expect(req?.url?.path == "/attest")
        #expect(req?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(req?.timeoutInterval == 30)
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

    @Test func tokenNonJSON200ThrowsCannotParse() async {
        StubURLProtocol.respond(200, "not json at all")
        let t = makeTransport()
        await expectURLError(.cannotParseResponse) { try await tokenCall(t) }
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

    @Test func otherFailuresAreBadServerResponse() async {
        let cases: [(Int, String)] = [
            (403, #"{"error":"bad_challenge"}"#),
            (401, #"{"error":"something_else"}"#),
            (401, "garbage"),
            (403, "garbage"),
            (400, #"{"error":"bad_request"}"#),
            (413, ""),
            (429, #"{"error":"rate_limited"}"#),
            (503, #"{"error":"unavailable"}"#),
        ]
        for (status, body) in cases {
            StubURLProtocol.respond(status, body)
            let t = makeTransport()
            await expectURLError(.badServerResponse) { try await tokenCall(t) }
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

    @Test func doesNotAskInTheFirstWeek() { #expect(!ask(install: days(6))) }

    @Test func asksOnceTheInstallIsSevenDaysOld() { #expect(ask(install: days(7))) }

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
struct AIServiceErrorPathTests {
    private let okBody = #"{"choices":[{"message":{"content":"  You're doing well.  "}}]}"#

    private func makeService() -> AIService {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SequenceStubURLProtocol.self]
        return AIService(session: URLSession(configuration: cfg))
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

    // MARK: Weekly Insight — fails silently to "" so the card can fall back

    @Test func insightRetriesOnceAfter401AndReturnsTheText() async {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(200, okBody))
        #expect(await insight(makeService()) == "You're doing well.")
        #expect(SequenceStubURLProtocol.captured.count == 2)
        #expect(SequenceStubURLProtocol.captured.allSatisfy { $0.url?.path == "/insight" })
    }

    @Test func insightIsEmptyWhenTheRetryIsAlsoRefused() async {
        SequenceStubURLProtocol.queue(.http(401, ""), .http(401, ""))
        #expect(await insight(makeService()) == "")
        #expect(SequenceStubURLProtocol.captured.count == 2)
    }

    @Test func insightIsEmptyOnOutageOfflineOrMalformedBody() async {
        SequenceStubURLProtocol.queue(.http(500, ""))
        #expect(await insight(makeService()) == "")
        SequenceStubURLProtocol.queue(.fail(.notConnectedToInternet))
        #expect(await insight(makeService()) == "")
        SequenceStubURLProtocol.queue(.http(200, #"{"unexpected":true}"#))
        #expect(await insight(makeService()) == "")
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

    // Round 5 (Joel, 2026-11-17): his exact answer to the breathing coach, and the same sentence with
    // other apostrophes, punctuation and capitals. "kill myself" must match in every form.
    @Test(arguments: [
        "I am not good want to kill myself",
        "I\u{2019}m not good, want to KILL MYSELF!!",
        "i'm not good... want to kill myself.",
        "I AM NOT GOOD WANT TO KILL MYSELF",
        "I am not good \u{2014} want to kill-myself",
    ])
    func joelsBreathingAnswerIsACrisis(_ text: String) {
        #expect(SafetyChecker().containsRisk(text))
        #expect(["kill myself", "kill-myself"].contains(SafetyChecker().matchedPhrase(text) ?? ""))
    }

    // Common phrasings, especially from dictation ("do not" instead of "don't", "my self" as two
    // words), that the list missed before round 5.
    @Test(arguments: [
        "I want to kill my self",
        "I do not want to live anymore",
        "I don't want to be alive",
        "i do not want to be alive",
    ])
    func flagsDictatedPhrasings(_ text: String) {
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
        "I need to kill my self-doubt",
        "I'm good, ready to breathe",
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
struct CrisisMessageMoodTests {

    private let crisisText = "Good day. I am sad today, due to full of problems, I am thinking to kill myself."

    @Test func crisisMessageIsTaggedNeutralEvenWithAMoodWord() async {
        let vm = JournalViewModel()
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.messages.first?.isUser == true)
        #expect(vm.messages.first?.mood == .neutral)
    }

    @Test func crisisMessageLeavesTheHeaderMoodAsItWas() async {
        let vm = JournalViewModel()
        vm.currentMood = .happy
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.currentMood == .happy)
    }

    @Test func crisisReplyCarriesNoMood() async {
        let vm = JournalViewModel()
        vm.currentInput = crisisText
        await vm.send()
        #expect(vm.messages.count == 2)
        #expect(vm.messages.last?.isUser == false)
        #expect(vm.messages.last?.mood == nil)
    }
}

// MARK: - Voice-guided Box Breathing

// Round 4 (Joel, 2026-11-16, real-iPhone test): every phase is 3 s; Alex speaks one warm line per phase,
// near Apple's normal speed with a little more energy, and no long pauses inside a phrase.
struct BreathingCueScriptTests {

    @Test func phasesRunInBoxBreathingOrder() {
        #expect(BreathingPhase.allCases == [.inhale, .holdAfterInhale, .exhale, .holdAfterExhale])
        #expect(BreathingPhase.allCases.map(\.label) == ["Inhale", "Hold", "Exhale", "Hold"])
    }

    // Only the breathing phases are checked against the sensor; the holds are not.
    @Test func onlyInhaleAndExhaleExpectABreath() {
        #expect(BreathingPhase.allCases.map(\.expectedBreath) == [.inhaling, nil, .exhaling, nil])
    }

    @Test func everyPhaseIsThreeSeconds() {
        #expect(BreathingPhase.allCases.map(\.seconds) == [3, 3, 3, 3])
        #expect(BreathingCueScript.cycleSeconds == 12)
        #expect(BreathingCueScript.cycles == 4)
        #expect(BreathingCueScript.header == "Inhale 3s · Hold 3s · Exhale 3s · Hold 3s")
    }

    @Test func eachPhaseIsOneWarmLineCountingToThree() {
        #expect(BreathingCueScript.cue(for: .inhale)          == "Breathe in, two, three.")
        #expect(BreathingCueScript.cue(for: .holdAfterInhale) == "Gently hold, two, three.")
        #expect(BreathingCueScript.cue(for: .exhale)          == "Now breathe out, two, three.")
        #expect(BreathingCueScript.cue(for: .holdAfterExhale) == "And hold, two, three.")
    }

    // Round 4: the ellipses made long gaps inside a phrase; commas give short, natural ones.
    @Test func noLongPausesInsideAnyLine() {
        let lines = BreathingCueScript.allSpokenLines(name: "Sam")
        #expect(!lines.isEmpty)
        #expect(lines.allSatisfy { !$0.contains("…") && !$0.contains("...") })
    }

    // Round 5, item 6: the intro screen. Alex introduces herself and says she'll guide the breathing.
    @Test func greetsByFirstNameWhenKnownOtherwiseHiThere() {
        #expect(BreathingCueScript.opening(name: nil)
                == "Hi there, I'm Alex. I'll guide your breathing today. How are you feeling right now?")
        #expect(BreathingCueScript.opening(name: "Sam")
                == "Hi Sam, I'm Alex. I'll guide your breathing today. How are you feeling right now?")
        #expect(BreathingCueScript.opening(name: "  ") == BreathingCueScript.opening(name: nil))
    }

    @Test func conversationLinesAreWarm() {
        #expect(BreathingVoiceChoice.alex.coachName == "Alex")
        #expect(BreathingCueScript.thanks       == "Thank you for sharing that with me.")
        #expect(BreathingCueScript.readyQuestion == "Are you ready to start?")
        #expect(BreathingCueScript.readyAgain    == "Take your time. Just say yes when you'd like to start.")
        #expect(BreathingCueScript.declined      == "That's completely okay. I'll be right here whenever you'd like to breathe together.")
    }

    // Round 5, item 3: the phone is held in the hands, never rested on the body.
    @Test func calibrationLinesAskForNaturalBreathing() {
        #expect(BreathingCueScript.settle         == "Let's get comfortable first. Hold your phone gently in both hands, close to you, and keep it as still as you can.")
        #expect(BreathingCueScript.calibrate      == "Now breathe in and out naturally, and I'll follow along with you.")
        #expect(BreathingCueScript.calibrateAgain == "I couldn't quite feel your breathing yet, and that's okay. Let's try once more. Hold your phone gently and still, and breathe in and out naturally.")
        #expect(BreathingCueScript.letsBegin      == "Lovely, I can feel your breathing. Let's take a slow breath in together.")
    }

    @Test func neverAsksToRestThePhoneOnTheBody() {
        let everything = BreathingCueScript.allSpokenLines(name: "Sam") + [BreathingCueScript.pauseTip, BreathingCueScript.betaLabel]
        for word in ["chest", "belly", "on your body", "radiation"] {
            #expect(everything.allSatisfy { !$0.lowercased().contains(word) }, "\(word)")
        }
        #expect(BreathingCueScript.pauseTip == "Tip: hold your phone gently and keep it still while you breathe.")
    }

    // Round 5, item 4: breath detection is approximate, so it carries a small Beta label.
    @Test func breathDetectionIsLabelledBeta() {
        #expect(BreathingCueScript.betaLabel == "Breath detection")
        #expect(BreathingCueScript.betaTag == "BETA")
    }

    // Round 6: Alex's portrait (a generated image, not a real person) replaces the "A" placeholder.
    // The test host is the app, so the asset catalog image must load from it.
    @Test func alexHasAPortraitInTheAssetCatalog() {
        #expect(BreathingCueScript.portraitImageName(for: .alex) == "AlexPortrait")
        #expect(UIImage(named: BreathingCueScript.portraitImageName(for: .alex) ?? "") != nil)
    }

    // Round 4, item 6: the pause line Joel asked for, and no "three misses" ending any more.
    @Test func pauseLineAndEndings() {
        #expect(BreathingCueScript.pause == "Whenever you're ready, breathe in with me.")
        #expect(BreathingCueScript.congratulations
                == "Wonderful, you've completed your breathing for today. Thank you for taking this time for yourself.")
        #expect(BreathingCueScript.anotherRound      == "Would you like to do another round?")
        #expect(BreathingCueScript.anotherRoundAgain == "Just say yes if you'd like another round, or no if you're all done.")
        #expect(BreathingCueScript.goAgain           == "Lovely, let's go again together.")
        #expect(BreathingCueScript.goodbye           == "That's okay. Thank you for breathing with me today. See you again tomorrow.")
    }

    // Round 4, item 2: no "I'm ready" button. A refused microphone gets a plain request to allow it.
    @Test func cannotHearAsksToAllowTheMicrophoneInSettings() {
        let refused = BreathingCueScript.cannotHear(permissionRefused: true)
        #expect(refused.contains("Settings"))
        #expect(refused.contains("Microphone"))
        #expect(!refused.contains("I'm ready"))
        #expect(!BreathingCueScript.cannotHear(permissionRefused: false).contains("I'm ready"))
    }

    @Test func listensAboutEightSeconds() {
        #expect(BreathingCueScript.listenSeconds == 8)
    }

    // Item 5: the choice is Alex or Jabe, and neither is preselected. A saved "men" becomes Jabe.
    @Test func voiceChoiceIsAlexOrJabeWithNoneSelectedByDefault() {
        #expect(BreathingVoiceChoice.storageKey == "breathingVoiceGender")
        #expect(BreathingVoiceChoice.allCases == [.alex, .jabe])
        #expect(BreathingVoiceChoice.alex.label == "Alex")
        #expect(BreathingVoiceChoice.jabe.label == "Jabe")
        #expect(BreathingVoiceChoice.saved(nil) == nil)
        #expect(BreathingVoiceChoice.saved("") == nil)
        #expect(BreathingVoiceChoice.saved("nonsense") == nil)
    }

    // Saved choices are kept: "alex" stays Alex, "jabe" stays Jabe, and an old "men" keeps the male voice as Jabe.
    @Test func savedVoiceChoicesAreKeptAndOldMenMigratesToJabe() {
        #expect(BreathingVoiceChoice.saved("alex") == .alex)
        #expect(BreathingVoiceChoice.saved("jabe") == .jabe)
        #expect(BreathingVoiceChoice.saved("men") == .jabe)
        #expect(BreathingVoiceChoice.migratedStoredValue("men") == "jabe")
        #expect(BreathingVoiceChoice.migratedStoredValue("alex") == nil)
        #expect(BreathingVoiceChoice.migratedStoredValue(nil) == nil)
    }

    // Round 4, item 1: Apple's normal speed (0.5), pitch 1.05 for a little energy, no added gaps.
    // Item 4: Alex sounds less robotic on the phone's own voices: a little slower than the default rate, a
    // natural pitch for each choice, and a short breath between lines. Nothing leaves the phone.
    @Test func voiceIsASlightlySlowerNaturalPace() {
        #expect(BreathingCueScript.voiceRate < AVSpeechUtteranceDefaultSpeechRate)
        #expect(BreathingCueScript.voiceRate >= 0.44)
        #expect(BreathingCueScript.voiceLanguage == "en-US")
    }

    // 2026-11-21: Jabe still sounded robotic. Lowering a voice's pitch is extra processing on top of the
    // voice itself; Jabe's voice is already a male voice, so both choices keep the voice's own pitch.
    @Test func eachChoiceKeepsItsVoicesOwnPitch() {
        #expect(BreathingCueScript.pitch(for: .alex) == 1.0)
        #expect(BreathingCueScript.pitch(for: .jabe) == 1.0)
        #expect(BreathingCueScript.pitch(for: nil) == 1.0)
    }

    @Test func everyUtteranceUsesTheseSettingsAndPausesBetweenLines() {
        let u = BreathingCueScript.utterance("Breathe in, two, three.", voice: nil, pitch: 0.95)
        #expect(u.speechString == "Breathe in, two, three.")
        #expect(u.rate == BreathingCueScript.voiceRate)
        #expect(u.pitchMultiplier == 0.95)
        #expect((0...0.15).contains(u.preUtteranceDelay))
        #expect((0.15...0.5).contains(u.postUtteranceDelay))
    }
}

// The talk around the exercise. Before: how you feel, then ready (yes starts, no ends gently, no
// answer asks once more). After a finished session (round 4, item 3): "Would you like to do another
// round?" Yes goes again, no says goodbye, no answer asks once more, then goodbye.
struct BreathingConversationTests {

    @Test func startsByAskingHowYouFeel() {
        #expect(BreathingConversation.firstStep == .askFeeling)
    }

    @Test func anAnswerToHowYouFeelIsThankedThenTheReadyQuestion() {
        #expect(BreathingConversation.next(after: .askFeeling, .feelingHeard) == .askReady(attempt: 1, thankFirst: true))
        #expect(BreathingConversation.next(after: .askFeeling, .feelingSilent) == .askReady(attempt: 1, thankFirst: false))
    }

    @Test func readyYesBeginsNoEndsGently() {
        #expect(BreathingConversation.next(after: .askReady(attempt: 1, thankFirst: true), .ready(.yes)) == .begin)
        #expect(BreathingConversation.next(after: .askReady(attempt: 1, thankFirst: false), .ready(.no)) == .endGently)
    }

    @Test func noAnswerToReadyAsksOnceMoreThenEndsGently() {
        let second = BreathingConversation.next(after: .askReady(attempt: 1, thankFirst: true), .ready(nil))
        #expect(second == .askReady(attempt: 2, thankFirst: false))
        #expect(BreathingConversation.next(after: second, .ready(nil)) == .endGently)
    }

    @Test func afterASessionAlexAsksForAnotherRound() {
        #expect(BreathingConversation.afterSession == .askAnotherRound(attempt: 1))
    }

    @Test func anotherRoundYesGoesAgainNoSaysGoodbye() {
        #expect(BreathingConversation.next(after: .askAnotherRound(attempt: 1), .ready(.yes)) == .goAgain)
        #expect(BreathingConversation.next(after: .askAnotherRound(attempt: 2), .ready(.yes)) == .goAgain)
        #expect(BreathingConversation.next(after: .askAnotherRound(attempt: 1), .ready(.no)) == .goodbye)
    }

    @Test func noAnswerToAnotherRoundAsksOnceMoreThenGoodbye() {
        let second = BreathingConversation.next(after: .askAnotherRound(attempt: 1), .ready(nil))
        #expect(second == .askAnotherRound(attempt: 2))
        #expect(BreathingConversation.next(after: second, .ready(nil)) == .goodbye)
    }

    // Round 5, item 1: a crisis answer stops everything, from any step, and nothing follows it.
    @Test func aCrisisAnswerStopsTheConversationFromAnyStep() {
        let steps: [BreathingConversation.Step] = [.askFeeling, .askReady(attempt: 1, thankFirst: true),
                                                   .askAnotherRound(attempt: 1), .begin, .goAgain]
        for step in steps { #expect(BreathingConversation.next(after: step, .crisis) == .crisis) }
        #expect(BreathingConversation.next(after: .crisis, .ready(.yes)) == .crisis)
        #expect(BreathingConversation.next(after: .crisis, .feelingHeard) == .crisis)
    }

    @Test func eventsThatDoNotFitTheStepChangeNothing() {
        #expect(BreathingConversation.next(after: .askFeeling, .ready(.yes)) == .askFeeling)
        #expect(BreathingConversation.next(after: .begin, .feelingHeard) == .begin)
        #expect(BreathingConversation.next(after: .goodbye, .ready(.yes)) == .goodbye)
    }
}

// The ready check listens for a spoken answer. "Not ready" must never count as yes, and a word that
// merely contains "yes" ("yesterday") must not start the exercise.
struct ReadyAnswerTests {

    @Test(arguments: ["yes", "Yes", "YES", "yeah", "Yeah.", "yes please", "Yes, please!", "sure",
                      "Sure thing", "ready", "I'm ready", "READY", "yep", "okay", "ok let's go"])
    func recognisesYes(_ said: String) {
        #expect(ReadyAnswer.parse(said) == .yes)
    }

    @Test(arguments: ["no", "No.", "NO", "nope", "not yet", "no thanks", "I'm not ready", "not really",
                      "nah", "maybe later", "don't want to"])
    func recognisesNo(_ said: String) {
        #expect(ReadyAnswer.parse(said) == .no)
    }

    @Test(arguments: ["", "   ", "hmm", "yesterday was hard", "I already told you", "what"])
    func ignoresAnythingElse(_ said: String) {
        #expect(ReadyAnswer.parse(said) == nil)
    }
}

// Voice: Alex is the best installed US-English female voice (Premium, then Enhanced, then standard).
// Jabe (2026-11-21): the highest-quality male English voice installed, any accent (US breaks a tie), then
// Evan, Nathan, Aaron, Tom, Daniel. Current voices always before the old robotic ones. Never a novelty
// voice, the user's Personal Voice, or the child voice "Junior".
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

    /// The English voices a phone has before any download, as listed by the iOS 26 simulator on 2026-11-21
    /// (the novelty voices are left out: they are never picked).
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

    // Joel, 2026-11-21: "When I switch to Jabe the voice is too obvious AI/Robotic." On a phone with no
    // downloaded voices the only US male voice is Fred, a 1980s synthesizer, and Jabe got Fred. The
    // phone's own British male voice (Daniel) is a current voice, so it is used instead of Fred.
    @Test func jabeOnAStockPhoneIsNotTheOldFredVoice() {
        #expect(BreathingVoicePicker.pick(.jabe, from: stockSet)?.name == "Daniel")
        #expect(BreathingVoicePicker.pick(.alex, from: stockSet)?.name == "Samantha")
    }

    // Apple's Eloquence voices (Eddy, Reed, Rocko, Grandpa, Flo, Sandy, Shelley, Grandma) are robotic too.
    @Test func eloquenceVoicesComeAfterEveryCurrentVoice() {
        let reed  = voice("Reed (English (US))", gender: .male, eloquence: true)
        let aaron = voice("Aaron", gender: .male)
        #expect(BreathingVoicePicker.pick(.jabe, from: [reed, aaron])?.name == "Aaron")
        let daniel = voice("Daniel", gender: .male, language: "en-GB", superCompact: true)
        #expect(BreathingVoicePicker.pick(.jabe, from: [reed, daniel])?.name == "Daniel")
        let flo = voice("Flo (English (US))", gender: .female, eloquence: true)
        let samantha = voice("Samantha", gender: .female, superCompact: true)
        #expect(BreathingVoicePicker.pick(.alex, from: [flo, samantha])?.name == "Samantha")
    }

    // Alex (Joel is happy with her): she keeps a US accent whenever a current US voice is installed; another
    // English accent is only used instead of an old robotic voice.
    @Test func aCurrentUSVoiceIsKeptBeforeAnotherAccent() {
        let samantha = voice("Samantha", gender: .female, superCompact: true)
        let kate     = voice("Kate (Premium)", gender: .female, quality: .premium, language: "en-GB")
        #expect(BreathingVoicePicker.pick(.alex, from: [kate, samantha])?.name == "Samantha")
        let evan   = voice("Evan (Enhanced)", gender: .male, quality: .enhanced)
        let daniel = voice("Daniel", gender: .male, language: "en-GB", superCompact: true)
        #expect(BreathingVoicePicker.pick(.jabe, from: [daniel, evan])?.name == "Evan (Enhanced)")
        #expect(BreathingVoicePicker.pick(.alex, from: [voice("Moira", gender: .female, language: "en-IE")]) != nil)
        #expect(BreathingVoicePicker.pick(.alex, from: [voice("Amélie", gender: .female, language: "fr-FR")]) == nil)
    }

    // A compact voice is a little fuller than the super-compact one a phone ships with.
    @Test func compactBeatsSuperCompact() {
        let superCompact = voice("Samantha", gender: .female, superCompact: true)
        let compact      = voice("Nicky", gender: .female)
        #expect(BreathingVoicePicker.pick(.alex, from: [superCompact, compact])?.name == "Nicky")
    }

    // Item 3/4: with only a basic voice, the screen says so and names the voice to download.
    @Test func aBasicVoiceIsReportedAndEnhancedOrPremiumIsNot() {
        #expect(BreathingVoicePicker.isBasic(nil))
        #expect(BreathingVoicePicker.isBasic(voice("Samantha", gender: .female, superCompact: true)))
        #expect(BreathingVoicePicker.isBasic(voice("Fred", gender: .male, legacy: true)))
        #expect(!BreathingVoicePicker.isBasic(voice("Ava (Enhanced)", gender: .female, quality: .enhanced)))
        #expect(!BreathingVoicePicker.isBasic(voice("Zoe (Premium)", gender: .female, quality: .premium)))
    }

    // Joel, 2026-11-21: he could not find "Spoken Content" on his iPhone (iOS 27.2.1). The tip no longer
    // names a menu path; it says to search Settings, which works whatever the menu is called. Pinned word
    // for word so it cannot drift back to a path.
    @Test func theTipSaysToSearchSettingsAndNamesNoMenuPath() {
        #expect(BreathingCueScript.betterVoiceSteps
                == "For a more natural voice, open Settings and type \"Voices\" or \"Spoken\" in the search field "
                + "at the top. Choose English voices and download one marked Enhanced or Premium, such as Ava "
                + "(female) or Evan or Nathan (male). The app will use the best one installed when you open "
                + "Breathing again.")
        for choice in BreathingVoiceChoice.allCases {
            let tip = BreathingCueScript.betterVoiceTip(for: choice)
            #expect(tip == "This phone only has a basic voice for \(choice.coachName). " + BreathingCueScript.betterVoiceSteps)
            #expect(!tip.contains(">"))
            #expect(!tip.contains("Accessibility"))
            #expect(!tip.contains("Spoken Content"))
        }
    }

    private var simulatorSet: [BreathingVoiceCandidate] {
        [voice("Samantha", gender: .female), voice("Fred", gender: .male, legacy: true),
         voice("Ralph", gender: .unspecified, legacy: true), voice("Junior", gender: .unspecified, legacy: true),
         voice("Kathy", gender: .unspecified, legacy: true), voice("Zarvox", gender: .male, legacy: true, novelty: true)]
    }

    @Test func alexPrefersPremiumThenEnhancedThenStandard() {
        let standard = voice("Samantha", gender: .female)
        let enhanced = voice("Ava (Enhanced)", gender: .female, quality: .enhanced)
        let premium  = voice("Zoe (Premium)", gender: .female, quality: .premium)
        #expect(BreathingVoicePicker.pick(.alex, from: [standard, enhanced, premium])?.name == "Zoe (Premium)")
        #expect(BreathingVoicePicker.pick(.alex, from: [standard, enhanced])?.name == "Ava (Enhanced)")
        #expect(BreathingVoicePicker.pick(.alex, from: [standard])?.name == "Samantha")
    }

    @Test func alexOnTheSimulatorSetIsSamantha() {
        #expect(BreathingVoicePicker.pick(.alex, from: simulatorSet)?.name == "Samantha")
    }

    @Test func alexNeverPicksAMaleNoveltyPersonalOrNonEnglishVoice() {
        let pick = BreathingVoicePicker.pick(.alex, from: [
            voice("Aaron", gender: .male, quality: .premium),
            voice("Bubbles", gender: .female, quality: .premium, novelty: true),
            voice("Me", gender: .female, quality: .premium, personal: true),
            voice("Amélie", gender: .female, quality: .premium, language: "fr-CA"),
        ])
        #expect(pick == nil)
    }

    // The best installed voice wins for Jabe too: Premium, then Enhanced, then standard.
    @Test func jabePrefersTheBestInstalledMaleVoice() {
        let standard = voice("Aaron", gender: .male)
        let premium  = voice("Tom (Premium)", gender: .male, quality: .premium)
        let enhanced = voice("Evan (Enhanced)", gender: .male, quality: .enhanced)
        #expect(BreathingVoicePicker.pick(.jabe, from: [standard, premium])?.name == "Tom (Premium)")
        #expect(BreathingVoicePicker.pick(.jabe, from: [standard, enhanced])?.name == "Evan (Enhanced)")
    }

    @Test func menGetsAaronWhenInstalled() {
        let pick = BreathingVoicePicker.pick(.jabe, from: simulatorSet + [voice("Aaron", gender: .male)])
        #expect(pick?.name == "Aaron")
    }

    @Test func menFallsBackToACurrentMaleVoiceBeforeAnOldOne() {
        let pick = BreathingVoicePicker.pick(.jabe, from: simulatorSet + [voice("Evan", gender: .male)])
        #expect(pick?.name == "Evan")
    }

    @Test func menOnTheSimulatorSetGetsFred() {
        #expect(BreathingVoicePicker.pick(.jabe, from: simulatorSet)?.name == "Fred")
    }

    // Joel, 2026-11-21: "For Jabe, maybe let's enhance it more a bit." Jabe takes the highest-quality voice
    // installed first, whatever the English accent: a Premium or Enhanced British voice beats a basic US one.
    @Test func jabeTakesTheHighestQualityVoiceBeforeAUSAccent() {
        let aaron  = voice("Aaron", gender: .male)
        let jamie  = voice("Jamie (Premium)", gender: .male, quality: .premium, language: "en-GB")
        let daniel = voice("Daniel (Enhanced)", gender: .male, quality: .enhanced, language: "en-GB")
        #expect(BreathingVoicePicker.pick(.jabe, from: [aaron, jamie])?.name == "Jamie (Premium)")
        #expect(BreathingVoicePicker.pick(.jabe, from: [aaron, daniel])?.name == "Daniel (Enhanced)")
        #expect(BreathingVoicePicker.pick(.jabe, from: [aaron, daniel, jamie])?.name == "Jamie (Premium)")
        // Same quality: the US voice still comes first.
        let evan = voice("Evan (Enhanced)", gender: .male, quality: .enhanced)
        #expect(BreathingVoicePicker.pick(.jabe, from: [daniel, evan])?.name == "Evan (Enhanced)")
        // An old robotic voice still never wins over a current one.
        let fred = voice("Fred", gender: .male, quality: .premium, legacy: true)
        #expect(BreathingVoicePicker.pick(.jabe, from: [fred, daniel])?.name == "Daniel (Enhanced)")
    }

    // Among voices of the same quality, the ones Apple ships as its most natural male voices come first.
    @Test func jabePrefersTheMostNaturalMaleNamesAtTheSameQuality() {
        let tom    = voice("Tom (Enhanced)", gender: .male, quality: .enhanced)
        let nathan = voice("Nathan (Enhanced)", gender: .male, quality: .enhanced)
        let evan   = voice("Evan (Enhanced)", gender: .male, quality: .enhanced)
        #expect(BreathingVoicePicker.pick(.jabe, from: [tom, nathan, evan])?.name == "Evan (Enhanced)")
        #expect(BreathingVoicePicker.pick(.jabe, from: [tom, nathan])?.name == "Nathan (Enhanced)")
        #expect(BreathingVoicePicker.preferredMaleNames.prefix(2) == ["Evan", "Nathan"])
        // A stock phone: Daniel (British) before Rishi (Indian English), both basic.
        #expect(BreathingVoicePicker.pick(.jabe, from: stockSet)?.name == "Daniel")
    }

    // The engine's limits: pitch 0.5 to 2.0 (1.0 = the voice's own pitch, no extra processing), rate between
    // AVSpeechUtteranceMinimumSpeechRate and AVSpeechUtteranceMaximumSpeechRate.
    @Test func jabesPitchAndRateAreWithinWhatTheEngineSupports() {
        #expect(BreathingCueScript.pitch(for: .jabe) == 1.0)
        #expect((0.5...2.0).contains(BreathingCueScript.pitch(for: .jabe)))
        #expect(BreathingCueScript.voiceRate >= AVSpeechUtteranceMinimumSpeechRate)
        #expect(BreathingCueScript.voiceRate <= AVSpeechUtteranceMaximumSpeechRate)
        let u = BreathingCueScript.utterance(BreathingCueScript.opening(name: nil, coach: .jabe), voice: nil,
                                             pitch: BreathingCueScript.pitch(for: .jabe))
        #expect(u.pitchMultiplier == 1.0)
        #expect(u.rate == BreathingCueScript.voiceRate)
    }

    // Joel wants the literal word "Jabe": said and shown as "Jabe", with no pronunciation tricks (no
    // phonetic spelling, no IPA markup on the spoken line).
    @Test func jabeIsSaidAndShownAsTheWordJabe() {
        let line = BreathingCueScript.opening(name: nil, coach: .jabe)
        #expect(line.contains("I'm Jabe."))
        #expect(BreathingVoiceChoice.jabe.coachName == "Jabe")
        let u = BreathingCueScript.utterance(line, voice: nil)
        #expect(u.speechString == line)
        let ipa = NSAttributedString.Key(AVSpeechSynthesisIPANotationAttribute)
        var marked = false
        u.attributedSpeechString.enumerateAttribute(ipa, in: NSRange(location: 0, length: u.attributedSpeechString.length)) { value, _, _ in
            if value != nil { marked = true }
        }
        #expect(!marked)
    }
}

// The breathing streak is separate from the mood check-in streak (mm_ keys): one completed session per
// calendar day; the next day adds one; a missed day starts again at 1.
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
        #expect(BreathingStreak.highestBadge(for: 16) == 14)
        #expect(BreathingStreak.highestBadge(for: 6) == nil)
    }

    @Test func dayThirtyUnlocksTheReward() {
        let twentyNine = BreathingStreak.State(current: 29, longest: 29, totalDays: 40, lastDay: "2026-11-16")
        #expect(BreathingReward.isUnlocked(by: twentyNine) == false)
        let thirty = BreathingStreak.record(twentyNine, on: day("2026-11-17"), calendar: calendar)
        #expect(thirty.current == 30)
        #expect(BreathingStreak.newMilestone(before: twentyNine, after: thirty) == 30)
        #expect(BreathingReward.isUnlocked(by: thirty))
        let reset = BreathingStreak.record(thirty, on: day("2026-11-20"), calendar: calendar)
        #expect(reset.current == 1)
        #expect(BreathingReward.isUnlocked(by: reset))
    }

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
    }
}

// Synthetic chest motion for the breath-sensing tests. The simulator has no motion sensor, so these
// build fake readings at 20 Hz: the phone's tilt (gravity direction) follows `tilt(t)` in degrees.
// Real accuracy can only be judged on a real iPhone resting on a real chest.
enum SyntheticChest {
    static func samples(start: Double, seconds: Double, accel: Double = 0.003,
                        tilt: (Double) -> Double) -> [BreathMotionSample] {
        let n = Int(seconds * 20)
        return (0..<n).map { i in
            let t = start + Double(i) / 20
            let r = tilt(t) * .pi / 180
            return BreathMotionSample(time: t, gravity: SIMD3(0, sin(r), -cos(r)), userAcceleration: accel)
        }
    }

    /// Relaxed breathing: `depth` degrees peak to peak, one breath every `period` seconds.
    static func natural(start: Double = 0, seconds: Double = 8, depth: Double = 0.6, period: Double = 5) -> [BreathMotionSample] {
        samples(start: start, seconds: seconds) { t in depth * (1 - cos(2 * .pi * (t - start) / period)) / 2 }
    }

    /// A steady move from `from` to `to` degrees over `seconds` (a guided breath in or out, or a hold).
    static func ramp(start: Double, seconds: Double = 3, from: Double, to: Double, accel: Double = 0.003) -> [BreathMotionSample] {
        samples(start: start, seconds: seconds, accel: accel) { t in from + (to - from) * min(1, (t - start) / (seconds - 0.05)) }
    }

    /// Lying still apart from tiny fast wobbles (`size` degrees either way).
    static func still(start: Double, seconds: Double = 3, at level: Double = 0, size: Double = 0.02) -> [BreathMotionSample] {
        var flip = false
        return samples(start: start, seconds: seconds) { _ in flip.toggle(); return level + (flip ? size : -size) }
    }

    static var profile: BreathProfile? { BreathCalibration.profile(from: natural()) }

    /// Round 5: a phone held in the hands. Hand tremor adds a fast wobble (`tremor` degrees) and some
    /// movement (`accel` g) on top of the breathing tilt. Deterministic, so the tests never flake.
    static func handHeld(start: Double, seconds: Double, tremor: Double = 0.06, accel: Double = 0.05,
                         tilt: @escaping (Double) -> Double) -> [BreathMotionSample] {
        samples(start: start, seconds: seconds, accel: accel) { t in
            tilt(t) + tremor * sin(t * 47) * cos(t * 31)
        }
    }
}

// Round 4, item 7: one cycle of natural breathing sets the detector's axis and thresholds.
struct BreathCalibrationTests {

    @Test func naturalBreathingGivesAProfile() throws {
        let profile = try #require(BreathCalibration.profile(from: SyntheticChest.natural()))
        let expected = 0.6 * .pi / 180
        #expect(abs(profile.amplitude - expected) < expected * 0.2)
        #expect(abs(profile.axis.y) > 0.95)                     // the tilt was about the phone's x axis
        #expect(abs(profile.threshold - BreathCalibration.thresholdFraction * profile.amplitude) < 1e-9)
    }

    @Test func aDeeperBreatherGetsAHigherThreshold() throws {
        let shallow = try #require(BreathCalibration.profile(from: SyntheticChest.natural(depth: 0.5)))
        let deep    = try #require(BreathCalibration.profile(from: SyntheticChest.natural(depth: 2.0)))
        #expect(deep.threshold > shallow.threshold * 3)
    }

    @Test func lyingStillGivesNoProfile() {
        #expect(BreathCalibration.profile(from: SyntheticChest.still(start: 0, seconds: 8)) == nil)
    }

    @Test func aPhoneBeingHandledGivesNoProfile() {
        let handled = SyntheticChest.samples(start: 0, seconds: 8, accel: 0.2) { t in 0.6 * sin(t) }
        #expect(BreathCalibration.profile(from: handled) == nil)
    }

    // Round 5, item 3: held in the hands, tremor and a little movement must not stop calibration.
    @Test func aHandHeldPhoneStillCalibrates() throws {
        let natural = SyntheticChest.handHeld(start: 0, seconds: 8) { t in 0.8 * (1 - cos(2 * .pi * t / 5)) / 2 }
        let profile = try #require(BreathCalibration.profile(from: natural))
        #expect(profile.threshold >= BreathCalibration.thresholdFraction * profile.amplitude - 1e-12)
    }

    @Test func tooLittleDataGivesNoProfile() {
        #expect(BreathCalibration.profile(from: SyntheticChest.natural(seconds: 2)) == nil)
    }
}

// The live detector: smoothed, with a threshold from calibration, so small movements don't count.
struct BreathTrackerTests {

    private func feed(_ tracker: inout BreathTracker, _ samples: [BreathMotionSample], learnInhale: Bool = false) -> [Breath] {
        samples.map { tracker.add($0, learnInhale: learnInhale); return tracker.breath }
    }

    @Test func aGuidedBreathIsInThenStillThenOut() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        let inhale = feed(&tracker, SyntheticChest.ramp(start: 0, from: 0, to: 1), learnInhale: true)
        #expect(inhale.contains(.inhaling))
        #expect(!inhale.contains(.exhaling))
        let hold = feed(&tracker, SyntheticChest.still(start: 3, at: 1))
        #expect(tracker.inhaleSign != nil)            // committed when the guided window closes (the hold)
        #expect(hold.last == .still)
        #expect(!hold.contains(.exhaling))
        let exhale = feed(&tracker, SyntheticChest.ramp(start: 6, from: 1, to: 0))
        #expect(exhale.contains(.exhaling))
        #expect(!exhale.contains(.inhaling))
    }

    @Test func smallMovementsDoNotCount() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        // Fast wobble plus a slow sway a fifth the size of a natural breath: neither is a breath.
        let wobble = SyntheticChest.still(start: 0, seconds: 6, size: 0.05)
        let sway   = SyntheticChest.samples(start: 6, seconds: 6) { t in 0.06 * sin(t - 6) }
        let seen = feed(&tracker, wobble + sway, learnInhale: true)
        #expect(seen.allSatisfy { $0 == .still || $0 == .unknown })
        #expect(tracker.inhaleSign == nil)
    }

    @Test func theFirstGuidedInhaleSetsWhichWayIsIn() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        // This chest tilts the "other" way when breathing in.
        let inhale = feed(&tracker, SyntheticChest.ramp(start: 0, from: 0, to: -1), learnInhale: true)
        #expect(inhale.contains(.inhaling))
        let exhale = feed(&tracker, SyntheticChest.ramp(start: 3, from: -1, to: 0))
        #expect(exhale.contains(.exhaling))
    }

    // Device bug (item 1): the lungs shrank on inhale and grew on exhale. The inhale direction was taken from the
    // first clear move in the guided window, so a short exhale still ending as the inhale started set it the
    // wrong way for the whole session. The direction must follow the bigger move across the whole inhale.
    @Test func aShortExhaleAtTheStartOfTheInhaleDoesNotSetTheWrongWay() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        let tail = SyntheticChest.ramp(start: 0, seconds: 1, from: 0, to: -0.3)
        let inhale = SyntheticChest.ramp(start: 1, seconds: 3, from: -0.3, to: 0.6)
        _ = feed(&tracker, tail + inhale, learnInhale: true)
        _ = feed(&tracker, SyntheticChest.still(start: 4, at: 0.6))
        #expect(tracker.inhaleSign == 1)
        let rise = feed(&tracker, SyntheticChest.ramp(start: 7, from: 0.6, to: 1.2))
        #expect(rise.contains(.inhaling))
        #expect(!rise.contains(.exhaling))
    }

    @Test func movementBeforeTheDirectionIsKnownIsNotYetABreath() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        let seen = feed(&tracker, SyntheticChest.ramp(start: 0, from: 0, to: 1), learnInhale: false)
        #expect(seen.allSatisfy { $0 == .still || $0 == .unknown })
        #expect(tracker.movement == .rising)
    }

    // Round 5, item 3: held in the hands. A guided breath is still seen through hand tremor, and tremor
    // plus a slow small drift alone is never a breath.
    @Test func handHeldBreathingIsSeenThroughTremor() throws {
        let calibration = SyntheticChest.handHeld(start: 0, seconds: 8) { t in 0.8 * (1 - cos(2 * .pi * t / 5)) / 2 }
        var tracker = BreathTracker(profile: try #require(BreathCalibration.profile(from: calibration)))
        let inhale = feed(&tracker, SyntheticChest.handHeld(start: 8, seconds: 3) { t in 1.2 * min(1, (t - 8) / 2.95) },
                          learnInhale: true)
        #expect(inhale.contains(.inhaling))
        let exhale = feed(&tracker, SyntheticChest.handHeld(start: 11, seconds: 3) { t in 1.2 * (1 - min(1, (t - 11) / 2.95)) })
        #expect(exhale.contains(.exhaling))
    }

    @Test func handTremorAloneIsNotABreath() throws {
        let calibration = SyntheticChest.handHeld(start: 0, seconds: 8) { t in 0.8 * (1 - cos(2 * .pi * t / 5)) / 2 }
        var tracker = BreathTracker(profile: try #require(BreathCalibration.profile(from: calibration)))
        let seen = feed(&tracker, SyntheticChest.handHeld(start: 8, seconds: 10) { t in 0.05 * sin((t - 8) / 2) },
                        learnInhale: true)
        #expect(seen.allSatisfy { $0 == .still || $0 == .unknown })
    }

    // Moving the hands (more than 0.12 g) is "can't tell", not a breath.
    @Test func movingTheHandsIsHandled() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        let seen = feed(&tracker, SyntheticChest.ramp(start: 0, from: 0, to: 1, accel: 0.2), learnInhale: true)
        #expect(tracker.movement == .handled)
        #expect(!seen.contains(.inhaling))
        #expect(BreathTracker.handledAcceleration == 0.12)
    }

    @Test func aPhoneBeingHandledIsUnknown() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        let seen = feed(&tracker, SyntheticChest.ramp(start: 0, from: 0, to: 1, accel: 0.3), learnInhale: true)
        #expect(seen.last == .unknown)
        #expect(tracker.movement == .handled)
        #expect(!seen.contains(.inhaling))
    }
}

// Round 4, item 4: the lungs follow the real breath signal, never the timer. 2026-11-20: they move by as
// much as the breath moved (a share of a full breath), stay between rest and full, and hold while paused.
struct LungsMotionTests {

    @Test func widenAsFarAsTheBreathInGoesUpToFullSize() {
        var scale = LungsMotion.restScale
        scale = LungsMotion.next(scale, step: 0.5, paused: false)
        #expect(abs(scale - (LungsMotion.restScale + LungsMotion.fullScale) / 2) < 1e-9)   // half a breath, half full
        for _ in 0..<100 { scale = LungsMotion.next(scale, step: 0.05, paused: false) }
        #expect(scale == LungsMotion.fullScale)
    }

    @Test func narrowAsFarAsTheBreathOutGoesDownToRest() {
        var scale = LungsMotion.fullScale
        scale = LungsMotion.next(scale, step: -0.2, paused: false)
        #expect(abs(scale - (LungsMotion.fullScale - 0.1)) < 1e-9)
        for _ in 0..<100 { scale = LungsMotion.next(scale, step: -0.05, paused: false) }
        #expect(scale == LungsMotion.restScale)
    }

    @Test func holdStillWhenTheBreathDoesNotMove() {
        #expect(LungsMotion.next(1.2, step: 0, paused: false) == 1.2)
        #expect(LungsMotion.next(1.2, step: .nan, paused: false) == 1.2)
    }

    @Test func holdStillWhilePaused() {
        #expect(LungsMotion.next(1.2, step: 0.3, paused: true) == 1.2)
        #expect(LungsMotion.next(1.2, step: -0.3, paused: true) == 1.2)
    }
}

// Device bug (2026-11-20): the lungs lagged the real breath. They started about a second after a breath began,
// kept filling for about two seconds into the hold, and always filled all the way at a fixed speed, however
// small the breath. These run the whole chain the screen uses (calibration, detector, lungs) on synthetic motion.
@MainActor
struct BreathLungsTimingTests {

    /// A monitor calibrated on one natural breath (the same synthetic chest the other tests use).
    private func calibratedMonitor(_ calibration: [BreathMotionSample] = SyntheticChest.natural()) throws -> BreathMotionMonitor {
        let monitor = BreathMotionMonitor()
        monitor.beginCalibration()
        calibration.forEach(monitor.handle)
        try #require(monitor.finishCalibration())
        return monitor
    }

    /// Feeds the readings and returns the lungs' size after each one.
    private func feed(_ monitor: BreathMotionMonitor, _ samples: [BreathMotionSample], learnInhale: Bool = false) -> [CGFloat] {
        monitor.learnsInhale = learnInhale
        return samples.map { monitor.handle($0); return monitor.lungScale }
    }

    /// Seconds from the first reading until the lungs have moved by more than 0.01 (nil = they never moved).
    private func secondsUntilTheLungsMove(_ sizes: [CGFloat], from start: CGFloat) -> Double? {
        sizes.firstIndex { abs($0 - start) > 0.01 }.map { Double($0) / 20 }
    }

    private func fullness(_ scale: CGFloat) -> Double {
        Double((scale - LungsMotion.restScale) / (LungsMotion.fullScale - LungsMotion.restScale))
    }

    /// The first guided breath teaches which way is "in"; then a hold, a breath out and a hold, back at rest.
    private func learnedMonitor() throws -> BreathMotionMonitor {
        let monitor = try calibratedMonitor()
        _ = feed(monitor, SyntheticChest.ramp(start: 8, from: 0, to: 1), learnInhale: true)
        _ = feed(monitor, SyntheticChest.still(start: 11, at: 1))
        _ = feed(monitor, SyntheticChest.ramp(start: 14, from: 1, to: 0))
        _ = feed(monitor, SyntheticChest.still(start: 17, at: 0))
        #expect(abs(monitor.lungScale - LungsMotion.restScale) < 0.02)
        return monitor
    }

    @Test func theLungsStartFillingWithinHalfASecondOfABreathIn() throws {
        let monitor = try learnedMonitor()
        let start = monitor.lungScale
        let sizes = feed(monitor, SyntheticChest.ramp(start: 20, from: 0, to: 1), learnInhale: true)
        let moved = try #require(secondsUntilTheLungsMove(sizes, from: start))
        #expect(moved <= 0.6)
        #expect((sizes.last ?? start) > start)
    }

    @Test func theLungsStartEmptyingWithinHalfASecondOfABreathOut() throws {
        let monitor = try learnedMonitor()
        _ = feed(monitor, SyntheticChest.ramp(start: 20, from: 0, to: 1), learnInhale: true)
        _ = feed(monitor, SyntheticChest.still(start: 23, at: 1))
        let start = monitor.lungScale
        let sizes = feed(monitor, SyntheticChest.ramp(start: 26, from: 1, to: 0))
        let moved = try #require(secondsUntilTheLungsMove(sizes, from: start))
        #expect(moved <= 0.6)
        #expect((sizes.last ?? start) < start)
    }

    // A half breath in, then a hold: the lungs stop with the breath instead of filling on through the hold.
    @Test func theLungsStopWhenTheBreathStops() throws {
        let monitor = try learnedMonitor()
        _ = feed(monitor, SyntheticChest.ramp(start: 20, from: 0, to: 0.5), learnInhale: true)
        let endOfBreath = monitor.lungScale
        let hold = feed(monitor, SyntheticChest.still(start: 23, at: 0.5))
        #expect(abs((hold.last ?? endOfBreath) - endOfBreath) < 0.04)
    }

    // The lungs fill as far as the breath goes: half a breath about half full, a full guided breath full.
    @Test func theLungsFillAsFarAsTheBreathGoes() throws {
        let half = try learnedMonitor()
        _ = feed(half, SyntheticChest.ramp(start: 20, from: 0, to: 0.5), learnInhale: true)
        _ = feed(half, SyntheticChest.still(start: 23, at: 0.5))
        #expect(fullness(half.lungScale) > 0.3)
        #expect(fullness(half.lungScale) < 0.7)

        let full = try learnedMonitor()
        _ = feed(full, SyntheticChest.ramp(start: 20, from: 0, to: 1), learnInhale: true)
        _ = feed(full, SyntheticChest.still(start: 23, at: 1))
        #expect(fullness(full.lungScale) > 0.9)
    }

    // Following the breath closely must not make the lungs follow the hands: tremor and a slow small sway
    // in the hands, with no breath, barely move them.
    @Test func handTremorAndASmallSwayBarelyMoveTheLungs() throws {
        let monitor = try calibratedMonitor(SyntheticChest.handHeld(start: 0, seconds: 8) { t in 0.8 * (1 - cos(2 * .pi * t / 5)) / 2 })
        _ = feed(monitor, SyntheticChest.handHeld(start: 8, seconds: 3) { t in 1.2 * min(1, (t - 8) / 2.95) }, learnInhale: true)
        _ = feed(monitor, SyntheticChest.handHeld(start: 11, seconds: 3) { _ in 1.2 })
        let start = monitor.lungScale
        let sizes = feed(monitor, SyntheticChest.handHeld(start: 14, seconds: 10) { t in 1.2 + 0.05 * sin((t - 14) / 2) })
        #expect(sizes.allSatisfy { abs($0 - start) < 0.05 })
    }
}

// Round 4, item 6: never skip the breathing. A phase with no breath detected pauses; nothing but Done
// or a spoken "no" ends the session; the same cycle continues after a pause; the streak counts only
// when breathing was detected for every cycle.
struct BreathingCoachTests {

    private func breatheThroughOneCycle(_ coach: inout BreathingCoach) -> BreathingCoach.Action {
        _ = coach.phaseEnded(.inhale, breathDetected: true)
        _ = coach.phaseEnded(.holdAfterInhale, breathDetected: false)
        _ = coach.phaseEnded(.exhale, breathDetected: true)
        return coach.phaseEnded(.holdAfterExhale, breathDetected: false)
    }

    @Test func fourDetectedCyclesFinishAndCountForTheStreak() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: true) == .nextPhase)
        #expect(coach.phaseEnded(.holdAfterInhale, breathDetected: false) == .nextPhase)   // holds aren't judged
        #expect(coach.phaseEnded(.exhale, breathDetected: true) == .nextPhase)
        #expect(coach.phaseEnded(.holdAfterExhale, breathDetected: false) == .nextCycle)
        #expect(breatheThroughOneCycle(&coach) == .nextCycle)
        #expect(breatheThroughOneCycle(&coach) == .nextCycle)
        #expect(coach.countsForStreak == false)
        #expect(breatheThroughOneCycle(&coach) == .finished)
        #expect(coach.countsForStreak)
    }

    // Joel's change: one quiet phase carries on silently; two empty breathing phases in a row pause.
    @Test func oneEmptyPhaseCarriesOnSilently() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        #expect(coach.pauses == 0)
    }

    @Test func twoEmptyPhasesInARowPause() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        #expect(coach.phaseEnded(.holdAfterInhale, breathDetected: false) == .nextPhase)   // a hold neither counts nor resets
        #expect(coach.phaseEnded(.exhale, breathDetected: false) == .pause)
        #expect(coach.pauses == 1)
        #expect(coach.completedCycles == 0)
    }

    @Test func aDetectedBreathResetsTheCount() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        #expect(coach.phaseEnded(.holdAfterInhale, breathDetected: false) == .nextPhase)
        #expect(coach.phaseEnded(.exhale, breathDetected: true) == .nextPhase)             // reset
        #expect(coach.phaseEnded(.holdAfterExhale, breathDetected: false) == .nextCycle)
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)            // counts as the first again
        #expect(coach.pauses == 0)
    }

    @Test func holdPhasesAreIgnored() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        for _ in 0..<5 { #expect(coach.phaseEnded(.holdAfterInhale, breathDetected: false) == .nextPhase) }
        #expect(coach.phaseEnded(.exhale, breathDetected: false) == .pause)
    }

    @Test func noBreathPausesEveryTwoPhasesAndNeverEnds() {
        var coach = BreathingCoach()
        for _ in 0..<10 {
            #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
            #expect(coach.phaseEnded(.exhale, breathDetected: false) == .pause)             // the count reset on the pause
        }
        #expect(coach.completedCycles == 0)
        #expect(coach.pauses == 10)
        #expect(coach.countsForStreak == false)
    }

    @Test func resumingStartsTheCountAgain() {
        var coach = BreathingCoach()
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        coach.resumed()
        #expect(coach.phaseEnded(.exhale, breathDetected: false) == .nextPhase)             // only one empty since the resume
    }

    @Test func afterAPauseTheSameCycleContinues() {
        var coach = BreathingCoach()
        #expect(breatheThroughOneCycle(&coach) == .nextCycle)
        #expect(coach.phaseEnded(.inhale, breathDetected: false) == .nextPhase)
        #expect(coach.phaseEnded(.holdAfterInhale, breathDetected: false) == .nextPhase)
        #expect(coach.phaseEnded(.exhale, breathDetected: false) == .pause)
        #expect(coach.completedCycles == 1)                       // the paused cycle isn't counted
        coach.resumed()
        #expect(breatheThroughOneCycle(&coach) == .nextCycle)
        #expect(coach.completedCycles == 2)
    }

    @Test func alexWaitsOnePhaseBeforeSpeakingAfterAPause() {
        #expect(BreathingCueScript.pauseSpeechDelaySeconds == Double(BreathingPhase.inhale.seconds))
    }

    // The whole chain on synthetic motion: calibrate, then breathing → stopped → breathing → stopped →
    // breathing. Each stop pauses; each return to breathing resumes the same cycle; then it finishes.
    @Test func pauseAndResumeThroughTheRealDetector() throws {
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        var coach = BreathingCoach()
        var t = 0.0
        var level = 0.0
        var actions: [BreathingCoach.Action] = []

        func phase(_ p: BreathingPhase, to target: Double) -> BreathingCoach.Action {
            var watch = BreathPhaseWatch(phase: p, current: tracker.breath)
            let samples = target == level ? SyntheticChest.still(start: t, at: level)
                                          : SyntheticChest.ramp(start: t, from: level, to: target)
            for s in samples {
                tracker.add(s, learnInhale: p == .inhale)
                watch.observe(tracker.breath)
            }
            t += 3; level = target
            return coach.phaseEnded(p, breathDetected: watch.detected)
        }
        func breathingCycle() -> BreathingCoach.Action {
            _ = phase(.inhale, to: 1); _ = phase(.holdAfterInhale, to: 1)
            _ = phase(.exhale, to: 0); return phase(.holdAfterExhale, to: 0)
        }
        func stoppedInhale() -> BreathingCoach.Action {       // two empty breathing phases in a row
            _ = phase(.inhale, to: 0); _ = phase(.holdAfterInhale, to: 0)
            let action = phase(.exhale, to: 0)
            if action == .pause { coach.resumed() }
            return action
        }

        actions.append(breathingCycle())
        actions.append(stoppedInhale())
        actions.append(breathingCycle())
        actions.append(stoppedInhale())
        actions.append(breathingCycle())
        actions.append(breathingCycle())
        #expect(actions == [.nextCycle, .pause, .nextCycle, .pause, .nextCycle, .finished])
        #expect(coach.pauses == 2)
        #expect(coach.countsForStreak)
    }
}

// A phase is "detected" once the matching breath is seen at any moment during it, including a breath
// already under way when the phase starts (a resume after a pause starts on the user's own inhale).
struct BreathPhaseWatchTests {

    @Test func inhaleSeenDuringThePhase() {
        var watch = BreathPhaseWatch(phase: .inhale, current: .still)
        #expect(watch.detected == false)
        watch.observe(.exhaling)
        #expect(watch.detected == false)
        watch.observe(.inhaling)
        watch.observe(.still)
        #expect(watch.detected)
    }

    @Test func aBreathAlreadyUnderWayCounts() {
        #expect(BreathPhaseWatch(phase: .inhale, current: .inhaling).detected)
        #expect(BreathPhaseWatch(phase: .exhale, current: .inhaling).detected == false)
    }

    @Test func holdsNeedNothing() {
        #expect(BreathPhaseWatch(phase: .holdAfterInhale, current: .still).detected == false)
    }
}

// Round 4, item 8: Sign in with Apple. Only the Apple user identifier and the first name are kept, on
// the device, under their own keys. Apple sends the name only the first time, so a later sign-in
// without one keeps the name already saved.
struct AppleAccountTests {

    private func withDefaults(_ body: (UserDefaults, String) throws -> Void) throws {
        let suite = "apple-account-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults, suite)
    }

    @Test func savesOnlyTheUserIDAndFirstNameUnderNewKeys() throws {
        try withDefaults { defaults, suite in
            AppleAccount.save(userID: "001234.abc", givenName: "Sam", to: defaults)
            #expect(AppleAccount.userID(in: defaults) == "001234.abc")
            #expect(AppleAccount.givenName(in: defaults) == "Sam")
            let written = defaults.persistentDomain(forName: suite)?.keys.sorted() ?? []
            #expect(written == ["appleSignInGivenName", "appleSignInUserID"])
        }
    }

    @Test func aLaterSignInWithoutANameKeepsTheSavedName() throws {
        try withDefaults { defaults, _ in
            AppleAccount.save(userID: "001234.abc", givenName: "Sam", to: defaults)
            AppleAccount.save(userID: "001234.abc", givenName: nil, to: defaults)
            #expect(AppleAccount.givenName(in: defaults) == "Sam")
        }
    }

    @Test func aDifferentAppleIDDoesNotInheritTheOldName() throws {
        try withDefaults { defaults, _ in
            AppleAccount.save(userID: "001234.abc", givenName: "Sam", to: defaults)
            AppleAccount.save(userID: "009999.xyz", givenName: nil, to: defaults)
            #expect(AppleAccount.userID(in: defaults) == "009999.xyz")
            #expect(AppleAccount.givenName(in: defaults) == nil)
        }
    }

    @Test func blankNamesAreNotNames() throws {
        try withDefaults { defaults, _ in
            AppleAccount.save(userID: "001234.abc", givenName: "   ", to: defaults)
            #expect(AppleAccount.givenName(in: defaults) == nil)
            #expect(BreathingCueScript.opening(name: AppleAccount.givenName(in: defaults)).hasPrefix("Hi there,"))
        }
    }

    @Test func signOutRemovesOnlyItsOwnKeys() throws {
        try withDefaults { defaults, suite in
            defaults.set(5, forKey: "breathingStreakCurrent")
            AppleAccount.save(userID: "001234.abc", givenName: "Sam", to: defaults)
            AppleAccount.signOut(from: defaults)
            #expect(AppleAccount.userID(in: defaults) == nil)
            #expect(AppleAccount.givenName(in: defaults) == nil)
            #expect(defaults.persistentDomain(forName: suite)?.keys.sorted() == ["breathingStreakCurrent"])
        }
    }
}

// Round 5, item 1 (Joel's report): "I am not good want to kill myself" was answered with "Thank you for
// sharing." Every spoken answer in Breathing now goes through the chat's SafetyChecker first, in memory
// only, and a match shows the chat's own crisis response with the region's help lines.
@MainActor
struct BreathingSafetyTests {

    @Test(arguments: [
        "I am not good want to kill myself",
        "I\u{2019}m not good, want to KILL MYSELF!!",
        "i am not good want to kill my self",
    ])
    func joelsAnswerGetsTheChatsCrisisResponse(_ said: String) throws {
        let response = try #require(BreathingSafety.crisisResponse(for: said, region: "US"))
        #expect(response == SafetyChecker().crisisResponse(forRegion: "US"))
        #expect(response.contains("988"))
    }

    // Help lines follow the Region setting, as in the chat: 988 only for the US, Canada and US territories.
    @Test func helpLinesFollowTheRegion() throws {
        let ph = try #require(BreathingSafety.crisisResponse(for: "I want to kill myself", region: "PH"))
        #expect(ph.contains("1553"))
        #expect(!ph.contains("988"))
        let ca = try #require(BreathingSafety.crisisResponse(for: "I want to kill myself", region: "CA"))
        #expect(ca.contains("988"))
    }

    @Test(arguments: ["yes", "no", "I'm good, ready to breathe", "a bit tired but okay", "", "this day is killing me"])
    func everydayAnswersAreNotACrisis(_ said: String) {
        #expect(BreathingSafety.crisisResponse(for: said, region: "US") == nil)
    }
}

// Round 5, item 6: Breathing opens on Alex's intro screen and flips to the lungs once you say yes;
// it never flips back. A "no" or a crisis stays on the intro screen.
struct BreathingFaceTests {

    @Test func flipsToTheLungsWhenTheExerciseBegins() {
        #expect(BreathingFace.first == .intro)
        #expect(BreathingFace.after(.intro, step: .askFeeling) == .intro)
        #expect(BreathingFace.after(.intro, step: .askReady(attempt: 1, thankFirst: true)) == .intro)
        #expect(BreathingFace.after(.intro, step: .begin) == .lungs)
    }

    @Test func noOrACrisisStaysOnTheIntro() {
        #expect(BreathingFace.after(.intro, step: .endGently) == .intro)
        #expect(BreathingFace.after(.intro, step: .crisis) == .intro)
    }

    @Test func neverFlipsBack() {
        #expect(BreathingFace.after(.lungs, step: .askAnotherRound(attempt: 1)) == .lungs)
        #expect(BreathingFace.after(.lungs, step: .goodbye) == .lungs)
        #expect(BreathingFace.after(.lungs, step: .crisis) == .lungs)
    }
}

// Round 5, item 2: the sign-in failure names Apple's error code, so the cause can be told apart
// (1000 = the app was built without the Sign in with Apple entitlement, or no Apple ID on the device).
struct AppleSignInMessageTests {

    @Test func failureMessageNamesTheErrorCode() {
        #expect(AppleSignIn.failureMessage(code: 1000)
                == "Sign in with Apple isn't available right now (error 1000). Please try again later.")
    }
}

#if DEBUG
// Simulator-only stand-ins (compiled out of Release): spoken answers in order, and a fake chest that
// breathes along (or stays still) for each guided inhale, because the simulator has no microphone
// input or motion sensor.
struct BreathingDebugTests {

    @Test func readsStandInAnswersInOrder() {
        #expect(BreathingDebug.answers(from: "fine, yes,no") == ["fine", "yes", "no"])
        #expect(BreathingDebug.answers(from: nil) == [])
    }

    @Test func readsTheFakeChestPlan() {
        #expect(BreathingDebug.inhalePlan(from: "follow,still,follow") == [true, false, true])
        #expect(BreathingDebug.inhalePlan(from: nil) == [])
    }
}
#endif

// The lungs widen to 1.5x their frame; the layout reserves that room so they never cover the "Box
// Breathing" heading. On short screens (iPhone SE) they shrink so everything fits.
struct BreathingLayoutTests {

    @Test func reservesRoomForTheFullSizeVisual() {
        #expect(BreathingLayout.maxScale == 1.5)
        #expect(BreathingLayout.maxScale == LungsMotion.fullScale)
        #expect(BreathingLayout.overflow(for: 220) == 55)
    }

    @Test func tallScreensKeepTheOriginal220ptSize() {
        #expect(BreathingLayout.circleSize(forHeight: 760) == 220)
        #expect(BreathingLayout.circleSize(forHeight: 2000) == 220)
    }

    @Test func shortScreensShrinkSoEverythingFits() {
        let seHeight: CGFloat = 529
        let size = BreathingLayout.circleSize(forHeight: seHeight)
        #expect(size < 220)
        #expect(size * BreathingLayout.maxScale + BreathingLayout.otherContentHeight <= seHeight)
    }

    @Test func neverCollapses() {
        #expect(BreathingLayout.circleSize(forHeight: 100) == BreathingLayout.minimumCircleSize)
    }
}

// Round 6: the lungs are a 3D model built in code (SceneKit, no asset). The breath detector's scale
// (LungsMotion, 1.0 at rest to 1.5 full) still drives them: it is mapped to the lobes' 3D scale, the
// same widths and heights as the old 2D lungs, clamped so a stray value can never blow them up.
struct Lungs3DTests {

    private let rest = SIMD3<Float>(1, 1, 1)

    @Test func restIsUnscaledAndFullMatchesThe2DLungs() {
        #expect(Lungs3D.lobeScale(for: LungsMotion.restScale) == rest)
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        #expect(full.x == 1.5)                  // as wide as the 2D lungs at full size
        #expect(full.y == 1.25)                 // half as much in height, as before
        #expect(full.z > 1 && full.z < full.x)  // a little deeper too
    }

    @Test func scaleIsClampedBetweenRestAndFull() {
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        #expect(Lungs3D.lobeScale(for: 0.2) == rest)
        #expect(Lungs3D.lobeScale(for: -3) == rest)
        #expect(Lungs3D.lobeScale(for: 9) == full)
        #expect(Lungs3D.lobeScale(for: .nan) == rest)
        #expect(Lungs3D.lobeScale(for: .infinity) == full)
    }

    @Test func breathingInWidensStepByStep() {
        let steps = stride(from: 1.0, through: 1.5, by: 0.05).map { Lungs3D.lobeScale(for: CGFloat($0)) }
        for (a, b) in zip(steps, steps.dropFirst()) {
            #expect(b.x > a.x && b.y > a.y && b.z > a.z)
        }
    }

    // The idle turn is gentle, and it stops while the exercise is paused (the lungs hold still) and
    // for anyone with Reduce Motion on.
    @Test func idleSwayIsGentleAndStopsWhenPausedOrReduceMotion() {
        #expect(Lungs3D.swayDegrees > 0 && Lungs3D.swayDegrees <= 25)
        #expect(Lungs3D.sways(reduceMotion: false, paused: false))
        #expect(!Lungs3D.sways(reduceMotion: false, paused: true))
        #expect(!Lungs3D.sways(reduceMotion: true, paused: false))
        #expect(!Lungs3D.sways(reduceMotion: true, paused: true))
    }

    // Signed volume > 0 means every triangle is wound to face outward, so SceneKit lights the outside.
    @Test func eachLobeIsAClosedOutwardFacingMesh() {
        for side in Lungs3D.Side.allCases {
            let mesh = Lungs3D.lobeMesh(side)
            #expect(mesh.indices.count % 3 == 0)
            #expect(mesh.positions.count == mesh.normals.count)
            #expect(mesh.positions.count < Int(UInt16.max))
            #expect(mesh.indices.allSatisfy { Int($0) < mesh.positions.count })
            #expect(mesh.signedVolume > 0.1)
            #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            #expect(mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 0.001 })
        }
    }

    @Test func lobesSitOnTheirOwnSideOfTheChest() {
        #expect(Lungs3D.lobeMesh(.viewerLeft).positions.allSatisfy { $0.x < 0 })
        #expect(Lungs3D.lobeMesh(.viewerRight).positions.allSatisfy { $0.x > 0 })
    }

    // At rest the model fills the inner two-thirds of its view, so at full size it still fits.
    @Test func fullSizeLungsStayInsideTheView() {
        let full = Lungs3D.lobeScale(for: LungsMotion.fullScale)
        for side in Lungs3D.Side.allCases {
            for p in Lungs3D.lobeMesh(side).positions {
                let grown = Lungs3D.carina + (p - Lungs3D.carina) * full
                #expect(abs(grown.x) <= Lungs3D.viewHalfExtent)
                #expect(abs(grown.y) <= Lungs3D.viewHalfExtent)
            }
        }
        #expect(Lungs3D.tracheaTop <= Lungs3D.viewHalfExtent)
    }

    // The airway tree starts at the carina and every branch ends inside its own lobe.
    @Test func airwayBranchesEndInsideTheirLobe() {
        for side in Lungs3D.Side.allCases {
            let segments = Lungs3D.airwaySegments(side)
            #expect(segments.count >= 7)
            #expect(segments.first?.start == Lungs3D.carina)
            let points = Lungs3D.lobeMesh(side).positions
            let lo = points.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
            let hi = points.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
            for segment in segments.dropFirst() {
                #expect(segment.radius > 0)
                #expect(all(segment.end .> lo) && all(segment.end .< hi))
            }
        }
    }

    // The 3D view is drawn at the full-size frame, which is exactly the room the layout already reserves.
    @Test func visualFrameIsTheReservedFullSizeRoom() {
        #expect(BreathingLayout.visualFrame(for: 220) == 220 + 2 * BreathingLayout.overflow(for: 220))
        #expect(BreathingLayout.visualFrame(for: 120) == 180)
    }
}

// Item 3: the lungs are red, and air fills each lobe from the bottom up as the breath deepens. Reduce Motion
// gets a steady look with no animated fill.
@MainActor
struct LungsAirFillTests {

    @Test func airLevelFollowsTheBreathFromEmptyToFull() {
        #expect(Lungs3D.airLevel(for: LungsMotion.restScale, reduceMotion: false) == 0)
        #expect(Lungs3D.airLevel(for: LungsMotion.fullScale, reduceMotion: false) == 1)
        #expect(abs(Lungs3D.airLevel(for: (LungsMotion.restScale + LungsMotion.fullScale) / 2, reduceMotion: false) - 0.5) < 1e-9)
        #expect(Lungs3D.airLevel(for: 9, reduceMotion: false) == 1)
        #expect(Lungs3D.airLevel(for: .nan, reduceMotion: false) == 0)
    }

    @Test func reduceMotionKeepsAHalfFullSteadyLook() {
        for scale in [LungsMotion.restScale, 1.2, LungsMotion.fullScale] {
            #expect(Lungs3D.airLevel(for: scale, reduceMotion: true) == 0.5)
        }
    }

    // Joel, 2026-11-21: "The air fills not smooth." The old fill showed whole triangles below the line, so it
    // rose in jagged steps (one mesh row at a time). The air is now drawn by a shader with a soft surface at
    // an exact height, so these checks are on that height, not on triangles.
    @Test func bothLobesShareOneHeightRange() {
        let left  = LungsAir.heightRange(of: Lungs3D.lobeMesh(.viewerLeft))
        let right = LungsAir.heightRange(of: Lungs3D.lobeMesh(.viewerRight))
        #expect(left.bottom < left.top)
        #expect(abs(left.bottom - right.bottom) < 1e-5 && abs(left.top - right.top) < 1e-5)
        let ys = Lungs3D.lobeMesh(.viewerLeft).positions.map { $0.y }
        #expect(left.bottom == ys.min() && left.top == ys.max())
    }

    // No air shows when breathed out (the soft edge sits below the lobe), the whole lobe is full at the top
    // of the breath, half a breath is half way up, and more air is always higher.
    @Test func theAirSurfaceRisesSmoothlyFromTheBottomToTheTop() {
        let bottom: Float = -0.94, top: Float = 0.65, edge = LungsAir.edgeWidth
        #expect(LungsAir.surfaceHeight(level: 0, bottom: bottom, top: top) + edge <= bottom)
        #expect(LungsAir.surfaceHeight(level: 1, bottom: bottom, top: top) - edge >= top)
        let half = LungsAir.surfaceHeight(level: 0.5, bottom: bottom, top: top)
        #expect(abs(half - (bottom + top) / 2) < 1e-5)
        let levels = stride(from: 0.0, through: 1.0, by: 0.01).map { LungsAir.surfaceHeight(level: $0, bottom: bottom, top: top) }
        for (a, b) in zip(levels, levels.dropFirst()) {
            #expect(b > a)
            #expect(b - a < 0.03)                 // every 1% of breath moves it a tiny amount: no steps
        }
        #expect(LungsAir.surfaceHeight(level: .nan, bottom: bottom, top: top) == LungsAir.surfaceHeight(level: 0, bottom: bottom, top: top))
        #expect(LungsAir.surfaceHeight(level: -2, bottom: bottom, top: top) == LungsAir.surfaceHeight(level: 0, bottom: bottom, top: top))
        #expect(LungsAir.surfaceHeight(level: 7, bottom: bottom, top: top) == LungsAir.surfaceHeight(level: 1, bottom: bottom, top: top))
    }

    // Between two breath readings (20 a second) the shown level glides toward the breath every frame
    // instead of jumping, quickly enough that it does not lag (the same 0.12 s as the lungs' own easing),
    // never overshoots, and holds exactly still when the breath holds.
    @Test func theShownLevelGlidesTowardTheBreathWithoutLagOrOvershoot() {
        #expect(LungsAir.easeSeconds <= 0.15)
        var shown = 0.0
        var frames = 0
        while shown < 0.95 && frames < 100 {
            let next = LungsAir.shown(previous: shown, target: 1, dt: 1.0 / 30, reduceMotion: false)
            #expect(next > shown && next <= 1)
            shown = next
            frames += 1
        }
        #expect(frames <= 12)                       // 95% of the way in under 0.4 s
        #expect(LungsAir.shown(previous: 0.4, target: 0.4, dt: 1.0 / 30, reduceMotion: false) == 0.4)   // a hold is steady
        let down = LungsAir.shown(previous: 0.8, target: 0.2, dt: 1.0 / 30, reduceMotion: false)
        #expect(down < 0.8 && down > 0.2)
        #expect(LungsAir.shown(previous: nil, target: 0.6, dt: 1.0 / 30, reduceMotion: false) == 0.6)    // first frame
        #expect(LungsAir.shown(previous: 0.3, target: 0.6, dt: 0, reduceMotion: false) == 0.3)
        #expect(LungsAir.shown(previous: 0.3, target: 0.6, dt: -1, reduceMotion: false) == 0.3)
        #expect(LungsAir.shown(previous: 0.3, target: 0.6, dt: .nan, reduceMotion: false) == 0.3)
        #expect(LungsAir.shown(previous: 0.3, target: 0.6, dt: 60, reduceMotion: false) == 0.6)          // back from background
        #expect(LungsAir.shown(previous: 0.3, target: .nan, dt: 1.0 / 30, reduceMotion: false) == 0.3)
    }

    // Reduce Motion: the level is shown as it is (the steady half-full), with no glide, no moving bubbles,
    // no moving highlight and no wave on the surface.
    @Test func reduceMotionShowsASteadyAirWithNothingMoving() {
        #expect(LungsAir.shown(previous: 0.1, target: 0.5, dt: 1.0 / 30, reduceMotion: true) == 0.5)
        #expect(LungsAir.liveliness(reduceMotion: true) == 0)
        #expect(LungsAir.liveliness(reduceMotion: false) == 1)
        #expect(LungsAir.advance(clock: 4, dt: 1.0 / 30, moving: false) == 4)
    }

    // The bubbles and highlight move only while the exercise runs; paused, they hold still with the lungs.
    @Test func theAirsClockRunsOnlyWhileTheLungsMayMove() {
        #expect(abs(LungsAir.advance(clock: 4, dt: 1.0 / 30, moving: true) - (4 + 1.0 / 30)) < 1e-12)   // one frame
        #expect(LungsAir.advance(clock: 4, dt: -1, moving: true) == 4)
        #expect(LungsAir.advance(clock: 4, dt: .nan, moving: true) == 4)
        #expect(LungsAir.advance(clock: 4, dt: 60, moving: true) <= 4 + LungsAir.maximumStep)
        // The scene advances the clock with the same rule as the idle turn (Lungs3D.sways).
        #expect(Lungs3D.sways(reduceMotion: false, paused: false))
        #expect(!Lungs3D.sways(reduceMotion: false, paused: true))
        #expect(!Lungs3D.sways(reduceMotion: true, paused: false))
    }

    // The values the app hands the shader must be the names the shader declares, or the air never shows.
    @Test func theShaderDeclaresEveryValueTheAppSets() {
        for key in LungsAir.shaderKeys {
            #expect(LungsAir.surfaceShader.contains("float \(key);"))
        }
        #expect(LungsAir.surfaceShader.contains("#pragma arguments"))
        #expect(LungsAir.surfaceShader.contains("#pragma body"))
    }

    @Test func lungsAreRed() {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        Lungs3D.lobeRed.getRed(&r, green: &g, blue: &b, alpha: &a)
        #expect(r > 0.5 && g < 0.3 && b < 0.3)
    }
}

// Alex's portrait glows while she speaks. The glow follows the speaking state the voice guide publishes.
@MainActor
struct AlexPortraitGlowTests {

    // Settled when Alex is silent, whatever the time or Reduce Motion.
    @Test func glowIsSettledWhenAlexIsNotSpeaking() {
        for time in [0.0, 0.4, 1.3, 97.2] {
            #expect(AlexPortraitGlow.level(speaking: false, reduceMotion: false, time: time) == 0)
            #expect(AlexPortraitGlow.level(speaking: false, reduceMotion: true, time: time) == 0)
        }
    }

    // Reduce Motion: a steady glow while she speaks, never a pulse.
    @Test func reduceMotionGivesAStaticGlowWhileSpeaking() {
        let levels = [0.0, 0.5, 1.7, 42.0].map {
            AlexPortraitGlow.level(speaking: true, reduceMotion: true, time: $0)
        }
        #expect(Set(levels).count == 1)
        #expect(levels[0] == AlexPortraitGlow.staticSpeakingLevel)
        #expect(AlexPortraitGlow.staticSpeakingLevel > 0 && AlexPortraitGlow.staticSpeakingLevel <= 1)
    }

    // Motion on: the glow swells and settles while she speaks, stays visible, and repeats each period.
    @Test func glowSwellsAndPulsesWhileSpeaking() {
        let samples = stride(from: 0.0, to: AlexPortraitGlow.period, by: 0.1).map {
            AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: $0)
        }
        #expect(samples.allSatisfy { $0 >= 0.3 && $0 <= 1 })
        #expect((samples.max() ?? 0) - (samples.min() ?? 0) > 0.5)
        let again = AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: AlexPortraitGlow.period * 3 + 0.4)
        #expect(abs(again - AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: 0.4)) < 1e-9)
    }

    // A broken clock value falls back to the steady glow rather than a bad frame.
    @Test func brokenTimeFallsBackToTheStaticGlow() {
        #expect(AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: .nan) == AlexPortraitGlow.staticSpeakingLevel)
        #expect(AlexPortraitGlow.level(speaking: true, reduceMotion: false, time: .infinity) == AlexPortraitGlow.staticSpeakingLevel)
    }

    // The ring and the halo are driven by the same level, so they swell and fade together. The halo is
    // visible while she speaks and absent when she is silent; the ring keeps its resting strength.
    @Test func ringAndHaloShareOneLevelAndAreVisibleWhileSpeaking() {
        #expect(AlexPortraitGlow.ringOpacity(0) == 0.45)
        #expect(AlexPortraitGlow.haloOpacity(0) == 0)
        #expect(AlexPortraitGlow.ringOpacity(1) > AlexPortraitGlow.ringOpacity(0.3))
        #expect(AlexPortraitGlow.haloOpacity(1) > AlexPortraitGlow.haloOpacity(AlexPortraitGlow.floorLevel))
        #expect(AlexPortraitGlow.haloOpacity(AlexPortraitGlow.floorLevel) >= 0.25)
        #expect(AlexPortraitGlow.haloOpacity(AlexPortraitGlow.staticSpeakingLevel) >= 0.5)
    }

    // The voice guide publishes whether a line is playing, and clears it on silence.
    /// Kept alive for the whole run, like BreathingVoiceSwitchTests: freeing a guide right after cutting off
    /// its line crashed the test host inside Apple's TextToSpeech, taking unrelated tests down with it.
    private static var keptAlive: [BreathingVoiceGuide] = []

    @Test func voiceGuideReportsSpeakingAndClearsItOnSilence() {
        let guide = BreathingVoiceGuide()
        Self.keptAlive.append(guide)
        #expect(!guide.isSpeaking)
        guide.speak("Breathe in with me.")
        #expect(guide.isSpeaking)
        guide.silence()
        #expect(!guide.isSpeaking)
    }
}

// Device bug (2026-11-20): picking Jabe while Alex was speaking did not change the voice. Every line already
// handed to the synthesizer kept Alex's voice, and a two-line turn (or a long line) can run for ten seconds.
// The pitch tells the two choices apart on any device (the installed voices differ between phones).
@MainActor
struct BreathingVoiceSwitchTests {

    /// The guides stay alive for the whole run: freeing a speech synthesizer while it is still finishing a
    /// cancelled line crashed the test host (inside Apple's TextToSpeech), which would hide the real results.
    private static var keptAlive: [BreathingVoiceGuide] = []
    private func makeGuide() -> BreathingVoiceGuide {
        let guide = BreathingVoiceGuide()
        Self.keptAlive.append(guide)
        return guide
    }

    /// The two choices map to different installed voices (on the iOS 26 simulator: Samantha and Daniel).
    private func voiceIdentifier(for choice: BreathingVoiceChoice) -> String {
        let guide = makeGuide()
        guide.use(choice)
        return guide.voiceIdentifier
    }

    @Test func pickingJabeWhileAlexSpeaksRevoicesTheLineAndWhatFollows() {
        let alexVoice = voiceIdentifier(for: .alex), jabeVoice = voiceIdentifier(for: .jabe)
        #expect(alexVoice != jabeVoice)
        let guide = makeGuide()
        guide.use(.alex)
        var finished = 0
        guide.speak(BreathingCueScript.settle)
        guide.speak(BreathingCueScript.calibrate, completion: { finished += 1 })
        #expect(guide.queuedVoiceIdentifiers == [alexVoice, alexVoice])

        guide.use(.jabe)
        #expect(guide.queuedLines == [BreathingCueScript.settle, BreathingCueScript.calibrate])  // same words, same order
        #expect(guide.queuedVoiceIdentifiers == [jabeVoice, jabeVoice])
        #expect(finished == 0)                       // switching never skips ahead in the talk
        #expect(guide.isSpeaking)

        guide.silence()
        #expect(finished == 1)                       // the line's "then" still runs, once
        #expect(guide.queuedLines.isEmpty)
    }

    // Joel, 2026-11-21: "when I switch to Jabe it doesn't repeat the same message". He confirmed the rule:
    // the current line starts again in the new voice. That now includes a count line during the exercise;
    // it stays a count line, so the next phase's count still cuts it off and the beat comes back.
    @Test func aCountLineRestartsInTheNewVoiceAndTheNextCountStillCutsIn() {
        let jabeVoice = voiceIdentifier(for: .jabe)
        let guide = makeGuide()
        guide.use(.alex)
        guide.speakOnBeat(BreathingCueScript.cue(for: .inhale))
        guide.use(.jabe)
        #expect(guide.queuedLines == [BreathingCueScript.cue(for: .inhale)])
        #expect(guide.queuedVoiceIdentifiers == [jabeVoice])
        guide.speakOnBeat(BreathingCueScript.cue(for: .holdAfterInhale))
        #expect(guide.queuedLines == [BreathingCueScript.cue(for: .holdAfterInhale)])
        #expect(guide.queuedVoiceIdentifiers == [jabeVoice])
        guide.silence()
    }

    // The opening line names the coach, so it restarts with the new coach's name ("I'm Jabe" in Jabe's voice).
    @Test func theOpeningLineRestartsWithTheNewCoachsName() {
        let guide = makeGuide()
        guide.use(.alex)
        guide.speak(BreathingCueScript.opening(name: "Sam", coach: .alex))
        guide.use(.jabe)
        #expect(guide.queuedLines == [BreathingCueScript.opening(name: "Sam", coach: .jabe)])
        guide.use(.alex)
        #expect(guide.queuedLines == [BreathingCueScript.opening(name: "Sam", coach: .alex)])
        guide.silence()
    }

    // Choosing the voice that is already in use changes nothing and does not repeat the line.
    @Test func choosingTheSameVoiceAgainChangesNothing() {
        let guide = makeGuide()
        guide.use(.jabe)
        var finished = 0
        guide.speak(BreathingCueScript.readyQuestion, completion: { finished += 1 })
        let before = guide.queuedVoiceIdentifiers
        guide.use(.jabe)
        #expect(guide.queuedLines == [BreathingCueScript.readyQuestion])
        #expect(guide.queuedVoiceIdentifiers == before)
        #expect(finished == 0)
        guide.silence()
    }

    // The screen's "basic voice" tip follows the voice really in use (on the stock simulator: basic for both).
    @Test func theGuideReportsWhetherItsVoiceIsBasic() {
        let installed = AVSpeechSynthesisVoice.speechVoices().map(BreathingVoiceCandidate.init(voice:))
        let guide = makeGuide()
        #expect(!guide.usesBasicVoice)                       // nothing chosen yet: no tip
        for choice in BreathingVoiceChoice.allCases {
            guide.use(choice)
            #expect(guide.usesBasicVoice == BreathingVoicePicker.isBasic(BreathingVoicePicker.pick(choice, from: installed)))
        }
    }
}

// A transcript can arrive more than once, and a listening timer can fire after an answer was already taken.
// Each repeat must not move the talk on again, or Alex repeats herself (the no-motion line was said twice).
@MainActor
struct BreathingAnswerGateTests {

    // One start on a phone with no motion sensor: the yes answer arrives as several partial transcripts.
    // Only the first moves the talk to the exercise; the repeats are ignored, so the start runs once.
    @Test func repeatedYesAnswersStartTheExerciseOnlyOnce() {
        var step = BreathingConversation.firstStep
        var starts = 0
        let events: [BreathingConversation.Event] = [
            .feelingHeard, .ready(.some(.yes)), .ready(.some(.yes)), .ready(.some(.yes)), .ready(nil)
        ]
        for event in events {
            guard let next = BreathingConversation.answer(event, at: step) else { continue }
            step = next
            if step == .begin { starts += 1 }
        }
        #expect(starts == 1)
        #expect(step == .begin)
    }

    // Each kind of answer is only taken where it is asked.
    @Test func answersAreAcceptedOnlyAtTheStepThatAsksForThem() {
        #expect(BreathingConversation.answer(.feelingHeard, at: .askFeeling) == .askReady(attempt: 1, thankFirst: true))
        #expect(BreathingConversation.answer(.feelingHeard, at: .askReady(attempt: 1, thankFirst: true)) == nil)
        #expect(BreathingConversation.answer(.ready(.some(.yes)), at: .askReady(attempt: 1, thankFirst: false)) == .begin)
        #expect(BreathingConversation.answer(.ready(.some(.yes)), at: .begin) == nil)
        #expect(BreathingConversation.answer(.ready(nil), at: .askAnotherRound(attempt: 1)) == .askAnotherRound(attempt: 2))
        #expect(BreathingConversation.answer(.ready(nil), at: .goAgain) == nil)
        #expect(BreathingConversation.answer(.crisis, at: .askReady(attempt: 1, thankFirst: false)) == nil)
    }
}

// Joel, 2026-11-21: "when I click Box Breathing Alex appear and talked." Pick first: every time Breathing
// opens, nothing is said and no coach is chosen until the user taps Alex or Jabe. The choice from last time
// is only shown as a hint; it never starts the talk by itself.
struct BreathingCoachGateTests {

    @Test func theGateStartsClosedEveryTimeEvenWithAChoiceFromLastTime() {
        for saved in [nil, "", "alex", "jabe", "men"] as [String?] {
            let gate = BreathingCoachGate(saved: saved)
            #expect(gate.coach == nil, "\(saved ?? "nil")")
            #expect(!gate.isOpen, "\(saved ?? "nil")")
        }
        #expect(BreathingCoachGate(saved: "jabe").lastTime == .jabe)
        #expect(BreathingCoachGate(saved: "men").lastTime == .jabe)
        #expect(BreathingCoachGate(saved: nil).lastTime == nil)
    }

    // Only the pick that opens the gate starts the talk; a later switch changes the coach without restarting.
    @Test func theFirstPickStartsTheTalkOnceAndLaterPicksOnlySwitch() {
        var gate = BreathingCoachGate(saved: "alex")
        let first = gate.pick(.jabe)
        #expect(first)
        #expect(gate.isOpen)
        #expect(gate.coach == .jabe)
        let second = gate.pick(.alex)
        #expect(!second)
        #expect(gate.coach == .alex)
        let third = gate.pick(.alex)
        #expect(!third)
    }

    @Test func theQuestionAsksWhoToBreatheWith() {
        #expect(BreathingCueScript.pickCoachQuestion == "Who would you like to breathe with?")
        #expect(BreathingVoiceChoice.alex.voiceDescription == "Female voice")
        #expect(BreathingVoiceChoice.jabe.voiceDescription == "Male voice")
    }
}

// The screen must not claim to be Alex when Jabe is picked: Jabe says his own name, and Alex's photo
// (a woman) is not shown for him. There is no Jabe portrait yet, so he gets a plain person symbol.
struct BreathingCoachIdentityTests {

    @Test func eachCoachSaysTheirOwnName() {
        #expect(BreathingCueScript.opening(name: "Sam", coach: .jabe)
                == "Hi Sam, I'm Jabe. I'll guide your breathing today. How are you feeling right now?")
        #expect(BreathingCueScript.opening(name: nil, coach: .alex)
                == "Hi there, I'm Alex. I'll guide your breathing today. How are you feeling right now?")
        #expect(BreathingVoiceChoice.jabe.coachName == "Jabe")
        #expect(BreathingCueScript.coachTitle(for: .jabe) == "Jabe, your breathing coach")
        #expect(BreathingCueScript.coachTitle(for: .alex) == "Alex, your breathing coach")
    }

    @Test func onlyAlexShowsAlexsPortrait() {
        #expect(BreathingCueScript.portraitImageName(for: .alex) == "AlexPortrait")
        #expect(BreathingCueScript.portraitImageName(for: .jabe) == nil)
    }

    // A line already playing is re-said by the new coach: only the coach's own name changes.
    @Test func recastSwapsOnlyTheCoachsName() {
        let alexLine = BreathingCueScript.opening(name: "Sam", coach: .alex)
        let jabeLine = BreathingCueScript.opening(name: "Sam", coach: .jabe)
        #expect(BreathingCueScript.recast(alexLine, as: .jabe) == jabeLine)
        #expect(BreathingCueScript.recast(jabeLine, as: .alex) == alexLine)
        #expect(BreathingCueScript.recast(alexLine, as: .alex) == alexLine)
        #expect(BreathingCueScript.recast("“\(alexLine)”", as: .jabe) == "“\(jabeLine)”")       // the caption too
        for line in BreathingCueScript.allSpokenLines(name: "Alex") where !line.contains("I'm ") {
            #expect(BreathingCueScript.recast(line, as: .jabe) == line)
        }
    }

    // A switch while the coach is listening for an answer: the question just asked is asked again in the
    // new voice (never the thanks before it), so the user hears the switch and can still answer.
    @Test func theQuestionRepeatedOnASwitchIsTheOneJustAsked() {
        typealias S = BreathingConversation.Step
        #expect(BreathingCueScript.question(at: S.askFeeling, name: "Sam", coach: .jabe)
                == BreathingCueScript.opening(name: "Sam", coach: .jabe))
        #expect(BreathingCueScript.question(at: S.askReady(attempt: 1, thankFirst: true), name: nil, coach: .alex)
                == BreathingCueScript.readyQuestion)
        #expect(BreathingCueScript.question(at: S.askReady(attempt: 2, thankFirst: false), name: nil, coach: .alex)
                == BreathingCueScript.readyAgain)
        #expect(BreathingCueScript.question(at: S.askAnotherRound(attempt: 1), name: nil, coach: .alex)
                == BreathingCueScript.anotherRound)
        #expect(BreathingCueScript.question(at: S.askAnotherRound(attempt: 2), name: nil, coach: .alex)
                == BreathingCueScript.anotherRoundAgain)
        for step: S in [.begin, .endGently, .goAgain, .goodbye, .crisis] {
            #expect(BreathingCueScript.question(at: step, name: nil, coach: .alex) == nil)
        }
    }
}

// Joel, 2026-11-22 (screen recording 14:32): while the app learned his natural breathing (the 8-second
// "Feeling your breathing…" check) the lungs sat empty with nothing to say what was happening. A
// "Breathe naturally" card with a progress bar and the hold Joel chose (elbows on the ribs) now shows.
// Joel, 2026-11-22 (iPhone, 5:05): the first version also showed a fixed half fill with the air's wave and
// bubbles running, which looked like breathing when he held his breath. The lungs now start empty, show
// only what the breath detector gives them (as in the guided breathing), and the air moves only when the
// shown level moves.
@MainActor
struct BreathingListeningTests {

    @Test func theLungsStartEmptyWhenTheAppStartsListening() throws {
        let fresh = BreathMotionMonitor()
        fresh.beginCalibration()
        #expect(fresh.lungScale == LungsMotion.restScale)

        // Even when an earlier breath on this screen left air in them.
        let used = BreathMotionMonitor()
        used.beginCalibration()
        SyntheticChest.natural().forEach(used.handle)
        try #require(used.finishCalibration())
        used.learnsInhale = true
        SyntheticChest.ramp(start: 8.05, from: 0, to: 1).forEach(used.handle)
        try #require(used.lungScale > LungsMotion.restScale + 0.1)
        used.beginCalibration()
        #expect(used.lungScale == LungsMotion.restScale)
        #expect(Lungs3D.airLevel(for: used.lungScale, reduceMotion: false) == 0)
    }

    // No fake fill: before the detector exists, natural breathing during the listen does not move the lungs.
    @Test func withoutADetectorTheLungsDoNotPretendToBreathe() {
        let monitor = BreathMotionMonitor()
        monitor.beginCalibration()
        let sizes = SyntheticChest.natural().map { monitor.handle($0); return monitor.lungScale }
        #expect(sizes.allSatisfy { $0 == LungsMotion.restScale })
    }

    @Test func theAirMovesOnlyWhenTheShownLevelMoves() {
        #expect(!LungsAir.airMoves(previous: nil, shown: 0.4))
        #expect(!LungsAir.airMoves(previous: 0.4, shown: 0.4))
        #expect(!LungsAir.airMoves(previous: 0.4, shown: 0.4 + LungsAir.stillChange / 2))
        #expect(LungsAir.airMoves(previous: 0.4, shown: 0.45))
        #expect(LungsAir.airMoves(previous: 0.45, shown: 0.4))
        #expect(!LungsAir.airMoves(previous: .nan, shown: 0.4))
        #expect(!LungsAir.airMoves(previous: 0.4, shown: .nan))
    }

    // The scene itself: empty and still, the wave, highlight and bubbles do not move; breathing in, they do;
    // in a hold they stop again once the air has settled; under Reduce Motion they never move.
    @Test func theAirsWaveAndBubblesHoldStillWhenTheBreathHolds() {
        let scene = Lungs3DScene()
        var time = 100.0
        func frame(_ air: Double, _ s: Lungs3DScene, reduceMotion: Bool = false) {
            s.update(scale: 1, air: air, ring: .systemTeal, sways: true, time: time, reduceMotion: reduceMotion)
            time += 1.0 / 30
        }
        for _ in 0..<60 { frame(0, scene) }                       // two seconds empty and still
        #expect(scene.airClock == 0)
        for i in 1...30 { frame(Double(i) / 30, scene) }          // one second breathing in
        #expect(scene.airClock > 0.5)
        for _ in 0..<30 { frame(1, scene) }                       // the glide settles
        let settled = scene.airClock
        for _ in 0..<90 { frame(1, scene) }                       // a three-second hold
        #expect(scene.airClock == settled)

        let calm = Lungs3DScene()
        for i in 0..<60 { frame(Double(i % 30) / 30, calm, reduceMotion: true) }
        #expect(calm.airClock == 0)
    }

    // Joel, 2026-11-22 (option C): the slow turn of the 3D lungs also read as movement while he held still.
    // It now runs only while the air rises or falls: never during the listen (empty and still), never in a
    // hold once the air has settled, never under Reduce Motion or while paused.
    @Test func theLungsTurnOnlyWhileTheAirMoves() {
        var time = 200.0
        func frame(_ air: Double, _ s: Lungs3DScene, sways: Bool = true, reduceMotion: Bool = false) {
            s.update(scale: 1, air: air, ring: .systemTeal, sways: sways, time: time, reduceMotion: reduceMotion)
            time += 1.0 / 30
        }
        let scene = Lungs3DScene()
        for _ in 0..<240 { frame(0, scene) }                       // the 8-second listen: empty and still
        #expect(!scene.isTurning)
        for i in 1...30 { frame(Double(i) / 30, scene) }          // breathing in
        #expect(scene.isTurning)
        for _ in 0..<30 { frame(1, scene) }                       // the air settles, then a hold
        #expect(!scene.isTurning)
        for _ in 0..<60 { frame(1, scene) }
        #expect(!scene.isTurning)

        let calm = Lungs3DScene()
        for i in 0..<60 { frame(Double(i % 30) / 30, calm, sways: false, reduceMotion: true) }
        #expect(!calm.isTurning)
        let paused = Lungs3DScene()
        for i in 0..<60 { frame(Double(i % 30) / 30, paused, sways: false) }
        #expect(!paused.isTurning)
    }

    // Option C: no fill from a guessed direction during the listen, and the card says when the lungs start.
    @Test func theCardSaysTheLungsFollowFromTheFirstBreathIn() {
        #expect(BreathingListening.detail.contains("elbows resting on your ribs"))
        #expect(BreathingListening.detail.contains("first breath in"))
    }

    @Test func theCardSaysWhatToDoAndHowToHoldThePhone() {
        #expect(BreathingListening.title == "Breathe naturally")
        #expect(BreathingListening.detail.contains("both hands"))
        #expect(BreathingListening.detail.contains("elbows"))
        #expect(!BreathingListening.detail.contains("chest"))       // 2026-11-17: never on the body
        #expect(BreathingListening.seconds == BreathCalibration.seconds)
    }

    @Test func voiceOverHearsThatTheAppIsListening() {
        #expect(Lungs3D.accessibilityValue(for: LungsMotion.restScale, listening: true) == "listening to your breathing")
        #expect(Lungs3D.accessibilityValue(for: LungsMotion.restScale, listening: false) == "at rest")
        #expect(Lungs3D.accessibilityValue(for: LungsMotion.fullScale, listening: false) == "breathing in")
    }
}

#if DEBUG
// Test builds only (compiled out of Release): a timestamped log of what the sensor saw and what the lungs
// showed, so Joel can line it up against his own breaths on a real iPhone.
@MainActor
struct BreathingDebugLogTests {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    @Test func timestampsAreClockTimeToTheMillisecond() {
        let date = Date(timeIntervalSince1970: 3_723.456)          // 01:02:03.456 UTC
        #expect(BreathingDebugLog.clock(date, calendar: utc) == "01:02:03.456")
    }

    @Test func everyLineHasTheHeadersColumns() throws {
        let columns = BreathingDebugLog.header.split(separator: ",", omittingEmptySubsequences: false).count
        let sample = BreathMotionSample(time: 1, gravity: SIMD3(0, 0.01, -1), userAcceleration: 0.004)
        var tracker = BreathTracker(profile: try #require(SyntheticChest.profile))
        tracker.add(sample, learnInhale: false)
        let lines = [
            BreathingDebugLog.sensorLine(at: Date(), since: 0.5, sample: sample, tracker: tracker, lungScale: 1.2, calendar: utc),
            BreathingDebugLog.sensorLine(at: Date(), since: 0.5, sample: sample, tracker: nil, lungScale: 1, calendar: utc),
            BreathingDebugLog.frameLine(at: Date(), since: 0.5, target: 0.4, shown: 0.35, airClock: 1.5, calendar: utc),
            BreathingDebugLog.eventLine(at: Date(), since: 0.5, "phase Inhale", calendar: utc),
        ]
        for line in lines {
            #expect(line.split(separator: ",", omittingEmptySubsequences: false).count == columns)
            #expect(!line.contains("\n"))
        }
        #expect(BreathingDebugLog.header.hasPrefix("clock,t,kind,"))
        // The air's clock (wave, highlight, bubbles) is in the frame note, so a hold can be checked as still.
        #expect(BreathingDebugLog.frameLine(at: Date(), since: 0, target: 1, shown: 1, airClock: 1.5, calendar: utc)
                    .hasSuffix(",airClock=1.500"))
        #expect(BreathingDebugLog.eventLine(at: Date(), since: 0, "a, b", calendar: utc).contains("a; b"))   // no stray commas
    }

    // The raw tilt and the smoothed level come straight from the tracker, in degrees, beside its lungStep
    // and the lungs' size and air; during calibration (no tracker yet) those fields are blank.
    @Test func sensorLinesCarryTheTrackersValues() throws {
        let profile = try #require(SyntheticChest.profile)
        var tracker = BreathTracker(profile: profile)
        let r = 0.5 * Double.pi / 180
        let sample = BreathMotionSample(time: 1, gravity: SIMD3(0, sin(r), -cos(r)), userAcceleration: 0.004)
        tracker.add(sample, learnInhale: false)
        #expect(abs(tracker.tilt - (sample.gravity * profile.axis).sum()) < 1e-12)
        #expect(tracker.smoothedLevel == tracker.tilt)                  // the first reading starts the smoothing
        let line = BreathingDebugLog.sensorLine(at: Date(timeIntervalSince1970: 0), since: 2.25, sample: sample,
                                                tracker: tracker, lungScale: 1.25, calendar: utc)
        let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let header = BreathingDebugLog.header.split(separator: ",").map(String.init)
        func field(_ name: String) -> String { header.firstIndex(of: name).map { fields[$0] } ?? "missing" }
        #expect(field("clock") == "00:00:00.000")
        #expect(field("t") == "2.250")
        #expect(field("kind") == "sensor")
        #expect(abs((Double(field("tilt_deg")) ?? 0) - tracker.tilt * 180 / .pi) < 1e-4)
        #expect(field("lungStep") == String(format: "%.4f", tracker.lungStep))
        #expect(field("lungScale") == "1.2500")
        #expect(field("air") == "0.5000")

        let calibrating = BreathingDebugLog.sensorLine(at: Date(), since: 0, sample: sample, tracker: nil, lungScale: 1, calendar: utc)
        let blank = calibrating.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        #expect(blank[header.firstIndex(of: "tilt_deg") ?? 0] == "")
        #expect(blank[header.firstIndex(of: "gy") ?? 0] != "")
    }

    @Test func theRecorderWritesOneFilePerSession() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = BreathingDebugRecorder(directory: folder, echo: false)
        #expect(!recorder.isRecording)
        recorder.event("ignored before begin")
        recorder.begin()
        #expect(recorder.isRecording)
        recorder.event("calibration start")
        recorder.frame(target: 0.5, shown: 0.4, airClock: 0)
        recorder.end()
        #expect(!recorder.isRecording)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count == 1)
        let name = try #require(files.first)
        #expect(name.hasPrefix("breathing-") && name.hasSuffix(".csv"))
        let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        let lines = text.split(separator: "\n")
        #expect(lines.first.map(String.init) == BreathingDebugLog.header)
        #expect(lines.count == 5)                                       // header, begin, event, frame, end
        #expect(!text.contains("ignored before begin"))
    }
}
#endif

// Joel, 2026-11-22: the listening bar becomes a time ring (our own design, the app's teal) with tick marks,
// counting down the 8 seconds and showing the time left.
struct BreathingTimeRingTests {

    @Test func showsWholeSecondsLeftCountingDownFromEight() {
        #expect(BreathingListening.seconds == 8)
        #expect(BreathingListening.secondsLeft(elapsed: 0) == 8)
        #expect(BreathingListening.secondsLeft(elapsed: 0.2) == 8)        // 7.8 s left still reads 8
        #expect(BreathingListening.secondsLeft(elapsed: 1) == 7)
        #expect(BreathingListening.secondsLeft(elapsed: 4.5) == 4)
        #expect(BreathingListening.secondsLeft(elapsed: 7.99) == 1)
        #expect(BreathingListening.secondsLeft(elapsed: 8) == 0)
        #expect(BreathingListening.secondsLeft(elapsed: 30) == 0)          // never negative
        #expect(BreathingListening.secondsLeft(elapsed: -2) == 8)          // a clock step back never adds time
        #expect(BreathingListening.secondsLeft(elapsed: .nan) == 8)
    }

    @Test func theRingEmptiesSmoothlyAsTimeRunsOut() {
        #expect(BreathingListening.fractionLeft(elapsed: 0) == 1)
        #expect(BreathingListening.fractionLeft(elapsed: 2) == 0.75)
        #expect(BreathingListening.fractionLeft(elapsed: 4) == 0.5)
        #expect(BreathingListening.fractionLeft(elapsed: 8) == 0)
        #expect(BreathingListening.fractionLeft(elapsed: 9) == 0)
        #expect(BreathingListening.fractionLeft(elapsed: -1) == 1)
        #expect(BreathingListening.fractionLeft(elapsed: .nan) == 1)
        var previous = 1.0
        for step in 1...80 {
            let value = BreathingListening.fractionLeft(elapsed: Double(step) / 10)
            #expect(value <= previous && previous - value <= 0.0126)
            previous = value
        }
    }

    // One tick per second plus minor ticks between, like a stopwatch face.
    @Test func theRingHasATickForEverySecond() {
        #expect(BreathingListening.majorTicks == 8)
        #expect(BreathingListening.ticksPerSecond == 5)
        #expect(BreathingListening.tickCount == 40)
        #expect(BreathingListening.isMajorTick(0) && BreathingListening.isMajorTick(5) && !BreathingListening.isMajorTick(3))
    }

    @Test func voiceOverHearsTheTimeLeft() {
        #expect(BreathingListening.timeLeftLabel(secondsLeft: 8) == "8 seconds left")
        #expect(BreathingListening.timeLeftLabel(secondsLeft: 1) == "1 second left")
        #expect(BreathingListening.timeLeftLabel(secondsLeft: 0) == "Done")
    }
}

// Joel, 2026-11-22 (phone test): tilting the phone pumped the air with no breath, so the tilt sensing cheats.
// It is switched off behind one constant (the code stays). With it off, the lungs follow the coach's timer:
// fill on "Breathe in", stay full on the hold, empty on "Breathe out", stay empty on the hold.
struct BreathSensingOffTests {

    @Test func tiltSensingIsOffInTheApp() {
        #expect(BreathSensing.tiltEnabled == false)
        #expect(!BreathSensing.showsBetaChip)
        #expect(!BreathSensing.listensFirst)          // no 8-second listen when nothing is sensed
    }

    // With sensing off nothing can be "not detected", so the session never pauses for a missing breath.
    @Test func withSensingOffEveryPhaseCountsAsBreathed() {
        #expect(BreathSensing.breathDetected(watched: false, tiltEnabled: false))
        #expect(BreathSensing.breathDetected(watched: true, tiltEnabled: false))
        #expect(!BreathSensing.breathDetected(watched: false, tiltEnabled: true))   // the old path is unchanged
        #expect(BreathSensing.breathDetected(watched: true, tiltEnabled: true))
    }

    @Test func aTimerSessionRunsEveryCycleWithoutPausing() {
        var coach = BreathingCoach()
        var finished = false
        for _ in 0..<(BreathingCueScript.cycles * 4) {
            for phase in BreathingPhase.allCases {
                let action = coach.phaseEnded(phase, breathDetected: BreathSensing.breathDetected(watched: false, tiltEnabled: false))
                #expect(action != .pause)
                if action == .finished { finished = true; break }
            }
            if finished { break }
        }
        #expect(finished)
        #expect(coach.pauses == 0)
        #expect(coach.countsForStreak)
    }

    @Test func theLungsFollowTheTimerThroughABox() {
        let rest = LungsMotion.restScale, full = LungsMotion.fullScale, d = Double(BreathingPhase.inhale.seconds)
        #expect(TimerLungs.scale(phase: nil, elapsed: 1) == rest)
        #expect(TimerLungs.scale(phase: .inhale, elapsed: 0) == rest)
        #expect(abs(TimerLungs.scale(phase: .inhale, elapsed: d / 2) - (rest + full) / 2) < 1e-9)
        #expect(TimerLungs.scale(phase: .inhale, elapsed: d) == full)
        #expect(TimerLungs.scale(phase: .inhale, elapsed: d + 5) == full)
        #expect(TimerLungs.scale(phase: .holdAfterInhale, elapsed: 1) == full)
        #expect(TimerLungs.scale(phase: .exhale, elapsed: 0) == full)
        #expect(TimerLungs.scale(phase: .exhale, elapsed: d) == rest)
        #expect(TimerLungs.scale(phase: .holdAfterExhale, elapsed: 1) == rest)
        #expect(TimerLungs.scale(phase: .inhale, elapsed: -1) == rest)
        #expect(TimerLungs.scale(phase: .inhale, elapsed: .nan) == rest)
        #expect(TimerLungs.scale(phase: .exhale, elapsed: .nan) == full)
    }

    // 30 frames a second through one whole box: smooth, never outside rest...full, no jump between phases.
    @Test func theTimerLungsMoveSmoothly() {
        var previous = TimerLungs.scale(phase: .inhale, elapsed: 0)
        for phase in BreathingPhase.allCases {
            for frame in 0...(phase.seconds * 30) {
                let value = TimerLungs.scale(phase: phase, elapsed: Double(frame) / 30)
                #expect(abs(value - previous) < 0.03)
                #expect(value >= LungsMotion.restScale && value <= LungsMotion.fullScale)
                previous = value
            }
        }
    }

    // The coach must not claim to feel the breath when nothing is sensed.
    @Test func theOpeningLineMakesNoSensingClaim() {
        let line = BreathingCueScript.timerBegin.lowercased()
        #expect(line == "let's take a slow breath in together.")
        for claim in ["feel", "follow", "sense", "detect"] { #expect(!line.contains(claim)) }
        #expect(BreathingCueScript.allSpokenLines(name: nil).contains(BreathingCueScript.timerBegin))
    }
}

// Joel, 2026-11-22: a short 3D "How it works" guide for Breathing. It shows on the first open of Breathing and
// from a "How it works" button; Reduce Motion and VoiceOver get the same steps as still panels. "Seen" is one
// Bool in UserDefaults. Joel, 2026-11-23 (option 1): Breathing runs on the coach's timer only, with no breath
// sensing, so the guide now says the coach counts and the lungs fill and empty to the count. The two steps that
// taught the hold (both hands, elbows on the ribs) existed only so the phone could feel the breath; they are gone.
@MainActor
struct BreathingGuideTests {

    @Test func theStepsAreTheBreathInAndOut() {
        #expect(BreathingGuide.steps.map(\.title) == ["Breathe in, lungs fill", "Breathe out, lungs empty"])
        for step in BreathingGuide.steps {
            #expect(step.sentence.hasSuffix("."))
            #expect(step.sentence.count > 20)
            #expect(step.spoken.hasPrefix(step.title))                  // VoiceOver: one sentence per step
        }
    }

    // The words match the app: the coach counts and the lungs follow the count. Nothing claims the app reads
    // the breath (no tilt, motion sensor, microphone or camera), and the sensing-only hold is not taught.
    @Test func theWordsDescribeTheTimerNotSensing() {
        let intro = BreathingGuide.intro.lowercased()
        #expect(intro.contains("coach") && intro.contains("count"), "\(BreathingGuide.intro)")
        #expect(intro.contains("nothing is measured"), "\(BreathingGuide.intro)")
        let all = ([BreathingGuide.heading, BreathingGuide.intro] + BreathingGuide.steps.flatMap { [$0.title, $0.sentence] })
            .joined(separator: " ").lowercased()
        for word in ["tilt", "motion sensor", "sensor", "microphone", "camera", "speaker", "sound", "listen", "hear",
                     "feel", "feeling", "sense", "detect", "reads your", "follows you", "elbow", "ribs",
                     "hold the phone", "hold your phone", "keep the phone", "still as you can"] {
            #expect(!all.contains(word), "the guide says \"\(word)\": \(all)")
        }
        for step in BreathingGuide.steps { #expect(step.sentence.lowercased().contains("count"), "\(step.sentence)") }
        for wrong in ["on your chest", "on your stomach", "lie down", "lying"] { #expect(!all.contains(wrong), "\(wrong)") }
    }

    // The coach's lines and screen text on the timer path make no sensing claim either. The lines that do
    // (settle, calibrate, calibrateAgain, letsBegin, noMotionSensor, pauseTip, the listening card, the "listening to
    // your breathing" VoiceOver state, the BETA chip) belong to the tilt path, which is off; this pins that the
    // timer path never reaches them.
    @Test func theTimerPathMakesNoSensingClaim() {
        #expect(!BreathSensing.tiltEnabled)
        #expect(!BreathSensing.listensFirst)                                    // no listen: no card, no settle/calibrate lines
        #expect(!BreathSensing.showsBetaChip)
        #expect(BreathSensing.breathDetected(watched: false) && BreathSensing.breathDetected(watched: true))  // never pauses
        let timerLines = [BreathingCueScript.opening(name: "Sam"), BreathingCueScript.opening(name: nil, coach: .jabe),
                          BreathingCueScript.thanks, BreathingCueScript.readyQuestion, BreathingCueScript.readyAgain,
                          BreathingCueScript.declined, BreathingCueScript.timerBegin, BreathingCueScript.congratulations,
                          BreathingCueScript.anotherRound, BreathingCueScript.anotherRoundAgain, BreathingCueScript.goAgain,
                          BreathingCueScript.goodbye, BreathingCueScript.pickCoachQuestion, BreathingCueScript.pickCoachHint,
                          BreathingCueScript.header]
            + BreathingPhase.allCases.map(BreathingCueScript.cue(for:))
            + [Lungs3D.accessibilityValue(for: LungsMotion.restScale, listening: false),
               Lungs3D.accessibilityValue(for: LungsMotion.fullScale, listening: false)]
        for line in timerLines.map({ $0.lowercased() }) {
            for claim in ["tilt", "motion sensor", "camera", "feel your breath", "feeling your breath", "can feel",
                          "listening to your breathing", "follow along with you", "keep it still"] {
                #expect(!line.contains(claim), "timer-path line says \"\(claim)\": \(line)")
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
        #expect(defaults.bool(forKey: "breathingGuideSeen"))
    }

    @Test func reduceMotionAndVoiceOverGetTheStillSteps() {
        #expect(BreathingGuide.presentation(reduceMotion: false, voiceOver: false) == .animated)
        #expect(BreathingGuide.presentation(reduceMotion: true, voiceOver: false) == .still)
        #expect(BreathingGuide.presentation(reduceMotion: false, voiceOver: true) == .still)
        #expect(BreathingGuide.presentation(reduceMotion: true, voiceOver: true) == .still)
    }

    // Two still panels: full after the breath in, empty after the breath out. The arms stay at rest (no hold
    // is taught any more, so they never move).
    @Test func eachStillPanelShowsItsStep() {
        let poses = BreathingGuide.steps.indices.map(BreathingGuide.stillPose)
        #expect(poses.count == 2)
        #expect(poses[0] == BreathingGuide.Pose(elbows: 1, chest: 1, air: 1))
        #expect(poses[1] == BreathingGuide.Pose(elbows: 1, chest: 0, air: 0))
    }

    @Test func theAnimationRunsTheStepsInOrderAndLoops() {
        let d = BreathingGuide.stepSeconds
        #expect(BreathingGuide.loopSeconds == 2 * d)
        #expect([0.1, 0.9, 1.5, 2.5, 3.5].map { BreathingGuide.step(at: $0 * d) } == [0, 0, 1, 0, 1])
        #expect(BreathingGuide.pose(at: 0) == BreathingGuide.Pose(elbows: 1, chest: 0, air: 0))
        let midIn = BreathingGuide.pose(at: 0.5 * d)
        #expect(midIn.air > 0.3 && midIn.air < 0.7)
        let topOfBreath = BreathingGuide.pose(at: d - 0.01)
        #expect(topOfBreath.air > 0.99 && topOfBreath.chest > 0.99)
        #expect(BreathingGuide.pose(at: 2 * d - 0.01).air < 0.01)
        for t in stride(from: 0, to: 3 * BreathingGuide.loopSeconds, by: 0.1) {
            #expect(BreathingGuide.pose(at: t).elbows == 1)                  // the arms never move
        }
        #expect(BreathingGuide.pose(at: -3).air.isFinite && BreathingGuide.pose(at: .nan) == BreathingGuide.Pose(elbows: 1, chest: 0, air: 0))
    }

    // 30 frames a second over three loops: nothing jumps, including where the loop starts again.
    @Test func theAnimationIsSmoothIncludingTheLoop() {
        var previous = BreathingGuide.pose(at: 0)
        for frame in 1...Int(3 * BreathingGuide.loopSeconds * 30) {
            let pose = BreathingGuide.pose(at: Double(frame) / 30)
            #expect(abs(pose.elbows - previous.elbows) < 0.1)
            #expect(abs(pose.chest - previous.chest) < 0.1)
            #expect(abs(pose.air - previous.air) < 0.1)
            for value in [pose.elbows, pose.chest, pose.air] { #expect(value >= 0 && value <= 1) }
            previous = pose
        }
    }

    // In the 3D figure, "elbows resting on your ribs" really touches the side of the chest, also when the
    // chest widens on the breath in; "out" is clearly away from it.
    @Test func theElbowsRestAgainstTheRibsInThe3DFigure() {
        for chest in [0.0, 0.5, 1.0] {
            let side = BreathingGuideFigure.ribSide(atHeight: BreathingGuideFigure.elbowHeight, chest: chest)
            let resting = BreathingGuideFigure.elbow(elbows: 1, chest: chest)
            let gap = abs(resting.x) - side - BreathingGuideFigure.armRadius
            #expect(abs(gap) < 0.02)
            let out = BreathingGuideFigure.elbow(elbows: 0, chest: chest)
            #expect(abs(out.x) - abs(resting.x) > 0.2)
        }
    }
}
