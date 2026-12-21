//
//  BreathingDetectLog.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing detection log (DEBUG only)
//*======================================================================*//
// Joel, 2026-12-10: the paced Breathing exercise said "not detected" in the first phases while he was breathing.
// With the launch argument `-breathDetectLog` (test builds only; the whole file is DEBUG, so Release has none of
// it), a Breathing session with detection on writes a CSV of NUMBERS ONLY (never sound) to the app's Documents
// folder: one "value" row per 50 ms microphone value and one row per judged phase. It only reads what the model
// already worked out; it never changes the timer, the coach or the counting. The Breathing screen shows a
// "Share detection log" button in test builds when a log exists.

#if DEBUG
import Foundation

nonisolated enum BreathingDetectLog {
    static let argument = "-breathDetectLog"
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// `-breathCoachVolume <0...1>` (test builds only, 2026-12-21): the coach's speech volume (AVSpeechUtterance.volume),
    /// so the simulator runs can try louder and softer coach bleed without changing any Mac or iPhone setting. nil (the
    /// normal volume) when absent or not a number from 0 to 1.
    static var coachVolume: Float? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-breathCoachVolume"), index + 1 < arguments.count,
              let value = Float(arguments[index + 1]), value >= 0, value <= 1 else { return nil }
        return value
    }

    static let header = "type,t,rms,envelope,baseline,threshold,above,coach_ignored,phase,window_start,window_end,"
        + "heard,detected,not_detected_msg,heard_phases,phases_with_breathing,hiss"

    static func fileName(date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "breath-detect-%04d%02d%02d-%02d%02d%02d.csv", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func num(_ value: Float?) -> String { value.map { String(format: "%.6f", $0) } ?? "" }
    private static func flag(_ value: Bool) -> String { value ? "1" : "0" }
    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
    }

    /// One 50 ms value on the session clock. `coachIgnored` is true when the detector ignored it (the coach was
    /// speaking, or within the echo tail). `hiss` (revision 5, decision 6) is how hissy the value was
    /// (MicBreathEnvelope.hiss), in the last column: recorded only, so a rule can be set from device runs.
    static func valueRow(t: Double, rms: Float, envelope: Float, baseline: Float?, threshold: Float?,
                         coachIgnored: Bool, phase: String, hiss: Float? = nil) -> String {
        let above = threshold.map { envelope > $0 } ?? false
        return ["value", String(format: "%.3f", t), num(rms), num(envelope), num(baseline), num(threshold),
                flag(above), flag(coachIgnored), clean(phase), "", "", "", "", "", "", "", num(hiss)]
            .joined(separator: ",")
    }

    /// One phase window that has ended. `kind` is "phase" (counted towards heardPhases) or "judge" (the message).
    static func phaseRow(kind: String, phase: String, windowStart: Double, windowEnd: Double, heard: Bool,
                         detected: Bool, notDetectedMessage: Bool?, heardPhases: Int, phasesWithBreathing: Int) -> String {
        [kind, "", "", "", "", "", "", "", clean(phase), String(format: "%.3f", windowStart),
         String(format: "%.3f", windowEnd), flag(heard), flag(detected), notDetectedMessage.map(flag) ?? "",
         String(heardPhases), String(phasesWithBreathing), ""].joined(separator: ",")
    }

    /// Which microphone and speaker the session is using, as the system names them (Joel, 2026-12-11: to check a
    /// headphone run used the microphone we think it did). Names only, never sound. Written each time the microphone
    /// starts (Start and every Resume), in the phase column.
    static func routeRow(t: Double, inputs: [(name: String, type: String)],
                         outputs: [(name: String, type: String)]) -> String {
        func list(_ ports: [(name: String, type: String)]) -> String {
            ports.isEmpty ? "none" : ports.map { "\($0.name) (\($0.type))" }.joined(separator: " + ")
        }
        return ["route", String(format: "%.3f", t), "", "", "", "", "", "",
                clean("in: \(list(inputs)); out: \(list(outputs))"), "", "", "", "", "", "", "", ""].joined(separator: ",")
    }

    static func endRow(counted: Bool, heardPhases: Int, phasesWithBreathing: Int) -> String {
        ["end", "", "", "", "", "", "", "", counted ? "counted" : "not counted", "", "", "", "", "",
         String(heardPhases), String(phasesWithBreathing), ""].joined(separator: ",")
    }
}

/// Writes the rows to Documents as they come (a crash still leaves a file).
final class BreathingDetectRecorder {
    private var handle: FileHandle?
    let url: URL

    init?(directory: URL? = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
          date: Date = Date()) {
        guard let directory else { return nil }
        let url = directory.appendingPathComponent(BreathingDetectLog.fileName(date: date))
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let opened = try? FileHandle(forWritingTo: url) else { return nil }
        self.url = url
        handle = opened
        write(BreathingDetectLog.header)
    }

    func write(_ line: String) {
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }

    func close() {
        try? handle?.close()
        handle = nil
    }
}
#endif
