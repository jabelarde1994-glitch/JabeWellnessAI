//
//  MicBreathSpike.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Microphone breath spike (DEBUG only, prototype)
//*======================================================================*//
// Joel, 2026-11-30: can the microphone alone follow breathing? This is a validation spike only. It exists
// only in test builds (the whole file is DEBUG), opens only with the launch argument `-breathSpike mic`,
// never touches the Breathing screen, and sends nothing anywhere. No sound is kept: each microphone buffer
// is turned into one loudness number per 50 ms and dropped. Only numbers go to a CSV in the app's
// Documents (breath-mic-YYYYMMDD-HHMMSS-mmm.csv; Share CSV, or Xcode → Devices and Simulators → Download
// Container). It uses the microphone permission the app already declares for voice input.
//
// 2026-12-05: the sound maths (MicBreathEnvelope, MicBreathEnvelopeFollower, MicBreathPacer, MicBreathPeak,
// MicBreathOnset) and the microphone wrapper (MicBreathMicrophone) now ship, because the Breathing exercise's
// optional breathing activity detection reuses them (BreathingSession.swift). The spike screen, its model,
// the CSV and the recorder stay DEBUG only, so the spike can never appear in an App Store build.

import SwiftUI
import Combine
import AVFoundation
import Accelerate

#if DEBUG
nonisolated enum MicBreathSpike {
    static let micLabel = "Microphone on: Jabe is listening to how loud your breathing is. No sound is saved or sent."
    static let testBuildNote = "Test build: only loudness numbers (never sound) go to a CSV on this phone, for Share CSV."
    static let instructions = "Hold the phone 30 to 60 cm from your face. Press Start and stay quiet for 5 seconds, then breathe with the pacer: 3 seconds in, 3 seconds out, 3 times. It stops by itself at the end. Then press Share CSV."
    /// Under the pacer word before a run, under it after a run, and the status line once a run has finished.
    static let planDetail = "3 s in, 3 s out, 3 times"
    static let finishedDetail = "3 of 3 cycles"
    static let finishedStatus = "Done: 3 cycles logged. Press Share CSV, then do the second run."

    static func isRequested(from raw: String?) -> Bool { raw == "mic" }
    static var requested: Bool { isRequested(from: UserDefaults.standard.string(forKey: "breathSpike")) }
}
#endif

/// Loudness of one stretch of sound.
nonisolated enum MicBreathEnvelope {
    /// One loudness value per 50 ms of sound (20 a second).
    static let windowSeconds = 0.05
    /// The moving average's time constant: a sound must last about this long to move the line most of the way.
    static let smoothingSeconds = 0.1

    /// Root mean square of the samples with their average (a steady offset, not sound) taken out.
    /// 0 for no samples or for any sample that is not a number.
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        // Take the average out first, then measure: (mean square − mean²) loses the quiet part in Float rounding.
        let mean = vDSP.mean(samples)
        guard mean.isFinite else { return 0 }
        let value = vDSP.rootMeanSquare(vDSP.add(-mean, samples))
        return value.isFinite ? value : 0
    }

    /// How hissy one stretch of sound is, 0 to 1 (revision 5, 2026-12-12, decision 6: a breath is a hiss, mostly high
    /// sounds; wind on the microphone, a fan's hum or traffic is mostly low rumble). The size of the sample-to-sample
    /// change against the size of the sound: white noise is about 0.71, a 100 Hz hum about 0.01, a steady offset 0.
    /// Loudness does not change it. It depends on the microphone's sample rate, so a rule must come from device runs.
    /// Recorded in the test-build CSV; since 2026-12-12 Breathing's detector also uses it (a breath must be hissy enough,
    /// BreathingActivityDetector.minimumHiss). 0 (not measured) for fewer than 2 samples, silence, or any non-number.
    static func hiss(_ samples: [Float]) -> Float {
        guard samples.count >= 2 else { return 0 }
        let mean = vDSP.mean(samples)
        guard mean.isFinite else { return 0 }
        let centered = vDSP.add(-mean, samples)
        let level = vDSP.rootMeanSquare(centered)
        guard level.isFinite, level > 0 else { return 0 }
        let change = vDSP.rootMeanSquare(vDSP.subtract(Array(centered.dropFirst()), Array(centered.dropLast())))
        guard change.isFinite else { return 0 }
        return min(1, change / (2 * level))
    }

    /// The moving average's weight for each new 50 ms value.
    static func alpha(windowSeconds: Double = windowSeconds, smoothingSeconds: Double = smoothingSeconds) -> Float {
        guard smoothingSeconds > 0 else { return 1 }
        return Float(1 - exp(-windowSeconds / smoothingSeconds))
    }

    /// The breathing-strength meter, 0 to 1: -70 dB (a quiet room) is empty, -20 dB (a loud breath close by) is full.
    static func meterLevel(_ envelope: Float) -> Double {
        guard envelope.isFinite, envelope > 0 else { return 0 }
        let db = 20 * log10(Double(envelope))
        return min(1, max(0, (db + 70) / 50))
    }
}

/// Turns microphone buffers of any size into one smoothed loudness value per 50 ms.
nonisolated struct MicBreathEnvelopeFollower {
    struct Point: Equatable, Sendable {
        let t: Double          // seconds from the first sample, at the end of the 50 ms window
        let rms: Float         // this window's loudness
        let envelope: Float    // the smoothed loudness
        let hiss: Float        // how hissy this window was (MicBreathEnvelope.hiss); 0 = not measured

        init(t: Double, rms: Float, envelope: Float, hiss: Float = 0) {
            self.t = t
            self.rms = rms
            self.envelope = envelope
            self.hiss = hiss
        }
    }

    let sampleRate: Double
    let windowSize: Int
    let alpha: Float
    private(set) var envelope: Float = 0
    /// Seconds of sound missing just before the last buffer (nil when it followed on with no gap).
    private(set) var lastGapSeconds: Double?
    private var origin: Int64?
    private var pending: [Float] = []
    private var pendingStart: Int64 = 0

    init(sampleRate: Double, windowSeconds: Double = MicBreathEnvelope.windowSeconds,
         smoothingSeconds: Double = MicBreathEnvelope.smoothingSeconds) {
        self.sampleRate = sampleRate
        self.windowSize = max(1, Int((sampleRate * windowSeconds).rounded()))
        self.alpha = MicBreathEnvelope.alpha(windowSeconds: windowSeconds, smoothingSeconds: smoothingSeconds)
    }

    /// `sample` is the buffer's first sample number on the microphone's own clock.
    /// A buffer that does not follow on from the last one (sound went missing) is reported in
    /// `lastGapSeconds`, and the unfinished window before it is dropped rather than joined across the gap.
    mutating func add(_ samples: [Float], startingAt sample: Int64) -> [Point] {
        let isFirstBuffer = origin == nil
        let first = origin ?? sample
        origin = first
        if isFirstBuffer { pendingStart = sample }
        let expected = pendingStart + Int64(pending.count)
        if sample == expected {
            lastGapSeconds = nil
        } else {
            let gap = Double(sample - expected) / sampleRate
            lastGapSeconds = gap > 0 ? gap : nil
            pending.removeAll(keepingCapacity: true)
            pendingStart = sample
        }
        pending.append(contentsOf: samples)

        var points: [Point] = []
        var used = 0
        while pending.count - used >= windowSize {
            let window = Array(pending[used..<(used + windowSize)])
            used += windowSize
            let raw = MicBreathEnvelope.rms(window)
            envelope += alpha * (raw - envelope)
            let end = pendingStart + Int64(used)
            points.append(Point(t: Double(end - first) / sampleRate, rms: raw, envelope: envelope,
                                hiss: MicBreathEnvelope.hiss(window)))
        }
        if used > 0 {
            pending.removeFirst(used)
            pendingStart += Int64(used)
        }
        return points
    }

    static func envelope(of samples: [Float], sampleRate: Double) -> [Point] {
        var follower = MicBreathEnvelopeFollower(sampleRate: sampleRate)
        return follower.add(samples, startingAt: 0)
    }
}

/// 5 s still (a quiet baseline), then 3 cycles of 3 s in and 3 s out: 23 s in all. Times are seconds from
/// the first microphone sample.
nonisolated enum MicBreathPacer {
    static let stillSeconds = 5.0
    static let inSeconds = 3.0
    static let outSeconds = 3.0
    static let cycles = 3
    static var cycleSeconds: Double { inSeconds + outSeconds }
    static var totalSeconds: Double { stillSeconds + Double(cycles) * cycleSeconds }

    enum Phase: Equatable, Sendable {
        case still, breatheIn(Int), breatheOut(Int), done

        var label: String {
            switch self {
            case .still: return "still"
            case .breatheIn: return "in"
            case .breatheOut: return "out"
            case .done: return "done"
            }
        }

        var cycle: Int? {
            switch self {
            case .breatheIn(let n), .breatheOut(let n): return n
            case .still, .done: return nil
            }
        }
    }

    struct Event: Equatable, Sendable {
        let t: Double
        let label: String
    }

    static func phase(at t: Double) -> Phase {
        guard t.isFinite, t >= stillSeconds else { return .still }
        guard t < totalSeconds else { return .done }
        let offset = t - stillSeconds
        let index = Int((offset / cycleSeconds).rounded(.down))
        let within = offset - Double(index) * cycleSeconds
        return within < inSeconds ? .breatheIn(index + 1) : .breatheOut(index + 1)
    }

    /// The pacer bar: fills from 0 to 1 over each in-breath, empties over each out-breath, 0 otherwise.
    static func level(at t: Double) -> Double {
        let phase = phase(at: t)
        guard let cycle = phase.cycle else { return 0 }
        let start = stillSeconds + Double(cycle - 1) * cycleSeconds
        switch phase {
        case .breatheIn: return min(1, max(0, (t - start) / inSeconds))
        case .breatheOut: return min(1, max(0, 1 - (t - start - inSeconds) / outSeconds))
        case .still, .done: return 0
        }
    }

    /// The pace rows, at exact times: "pace still" at 0, then "pace in" / "pace out", then "pace end".
    static let events: [Event] = {
        var list = [Event(t: 0, label: "pace still")]
        for k in 0..<cycles {
            let start = stillSeconds + Double(k) * cycleSeconds
            list.append(Event(t: start, label: "pace in"))
            list.append(Event(t: start + inSeconds, label: "pace out"))
        }
        list.append(Event(t: totalSeconds, label: "pace end"))
        return list
    }()
}

/// The loudest moment of each breath phase, for the "peak" rows. Only reads the 50 ms values already
/// worked out above; it changes nothing about how they are made.
nonisolated enum MicBreathPeak {
    struct Peak: Equatable, Sendable {
        let t: Double          // same clock as the env rows' t
        let envelope: Float
    }

    /// One breath phase: from `start` (counted) to `end` (not counted), the same rule as the env rows' phase column.
    struct Window: Equatable, Sendable {
        let phase: MicBreathPacer.Phase
        let start: Double
        let end: Double
    }

    /// Every in-breath and out-breath of the pacer, in order.
    static let windows: [Window] = (0..<MicBreathPacer.cycles).flatMap { k -> [Window] in
        let start = MicBreathPacer.stillSeconds + Double(k) * MicBreathPacer.cycleSeconds
        let middle = start + MicBreathPacer.inSeconds
        return [Window(phase: .breatheIn(k + 1), start: start, end: middle),
                Window(phase: .breatheOut(k + 1), start: middle, end: start + MicBreathPacer.cycleSeconds)]
    }

    /// The loudest smoothed value with `start <= t < end`; the earliest one on a tie. nil when the window
    /// holds no values (sound went missing, or the window is empty or backwards).
    static func peak(of points: [MicBreathEnvelopeFollower.Point], from start: Double, to end: Double) -> Peak? {
        var best: Peak?
        for point in points where point.t >= start && point.t < end && point.envelope.isFinite {
            if let current = best, point.envelope <= current.envelope { continue }
            best = Peak(t: point.t, envelope: point.envelope)
        }
        return best
    }

    /// The average smoothed value with `start <= t < end`. nil when the window holds no values (sound went
    /// missing, or the window is empty or backwards). Values that are not numbers are skipped.
    static func mean(of points: [MicBreathEnvelopeFollower.Point], from start: Double, to end: Double) -> Float? {
        var sum = 0.0
        var count = 0
        for point in points where point.t >= start && point.t < end && point.envelope.isFinite {
            sum += Double(point.envelope)
            count += 1
        }
        return count > 0 ? Float(sum / Double(count)) : nil
    }
}

/// When each breath starts: the first 50 ms value that rises well above the quiet level of the still stretch.
nonisolated enum MicBreathOnset {
    /// How many times the still-stretch average a value must reach to count as a breath starting (about +6 dB).
    static let thresholdMultiple: Float = 1.2

    /// The average smoothed value over the still stretch (`t >= 0` and `t < stillSeconds`). Values that are not
    /// numbers are skipped; nil when there are none.
    static func baseline(of points: [MicBreathEnvelopeFollower.Point], stillSeconds: Double) -> Float? {
        var sum = 0.0
        var count = 0
        for point in points where point.t >= 0 && point.t < stillSeconds && point.envelope.isFinite {
            sum += Double(point.envelope)
            count += 1
        }
        return count > 0 ? Float(sum / Double(count)) : nil
    }

    /// How far before a phase starts the search reaches, so a breath taken a little early shows as a negative lag.
    static let lookbackSeconds = 0.5

    /// One 50 ms sample kept before the lookback edge, so the first sample the search can reach always has a
    /// predecessor. Without it, a loud tail sitting right at the edge looked like a fresh rise (device run 230153).
    static let predecessorSeconds = 0.05

    /// The first genuine rising crossing in `start - lookbackSeconds <= t < end`: a value at least
    /// `thresholdMultiple` times `baseline` whose previous value (even one before the window) was below it.
    /// If the signal is already above the threshold at the phase start (carry-over from the last breath),
    /// it must fall below and rise again to count. nil when `baseline` is nil or there is no such crossing.
    static func onset(of points: [MicBreathEnvelopeFollower.Point], from start: Double, to end: Double,
                      baseline: Float?) -> MicBreathPeak.Peak? {
        guard let baseline, baseline.isFinite else { return nil }
        let threshold = baseline * thresholdMultiple
        let searchStart = start - lookbackSeconds
        let ordered = points.filter { $0.t < end && $0.envelope.isFinite }.sorted { $0.t < $1.t }
        var previous: Float?
        for point in ordered {
            defer { previous = point.envelope }
            guard point.t >= searchStart, point.envelope >= threshold else { continue }
            if let previous, previous >= threshold { continue }
            return MicBreathPeak.Peak(t: point.t, envelope: point.envelope)
        }
        return nil
    }
}

#if DEBUG
/// Keeps the 50 ms values of the phase in progress and hands back each phase's peak once it has ended.
nonisolated struct MicBreathPeakTracker {
    typealias Ended = (window: MicBreathPeak.Window, peak: MicBreathPeak.Peak?, mean: Float?,
                       onset: MicBreathPeak.Peak?, baseline: Float?)
    private var next = 0
    private var current: [MicBreathEnvelopeFollower.Point] = []
    private var still: [MicBreathEnvelopeFollower.Point] = []

    /// Call before logging the value at `t`: returns every phase that ended at or before `t` (once each),
    /// with its peak (nil if it got no values).
    mutating func close(before t: Double) -> [Ended] {
        let windows = MicBreathPeak.windows
        var ended: [Ended] = []
        while next < windows.count, windows[next].end <= t {
            let window = windows[next]
            let baseline = MicBreathOnset.baseline(of: still, stillSeconds: MicBreathPacer.stillSeconds)
            ended.append((window,
                          MicBreathPeak.peak(of: current, from: window.start, to: window.end),
                          MicBreathPeak.mean(of: current, from: window.start, to: window.end),
                          MicBreathOnset.onset(of: current, from: window.start, to: window.end, baseline: baseline),
                          baseline))
            next += 1
            // Keep the last half second: it is the lookback for the next phase's onset.
            let keepFrom = (next < windows.count ? windows[next].start : window.end)
                - MicBreathOnset.lookbackSeconds - MicBreathOnset.predecessorSeconds
            current.removeAll { $0.t < keepFrom }
        }
        return ended
    }

    mutating func add(_ point: MicBreathEnvelopeFollower.Point) {
        if point.t >= 0, point.t < MicBreathPacer.stillSeconds { still.append(point) }
        let windows = MicBreathPeak.windows
        guard next < windows.count,
              point.t >= windows[next].start - MicBreathOnset.lookbackSeconds - MicBreathOnset.predecessorSeconds,
              point.t < windows[next].end else { return }
        current.append(point)
    }
}

/// Turns each batch of 50 ms values into CSV lines: for each value, the peak and mean rows of any phase that has
/// just ended, then the pace rows due by then, then the value's env row.
nonisolated struct MicBreathLogger {
    private var nextEvent = 0
    private var peaks = MicBreathPeakTracker()

    mutating func lines(for points: [MicBreathEnvelopeFollower.Point], clock: String) -> [String] {
        var lines: [String] = []
        let events = MicBreathPacer.events
        for point in points {
            for ended in peaks.close(before: point.t) {
                lines.append(MicBreathCSV.peakRow(clock: clock, window: ended.window, peak: ended.peak))
                lines.append(MicBreathCSV.meanRow(clock: clock, window: ended.window, mean: ended.mean))
                lines.append(MicBreathCSV.onsetRow(clock: clock, window: ended.window, onset: ended.onset, baseline: ended.baseline))
            }
            while nextEvent < events.count, events[nextEvent].t <= point.t {
                lines.append(MicBreathCSV.paceRow(clock: clock, t: events[nextEvent].t, label: events[nextEvent].label))
                nextEvent += 1
            }
            lines.append(MicBreathCSV.envelopeRow(clock: clock, point: point))
            peaks.add(point)
        }
        return lines
    }
}

nonisolated enum MicBreathCSV {
    /// One row per breath phase, written when it ends: t and envelope are the phase's loudest 50 ms value
    /// (both empty if it got none); the note names the phase. rms, phase and cycle stay empty, so the env
    /// rows remain the only rows with a phase column.
    static func peakRow(clock: String, window: MicBreathPeak.Window, peak: MicBreathPeak.Peak?) -> String {
        let note = String(format: "expected=%@; start=%.3f; end=%.3f; cycle=%d",
                          window.phase.label, window.start, window.end, window.phase.cycle ?? 0)
        return [clock, peak.map { time($0.t) } ?? "", "peak", "", peak.map { String(format: "%.6f", $0.envelope) } ?? "",
                "", "", note].joined(separator: ",")
    }

    /// One row per breath phase, written right after its peak row: envelope is the average of the phase's
    /// 50 ms values (empty if it got none); t is empty; the note is the same as the peak row's.
    static func meanRow(clock: String, window: MicBreathPeak.Window, mean: Float?) -> String {
        let note = String(format: "expected=%@; start=%.3f; end=%.3f; cycle=%d",
                          window.phase.label, window.start, window.end, window.phase.cycle ?? 0)
        return [clock, "", "mean", "", mean.map { String(format: "%.6f", $0) } ?? "",
                "", "", note].joined(separator: ",")
    }

    /// One row per breath phase, written right after its mean row: t and envelope are the first 50 ms value that
    /// reached the onset threshold (both empty if none did); the note is the peak row's, plus the baseline and
    /// threshold used (left out when there was no still stretch to measure).
    static func onsetRow(clock: String, window: MicBreathPeak.Window, onset: MicBreathPeak.Peak?, baseline: Float?) -> String {
        var note = String(format: "expected=%@; start=%.3f; end=%.3f; cycle=%d",
                          window.phase.label, window.start, window.end, window.phase.cycle ?? 0)
        if let baseline {
            note += String(format: "; baseline=%.6f; threshold=%.6f", baseline, baseline * MicBreathOnset.thresholdMultiple)
        }
        return [clock, onset.map { time($0.t) } ?? "", "onset", "", onset.map { String(format: "%.6f", $0.envelope) } ?? "",
                "", "", note].joined(separator: ",")
    }

    static let prefix = "breath-mic"
    static let columns = ["clock", "t", "kind", "rms", "envelope", "phase", "cycle", "note"]
    static var header: String { columns.joined(separator: ",") }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        return String(format: "%02d:%02d:%02d.%03d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0, (c.nanosecond ?? 0) / 1_000_000)
    }

    static func fileName(date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        return String(format: "%@-%04d%02d%02d-%02d%02d%02d-%03d.csv", prefix, c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0, (c.nanosecond ?? 0) / 1_000_000)
    }

    /// One 50 ms value, with the pacer phase it fell in (worked out from the same clock as `t`).
    static func envelopeRow(clock: String, point: MicBreathEnvelopeFollower.Point) -> String {
        let phase = MicBreathPacer.phase(at: point.t)
        return [clock, time(point.t), "env", String(format: "%.6f", point.rms), String(format: "%.6f", point.envelope),
                phase.label, phase.cycle.map(String.init) ?? "", ""].joined(separator: ",")
    }

    static func paceRow(clock: String, t: Double, label: String) -> String {
        [clock, time(t), "pace", "", "", "", "", label].joined(separator: ",")
    }

    static func eventRow(clock: String, t: Double, note: String) -> String {
        let clean = note.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
        return [clock, time(t), "event", "", "", "", "", clean].joined(separator: ",")
    }

    private static func time(_ t: Double) -> String { String(format: "%.3f", t) }
}

/// Writes the CSV to Documents as it goes (so a crash still leaves a file), and keeps a copy of the lines.
final class MicBreathRecorder {
    private let directory: URL?
    private var handle: FileHandle?
    private(set) var url: URL?
    private(set) var lines: [String] = []

    init(directory: URL?) {
        self.directory = directory
    }

    func begin(at date: Date) -> URL? {
        guard handle == nil, let directory else { return nil }
        let url = directory.appendingPathComponent(MicBreathCSV.fileName(date: date))
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let opened = try? FileHandle(forWritingTo: url) else { return nil }
        handle = opened
        self.url = url
        lines = []
        write(MicBreathCSV.header)
        return url
    }

    var text: String { lines.joined(separator: "\n") + "\n" }

    func write(_ line: String) {
        guard let handle else { return }
        lines.append(line)
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }

    func end() {
        try? handle?.close()
        handle = nil
    }
}
#endif

/// The microphone. Each buffer is turned into 50 ms loudness values on the audio thread and then dropped:
/// no sound is stored anywhere.
nonisolated final class MicBreathMicrophone: @unchecked Sendable {
    enum Failure: Error { case noInput }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var follower: MicBreathEnvelopeFollower?      // only touched while holding `lock`
    private var nextSample: Int64 = 0

    /// `onPoints` runs on the audio thread with each buffer's values and the seconds of sound missing
    /// just before it (nil when none).
    func start(onPoints: @escaping @Sendable ([MicBreathEnvelopeFollower.Point], Double?) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        lock.withLock {
            follower = MicBreathEnvelopeFollower(sampleRate: format.sampleRate)
            nextSample = 0
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            guard let self, let channels = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            let samples = Array(UnsafeBufferPointer(start: channels[0], count: count))
            let result: ([MicBreathEnvelopeFollower.Point], Double?)? = self.lock.withLock {
                guard var follower = self.follower else { return nil }
                let start = when.isSampleTimeValid ? when.sampleTime : self.nextSample
                self.nextSample = start + Int64(count)
                let points = follower.add(samples, startingAt: start)
                self.follower = follower
                return (points, follower.lastGapSeconds)
            }
            if let result { onPoints(result.0, result.1) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            lock.withLock { follower = nil }
            throw error
        }
    }

    func stop() {
        lock.withLock { follower = nil }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
}

#if DEBUG
final class MicBreathSpikeModel: ObservableObject {
    enum State: Equatable { case off, starting, on }

    /// 10 s of 50 ms values for the live line.
    static let historyLength = 200
    /// Keeps listening 2 s past the last out-breath so its tail is in the CSV, then stops by itself.
    static let tailSeconds = 2.0

    @Published private(set) var state = State.off
    @Published private(set) var status = "Press Start, then stay quiet for 5 seconds."
    @Published private(set) var t = 0.0
    @Published private(set) var envelope: Float = 0
    @Published private(set) var history: [Float] = []
    @Published private(set) var fileURL: URL?
    @Published private(set) var gapCount = 0
    @Published private(set) var finished = false

    var phase: MicBreathPacer.Phase { state == .on ? MicBreathPacer.phase(at: t) : (finished ? .done : .still) }

    private let microphone = MicBreathMicrophone()
    private let directory: URL?
    private var recorder: MicBreathRecorder?
    private var logger = MicBreathLogger()

    init(directory: URL? = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first) {
        self.directory = directory
    }

    func toggle() {
        if state == .off {
            Task { await start() }
        } else {
            stop(note: "stopped by user")
        }
    }

    func start() async {
        guard state == .off else { return }
        state = .starting
        finished = false
        status = "Asking for the microphone…"
        let granted = await AVAudioApplication.requestRecordPermission()
        guard state == .starting else { return }                  // stopped while the question was up
        guard granted else {
            state = .off
            status = "Microphone access is off. Turn it on in Settings → Jabe Wellness → Microphone."
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            // Measurement mode turns off the automatic volume and voice processing, so loudness is real.
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
        } catch {
            state = .off
            status = "The microphone could not start."
            return
        }
        t = 0
        envelope = 0
        history = []
        gapCount = 0
        logger = MicBreathLogger()
        let recorder = MicBreathRecorder(directory: directory)
        fileURL = recorder.begin(at: Date())
        self.recorder = recorder
        let input = session.currentRoute.inputs.first?.portType.rawValue ?? "unknown"
        recorder.write(MicBreathCSV.eventRow(clock: MicBreathCSV.clock(Date()), t: 0,
                                             note: String(format: "begin: input %@, %.0f Hz", input, session.sampleRate)))
        do {
            try microphone.start { [weak self] points, gap in
                DispatchQueue.main.async { self?.receive(points, gap: gap) }
            }
        } catch {
            state = .on                                           // so stop() closes the file and the session
            stop(note: "stopped: the microphone could not start")
            status = "The microphone could not start."
            return
        }
        state = .on
        status = MicBreathSpike.micLabel
    }

    func stop(note: String) {
        guard state != .off else { return }
        let wasOn = state == .on
        state = .off
        guard wasOn else { return }                               // still asking: nothing was started
        microphone.stop()
        recorder?.write(MicBreathCSV.eventRow(clock: MicBreathCSV.clock(Date()), t: t, note: note))
        recorder?.end()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = finished ? MicBreathSpike.finishedStatus
                          : "Stopped before the end. Press Start to run it again."
    }

    private func receive(_ points: [MicBreathEnvelopeFollower.Point], gap: Double?) {
        guard state == .on, let recorder else { return }
        let clock = MicBreathCSV.clock(Date())
        if let gap {
            gapCount += 1
            recorder.write(MicBreathCSV.eventRow(clock: clock, t: points.first?.t ?? t,
                                                 note: String(format: "gap %.3f s of sound missing", gap)))
        }
        guard let last = points.last else { return }               // a buffer shorter than 50 ms
        for line in logger.lines(for: points, clock: clock) {
            recorder.write(line)
        }
        history.append(contentsOf: points.map(\.envelope))
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
        t = last.t
        envelope = last.envelope
        if t >= MicBreathPacer.totalSeconds + Self.tailSeconds {
            finished = true
            stop(note: "end")
        }
    }
}

struct MicBreathSpikeView: View {
    @StateObject private var model = MicBreathSpikeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Breath spike: microphone").font(.title2).fontWeight(.bold)
                Text("Prototype for testing only. Not the Breathing screen.").font(.caption).foregroundColor(.orange)
                Text(MicBreathSpike.instructions).font(.subheadline).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                pacer
                strength
                trace
                Text(model.status).font(.footnote).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("breathSpikeStatus")
                Button(model.state == .off ? "Start" : "Stop") { model.toggle() }
                    .buttonStyle(.borderedProminent)
                    .tint(model.state == .off ? .teal : .red)
                    .disabled(model.state == .starting)
                    .accessibilityIdentifier("breathSpikeToggle")
                if model.state == .off, let url = model.fileURL {
                    ShareLink(item: url) { Label("Share CSV", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("breathSpikeShare")
                    Text(url.lastPathComponent).font(.caption2).foregroundColor(.secondary)
                }
                Text(MicBreathSpike.testBuildNote).font(.caption2).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.stop(note: "stopped: app went to the background") }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            model.stop(note: "stopped: audio interrupted")
        }
        .onDisappear { model.stop(note: "stopped: screen closed") }
    }

    private var prompt: String {
        switch model.phase {
        case .still: return model.state == .on ? "Stay quiet" : "Ready"
        case .breatheIn: return "Breathe in"
        case .breatheOut: return "Breathe out"
        case .done: return "Done"
        }
    }

    private var promptDetail: String {
        guard model.state == .on else { return model.finished ? MicBreathSpike.finishedDetail : MicBreathSpike.planDetail }
        let t = model.t
        switch model.phase {
        case .still:
            return String(format: "Starting in %.0f s", max(1, (MicBreathPacer.stillSeconds - t).rounded(.up)))
        case .breatheIn(let n):
            let end = MicBreathPacer.stillSeconds + Double(n - 1) * MicBreathPacer.cycleSeconds + MicBreathPacer.inSeconds
            return String(format: "Cycle %d of %d · %.0f s", n, MicBreathPacer.cycles, max(1, (end - t).rounded(.up)))
        case .breatheOut(let n):
            let end = MicBreathPacer.stillSeconds + Double(n) * MicBreathPacer.cycleSeconds
            return String(format: "Cycle %d of %d · %.0f s", n, MicBreathPacer.cycles, max(1, (end - t).rounded(.up)))
        case .done:
            return "Listening for 2 more seconds…"
        }
    }

    private var pacer: some View {
        VStack(spacing: 6) {
            Text(prompt).font(.system(size: 32, weight: .bold)).foregroundColor(.teal)
                .accessibilityIdentifier("breathSpikePrompt")
            Text(promptDetail).font(.headline).foregroundColor(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(Color.teal)
                        .frame(width: max(8, geo.size.width * (model.state == .on ? MicBreathPacer.level(at: model.t) : 0)))
                        .animation(.linear(duration: 0.1), value: model.t)
                }
            }
            .frame(height: 10)
        }
    }

    private var strength: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Breathing strength").font(.subheadline).fontWeight(.semibold)
                Spacer()
                Text(decibels).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 6).fill(Color.orange)
                        .frame(width: geo.size.width * MicBreathEnvelope.meterLevel(model.envelope))
                        .animation(.linear(duration: 0.1), value: model.envelope)
                }
            }
            .frame(height: 22)
            .accessibilityIdentifier("breathSpikeStrength")
        }
    }

    private var decibels: String {
        guard model.envelope > 0 else { return "silent" }
        return String(format: "%.0f dB", 20 * log10(Double(model.envelope)))
    }

    private var trace: some View {
        VStack(alignment: .leading, spacing: 4) {
            Canvas { context, size in
                let values = model.history.map(MicBreathEnvelope.meterLevel)
                guard values.count > 1 else { return }
                var path = Path()
                for (i, v) in values.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(MicBreathSpikeModel.historyLength - 1)
                    let y = size.height * (1 - CGFloat(v) * 0.9) - size.height * 0.05
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(path, with: .color(.orange), lineWidth: 2)
            }
            .frame(height: 90)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
            Text("Smoothed loudness, last 10 s (-70 dB at the bottom, -20 dB at the top). Gaps: \(model.gapCount)")
                .font(.caption2).foregroundColor(.secondary)
        }
    }
}
#endif
