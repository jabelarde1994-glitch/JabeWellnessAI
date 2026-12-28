import Foundation
import CryptoKit
import DeviceCheck

protocol DeviceAttesting {
    var isSupported: Bool { get }
    func generateKey() async throws -> String
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data
}

protocol AttestationTransport {
    func challenge() async throws -> String
    func attest(keyId: String, attestation: Data, challenge: String) async throws
    func token(keyId: String, assertion: Data, challenge: String) async throws -> (token: String, expiresIn: Int)
}

enum AttestationTransportError: Error { case unknownKey, rejected }
enum AttestationError: Error { case unsupported, rejected, unavailable }

/// The Worker answered a sign-in step, but with neither a token nor a refusal of this device: it was
/// busy (429) or failing (5xx, a refused fresh challenge, an unreadable reply). Until 1.0.6 these
/// read "I couldn't verify this device", which sent people looking for a fault in their iPhone
/// (2026-12-28, decision 4). Never retried: a 429 must not be resent, and a second will not fix a 5xx.
enum SignInServiceError: Error { case busy, unavailable }

/// How a request that failed on the way to or from the Worker is told apart from a server or device
/// problem. Until 1.0.6 every sign-in failure read "I couldn't verify this device", so a Wi-Fi that
/// dropped packets sent people looking for a fault in their iPhone (2026-12-28).
extension URLError {
    /// The iPhone has no usable internet at all. Waiting a second does not change that, so these are
    /// never retried; the person is told straight away.
    nonisolated var isOffline: Bool {
        [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    /// The internet is there, but the connection to the Worker failed, dropped or timed out. A second
    /// try a moment later often works on an unsteady Wi-Fi or mobile signal.
    nonisolated var isUnsteadyConnection: Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
         .dnsLookupFailed, .secureConnectionFailed].contains(code)
    }

    /// Anything the person should hear about as their connection, including a secure connection the
    /// network interfered with (a hotel or café Wi-Fi sign-in page). Not retried: a retry meets the
    /// same network.
    nonisolated var isConnectionProblem: Bool {
        isOffline || isUnsteadyConnection || [.serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                                              .serverCertificateHasBadDate, .serverCertificateNotYetValid].contains(code)
    }
}

/// Real App Attest. Not available on the simulator or on devices that don't support it.
struct SystemDeviceAttester: DeviceAttesting {
    private let service = DCAppAttestService.shared
    var isSupported: Bool { service.isSupported }
    func generateKey() async throws -> String { try await service.generateKey() }
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        try await service.attestKey(keyId, clientDataHash: clientDataHash)
    }
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        try await service.generateAssertion(keyId, clientDataHash: clientDataHash)
    }
}

/// Owns the App Attest key id and a short-lived Worker token.
///
/// The key id lives in UserDefaults, not the Keychain: iOS deletes App Attest keys when the app is
/// uninstalled, but Keychain items survive uninstall, so a Keychain copy would point at a key that
/// no longer exists. UserDefaults is wiped with the app, which keeps the two in step.
@MainActor
final class AttestationManager {

    static let keyIdDefaultsKey = "jabe.attestKeyId"

    private let attester: DeviceAttesting
    private let transport: AttestationTransport
    private let defaults: UserDefaults
    private let now: () -> Date
    private var cachedToken: String?
    private var tokenExpiry: Date = .distantPast
    private var inFlight: Task<String, Error>?
    /// Set when iOS answers DCError.featureUnsupported although isSupported said yes. Retrying
    /// cannot help, and every retry would spend a Worker challenge (a KV write), so this launch
    /// stops asking. A new launch tries once more.
    private var unsupportedThisLaunch = false

    private let retryPause: Duration

    init(attester: DeviceAttesting,
         transport: AttestationTransport,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init,
         retryPause: Duration = .seconds(1)) {
        self.attester = attester
        self.transport = transport
        self.defaults = defaults
        self.now = now
        self.retryPause = retryPause
    }

    /// Drops the cached token, but only if it is the one the Worker just refused. A 401 can arrive
    /// after another request has already fetched a newer token; clearing that one would force a
    /// needless App Attest round trip (an Apple assertion and three Worker KV writes).
    func invalidateToken(_ refused: String) {
        guard cachedToken == refused else { return }
        cachedToken = nil
        tokenExpiry = .distantPast
    }

    /// A token good for at least another minute, refreshing (and attesting, if needed) on demand.
    func validToken() async throws -> String {
        if let token = cachedToken, now() < tokenExpiry.addingTimeInterval(-60) { return token }
        guard attester.isSupported, !unsupportedThisLaunch else { throw AttestationError.unsupported }

        // Coalesce: concurrent callers join one refresh. Separate refreshes would each take a counter
        // from the same key and the Worker rejects out-of-order counters (spurious .rejected).
        if let running = inFlight { return try await running.value }
        let task = Task { [self] () throws -> String in
            do {
                return try await refreshRetryingOnceOnUnsteadyConnection()
            } catch let error as AttestationError {
                throw error
            } catch let error as SignInServiceError {
                throw error                                         // shown as busy or the service, not the device
            } catch AttestationTransportError.unknownKey {
                // Still unknown after the one start-over: the Worker lost a key it had just accepted.
                throw SignInServiceError.unavailable
            } catch let error as DCError where error.code == .featureUnsupported {
                unsupportedThisLaunch = true
                throw AttestationError.unsupported
            } catch let error as URLError where error.isConnectionProblem {
                throw error                                         // shown as the connection, not the device
            } catch is URLError {
                throw SignInServiceError.unavailable                // a reply the phone could not use: the service
            } catch {
                throw AttestationError.unavailable
            }
        }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    /// One more try, after a short pause, when the connection failed or dropped. The whole sign-in is
    /// repeated, never a single step: the Worker spends a challenge on first use and refuses an
    /// assertion whose counter is not higher than the last, so the retry needs a fresh challenge and a
    /// fresh assertion. Offline, a server refusal or a device answer is not retried. Runs inside the
    /// coalesced refresh, so callers waiting on it share this one retry.
    private func refreshRetryingOnceOnUnsteadyConnection() async throws -> String {
        do {
            return try await refreshToken(allowReattest: true)
        } catch {
            guard let failure = Self.connectionFailure(error), failure.isUnsteadyConnection else {
                throw Self.connectionFailure(error) ?? error
            }
            try await Task.sleep(for: retryPause)
            do {
                return try await refreshToken(allowReattest: true)
            } catch {
                throw Self.connectionFailure(error) ?? error
            }
        }
    }

    /// The connection failure behind `error`, if that is what it is. Apple's attestation server being
    /// unreachable (first use only) is the person's connection too, so it counts as one.
    private static func connectionFailure(_ error: Error) -> URLError? {
        if let urlError = error as? URLError, urlError.isConnectionProblem { return urlError }
        if let dcError = error as? DCError, dcError.code == .serverUnavailable { return URLError(.cannotConnectToHost) }
        return nil
    }

    private func refreshToken(allowReattest: Bool) async throws -> String {
        let keyId = try await currentKeyId()
        do {
            let challenge = try await transport.challenge()
            let assertion = try await attester.generateAssertion(keyId, clientDataHash: Self.hash(challenge))
            let result = try await transport.token(keyId: keyId, assertion: assertion, challenge: challenge)
            cachedToken = result.token
            tokenExpiry = now().addingTimeInterval(TimeInterval(result.expiresIn))
            return result.token
        } catch AttestationTransportError.unknownKey where allowReattest {
            defaults.removeObject(forKey: Self.keyIdDefaultsKey)       // Worker lost it: start over once
            return try await refreshToken(allowReattest: false)
        } catch let error as DCError where error.code == .invalidKey && allowReattest {
            defaults.removeObject(forKey: Self.keyIdDefaultsKey)       // iOS deleted it: start over once
            return try await refreshToken(allowReattest: false)
        } catch AttestationTransportError.rejected where allowReattest {
            defaults.removeObject(forKey: Self.keyIdDefaultsKey)       // counter/key out of step: start over once
            return try await refreshToken(allowReattest: false)
        } catch AttestationTransportError.rejected {
            throw AttestationError.rejected
        }
    }

    private func currentKeyId() async throws -> String {
        if let existing = defaults.string(forKey: Self.keyIdDefaultsKey) { return existing }
        let keyId = try await attester.generateKey()
        let challenge = try await transport.challenge()
        let attestation = try await attester.attestKey(keyId, clientDataHash: Self.hash(challenge))
        do {
            try await transport.attest(keyId: keyId, attestation: attestation, challenge: challenge)
        } catch AttestationTransportError.rejected {
            throw AttestationError.rejected
        } catch let error as URLError where error.isConnectionProblem {
            // The Worker may have registered the key before its answer was lost. Sending /attest again
            // for this key would be refused (the Worker never re-registers a key), and attesting a new
            // one spends another Apple call and more Worker writes. So the key is kept and the next
            // /token decides: it works if the Worker has the key, and unknown_key starts over once.
            defaults.set(keyId, forKey: Self.keyIdDefaultsKey)
            throw error
        }
        defaults.set(keyId, forKey: Self.keyIdDefaultsKey)
        return keyId
    }

    private static func hash(_ challenge: String) -> Data {
        Data(SHA256.hash(data: Data(challenge.utf8)))
    }
}

/// HTTP transport to the Jabe Worker. Only 401 `unknown_key` and 403 `attestation_rejected` /
/// `assertion_rejected` are about this device's key. A 429 is SignInServiceError.busy (the
/// Worker's per-network sign-in limit); everything else that is not a token, including a
/// 403 `bad_challenge` and an unreadable reply, is SignInServiceError.unavailable. A failed or
/// dropped connection keeps URLSession's own URLError code, which the manager passes on so the
/// person is told it is the connection.
struct WorkerTransport: AttestationTransport {
    let baseURL: URL
    let session: URLSession

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    private struct ErrorBody: Decodable { let error: String }

    private func post(_ path: String, _ json: [String: String]) async throws -> Data {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        // These answers are tiny and normally take well under a second. 15 s still covers the slow
        // connects seen on an unsteady Wi-Fi (up to 11 s, 2026-12-28), and with one retry the worst
        // wait stays about the 30 s a single try used to take.
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw SignInServiceError.unavailable }
        if http.statusCode == 200 { return data }
        let code = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
        switch (http.statusCode, code) {
        case (401, "unknown_key"):
            throw AttestationTransportError.unknownKey
        case (403, "attestation_rejected"), (403, "assertion_rejected"):
            throw AttestationTransportError.rejected
        case (429, _):
            throw SignInServiceError.busy
        default:
            throw SignInServiceError.unavailable
        }
    }

    private func object(_ data: Data) throws -> [String: Any] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SignInServiceError.unavailable
        }
        return obj
    }

    func challenge() async throws -> String {
        let obj = try object(try await post("attest/challenge", [:]))
        guard let c = obj["challenge"] as? String else { throw SignInServiceError.unavailable }
        return c
    }

    func attest(keyId: String, attestation: Data, challenge: String) async throws {
        _ = try await post("attest", ["keyId": keyId, "attestation": attestation.base64EncodedString(), "challenge": challenge])
    }

    func token(keyId: String, assertion: Data, challenge: String) async throws -> (token: String, expiresIn: Int) {
        let obj = try object(try await post("token", ["keyId": keyId, "assertion": assertion.base64EncodedString(), "challenge": challenge]))
        guard let t = obj["token"] as? String else { throw SignInServiceError.unavailable }
        return (t, (obj["expiresIn"] as? Int) ?? 900)
    }
}
