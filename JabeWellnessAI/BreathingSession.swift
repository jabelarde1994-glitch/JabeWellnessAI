//
//  BreathingSession.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing exercise: fixed timer, optional breathing activity detection
//*======================================================================*//
// Joel, 2026-12-05 (agreed design). The Breathing exercise runs on a FIXED TIMER: 3 s in / 3 s out, 4 s / 4 s
// (slower), or natural breathing with no in/out cues. The microphone is OPTIONAL. When the user turns on
// "breathing activity detection", the microphone only lights a small "Breathing activity detected" sign.
// Nothing here lets sound change, delay, pause or end the timer: the timeline is a pure function of the
// clock (BreathingPlan.phase(at:)), and the clock only moves with Start, Pause, Resume and End.
//
// Sound is turned into one loudness number per 50 ms on the audio thread (MicBreathMicrophone) and dropped;
// only the last few seconds of those numbers are kept in memory, and nothing is saved or sent. The sign asks for
// sustained sound at 2× the room's quiet level, learned from the lead-in's quiet moments only (2026-12-06 to
// 2026-12-08, BreathingActivityDetector); the spike's MicBreathOnset keeps its own 1.2× rule for timing breaths.
//
// Wording rules (pinned by BreathingCopyTests): no deep or forced breathing, no holds, no scores or sound
// numbers, no inhale/exhale claims about what the microphone heard, never say a breath was wrong or missed,
// no medical claims.

import SwiftUI
import Combine
import AVFoundation

// MARK: Pace

nonisolated enum BreathingPace: String, CaseIterable, Identifiable, Sendable {
    case standard, slower, natural

    var id: String { rawValue }

    /// Seconds per in-breath and per out-breath; nil for natural breathing (no cues).
    var phaseSeconds: Double? {
        switch self {
        case .standard: return 3
        case .slower:   return 4
        case .natural:  return nil
        }
    }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .slower:   return "Slower"
        case .natural:  return "Natural"
        }
    }

    var summary: String {
        switch self {
        case .standard: return "3 seconds in, 3 seconds out, for about 10 seconds"
        case .slower:   return "4 seconds in, 4 seconds out, for about 10 seconds"
        case .natural:  return "Breathe at your own pace for 2 minutes, with no in and out cues"
        }
    }
}

// MARK: Phase

nonisolated enum BreathingPhase: Equatable, Sendable {
    case gettingReady
    case breatheIn(Int)        // cycle number, from 1
    case breatheOut(Int)
    case natural
    case finished

    var label: String {
        switch self {
        case .gettingReady: return "Get comfortable"
        case .breatheIn:    return "Breathe in"
        case .breatheOut:   return "Breathe out"
        case .natural:      return "Breathe naturally"
        case .finished:     return "Well done"
        }
    }

    /// A shape for each phase, so the phase never depends on colour alone.
    var symbol: String {
        switch self {
        case .gettingReady: return "circle.dotted"
        case .breatheIn:    return "arrow.up.circle"
        case .breatheOut:   return "arrow.down.circle"
        case .natural:      return "wind"
        case .finished:     return "checkmark.circle"
        }
    }
}

nonisolated struct BreathingWindow: Equatable, Sendable {
    let start: Double
    let end: Double
}

/// One spoken or VoiceOver cue, given `BreathingPlan.cueLeadSeconds` before its phase starts.
nonisolated struct BreathingCue: Equatable, Sendable {
    let t: Double
    let phase: BreathingPhase
    let phaseStart: Double
    let announcement: String
}

// MARK: Plan (the fixed timeline)

nonisolated struct BreathingPlan: Equatable, Sendable {
    /// "Get comfortable" before the first breath. With the microphone on, this is also where the room's quiet
    /// level is learned. Same length with or without the microphone.
    static let leadInSeconds = 3.0
    /// Joel, 2026-12-07: Standard and Slower last about 10 seconds of breathing (was 2 minutes). Always whole
    /// in-and-out breaths, the nearest number to 10 s, so a session never stops halfway through a breath:
    /// Standard 2 x 6 s = 12 s, Slower 1 x 8 s = 8 s.
    static let pacedSeconds = 10.0
    /// Natural keeps its own length: 2 minutes (it has no breaths to count; the 10-second rule is for the paced ones).
    static let naturalSeconds = 120.0
    /// Each phase is announced this long before it starts.
    static let cueLeadSeconds = 0.5
    /// Natural breathing has no phases, so activity is looked for in 4-second stretches instead.
    static let naturalWindowSeconds = 4.0
    /// Largest circle size, relative to its resting size.
    static let fullScale = 1.5

    let pace: BreathingPace

    var cycleSeconds: Double? { pace.phaseSeconds.map { $0 * 2 } }

    var cycles: Int? {
        guard let cycle = cycleSeconds else { return nil }
        return max(1, Int((Self.pacedSeconds / cycle).rounded()))
    }

    /// How many breath phases (Natural: 4 s stretches) the session has: Standard 4, Slower 2, Natural 30.
    var breathPhaseCount: Int {
        guard let cycles else { return Int((Self.naturalSeconds / Self.naturalWindowSeconds).rounded(.down)) }
        return cycles * 2
    }

    var totalSeconds: Double {
        guard let cycles, let cycle = cycleSeconds else { return Self.leadInSeconds + Self.naturalSeconds }
        return Self.leadInSeconds + Double(cycles) * cycle
    }

    func phase(at t: Double) -> BreathingPhase {
        guard t.isFinite, t >= Self.leadInSeconds else { return .gettingReady }
        guard t < totalSeconds else { return .finished }
        guard let half = pace.phaseSeconds, let cycle = cycleSeconds else { return .natural }
        let offset = t - Self.leadInSeconds
        let index = Int((offset / cycle).rounded(.down))
        let within = offset - Double(index) * cycle
        return within < half ? .breatheIn(index + 1) : .breatheOut(index + 1)
    }

    /// Where the phase holding `t` starts and ends. Finished runs to infinity.
    func phaseWindow(at t: Double) -> BreathingWindow {
        switch phase(at: t) {
        case .gettingReady:
            return BreathingWindow(start: 0, end: Self.leadInSeconds)
        case .natural:
            return BreathingWindow(start: Self.leadInSeconds, end: totalSeconds)
        case .finished:
            return BreathingWindow(start: totalSeconds, end: .infinity)
        case .breatheIn(let n):
            let start = cycleStart(n)
            return BreathingWindow(start: start, end: start + (pace.phaseSeconds ?? 0))
        case .breatheOut(let n):
            let start = cycleStart(n) + (pace.phaseSeconds ?? 0)
            return BreathingWindow(start: start, end: start + (pace.phaseSeconds ?? 0))
        }
    }

    private func cycleStart(_ n: Int) -> Double {
        Self.leadInSeconds + Double(n - 1) * (cycleSeconds ?? 0)
    }

    /// Whole seconds left in the phase, rounded up, so it never reads 0 while the phase is still running.
    func secondsLeftInPhase(at t: Double) -> Int {
        let window = phaseWindow(at: t)
        guard window.end.isFinite else { return 0 }
        return max(1, Int((window.end - max(0, t)).rounded(.up)))
    }

    /// Breathing time left, not counting the lead-in, so it starts at 0:12 (Standard), 0:08 (Slower) or 2:00 (Natural).
    func secondsLeftInSession(at t: Double) -> Int {
        guard t < totalSeconds else { return 0 }
        return max(1, Int((totalSeconds - max(Self.leadInSeconds, t)).rounded(.up)))
    }

    /// Every cue of the session, in order.
    var cues: [BreathingCue] {
        let lead = Self.cueLeadSeconds
        guard let half = pace.phaseSeconds, let cycles else {
            return [BreathingCue(t: Self.leadInSeconds - lead, phase: .natural, phaseStart: Self.leadInSeconds,
                                 announcement: "Breathe naturally, at your own pace")]
        }
        let seconds = Int(half)
        return (1...max(1, cycles)).flatMap { n -> [BreathingCue] in
            let start = cycleStart(n)
            return [BreathingCue(t: start - lead, phase: .breatheIn(n), phaseStart: start,
                                 announcement: "Breathe in, \(seconds) seconds"),
                    BreathingCue(t: start + half - lead, phase: .breatheOut(n), phaseStart: start + half,
                                 announcement: "Breathe out, \(seconds) seconds")]
        }
    }

    /// The cues due after `from` and up to and including `to`: each one comes back exactly once across ticks.
    func cues(after from: Double, through to: Double) -> [BreathingCue] {
        cues.filter { $0.t > from && $0.t <= to }
    }

    /// The stretch of time in which breathing activity is looked for; nil before the first breath and after
    /// the last one.
    func detectionWindow(at t: Double) -> BreathingWindow? {
        switch phase(at: t) {
        case .gettingReady, .finished:
            return nil
        case .breatheIn, .breatheOut:
            return phaseWindow(at: t)
        case .natural:
            let size = Self.naturalWindowSeconds
            let index = ((t - Self.leadInSeconds) / size).rounded(.down)
            let start = Self.leadInSeconds + index * size
            return BreathingWindow(start: start, end: min(start + size, totalSeconds))
        }
    }
}

// MARK: Clock

/// Time spent breathing. Paused time does not count.
nonisolated struct BreathingClock: Equatable, Sendable {
    private(set) var accumulated: Double = 0
    private(set) var runningSince: Date?

    var isRunning: Bool { runningSince != nil }

    /// Starts or resumes; does nothing if already running.
    mutating func start(at now: Date) {
        if runningSince == nil { runningSince = now }
    }

    mutating func pause(at now: Date) {
        guard let since = runningSince else { return }
        accumulated += max(0, now.timeIntervalSince(since))
        runningSince = nil
    }

    func elapsed(at now: Date) -> Double {
        guard let since = runningSince else { return accumulated }
        return accumulated + max(0, now.timeIntervalSince(since))
    }
}

// MARK: Display (what the screen and VoiceOver show)

nonisolated struct BreathingDisplay: Equatable, Sendable {
    let phase: BreathingPhase
    let label: String
    let symbol: String
    let countdown: Int
    /// The circle's size. Always 1 under Reduce Motion, and for natural breathing (nothing to pace).
    let circleScale: Double
    let accessibilityValue: String

    init(plan: BreathingPlan, elapsed t: Double, reduceMotion: Bool) {
        let phase = plan.phase(at: t)
        self.phase = phase
        label = phase.label
        symbol = phase.symbol
        countdown = plan.secondsLeftInPhase(at: t)
        if reduceMotion {
            circleScale = 1
        } else {
            let window = plan.phaseWindow(at: t)
            let length = window.end - window.start
            let progress = length.isFinite && length > 0 ? min(1, max(0, (t - window.start) / length)) : 0
            let eased = (1 - cos(Double.pi * progress)) / 2
            let growth = BreathingPlan.fullScale - 1
            switch phase {
            case .breatheIn:  circleScale = 1 + growth * eased
            case .breatheOut: circleScale = BreathingPlan.fullScale - growth * eased
            case .gettingReady, .natural, .finished: circleScale = 1
            }
        }
        accessibilityValue = phase == .finished
            ? phase.label
            : "\(phase.label), \(BreathingDisplay.spoken(seconds: countdown)) left"
    }

    /// "1 second", "3 seconds", "1 minute 57 seconds".
    static func spoken(seconds: Int) -> String {
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        guard seconds >= 60 else { return unit(seconds, "second") }
        let minutes = seconds / 60, rest = seconds % 60
        return rest == 0 ? unit(minutes, "minute") : "\(unit(minutes, "minute")) \(unit(rest, "second"))"
    }

    /// "1:57".
    static func clock(seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: Activity detector

/// Looks for breaths: sound that rises above the lead-in's quiet level (2× since 2026-12-07; quiet moments only since
/// 2026-12-08), stays up for `sustainSeconds`, and falls back, inside the phase (breath-shaped since 2026-12-11). It
/// only answers "was there breathing activity in this stretch?"; it never says what kind of breath it was.
///
/// Joel's device test, 2026-12-06: this used to ask for a NEW rise in each phase (MicBreathOnset.onset, which
/// times the start of a breath for the spike). Breathing in and straight out again keeps the sound above the
/// threshold from one phase into the next, so there was no new rise and the sign stayed off while he breathed.
/// Then any stretch of sound above the threshold that lasted `sustainSeconds` inside the phase counted.
///
/// Joel's iPhone 11 runs, 2026-12-11 (BreathDetectFixtures, numbers only): with him NOT breathing and a fan behind
/// him, a sound that rose 1.5 s into the last Breathe out and was still going when the session ended counted as
/// breathing, and so did the tail of the coach's voice, and the session counted. Level alone can't tell a breath from
/// a noise. A breath has a shape: it starts from the quiet, and it stops. So a phase now has breathing only when a
/// breath (`breaths(in:)`) ends inside it: a rise heard from a quiet moment, at least `sustainCount` values above the
/// threshold, and a fall back to the threshold. A hum that comes on and stays on, a noise still going when the phase
/// ends, or a sound whose start or end the coach's voice covered (it can't be told from the coach's own echo, or from
/// a noise that runs on) is not a breath. Known cost: a breath that starts or ends under a coach line and never dips
/// is missed; real breathing dips and rises again within a phase, which is what the device run showed.
///
/// Revision 2 (2026-12-11, Joel on the iPhone 11): one slow, gentle breath that follows the cue for the whole phase
/// ends just after it, so it counted for neither phase. A breath now belongs to the phase that holds its middle, if it
/// falls back within `fallGraceSeconds` of that phase's end, and needs 0.25 s above the threshold (was 0.3 s: his
/// gentle breath out over a fan, BreathDetectFixtures.breathingFanCoachOff). The silent runs still find nothing.
///
/// Revision 4 (2026-12-11, Joel's 22:40 runs, breathing in every phase): a breath in that runs straight into the
/// breath out is one sound; it now counts for both phases when each holds enough of it (`sharedPhaseShare`). The level
/// and the rise-and-fall shape are unchanged, so nothing new can count in a silent room.
nonisolated struct BreathingActivityDetector: Sendable {
    typealias Point = MicBreathEnvelopeFollower.Point

    /// How much recent sound is kept in memory (as 50 ms numbers, never sound).
    static let keepSeconds = 10.0
    /// How long the sound must stay above the threshold to count: 5 values of 50 ms. A breath lasts seconds;
    /// a tap on the phone or a knock lasts one or two values. Was 0.3 s until 2026-12-11 (revision 2): in Joel's 17:56
    /// run (gentle breaths, a fan behind him, BreathDetectFixtures.breathingFanCoachOff) the breath out of Breathe out 1
    /// was above the threshold for 0.25 s, so that phase was missed; none of the silent runs has a breath at 0.25 s.
    static let sustainSeconds = 0.25
    static var sustainCount: Int { Int((sustainSeconds / MicBreathEnvelope.windowSeconds).rounded()) }

    /// Joel's iPhone 11 test, 2026-12-07: the sign lit with nobody breathing. The spike's 1.2x (+1.6 dB) is inside
    /// the ordinary wander of a room's own sound (a cycling fan, traffic), learned from a 3 s lead-in, so the room
    /// alone crossed it (BreathingActivityDetectorTests: 25 of 40 phases for a cycling fan). Breathing now asks for
    /// twice the quiet level (+6 dB), which those rooms never reach; a soft breath near the phone does, and the
    /// spike's own device run found every breath above 2x. Breathing only: MicBreathOnset keeps 1.2x for the spike.
    static let thresholdMultiple: Float = 2

    /// The lowest quiet level used: -70 dB, the empty end of the spike's meter (the iPhone 11's quiet room was about
    /// -60 dB). A lead-in of pure digital silence would otherwise make any sound at all count.
    static let quietFloor: Float = 0.000_316

    let leadInSeconds: Double
    private var leadIn: [Point] = []
    private var recent: [Point] = []
    /// For each value in `recent` (same order), the room's background level just before it
    /// (`background(before:in:)`, over `heardValues`: since 2026-12-21 the values heard under the coach's lines too),
    /// worked out once when the value arrives so a breath found once is never lost later.
    private var backgrounds: [Float?] = []
    /// For each value in `recent` (same order), whether values were dropped for the coach just before it
    /// (`skipCoachValue()`). Always false with the coach off.
    private var followsCoach: [Bool] = []
    /// A value was dropped for the coach since the last value kept.
    private var coachSkipPending = false
    /// Every value heard in the last `keepSeconds`, the ones under the coach's lines too (`skipCoachValue(heard:)`). Used
    /// for the room's background only (`background(before:in:)`): never for a breath, the quiet level or `heard(in:)`.
    private var heardValues: [Point] = []
    /// Where the stretch the quiet level is learned from starts: 0 ("Get comfortable"), or the Resume after the
    /// microphone changed (`relearnQuietLevel(from:)`).
    private var leadInStart = 0.0
    /// While the quiet level is learned again, the end of that stretch: no level (so nothing judged or lit) before it.
    private var learningUntil: Double?

    init(leadInSeconds: Double) {
        self.leadInSeconds = leadInSeconds
    }

    /// Joel's iPhone 11 test of 175deb4, 2026-12-08: real breaths were missed, in some sessions all of them. People
    /// keep breathing during "Get comfortable", and the quiet level was the AVERAGE of the lead-in (the spike's
    /// MicBreathOnset.baseline), so a breath there raised it: one soft breath (3x the room) made it 2.7x the room,
    /// and 2x that is above the breaths themselves (BreathingActivityDetectorTests: 0 of 40 phases lit). Now the
    /// quiet level is the average of the lead-in's QUIET values only: those no more than `quietSpread` times its
    /// quietest moments (the value `quietReferenceShare` of the way up, so one odd dip can't set it). A room's own
    /// slow wander stays inside that spread, so a silent room gives the same level as before; a breath does not.
    static let quietReferenceShare = 0.05
    static let quietSpread: Float = 1.7

    /// The room's quiet level, from the lead-in only. nil until any lead-in value arrives, and while it is being
    /// learned again after a microphone change, until that stretch is over.
    var baseline: Float? {
        if let learningUntil, (recent.last?.t ?? -.infinity) < learningUntil { return nil }
        return Self.quietLevel(of: leadIn, from: leadInStart, leadInSeconds: leadInSeconds)
    }

    /// The average of the lead-in values (`start <= t < start + leadInSeconds`, numbers only) that are no more than
    /// `quietSpread` times the value `quietReferenceShare` of the way up from the quietest. nil when there are none.
    static func quietLevel(of points: [Point], from start: Double = 0, leadInSeconds: Double) -> Float? {
        let values = points.filter { $0.t >= start && $0.t < start + leadInSeconds && $0.envelope.isFinite }
            .map(\.envelope).sorted()
        guard !values.isEmpty else { return nil }
        let reference = values[Int((Double(values.count - 1) * quietReferenceShare).rounded())]
        let quiet = values.filter { $0 <= reference * quietSpread }
        guard !quiet.isEmpty else { return reference }
        return Float(quiet.reduce(0.0) { $0 + Double($1) } / Double(quiet.count))
    }

    /// The fan false positive, step 1 (Joel's 005428 run, 2026-12-12: Slower, a fan on, NOT breathing, counted 2 of 2).
    /// The quiet level from "Get comfortable" came from a few dips (0.000854) while the fan itself ran 0.0018 to
    /// 0.0038, so the threshold (0.0017) sat at the bottom of the fan's own wobble, and each wobble rose from a dip
    /// and fell back like a breath. A breath is still found by the same rise-and-fall rule over the "Get comfortable"
    /// threshold, but it must now ALSO be above twice the room's background for `sustainSeconds`: the background is the
    /// lowest `backgroundAverageSeconds` average of the `backgroundSeconds` before the sound rose (so a breath can't
    /// raise its own bar), and it only ever raises the bar (decision 11, lowering it, is still open). Breathing comes
    /// back to the quiet between breaths, so that lowest average stays at the quiet; a fan that never goes back down
    /// lifts it.
    /// Because it only adds a condition, it can only remove breaths, never find new ones: a first try that moved the
    /// rise-and-fall rule itself onto the raised bar cut a steady noise into breath-shaped pieces and lit the sign in
    /// two of Joel's silent device runs (silentFanStandard, silentSlower). Known limit: a fan whose own swing reaches
    /// twice its low point still looks like a breath to loudness alone (the synthetic fan of
    /// BreathAdaptiveQuietLevelTests, from about 0.0036 over a 0.0018 low).
    static let backgroundSeconds = 8.0
    /// The averaging stretch: 8 values. One dip (a single value) can't pull it down; the quiet between two breaths can,
    /// even when the coach's line has cut part of it (at 0.5 s, soft breaths with the coach on, 3x the room, lost their
    /// whole margin in BreathingRewardsTests; at 0.25 s a wobbling fan got through from a smaller swing).
    static let backgroundAverageSeconds = 0.4
    /// Less than this much sound before a value says nothing about the room: the background is left out.
    static let backgroundMinimumSeconds = 1.0

    /// The room's background level just before `t`: the lowest average of `backgroundAverageSeconds` of unbroken
    /// values (no dropped values inside) from the last `backgroundSeconds`. nil when fewer than
    /// `backgroundMinimumSeconds` of values were kept.
    static func background(before t: Double, in points: [Point]) -> Float? {
        let window = points.filter { $0.t >= t - backgroundSeconds && $0.t < t }
        let step = MicBreathEnvelope.windowSeconds
        guard Double(window.count) * step >= backgroundMinimumSeconds - 1e-9 else { return nil }
        let size = Int((backgroundAverageSeconds / step).rounded())
        guard size > 0, window.count >= size else { return nil }
        var lowest: Float?
        for end in (size - 1)..<window.count {
            let stretch = window[(end - size + 1)...end]
            guard stretch.allSatisfy({ $0.envelope.isFinite }) else { continue }
            let unbroken = zip(stretch.dropFirst(), stretch).allSatisfy { $0.t - $1.t <= gapSeconds }
            guard unbroken else { continue }
            let average = stretch.reduce(Float(0)) { $0 + $1.envelope } / Float(size)
            lowest = min(lowest ?? average, average)
        }
        return lowest
    }

    /// The level a value with this `background` must pass: `thresholdMultiple` times the louder of the "Get
    /// comfortable" quiet level (never below `quietFloor`) and the background. nil until the quiet level is known.
    private func threshold(over background: Float?) -> Float? {
        guard let baseline, baseline.isFinite else { return nil }
        var level = max(baseline, Self.quietFloor)
        if let background, background.isFinite { level = max(level, background) }
        return level * Self.thresholdMultiple
    }

    /// The level the newest value had to pass (read only, for the test-build CSV).
    var threshold: Float? { threshold(over: backgrounds.last ?? nil) }

    var keptCount: Int { recent.count }

    /// Decision 5 (Joel, 2026-12-12; revision 5): the microphone changed (wired headphones plugged in or out), so the
    /// quiet level learned in "Get comfortable" belongs to another microphone. Everything heard so far is dropped and
    /// the level is learned again from `t`, over `leadInSeconds`, the same way as the first time.
    mutating func relearnQuietLevel(from t: Double) {
        guard t.isFinite else { return }
        leadInStart = t
        learningUntil = t + leadInSeconds
        leadIn = []
        recent = []
        backgrounds = []
        followsCoach = []
        coachSkipPending = false
        heardValues = []
    }

    /// The session dropped a value because the coach may be speaking (coach on only; BreathingSessionModel.receive).
    /// The next value kept is then the first one after a coach stretch (`minimumHissAfterCoach`).
    ///
    /// Coach-on fix (Joel, 2026-12-21): `point` is what the microphone heard while the coach spoke. It never counts as a
    /// breath, but the room's background reads it (`heardValues`). The coach's voice can only add sound, so the quietest
    /// stretch heard under a coach line still says how quiet the room is. Before, the background read the kept values
    /// only, and with the coach on the quiet moments between breaths fall under the coach's lines (the coach speaks at
    /// the turns), so the background climbed to the breaths' own level: Joel's 23:57 Breathe out 2 (2026-12-13, hiss
    /// 0.48) cleared the "Get comfortable" bar for 15 values but not a background of 1.83x it. Reading more values can
    /// only lower the lowest average, so this can only lower the bar back towards the quiet level, never raise it.
    mutating func skipCoachValue(heard point: Point? = nil) {
        coachSkipPending = true
        if let point, point.t.isFinite { remember(point) }
    }

    /// Adds `point` to `heardValues` and forgets what is older than `keepSeconds`.
    private mutating func remember(_ point: Point) {
        heardValues.append(point)
        let cutoff = point.t - Self.keepSeconds
        if let first = heardValues.first, first.t < cutoff { heardValues.removeAll { $0.t < cutoff } }
    }

    /// `point.t` is on the session clock.
    mutating func add(_ point: Point) {
        guard point.t.isFinite else { return }
        if point.t >= leadInStart, point.t < leadInStart + leadInSeconds { leadIn.append(point) }
        backgrounds.append(Self.background(before: point.t, in: heardValues))
        remember(point)
        followsCoach.append(coachSkipPending)
        coachSkipPending = false
        recent.append(point)
        let cutoff = point.t - Self.keepSeconds
        if let first = recent.first, first.t < cutoff {
            followsCoach = zip(recent, followsCoach).filter { $0.0.t >= cutoff }.map(\.1)
            let kept = zip(recent, backgrounds).filter { $0.0.t >= cutoff }
            recent = kept.map(\.0)
            backgrounds = kept.map(\.1)
        }
    }

    /// A longer space between two kept values means values were dropped (the coach's voice): whatever was going on
    /// across it was not heard from its start.
    static var gapSeconds: Double { MicBreathEnvelope.windowSeconds * 1.5 }

    /// How long after its phase ends a breath that belongs to it may still fall back (revision 2, 2026-12-11). Joel on
    /// the iPhone 11: one slow, gentle breath that follows the cue lasts the whole phase and ends just after it; it
    /// used to count for neither phase. One second covers a late start and the loudness line's own fall.
    static let fallGraceSeconds = 1.0

    /// Revision 4 (Joel's 22:40 runs on the iPhone 11, build 52ceb45, breathing in every phase): a breath in that runs
    /// straight into the breath out, with no quiet between, is one sound to the detector, so it counted only for the
    /// phase holding its middle and the other phase was missed (3 of 4 twice). Such a sound also counts for the
    /// neighbouring phase when at least this share of that phase lies inside it (1 s of a 3 s phase), and only for
    /// the neighbour holding more of it: one sound counts for at most two phases. A short spill past the turn (a slow
    /// breath ending just after its phase) stays under it and counts once.
    static let sharedPhaseShare = 1.0 / 3.0

    /// Every whole breath in the kept values, as (rise, fall) times on the session clock. A breath is a run of at
    /// least `sustainCount` values above the threshold (`thresholdMultiple` times the quiet level, never less than
    /// `quietFloor`) that rose from a value at or below it and fell back to it, with no gap in between: a sound whose
    /// start or end the coach's voice covered (values dropped) can't be told from the coach's own echo or from a noise
    /// that runs on, and a hum that never falls is never a breath. Since step 1 of the fan fix (2026-12-12) it must
    /// also clear the room's background (`clearsBackground(from:to:)`), and since step 2 be hissy enough
    /// (`soundsLikeBreath(from:to:)`, `minimumHiss`).
    func breaths() -> [BreathingWindow] { scan().breaths }

    /// One pass over the kept values: the whole breaths, and when the sound still above the threshold at the newest
    /// value rose (nil when there is none). The rise and fall are judged against the "Get comfortable" threshold,
    /// exactly as before step 1, so nothing new can become breath-shaped.
    private func scan() -> (breaths: [BreathingWindow], openRise: Double?) {
        guard let threshold = threshold(over: nil) else { return ([], nil) }
        var found: [BreathingWindow] = []
        var quietHeard = false          // a value at or below the threshold, so a rise from here is heard from its start
        var rise: Int?                  // where in `recent` the sound going on rose
        var previous: Double?
        var underCoach = false          // coach on only: the sound going on was already going when a coach stretch ended
        for (index, point) in recent.enumerated() {
            if let previous, point.t - previous > Self.gapSeconds {
                // Coach on only: a breath heard from its start, still going when the coach's line began.
                // A sound that began under the coach's line (`underCoach`) is judged by its own hiss, as at its fall
                // (`minimumHissAfterCoach`): the coach's next line covers its fall, so this gap is where it ends.
                if let start = rise, followsCoach.indices.contains(index), followsCoach[index],
                   clearsBackground(from: start, to: index), hasHissyCore(from: start, to: index),
                   !underCoach || hissyEnoughAfterCoach(from: start, to: index) {
                    found.append(BreathingWindow(start: recent[start].t, end: previous + MicBreathEnvelope.windowSeconds))
                }
                quietHeard = false
                rise = nil
                underCoach = false
            }
            previous = point.t
            if point.envelope.isFinite && point.envelope > threshold {
                if followsCoach.indices.contains(index), followsCoach[index] {
                    rise = index                                   // it began under the coach's line
                    underCoach = true
                }
                guard quietHeard || underCoach else { continue }   // its start was not heard
                if rise == nil { rise = index }
            } else {
                if let start = rise, clearsBackground(from: start, to: index), soundsLikeBreath(from: start, to: index),
                   !underCoach || hissyEnoughAfterCoach(from: start, to: index) {
                    found.append(BreathingWindow(start: recent[start].t, end: point.t))
                }
                rise = nil
                underCoach = false
                quietHeard = point.envelope.isFinite
            }
        }
        return (found, rise.map { recent[$0].t })
    }

    /// Whether the sound from `recent[start]` up to (not including) `recent[end]` has at least `sustainCount` values
    /// above the threshold over the background just before it rose (step 1, 2026-12-12). Before step 1 the same count
    /// was taken over the "Get comfortable" threshold; the background can only raise that bar.
    private func clearsBackground(from start: Int, to end: Int) -> Bool {
        guard start < end, recent.indices.contains(start), end <= recent.count, backgrounds.indices.contains(start),
              let bar = threshold(over: backgrounds[start]) else { return false }
        return recent[start..<end].filter { $0.envelope.isFinite && $0.envelope > bar }.count >= Self.sustainCount
    }

    /// The fan false positive, step 2 (Joel's 04:10 run, 2026-12-12: Standard, a fan ON, NOT breathing, counted 2 of 4).
    /// Between two bursts the room was as quiet as with the fan off, and each burst (about 2 s, up to 17x the quiet
    /// level, 7.65 s apart, like an oscillating fan's air sweeping over the microphone) rose from that quiet and fell
    /// back, so it passed the rise-and-fall rule, the room background (step 1) and the 1 s allowance. Its hiss gave it
    /// away: 0.007 to 0.024 for each whole sound, where the quiet room's own hiss is about 0.06 to 0.1. A breath is a
    /// hiss (decision 6); air on the microphone is low rumble. So a breath must now also have a whole-sound hiss
    /// (`hiss(of:)`) of at least this. Like step 1 it only adds a condition: it can remove breaths, never find new ones.
    /// PROVISIONAL: no breathing run with hiss values exists yet, so this is set from the fan's sounds only (1.45x above
    /// the hissiest of them, 0.024; about half the quiet room's hiss). A breath out aimed at the microphone may itself
    /// rumble and be dropped; Joel's next breathing run on this build must confirm or move it. The value depends on the
    /// microphone's sample rate (set from the iPhone 11's built-in microphone).
    static let minimumHiss: Float = 0.035

    /// How hissy a whole sound is: each value's hiss weighted by its loudness (rms squared), so the loud part of the
    /// sound decides and its quiet edges (mostly the room) barely count. nil when no value in it has a hiss measured
    /// (`MicBreathEnvelope.hiss` gives 0 when it can't measure; runs recorded before the hiss column, and the
    /// synthetic tests, have 0 throughout).
    static func hiss(of points: ArraySlice<Point>) -> Float? {
        var energy = 0.0, hissyEnergy = 0.0
        for point in points where point.hiss.isFinite && point.hiss > 0 && point.rms.isFinite {
            let loudness = Double(point.rms) * Double(point.rms)
            energy += loudness
            hissyEnergy += loudness * Double(point.hiss) * Double(point.hiss)
        }
        guard energy > 0 else { return nil }
        return Float((hissyEnergy / energy).squareRoot())
    }

    /// Whether the sound from `recent[start]` up to (not including) `recent[end]` is hissy enough to be a breath
    /// (`minimumHiss`, step 2). A sound with no hiss measured is judged by loudness only, as before step 2.
    private func soundsLikeBreath(from start: Int, to end: Int) -> Bool {
        guard start < end, recent.indices.contains(start), end <= recent.count else { return false }
        guard let hiss = Self.hiss(of: recent[start..<end]) else { return true }
        return hiss >= Self.minimumHiss
    }

    /// Coach on only (Joel's coach-on runs, 2026-12-13: three he BREATHED in, none counted). His breath in starts on the
    /// cue, under the coach's line, so when the coach's stretch ends the breath is already going: it was never heard
    /// rising from the quiet, and until now could not count, however breath-like. A sound already above the threshold
    /// at the first value after a coach stretch now counts when it falls back like any breath (`sustainCount` over the
    /// bar, the room's background, `minimumHiss`) AND its whole-sound hiss (`hiss(of:)`) is at least this. The coach's
    /// own voice is low (about 0.01 to 0.05 in those runs), as is a fan (0.004 to 0.03); the sounds this lets through in
    /// Joel's runs are 0.26 to 0.58, like his breaths in with the coach off (0.45 to 0.53). Any bar from 0.1 to 0.25 gave
    /// the same results on all of his coach-on runs; 0.2 sits between the less breath-like sounds right after the coach
    /// (0.07 to 0.13, 00:51-01:03 runs) and the lowest sound it lets through (0.26). A sound with no hiss measured never
    /// counts this way (as before). With the coach off it never applies.
    static let minimumHissAfterCoach: Float = 0.2

    /// Whether the sound from `recent[start]` up to (not including) `recent[end]`, which began under the coach's line, is
    /// hissy enough to be a breath: a whole-sound hiss of `minimumHissAfterCoach`, or (coach-on fix, Joel, 2026-12-21) a
    /// hissy core of its own (`hasOwnHissyCore(from:to:)`).
    ///
    /// Joel's 12-21 run 152708 (speaker, coach on, breathing): Breathe out 1 began under the coach's "Breathe out". Its
    /// first part was breath-like (0.21), its louder last part a low rumble (0.08, breath air on the microphone), so its
    /// whole-sound hiss, weighted by loudness, was 0.12 and it was missed; his 23:57 Breathe out 1 (0.08) the same. Both
    /// have a hissy core (18 and 19 values of at least `hissyCoreHiss`). The coach's own voice and a fan's air are low
    /// hiss (the loud values of the coach's lines on Joel's iPhone 11: hiss 0.01 to 0.08, none of 112 at 0.1), so they
    /// have none. Only adds breaths, and only with the coach on.
    private func hissyEnoughAfterCoach(from start: Int, to end: Int) -> Bool {
        guard start < end, recent.indices.contains(start), end <= recent.count,
              let hiss = Self.hiss(of: recent[start..<end]) else { return false }
        return hiss >= Self.minimumHissAfterCoach || hasOwnHissyCore(from: start, to: end)
    }

    /// Whether the sound from `recent[start]` up to (not including) `recent[end]` has at least `sustainCount` values with
    /// a hiss of at least `hissyCoreHiss` that are louder than the quiet level themselves (`rms`, not the smoothed
    /// `envelope`). Just after a loud coach line the smoothed loudness is still falling for a few values while each
    /// value's own sound is only the room, whose own hiss (0.06 to 0.1 on the iPhone 11) can reach `hissyCoreHiss`: that
    /// is the smoothing's memory of the coach, not a breath (BreathCoachOnFixDecember21Tests, BreathAudioPathTests).
    private func hasOwnHissyCore(from start: Int, to end: Int) -> Bool {
        guard start < end, recent.indices.contains(start), end <= recent.count,
              let baseline, baseline.isFinite else { return false }
        let room = max(baseline, Self.quietFloor)
        return recent[start..<end].filter {
            $0.hiss.isFinite && $0.hiss >= Self.hissyCoreHiss && $0.rms.isFinite && $0.rms > room
        }.count >= Self.sustainCount
    }

    /// Coach on only (Joel's 05:09:44 run, 2026-12-13, breathing, speaker, fan on: 1 of 4). His breath in rose from
    /// the quiet at 4.3 s and was still going at 5.5 s when the next coach line began, so it never fell back where the
    /// app could hear it and was dropped. Its loudest part (5.2-5.5 s) was low rumble (hiss 0.01, air on the
    /// microphone), so even had it been heard falling, its whole-sound hiss (about 0.03) is under `minimumHiss`. A sound
    /// heard from its start and still going when a coach stretch begins now counts as a breath ending there when it has
    /// `sustainCount` values over the bar (the room's background) and at least `sustainCount` values with a hiss of at
    /// least this: a hissy core of a quarter second. That breath has 14; a fan burst or the coach's voice has none.
    /// Any value from 0.08 to 0.15 gave the same results on all of Joel's runs (only this phase changed). With the
    /// coach off it never applies.
    static let hissyCoreHiss: Float = 0.1

    /// Whether the sound from `recent[start]` up to (not including) `recent[end]` has at least `sustainCount` values
    /// with a hiss of at least `hissyCoreHiss`.
    private func hasHissyCore(from start: Int, to end: Int) -> Bool {
        guard start < end, recent.indices.contains(start), end <= recent.count else { return false }
        return recent[start..<end].filter { $0.hiss.isFinite && $0.hiss >= Self.hissyCoreHiss }.count >= Self.sustainCount
    }

    /// The breaths that belong to `window`. A breath belongs to the phase holding its middle, if it has at least
    /// `sustainCount` of its values inside that phase and fell back no later than `fallGraceSeconds` after it (so a sound
    /// mostly in the previous phase can't count there; and a short one across the turn needs its own 0.25 s inside:
    /// BreathingActivityDetectorTests.aBusierRoomRarelyLightsTheSign lit one more stretch in 30 without it). Until
    /// 2026-12-11 (revision 2) a breath had to END inside the window, so one slow breath that ran past the phase end
    /// counted for neither phase. Since revision 4 it also belongs to ONE neighbouring phase, the one holding more of it,
    /// if at least `sharedPhaseShare` of that phase lies inside it: a breath in straight into the breath out. Phases
    /// are the same length, back to back, so the neighbours are `window` moved by its own length.
    func breaths(in window: BreathingWindow) -> [BreathingWindow] {
        let length = window.end - window.start
        guard length.isFinite, length > 0 else { return [] }
        func shifted(_ steps: Double) -> BreathingWindow {
            BreathingWindow(start: window.start + steps * length, end: window.end + steps * length)
        }
        return breaths().filter { breath in
            let middle = (breath.start + breath.end) / 2
            let steps = ((middle - window.start) / length).rounded(.down)  // 0: its middle is in this window
            guard steps.isFinite, abs(steps) <= 1 else { return false }
            let home = shifted(steps)
            guard breath.end <= home.end + Self.fallGraceSeconds,
                  valueCount(of: breath, in: home) >= Self.sustainCount else { return false }
            if steps == 0 { return true }
            let mine = valueCount(of: breath, in: window)
            let rival = valueCount(of: breath, in: shifted(2 * steps))     // home's other neighbour
            return Double(mine) * MicBreathEnvelope.windowSeconds >= length * Self.sharedPhaseShare && mine >= rival
        }
    }

    /// How many kept values of `breath` are inside `window`.
    private func valueCount(of breath: BreathingWindow, in window: BreathingWindow) -> Int {
        let from = max(breath.start, window.start), to = min(breath.end, window.end)
        guard from < to else { return 0 }
        return recent.filter { $0.t >= from && $0.t < to }.count
    }

    /// True when a breath (`breaths(in:)`) belongs to the window.
    func activityDetected(in window: BreathingWindow) -> Bool {
        !breaths(in: window).isEmpty
    }

    /// Whether `window` (already ended) can be judged at `t`: nothing still going could become a breath for it. A
    /// sound that rose (heard from its start) before the window ended and has not fallen yet may still be one, until
    /// `fallGraceSeconds` after the window; or, if at least `sharedPhaseShare` of the window is inside it (a breath in
    /// running straight into the breath out, revision 4), until the NEXT phase is over plus `fallGraceSeconds`. A
    /// window that already has a breath is settled: nothing can take it away.
    func isSettled(_ window: BreathingWindow, at t: Double) -> Bool {
        guard t >= window.end else { return false }
        let length = window.end - window.start
        if t >= window.end + length + Self.fallGraceSeconds { return true }
        if activityDetected(in: window) { return true }
        guard let rise = openRise(), rise < window.end else { return true }
        let inside = Double(valueCount(of: BreathingWindow(start: rise, end: t), in: window))
            * MicBreathEnvelope.windowSeconds
        if inside >= length * Self.sharedPhaseShare { return false }
        return t >= window.end + Self.fallGraceSeconds
    }

    /// When the sound still above the threshold at the newest value rose (heard from its start); nil when there is
    /// none.
    private func openRise() -> Double? { scan().openRise }

    /// How much of a window must have been listened to for it to be judged. Joel's iPhone 11 run, 2026-12-10: the
    /// coach's first two lines are long ("Breathe in, 3 seconds"), and what the microphone hears while the coach
    /// speaks is dropped, so most of the first Breathe in and Breathe out was never listened to; a breath in that
    /// part brought "not detected". Listened-to values are the only ones kept, so their count is the listening time.
    static let heardShare = 0.5

    /// True when there is something to judge in the window: the quiet level is known and at least `heardShare` of
    /// the window was listened to. Reads only (Option A, 2026-12-08: which phases count towards completion).
    func heard(in window: BreathingWindow) -> Bool {
        guard let baseline, baseline.isFinite else { return false }
        let length = window.end - window.start
        guard length.isFinite, length > 0 else { return false }
        let listened = Double(recent.filter { $0.t >= window.start && $0.t < window.end }.count)
            * MicBreathEnvelope.windowSeconds
        return listened >= length * Self.heardShare
    }

    /// How long the sign stays on after a breath ends (Joel, 2026-12-07: it must clear when breathing stops). Was
    /// 0.5 s while the sign lit during the sound; since 2026-12-11 it lights only once a breath has ended, so 1 s, long
    /// enough to be seen.
    static let holdSeconds = 1.0

    /// The sign: true from the end of a breath (`breaths()`) inside the window until `holdSeconds` later. A sound
    /// still going may be noise (Joel, 2026-12-11: only breathing may light it), so the sign waits for the fall. Each
    /// phase starts clear. Since revision 2 the breath may have started in the phase before (one slow breath that
    /// runs past the cue): it ends here, so it lights here.
    ///
    /// Decision 13 (b) (Joel, 2026-12-12; revision 5): the sign lit for ANY breath-shaped sound that ended in the
    /// phase, even one that counts for no phase, so it could be seen with nothing counted. It now lights only for a
    /// breath that counts (`breaths(in:)`): for this phase, or for the phase just before (a slow breath that ends just
    /// after its cue counts there). "Get comfortable" is never judged, so a sound from it never lights the sign.
    func isActive(in window: BreathingWindow, at t: Double) -> Bool {
        countingBreaths(in: window, at: t).contains { $0.end >= window.start && $0.end >= t - Self.holdSeconds }
    }

    /// The breaths found by `t` that count for `window` or for the phase just before it (`breaths(in:)`): the ones that
    /// may light the sign while `window` is the current phase. "Get comfortable" is never judged, so a sound from it is
    /// never one. Since 2026-12-21 (Joel's 231402, a fan on: "sometimes it detects, sometimes not") the session lights
    /// the sign for each of them from the moment it is first found (`BreathingSessionModel.refreshActivity()`).
    func countingBreaths(in window: BreathingWindow, at t: Double) -> [BreathingWindow] {
        guard t.isFinite else { return [] }
        let length = window.end - window.start
        guard length.isFinite, length > 0 else { return [] }
        var counting = breaths(in: window)
        let previous = BreathingWindow(start: window.start - length, end: window.start)
        if previous.start >= leadInSeconds - 1e-9 { counting += breaths(in: previous) }
        return counting.filter { $0.end <= t }
    }
}

// MARK: Streak (restored from round 3, 2026-12-08)

/// The breathing streak: one completed session per calendar day; the next day adds one; a missed day starts again
/// at 1. Ported from round 3 (fix/breathing-voice-round-3, ContentView.swift) unchanged. Separate from the mood
/// check-in streak (StreakManager, mm_ keys), which it never reads or writes. Stored on the device only, as four plain
/// UserDefaults values under keys of its own (three Ints and a "yyyy-MM-dd" String): no Codable data, and no key
/// that main or any shipped build has ever used.
nonisolated enum BreathingStreak {

    nonisolated struct State: Equatable, Sendable {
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

    /// The streak to show: still alive if the last session was today or yesterday.
    static func displayed(_ state: State, on date: Date, calendar: Calendar = .current) -> Int {
        guard let gap = daysSinceLast(state, on: date, calendar: calendar), (0...1).contains(gap) else { return 0 }
        return state.current
    }

    /// The milestone reached by this session, if it reached one just now.
    static func newMilestone(before: State, after: State) -> Int? {
        after != before && milestones.contains(after.current) ? after.current : nil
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

// MARK: Copy

nonisolated enum BreathingCopy {
    static let title = "Paced Breathing"
    static let intro = "Breathe gently, in a way that feels comfortable. Follow the circle, or choose Natural to breathe at your own pace."
    static let safety = "You can stop at any time. If you feel dizzy or light-headed, stop and breathe normally."
    static let ready = "Ready"
    static let paused = "Paused"
    /// Decision 14: under the circle while paused because the microphone changed. The 3 seconds is the lead-in
    /// (`BreathingPlan.leadInSeconds`) the quiet level is learned over on Resume.
    static let micChanged = "Your microphone changed. When you resume, Jabe will listen to the room for 3 seconds first."
    static let finishedDetail = "You took a moment for yourself."
    /// The circle's title when a session with detection on ran to the end but did not count (Option A, 2026-12-08),
    /// in place of "Well done". `notCounted` shows under the circle (since 2026-12-11; was the not-detected message).
    static let sessionEnded = "Session ended"
    /// A session with detection on that did not count (Joel, 2026-12-11, his exact words): in a pop-up when it ends,
    /// and under the circle on the finished screen, in place of the not-detected message.
    static let notCounted = "This one didn't count, because we didn't hear you breathe during the activity. Finish a session with breathing and your streak will count."

    static let micToggleTitle = "Breathing activity detection"
    static let micToggleDetail = "Optional. Uses the microphone to show a small sign when it notices breathing. The timer is the same either way."
    /// Where the phone goes for detection (Joel, 2026-12-11): near the face, never on the body. The iPhone's main
    /// microphone is on its bottom edge. Shown under the detection switch while it is on.
    static let micPlacement = "Keep your iPhone about 20 to 30 cm from your face, screen up, with its bottom edge toward you."
    static let explainerTitle = "Use the microphone?"
    static let explainerBody = "Jabe can listen for the sound of breathing and show a small sign when it notices breathing activity. The timer and the exercise stay the same either way.\n\nSound is processed on your iPhone only. It is never saved or sent. The microphone turns off when you pause or end."
    static let explainerContinue = "Continue"
    static let explainerNotNow = "Not now"

    static let micOn = "Microphone on"
    static let micTurnOff = "Turn off"
    static let detected = "Breathing activity detected"
    /// Joel's exact words, 2026-12-07. On screen only, under the circle, after a Breathe in or Breathe out phase in
    /// which detection noticed nothing (BreathingSessionModel.breathNotDetected). Never a cue, never announced, never
    /// said by the coach. This is Joel's own exception to the older "never say a breath was missed" rule above.
    static let notDetected = "Sorry, your breathing was not detected properly, please try again."
    static let deniedNotice = "Microphone access is off, so Breathing uses the timer only. You can turn it on in Settings, under Jabe, then Microphone."
    static let unavailableNotice = "The microphone isn't available right now, so Breathing uses the timer only."
    static let openSettings = "Open Settings"

    static let soundToggleTitle = "Cue sound"
    static let soundToggleDetail = "A soft sound with each cue, in your headphones. Not used while breathing activity detection is on."

    /// The airflow figure's phase label, shown with the still arrows under Reduce Motion (BreathingAirflow).
    static let airflowIn = "Breathe in through your nose"
    static let airflowOut = "Breathe out through your mouth"

    /// The streak line on the setup and finished screens, as in round 3.
    static func streakLine(days: Int, badge: Int?) -> String {
        let base = days > 0 ? "🔥 \(days)-day breathing streak" : "🔥 Start your breathing streak today"
        return badge.map { base + " · 🏅 \($0)-day badge" } ?? base
    }

    /// The milestone badge on the finished screen (Joel, 2026-12-08), for BreathingStreak.milestones only.
    static func milestoneBadge(_ days: Int) -> String { "\(days)-day badge" }
    static func milestoneLine(_ days: Int) -> String { "\(days) days of breathing in a row" }

    /// The before-and-after mood check (Joel, 2026-12-08). Optional; the answers are never saved.
    static let moodBeforeQuestion = "How do you feel right now?"
    static let moodAfterQuestion = "How do you feel now?"
    static let moodHint = "Optional. Your answer stays on this screen and is not saved."

    /// Everything the user can read or hear about the breathing and the microphone (BreathingCopyTests).
    static var all: [String] {
        [title, intro, safety, ready, paused, finishedDetail, micToggleTitle, micToggleDetail, explainerTitle,
         explainerBody, explainerContinue, explainerNotNow, micOn, micTurnOff, detected, notDetected, deniedNotice,
         unavailableNotice, openSettings, soundToggleTitle, soundToggleDetail, airflowIn, airflowOut,
         moodBeforeQuestion, moodAfterQuestion, moodHint, sessionEnded, notCounted, micPlacement]
        + BreathingStreak.milestones.flatMap { [milestoneBadge($0), milestoneLine($0)] }
        + BreathingMoodChange.allCases.map(\.line)
    }
}

// MARK: Mood change (Joel, 2026-12-08)

/// How the mood the user picked after a session compares with the one picked before, on the app's mood scale
/// (MoodType.score, the mood chart's 1-5: Happy 5, Neutral 3, Sad 2, Anxious 2, Angry 1). The words only repeat
/// what the user said about how they feel; they never say the breathing caused it or claim anything about the body.
nonisolated enum BreathingMoodChange: CaseIterable, Equatable, Sendable {
    case better, aLittleBetter, same, different, aLittleLower, lower

    @MainActor static func between(_ before: MoodType, _ after: MoodType) -> BreathingMoodChange {
        switch after.score - before.score {
        case 2...:  return .better
        case 1:     return .aLittleBetter
        case 0:     return before == after ? .same : .different
        case -1:    return .aLittleLower
        default:    return .lower
        }
    }

    var line: String {
        switch self {
        case .better:        return "You feel better and calmer than before."
        case .aLittleBetter: return "You feel a little better and calmer than before."
        case .same:          return "You feel about the same as before."
        case .different:     return "You feel different from before."
        case .aLittleLower:  return "You feel a little lower than before. That's okay."
        case .lower:         return "You feel lower than before. That's okay."
        }
    }
}

// MARK: Microphone and permission (injectable for tests)

nonisolated enum BreathingMicPermission: Sendable { case undetermined, denied, granted }

@MainActor
protocol BreathingMicPermissionProviding: AnyObject {
    var current: BreathingMicPermission { get }
    /// Shows the system prompt (only ever after the user chose detection and read the explanation).
    func request() async -> Bool
}

@MainActor
protocol BreathingMicrophoneControlling: AnyObject {
    /// `onPoints` runs on the audio thread with each buffer's 50 ms values; t is seconds from this start.
    func start(onPoints: @escaping @Sendable ([MicBreathEnvelopeFollower.Point]) -> Void) throws
    func stop()
}

final class SystemBreathingMicPermission: BreathingMicPermissionProviding {
    var current: BreathingMicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:      return .granted
        case .denied:       return .denied
        case .undetermined: return .undetermined
        @unknown default:   return .undetermined
        }
    }

    func request() async -> Bool { await AVAudioApplication.requestRecordPermission() }
}

final class SystemBreathingMicrophone: BreathingMicrophoneControlling {
    /// True while the microphone holds the audio session; the coach then speaks through it (BreathingCoach).
    private(set) static var isRunning = false

    private let microphone = MicBreathMicrophone()
    private var running = false

    func start(onPoints: @escaping @Sendable ([MicBreathEnvelopeFollower.Point]) -> Void) throws {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        // Same mode as the device-tested spike: measurement mode turns off automatic volume, so a rise in sound is a
        // real rise. Play-and-record (option B, 2026-12-08) so the coach can speak while the microphone listens:
        // out of the loudspeaker, not the earpiece, and to Bluetooth headphones without taking their microphone.
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        do {
            try microphone.start { points, _ in onPoints(points) }
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        running = true
        Self.isRunning = true
    }

    func stop() {
        guard running else { return }
        running = false
        Self.isRunning = false
        microphone.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: Cue sound (timer mode only, headphones only)
// Joel, option A, 2026-12-05. An optional soft sound with each cue. It plays only when the user turned it on,
// the microphone is NOT in use (so the speaker can never feed the microphone), and headphones are connected
// (wired or Bluetooth, read from the audio session's current route). Otherwise it stays silent and the screen
// says nothing about it. No sound file ships yet: the source is a placeholder until Joel picks a licensed or
// generated one.

nonisolated enum BreathingSound {
    /// The one on-device setting (UserDefaults Bool, absent = off).
    static let defaultsKey = "breathingCueSoundOn"

    /// THE SWITCH. False until a licensed or generated sound source is added to the app. While false, the
    /// "Cue sound" option is hidden in App Store builds and the player is a placeholder that plays nothing.
    static let sourceReady = false

    /// Whether the Breathing screen shows the "Cue sound" switch. In test builds only, the launch argument
    /// `-jabeBreathingSoundPreview` shows it before a source exists, for screenshots; compiled out of Release.
    static var optionVisible: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-jabeBreathingSoundPreview") { return true }
        #endif
        return sourceReady
    }

    static func shouldPlay(soundOn: Bool, micAssistOn: Bool, headphonesConnected: Bool) -> Bool {
        soundOn && !micAssistOn && headphonesConnected
    }

    /// Outputs that count as headphones.
    static let headphonePorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]

    @MainActor static func makePlayer() -> BreathingSoundPlaying { PlaceholderBreathingSoundPlayer() }
}

@MainActor
protocol BreathingAudioRouteProviding: AnyObject {
    var headphonesConnected: Bool { get }
    /// The microphone in use, as the system's id for it (decision 5); nil when there is none. Never sound.
    var inputPortID: String? { get }
}

@MainActor
protocol BreathingSoundPlaying: AnyObject {
    func play(_ cue: BreathingCue)
}

final class SystemBreathingAudioRoute: BreathingAudioRouteProviding {
    var headphonesConnected: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { BreathingSound.headphonePorts.contains($0.portType) }
    }

    var inputPortID: String? { AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid }
}

/// Placeholder sound source: plays nothing. Replace once Joel picks a licensed or generated sound, then set
/// `BreathingSound.sourceReady` to true.
final class PlaceholderBreathingSoundPlayer: BreathingSoundPlaying {
    func play(_ cue: BreathingCue) {}
}

// MARK: Session model

final class BreathingSessionModel: ObservableObject {
    enum Status: Equatable { case setup, running, paused, finished }
    enum MicNotice: Equatable { case denied, unavailable }

    /// The first 50 ms values after the microphone starts are skipped: the smoothing climbs from zero there,
    /// which could look like a rise.
    static let micWarmupSeconds = 0.25
    /// Option B (2026-12-08): the coach speaks while the microphone listens, so the microphone hears the coach. From
    /// the coach's line starting until this long after it ends (the smoothing's fall and the room's echo), what the
    /// microphone hears is ignored: it never lights the sign and never counts towards the quiet level.
    static let coachEchoSeconds = 0.4

    @Published var pace: BreathingPace = .standard
    @Published var showMicExplainer = false
    @Published private(set) var micAssistOn = false
    @Published private(set) var micNotice: MicNotice?
    @Published private(set) var status: Status = .setup
    /// Decision 14: the session is paused because the input microphone changed (not a call or a manual Pause), and
    /// the microphone is still not the one the quiet level came from, so Resume will learn the level again.
    @Published private(set) var micChangedWhilePaused = false
    /// This pause began with a microphone change (stays set until Resume or end; the line above follows the route).
    private var pausedByMicChange = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var micActive = false
    @Published private(set) var activityDetected = false
    /// "Sorry, your breathing was not detected properly, please try again." (BreathingCopy.notDetected). True from
    /// the end of a Breathe in or Breathe out phase that the microphone heard from its start, with detection on, in
    /// which no breathing activity was noticed. False again as soon as activity is noticed, and on Pause, End, Start,
    /// or detection off. At the end of the session it is false, unless the session did not count (Option A, below),
    /// at any pace: then it stays true (since 2026-12-11 the finished screen shows BreathingCopy.notCounted for it).
    @Published private(set) var breathNotDetected = false

    // Completion (Joel, Option A, 2026-12-08). With detection on, a session that runs to the end counts only if
    // breathing was noticed in at least half of the breath phases the microphone heard. Since 2026-12-11 (Joel: a
    // session he did not breathe in must not complete) also only if at least one phase was heard.
    /// The share of heard breath phases that must have breathing. Half, rounded up: Standard 2 of 4, Slower 1 of 2,
    /// Natural 15 of its 30 four-second stretches. Half because the detector does miss some real, soft breaths (Joel's
    /// iPhone 11 runs), so asking for every phase would turn away people who did breathe; while a silent session
    /// (0) or one with a single breath in four does not count.
    static let completionShare = 0.5
    /// Breath phases (Breathe in / Breathe out; Natural: its 4 s stretches) the microphone heard from their start with
    /// sound arriving, this session, and how many of them had breathing activity.
    @Published private(set) var heardPhases = 0
    @Published private(set) var phasesWithBreathing = 0
    /// Whether the session that just finished counts (streak, badge, "Well done", closing line, mood question).
    /// Always true with detection off. With detection on, false when the microphone gave nothing to judge.
    @Published private(set) var sessionCounted = true
    /// The pop-up (BreathingCopy.notCounted) for a session that did not count (Joel, 2026-12-11). Set when such a
    /// session ends; the pop-up's OK sets it back. Cleared on Start and End.
    @Published var showNotCountedNotice = false

    /// Joel, 2026-12-11 (his 19:14 run counted on 1 breath, because the coach covered the first cycle and only 2 of 4
    /// phases were heard): at least half of ALL the breath phases, and at least `minimumPhasesWithBreathing`. Phases
    /// the microphone could not hear count as phases without breathing. Until then it was half of the HEARD phases.
    static let minimumPhasesWithBreathing = 2
    static func counts(breathPhases: Int, withBreathing breathing: Int) -> Bool {
        let half = Int((Double(breathPhases) * completionShare).rounded(.up))
        return breathPhases > 0 && breathing >= max(minimumPhasesWithBreathing, half)
    }

    /// The big word in the circle on the finished screen: "Well done" only for a session that counts.
    var finishTitle: String { sessionCounted ? BreathingPhase.finished.label : BreathingCopy.sessionEnded }

    /// Decision 12 (Joel, 2026-12-12; his 22:40:47 run): the last breath out often ends just after the timer (there
    /// by 0.05 s), and phases 1 to 3 already get `BreathingActivityDetector.fallGraceSeconds` for that. So with the
    /// microphone on, when the timer ends while a phase is still waiting for a sound that may be its breath, the
    /// session stays open (this is true) for up to that 1 s more, and only then shows "Well done" or "Session ended".
    /// The timer, the cues and the circle's clock do not move during it.
    @Published private(set) var awaitingLastBreath = false
    /// The time the circle's word and number are drawn for: while waiting for the last breath, the last phase (never
    /// "Well done" before the session is judged).
    var displayElapsed: Double {
        guard awaitingLastBreath else { return elapsed }
        return max(BreathingPlan.leadInSeconds, plan.totalSeconds - MicBreathEnvelope.windowSeconds)
    }
    @Published private(set) var plan = BreathingPlan(pace: .standard)
    /// The breathing streak (BreathingStreak), read from the device on open and saved when a session completes.
    @Published private(set) var streak: BreathingStreak.State
    /// The milestone (7, 14, 21, 30 days) the session just finished reached, shown as a badge on the finished
    /// screen; nil otherwise.
    @Published private(set) var newBadge: Int?

    /// The before-and-after mood check (Joel, 2026-12-08). Kept in memory while the screen is open; never saved.
    @Published private(set) var moodBefore: MoodType?
    @Published private(set) var moodAfter: MoodType?
    /// The app's moods, in the journal's order.
    static let moodChoices: [MoodType] = [.happy, .neutral, .sad, .anxious, .angry]
    /// "How do you feel right now?" is on the setup screen.
    var asksMoodBefore: Bool { status == .setup }
    /// "How do you feel now?" is on the finished screen, when the user answered before the session.
    /// Not after a session that did not count (Option A).
    var asksMoodAfter: Bool { status == .finished && sessionCounted && moodBefore != nil }
    /// The line under the after question, once both are answered.
    var moodChange: BreathingMoodChange? {
        guard let moodBefore, let moodAfter else { return nil }
        return BreathingMoodChange.between(moodBefore, moodAfter)
    }
    /// The streak to show now: 0 once a day has been missed.
    var streakDays: Int { BreathingStreak.displayed(streak, on: now()) }
    /// The optional cue sound (BreathingSound). Saved on the device as one Bool.
    @Published var soundOn: Bool {
        didSet { defaults.set(soundOn, forKey: BreathingSound.defaultsKey) }
    }

    // Coaches (BreathingCoach.swift). They speak the timer's cues; they never move the timer.
    /// The coach picked on this visit; nil until a coach is tapped (nothing is preselected).
    @Published private(set) var coach: BreathingVoiceChoice?
    /// The coach picked on an earlier visit, shown as "Last time" only.
    let lastCoach: BreathingVoiceChoice?
    /// The coach's voice on or off, saved on the device as one Bool (round 3's key; absent = on).
    @Published var voiceOn: Bool {
        didSet {
            defaults.set(voiceOn, forKey: Self.voiceOnKey)
            if !voiceOn { silenceCoach() }
        }
    }
    @Published private(set) var coachSpeaking = false
    @Published private(set) var coachVoiceIsBasic = false
    static let voiceOnKey = "breathingVoiceEnabled"

    /// True when the coach is heard: a coach picked, the voice on, and the microphone off.
    var coachVoiceActive: Bool {
        BreathingCoachScript.shouldSpeak(voiceOn: voiceOn, coach: coach, micAssistOn: micAssistOn)
    }

    var phase: BreathingPhase { plan.phase(at: elapsed) }

    /// What the airflow overlay draws now. Made from the plan and the timer only, so the microphone can't touch it.
    func airflow(reduceMotion: Bool) -> BreathingAirflow {
        BreathingAirflow(plan: plan, elapsed: elapsed, reduceMotion: reduceMotion)
    }

    /// The session clock at a screen frame's `date` (revision 2, 2026-12-11). The tick moves `elapsed` ten times a
    /// second, and each move was a 0.1 s straight-line slide, so the circle and the airflow line moved in visible
    /// steps. The screen now draws them every frame from this, the same clock the cues come from. Paused, finished or
    /// back at the setup screen it does not move.
    func elapsed(at date: Date) -> Double {
        guard status == .running else { return elapsed }
        return min(clock.elapsed(at: date), plan.totalSeconds)
    }

    /// The circle's size at a screen frame (BreathingDisplay's ease, over each whole phase). 1 outside a session.
    func circleScale(at date: Date, reduceMotion: Bool) -> Double {
        guard status == .running || status == .paused else { return 1 }
        return BreathingDisplay(plan: plan, elapsed: elapsed(at: date), reduceMotion: reduceMotion).circleScale
    }

    /// The airflow line at a screen frame.
    func airflow(at date: Date, reduceMotion: Bool) -> BreathingAirflow {
        BreathingAirflow(plan: plan, elapsed: elapsed(at: date), reduceMotion: reduceMotion)
    }

    /// How full the 3D lungs in the figure are (BreathingLungs3D.swift). From the plan and the timer only.
    func lungsAir(reduceMotion: Bool) -> Double {
        BreathingFigureLungs.air(plan: plan, elapsed: elapsed, reduceMotion: reduceMotion)
    }

    private let microphone: BreathingMicrophoneControlling
    private let permission: BreathingMicPermissionProviding
    private let now: () -> Date
    private let route: BreathingAudioRouteProviding
    private let soundPlayer: BreathingSoundPlaying
    private let coachVoice: BreathingCoachSpeaking
    private let defaults: UserDefaults
    private var clock = BreathingClock()
    private var detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
    private var lastCueCheck = -Double.infinity
    /// The end of the last breath phase (Natural: 4 s stretch) already judged (revision 2: a phase waits for a breath
    /// still going at its end, up to BreathingActivityDetector.fallGraceSeconds).
    private var judgedThrough = BreathingPlan.leadInSeconds
    private var micOffset: Double?
    /// The microphone the detector's quiet level was learned from (decision 5).
    private var learnedInputID: String?
    /// Session-clock time from which the microphone's values count (its start plus the warm-up); nil while off.
    private var micHeardFrom: Double?
    /// When the coach's current line started (session clock); nil while the coach is quiet.
    private var coachSpeechStart: Double?
    /// Finished coach lines, start to end plus `coachEchoSeconds` (session clock). Only recent ones are kept.
    private var coachSpeechWindows: [BreathingWindow] = []
    #if DEBUG
    /// `-breathDetectLog` (test builds only): numbers-only CSV of the detector, see BreathingDetectLog.swift.
    private var detectRecorder: BreathingDetectRecorder?
    @Published private(set) var detectLogURL: URL?
    #endif

    /// nil means the real microphone, permission, audio route, sound player and coach voice; tests pass fakes.
    init(microphone: BreathingMicrophoneControlling? = nil,
         permission: BreathingMicPermissionProviding? = nil,
         route: BreathingAudioRouteProviding? = nil,
         soundPlayer: BreathingSoundPlaying? = nil,
         coachVoice: BreathingCoachSpeaking? = nil,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = { Date() }) {
        self.microphone = microphone ?? SystemBreathingMicrophone()
        self.permission = permission ?? SystemBreathingMicPermission()
        self.route = route ?? SystemBreathingAudioRoute()
        self.soundPlayer = soundPlayer ?? BreathingSound.makePlayer()
        self.coachVoice = coachVoice ?? SystemBreathingCoachVoice()
        self.defaults = defaults
        self.soundOn = defaults.bool(forKey: BreathingSound.defaultsKey)
        self.voiceOn = defaults.object(forKey: Self.voiceOnKey) as? Bool ?? true
        self.lastCoach = BreathingVoiceChoice.saved(defaults.string(forKey: BreathingVoiceChoice.storageKey))
        self.streak = BreathingStreak.load(from: defaults)
        self.now = now
        self.coachVoice.onSpeakingChange = { [weak self] speaking in self?.coachSpeechChanged(speaking) }
    }

    // MARK: Coach

    /// A tap on Alex or Jabe before a session (or after one ends). Tapping the picked coach again means no coach.
    /// The pick is saved only as next visit's "Last time" hint.
    func pickCoach(_ choice: BreathingVoiceChoice) {
        guard status == .setup || status == .finished else { return }
        if coach == choice {
            coach = nil
            silenceCoach()
            return
        }
        coach = choice
        defaults.set(choice.rawValue, forKey: BreathingVoiceChoice.storageKey)
        coachVoiceIsBasic = coachVoice.use(choice)
    }

    /// Keeps the coach's speech windows on the session clock, for the detector to ignore (option B).
    private func coachSpeechChanged(_ speaking: Bool) {
        coachSpeaking = speaking
        let t = clock.elapsed(at: now())
        if speaking {
            if coachSpeechStart == nil { coachSpeechStart = t }
        } else if let start = coachSpeechStart {
            coachSpeechWindows.append(BreathingWindow(start: start, end: t + Self.coachEchoSeconds))
            coachSpeechWindows.removeAll { $0.end < t - BreathingActivityDetector.keepSeconds }
            coachSpeechStart = nil
        }
    }

    /// True when the microphone value at session time `t` may be the coach's voice.
    private func heardDuringCoachSpeech(_ t: Double) -> Bool {
        if let start = coachSpeechStart, t >= start { return true }
        return coachSpeechWindows.contains { t >= $0.start && t < $0.end }
    }

    private func silenceCoach() {
        coachVoice.stop()
        coachSpeaking = false
    }

    // MARK: Microphone choice

    /// Turning detection off works at any time. Turning it on works before a session starts, and never shows
    /// the system prompt straight away: first the explanation, or the Settings note if access was refused.
    func setMicAssist(_ wanted: Bool) {
        guard wanted else {
            micAssistOn = false
            stopMic()
            return
        }
        guard status == .setup || status == .finished else { return }
        switch permission.current {
        case .granted:
            micAssistOn = true
            micNotice = nil
        case .undetermined:
            showMicExplainer = true
        case .denied:
            micAssistOn = false
            micNotice = .denied
        }
    }

    func confirmMicExplainer() async {
        showMicExplainer = false
        let granted = await permission.request()
        micAssistOn = granted
        micNotice = granted ? nil : .denied
    }

    func declineMicExplainer() {
        showMicExplainer = false
        micAssistOn = false
    }

    // MARK: Mood check

    /// A tap on a mood under "How do you feel right now?". Tapping the picked mood again clears it.
    func pickMoodBefore(_ mood: MoodType) {
        guard asksMoodBefore else { return }
        moodBefore = moodBefore == mood ? nil : mood
    }

    /// A tap on a mood under "How do you feel now?". It can be changed while the finished screen shows.
    func pickMoodAfter(_ mood: MoodType) {
        guard asksMoodAfter else { return }
        moodAfter = mood
    }

    // MARK: Session

    func start() {
        guard status == .setup || status == .finished else { return }
        // Start again: the answer given after the last session is how the user feels before this one. The mood check
        // only reads and writes these two values; nothing below depends on them.
        // After a session that did not count, the before answer stays (nothing was asked after it).
        if status == .finished && sessionCounted { moodBefore = moodAfter }
        moodAfter = nil
        plan = BreathingPlan(pace: pace)
        clock = BreathingClock()
        detector = BreathingActivityDetector(leadInSeconds: BreathingPlan.leadInSeconds)
        judgedThrough = BreathingPlan.leadInSeconds
        lastCueCheck = -Double.infinity
        elapsed = 0
        activityDetected = false
        signShownBreaths = []
        signOffAt = -Double.infinity
        breathNotDetected = false
        awaitingLastBreath = false
        newBadge = nil
        heardPhases = 0
        phasesWithBreathing = 0
        sessionCounted = true
        showNotCountedNotice = false
        if micNotice == .unavailable { micNotice = nil }
        // A closing line still playing from the last session stops, and the coach hands the audio back before
        // the microphone can take it, so stopping the coach later can never cut the microphone off.
        silenceCoach()
        coachSpeechStart = nil
        coachSpeechWindows = []
        clock.start(at: now())
        status = .running
        #if DEBUG
        detectRecorder?.close()
        detectRecorder = nil
        if micAssistOn, BreathingDetectLog.requested {
            detectRecorder = BreathingDetectRecorder()
            detectLogURL = detectRecorder?.url
        }
        #endif
        if micAssistOn { startMic() }
        learnedInputID = route.inputPortID
    }

    func pause() {
        guard status == .running else { return }
        clock.pause(at: now())
        elapsed = min(clock.elapsed(at: now()), plan.totalSeconds)
        awaitingLastBreath = false
        status = .paused
        silenceCoach()          // the coach first, so it never speaks into an audio session being closed
        stopMic()
    }

    func resume() {
        guard status == .paused else { return }
        clock.start(at: now())
        status = .running
        pausedByMicChange = false
        micChangedWhilePaused = false
        guard micAssistOn else { return }
        startMic()
        // Decision 5: a different microphone than the quiet level came from (changed mid-session, or while paused):
        // learn the level again, from now, over the lead-in's length.
        // None known at Start: take this one, as audioRouteChanged() does.
        let input = route.inputPortID
        guard micActive, input != learnedInputID else { return }
        if learnedInputID != nil { detector.relearnQuietLevel(from: clock.elapsed(at: now())) }
        learnedInputID = input
    }

    /// Ends the session and goes back to the setup screen. Also used when the screen closes.
    func end() {
        silenceCoach()
        stopMic()
        #if DEBUG
        detectRecorder?.close()
        detectRecorder = nil
        #endif
        clock = BreathingClock()
        elapsed = 0
        activityDetected = false
        awaitingLastBreath = false
        showNotCountedNotice = false
        pausedByMicChange = false
        micChangedWhilePaused = false
        status = .setup
    }

    /// Moves the timeline to the clock's time and returns the cues that came due since the last tick.
    /// Only the clock decides the time; the microphone has no say.
    func tick() -> [BreathingCue] {
        guard status == .running else { return [] }
        let clockTime = clock.elapsed(at: now())
        let t = min(clockTime, plan.totalSeconds)
        let due = plan.cues(after: lastCueCheck, through: t)
        lastCueCheck = t
        elapsed = t
        // The sound follows the cues; it never changes them. Silent with the microphone on or no headphones.
        if !due.isEmpty, BreathingSound.shouldPlay(soundOn: soundOn, micAssistOn: micAssistOn,
                                                   headphonesConnected: route.headphonesConnected) {
            due.forEach(soundPlayer.play)
        }
        // The coach says the newest cue that came due, cutting off the last line, so the voice keeps to the timer.
        // Silent with no coach or the voice off. With the microphone on it speaks too (option B); the detector
        // ignores the microphone while it does.
        if let cue = due.last, coachVoiceActive {
            coachVoice.say(BreathingCoachScript.line(for: cue, short: micAssistOn))
        }
        judgeEndedPhases(at: clockTime)
        if t >= plan.totalSeconds {
            // Decision 12: a phase still waiting for a sound that may be its breath gets up to `fallGraceSeconds` after
            // the timer, like every other phase.
            if micActive, clockTime < plan.totalSeconds + BreathingActivityDetector.fallGraceSeconds,
               plan.detectionWindow(at: judgedThrough) != nil {
                awaitingLastBreath = true
                activityDetected = false
                return due
            }
            awaitingLastBreath = false
            clock.pause(at: now())
            // Option A: with detection on, the session counts only if breathing was noticed in enough heard phases.
            // A microphone that could not start counts on the timer: the screen said "uses the timer only" (2026-12-11).
            let counted = !micAssistOn || micNotice == .unavailable
                || Self.counts(breathPhases: plan.breathPhaseCount, withBreathing: phasesWithBreathing)
            stopMic()
            #if DEBUG
            detectRecorder?.write(BreathingDetectLog.endRow(counted: counted, heardPhases: heardPhases,
                                                            phasesWithBreathing: phasesWithBreathing))
            detectRecorder?.close()
            detectRecorder = nil
            #endif
            sessionCounted = counted
            if counted {
                recordCompletedSession()
            } else {
                breathNotDetected = true             // on the finished screen; never a cue, announcement or coach line
                showNotCountedNotice = true          // the pop-up (Joel, 2026-12-11)
            }
            status = .finished
            if counted && coachVoiceActive { coachVoice.say(BreathingCoachScript.closingLine) }
        } else {
            refreshActivity()
        }
        return due
    }

    /// A session that ran to the end counts for the streak, at any pace, with or without detection. Ending early
    /// does not. Saved on the device only.
    private func recordCompletedSession() {
        let before = streak
        let after = BreathingStreak.record(before, on: now())
        BreathingStreak.save(after, to: defaults)
        streak = after
        newBadge = BreathingStreak.newMilestone(before: before, after: after)
    }

    // MARK: Microphone

    /// Decision 5 (Joel, 2026-12-12; revision 5): wired headphones with a microphone plugged in or out mid-session
    /// switch the microphone, and the quiet level learned in "Get comfortable" belongs to the old one, so breaths could
    /// be missed or noise counted. Like a phone call, the session pauses; on Resume the quiet level is learned again
    /// (`resume()`). Called by the screen on every audio route change; a change that leaves the same microphone in use
    /// (AirPods connecting: Breathing takes their sound only) does nothing. When no microphone was known at Start (the
    /// route can settle just after the microphone starts), the first one seen is taken as the one learned from.
    func audioRouteChanged() {
        // Paused for a microphone change: the line follows whether the microphone still differs (the old one may be
        // back by Resume, when nothing is learned again). Pausing and resuming are unchanged.
        if status == .paused, pausedByMicChange {
            micChangedWhilePaused = route.inputPortID != learnedInputID
            return
        }
        guard status == .running, micActive else { return }
        let input = route.inputPortID
        guard let learned = learnedInputID else {
            learnedInputID = input
            return
        }
        if input != learned {
            pause()
            pausedByMicChange = true
            micChangedWhilePaused = true
        }
    }

    /// The quiet level the detector uses now (read only); nil while it is still being learned.
    var quietLevel: Float? { detector.baseline }

    /// 50 ms values from the microphone (t from the microphone's start). They feed the detector only.
    func receive(_ points: [MicBreathEnvelopeFollower.Point]) {
        guard status == .running, micActive, let last = points.last else { return }
        let offset = micOffset ?? (clock.elapsed(at: now()) - last.t)
        micOffset = offset
        for point in points where point.t >= Self.micWarmupSeconds {
            let t = point.t + offset
            let coachIgnored = heardDuringCoachSpeech(t)
            if !coachIgnored {                                         // else the coach's voice, not breathing
                detector.add(MicBreathEnvelopeFollower.Point(t: t, rms: point.rms, envelope: point.envelope,
                                                             hiss: point.hiss))
            } else {
                // Coach on only: never a breath; the room's background still reads it (minimumHissAfterCoach,
                // skipCoachValue(heard:)).
                detector.skipCoachValue(heard: MicBreathEnvelopeFollower.Point(t: t, rms: point.rms,
                                                                               envelope: point.envelope, hiss: point.hiss))
            }
            #if DEBUG
            detectRecorder?.write(BreathingDetectLog.valueRow(
                t: t, rms: point.rms, envelope: point.envelope, baseline: detector.baseline,
                threshold: detector.threshold, coachIgnored: coachIgnored, phase: plan.phase(at: t).label,
                hiss: point.hiss))
            #endif
        }
        refreshActivity()
    }

    /// The sign (Joel, 2026-12-21, run 231402: "sometimes it detects, sometimes not"). Each breath that counts
    /// (`countingBreaths(in:at:)`) lights it for `holdSeconds` from the moment it is first found, not from its end, and
    /// the turn into the next phase does not put it out. Until then it lit only while the breath's END was less than
    /// `holdSeconds` ago and in the current phase, so in 231402 every phase counted but the sign lit for 0, 0.55, 1.05
    /// and 0.1 s: a breath that ran into the coach's next line is found only when that line ends, more than a second
    /// after it ended (never lit), and one that ended near the turn was cut off there. It still lights only after a
    /// breath has ended (2026-12-11) and only for a breath that counts (decision 13 (b)); nothing about the count
    /// changes. Each breath lights it once (`signShownBreaths`, by its start time on the session clock).
    private var signShownBreaths: Set<Double> = []
    private var signOffAt = -Double.infinity

    private func refreshActivity() {
        guard micActive, let window = plan.detectionWindow(at: elapsed) else {
            activityDetected = false
            return
        }
        for breath in detector.countingBreaths(in: window, at: elapsed) where !signShownBreaths.contains(breath.start) {
            signShownBreaths.insert(breath.start)
            signOffAt = max(signOffAt, elapsed + BreathingActivityDetector.holdSeconds)
        }
        activityDetected = elapsed < signOffAt
        if activityDetected { breathNotDetected = false }
    }

    /// Judges every breath phase (Natural: 4 s stretch) that has ended and can be judged (Option A, 2026-12-08). A
    /// phase the microphone heard from its start, at least half of it listened to, counts in `heardPhases`, and in
    /// `phasesWithBreathing` when a breath belongs to it. For Standard and Slower it also shows or clears the "not
    /// detected" message. A phase not heard leaves the message as it was. Reads only; it never changes the timer.
    /// Revision 2 (2026-12-11): a phase whose breath is still going when it ends waits until the breath falls (at most
    /// `fallGraceSeconds`), so the message no longer comes up while someone is still breathing in. `fallGraceSeconds`
    /// after the timer ends (decision 12, revision 5; until then at the timer's end) every phase left is judged at once.
    /// `t` is the session clock, which runs on past the timer while the last phase waits.
    private func judgeEndedPhases(at t: Double) {
        guard micActive, let heardFrom = micHeardFrom else { return }
        let sessionOver = t >= plan.totalSeconds + BreathingActivityDetector.fallGraceSeconds
        while let window = plan.detectionWindow(at: judgedThrough), window.end <= t {
            guard sessionOver || detector.isSettled(window, at: t) else { return }
            let heard = heardFrom <= window.start && detector.heard(in: window)
            let detected = detector.activityDetected(in: window)
            if heard {
                heardPhases += 1
                if detected { phasesWithBreathing += 1 }
                if plan.pace.phaseSeconds != nil { breathNotDetected = !detected }
            }
            #if DEBUG
            detectRecorder?.write(BreathingDetectLog.phaseRow(
                kind: "phase", phase: plan.phase(at: window.start).label, windowStart: window.start,
                windowEnd: window.end, heard: heard, detected: detected,
                notDetectedMessage: plan.pace.phaseSeconds != nil ? breathNotDetected : nil,
                heardPhases: heardPhases, phasesWithBreathing: phasesWithBreathing))
            #endif
            judgedThrough = window.end
        }
    }

    private func startMic() {
        guard !micActive else { return }
        micOffset = nil
        do {
            try microphone.start { [weak self] points in
                DispatchQueue.main.async { self?.receive(points) }
            }
            micActive = true
            micHeardFrom = clock.elapsed(at: now()) + Self.micWarmupSeconds
            #if DEBUG
            if let detectRecorder {
                let route = AVAudioSession.sharedInstance().currentRoute
                detectRecorder.write(BreathingDetectLog.routeRow(
                    t: clock.elapsed(at: now()),
                    inputs: route.inputs.map { (name: $0.portName, type: $0.portType.rawValue) },
                    outputs: route.outputs.map { (name: $0.portName, type: $0.portType.rawValue) }))
            }
            #endif
        } catch {
            micActive = false
            micNotice = .unavailable
        }
    }

    private func stopMic() {
        activityDetected = false
        signOffAt = -Double.infinity            // a breath already shown stays shown (`signShownBreaths`)
        breathNotDetected = false
        micHeardFrom = nil
        guard micActive else { return }
        microphone.stop()
        micActive = false
        micOffset = nil
    }
}
