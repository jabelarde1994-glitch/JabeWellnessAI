//
//  BreathingCoach.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing coaches (Alex and Jabe) on the paced timer
//*======================================================================*//
// Joel, 2026-12-06: the coaches from round 3 (fix/breathing-voice-round-3, 83063d4 and after) come back to
// Paced Breathing WITHOUT the holds. They say only what the fixed timer already produces: each cue of
// `BreathingPlan.cues`, at the moment the tick hands it out, and one closing line when the session finishes.
// The voice is told what to say by the timer; nothing goes the other way. A new cue cuts off whatever is left
// of the last line, so the voice can never fall behind the timer.
//
// Same rule as the cue sound (option A, 2026-12-05): the coach is silent while breathing activity detection is
// on, so the speaker can never feed the microphone.
//
// Ported from round 3 unchanged: the coach choice and its saved key, the voice picker, the better-voice tip,
// Alex's portrait and its glow. Left on round 3: the spoken conversation (the microphone questions and their
// SafetyChecker path), the streak, the Sign in with Apple name, the 3D lungs and the "How it works" guide.
// Speech runs on the device (AVSpeechSynthesizer); no text leaves the phone.

import SwiftUI
import AVFoundation

// MARK: Coach choice

/// Alex (a female coach voice) or Jabe (a male voice), remembered on the device under round 3's key. Nothing is
/// preselected on a visit (pick first, Joel 2026-11-21); the saved value is only shown as "Last time". A value
/// saved earlier as "men" is the same male voice, so it is read as Jabe.
nonisolated enum BreathingVoiceChoice: String, CaseIterable, Identifiable, Sendable {
    case alex, jabe

    static let storageKey = "breathingVoiceGender"

    var id: String { rawValue }

    /// The choice a saved value stands for, or nil when nothing (or an unknown value) is saved.
    static func saved(_ raw: String?) -> BreathingVoiceChoice? {
        switch raw ?? "" {
        case "alex":        return .alex
        case "jabe", "men": return .jabe
        default:            return nil
        }
    }

    /// The name the coach goes by on screen.
    var coachName: String { self == .alex ? "Alex" : "Jabe" }
    var voiceDescription: String { self == .alex ? "Female voice" : "Male voice" }

    /// Alex's portrait in the asset catalog (a generated image, not a real person). Jabe has no portrait yet,
    /// so he gets a plain person symbol.
    var portraitImageName: String? { self == .alex ? "AlexPortrait" : nil }
}

// MARK: What the coach says

nonisolated enum BreathingCoachScript {
    static let pickQuestion = "Who would you like to breathe with?"
    static let pickHint = "Optional. Your coach speaks each cue. Tap again to breathe without a coach."
    static let lastTimeLabel = "Last time"
    static let voiceToggleTitle = "Coach voice"

    /// Said (by the coach, or VoiceOver without one) when a session ends and counts. Joel, Option A, 2026-12-08: it
    /// thanks the user; the screen keeps "Well done" with "You took a moment for yourself." under it.
    static var closingLine: String { "\(BreathingPhase.finished.label). Thank you for taking a moment for yourself." }

    /// The words for one cue of the timer. The first in and out say how long (the cue's own announcement);
    /// after that only "Breathe in" / "Breathe out", so a line ends well before the next cue.
    /// `short`: with detection on, "Breathe in" / "Breathe out" from the very first cue (Joel's 19:14 run, 2026-12-11:
    /// the first cycle's "Breathe in, 3 seconds" took about 2.7 s, and what the microphone hears while the coach speaks
    /// is dropped, so the first two phases could not be judged at all).
    static func line(for cue: BreathingCue, short: Bool) -> String {
        switch cue.phase {
        case .breatheIn, .breatheOut: return short ? cue.phase.label : line(for: cue)
        case .gettingReady, .natural, .finished: return line(for: cue)
        }
    }

    static func line(for cue: BreathingCue) -> String {
        switch cue.phase {
        case .breatheIn(let n) where n > 1, .breatheOut(let n) where n > 1:
            return cue.phase.label
        default:
            return cue.announcement
        }
    }

    /// How to get a better voice (round 3, 2026-11-21: names no menu path, because Apple moves and renames them).
    static let betterVoiceSteps = "For a more natural voice, open Settings and type \"Voices\" or \"Spoken\" in the "
        + "search field at the top. Choose English voices and download one marked Enhanced or Premium, such as "
        + "Ava (female) or Evan or Nathan (male). The app will use the best one installed when you open "
        + "Breathing again."

    static func betterVoiceTip(for coach: BreathingVoiceChoice) -> String {
        "This phone only has a basic voice for \(coach.coachName). " + betterVoiceSteps
    }

    /// Every fixed line on screen or spoken, for the wording test.
    static var all: [String] {
        [pickQuestion, pickHint, lastTimeLabel, voiceToggleTitle, closingLine, betterVoiceSteps]
    }

    // Round 3's voice settings: a little slower than Apple's default (0.5), the voice's own pitch, and a very
    // short breath before each line. No pause after a line: the next cue must not wait for it.
    static let voiceLanguage = "en-US"
    static let voiceRate: Float = 0.46
    static let preLineDelay: TimeInterval = 0.05

    /// Speaks with a coach picked and the voice on. Joel, option B (2026-12-08): with breathing activity detection on
    /// too, with or without headphones; the detector ignores the microphone while the coach speaks
    /// (BreathingSessionModel.coachEchoSeconds). `micAssistOn` no longer silences the coach.
    static func shouldSpeak(voiceOn: Bool, coach: BreathingVoiceChoice?, micAssistOn: Bool) -> Bool {
        voiceOn && coach != nil
    }
}

// MARK: Voice picker (round 3, unchanged)

/// A plain copy of the voice fields the picker needs, so the choice can be unit-tested without depending on
/// which voices a given device or simulator has installed.
nonisolated struct BreathingVoiceCandidate: Equatable, Sendable {
    let identifier: String
    let name:       String
    let language:   String
    let gender:     AVSpeechSynthesisVoiceGender
    let quality:    AVSpeechSynthesisVoiceQuality
    let isNovelty:  Bool
    let isPersonal: Bool

    /// Apple's old MacinTalk voices (Fred, Ralph, ...) sound more robotic than the current ones.
    var isLegacy: Bool { identifier.hasPrefix("com.apple.speech.synthesis.voice.") }
    /// Apple's Eloquence voices (Eddy, Flo, Reed, Rocko, Sandy, Shelley, Grandma, Grandpa).
    var isEloquence: Bool { identifier.hasPrefix("com.apple.eloquence.") }
    /// The old synthesizers that sound obviously robotic.
    var isRobotic: Bool { isLegacy || isEloquence }
    /// "Samantha (Enhanced)" -> "Samantha".
    var baseName: String { name.components(separatedBy: " (").first ?? name }
    /// Premium 3, Enhanced 2, compact 1, super-compact (what a phone ships with) 0.
    var qualityTier: Int {
        switch quality {
        case .premium:  return 3
        case .enhanced: return 2
        default:        return identifier.contains(".super-compact.") ? 0 : 1
        }
    }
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
///   1. Apple's current voices before the old robotic ones (MacinTalk: Fred, Ralph...; Eloquence: Eddy, Reed...)
///   2. Alex: a US voice before another English accent. Jabe: the best quality first, whatever the English
///      accent; the US accent only breaks a tie.
///   3. the best quality: Premium, Enhanced, compact, then super-compact
///   4. the preferred names, then the name. On a phone with no downloads Jabe gets the British Daniel.
/// nil = no voice of that kind: the system default en-US voice is used.
nonisolated enum BreathingVoicePicker {
    static let calmFemaleNames = ["Ava", "Zoe", "Samantha", "Allison", "Susan", "Nicky"]
    static let preferredMaleNames = ["Evan", "Nathan", "Aaron", "Tom", "Daniel"]

    static func pick(_ choice: BreathingVoiceChoice, from all: [BreathingVoiceCandidate],
                     language: String = BreathingCoachScript.voiceLanguage) -> BreathingVoiceCandidate? {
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

// MARK: The speaker (injectable for tests)

@MainActor
protocol BreathingCoachSpeaking: AnyObject {
    /// Picks the installed voice for the coach. Returns true when only a basic voice is available.
    func use(_ coach: BreathingVoiceChoice) -> Bool
    /// Says one line, cutting off whatever is left of the last one.
    func say(_ line: String)
    /// Stops at once and hands the audio back.
    func stop()
    /// Called with true when a line starts and false when nothing is being said (drives the portrait glow).
    var onSpeakingChange: ((Bool) -> Void)? { get set }
}

/// The one speech engine for the whole app (2026-12-08). It is created once and never freed. Before, each opening of
/// Breathing made a coach voice with its own AVSpeechSynthesizer and freed it on close, right after stopSpeaking,
/// while Apple's speech thread (AXSpeech) could still be finishing the cut-off line; a test run crashed there with
/// an over-release. One long-lived engine is Apple's recommended use. Main actor only.
@MainActor
enum BreathingSpeechEngine {
    static let shared = AVSpeechSynthesizer()
}

/// The real coach voice: AVSpeechSynthesizer on the device. It owns the audio session only while it has a line to
/// say, and the session model never calls it while the microphone is in use.
final class SystemBreathingCoachVoice: NSObject, BreathingCoachSpeaking, AVSpeechSynthesizerDelegate {
    var onSpeakingChange: ((Bool) -> Void)?

    /// The shared engine (BreathingSpeechEngine): this voice only borrows it, so closing Breathing never frees it.
    private var synthesizer: AVSpeechSynthesizer { BreathingSpeechEngine.shared }
    private var voice = AVSpeechSynthesisVoice(language: BreathingCoachScript.voiceLanguage)
    private var ownsAudioSession = false
    /// The line playing now; reports about older lines (cut off) are ignored.
    private var current: ObjectIdentifier?

    /// The engine in use (for tests).
    var engine: AVSpeechSynthesizer { synthesizer }

    func use(_ coach: BreathingVoiceChoice) -> Bool {
        let installed = AVSpeechSynthesisVoice.speechVoices().map(BreathingVoiceCandidate.init(voice:))
        let pick = BreathingVoicePicker.pick(coach, from: installed)
        if let pick, let chosen = AVSpeechSynthesisVoice(identifier: pick.identifier) {
            voice = chosen
        } else {
            voice = AVSpeechSynthesisVoice(language: BreathingCoachScript.voiceLanguage)
        }
        return BreathingVoicePicker.isBasic(pick)
    }

    func say(_ line: String) {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        prepareAudioSession()
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = voice
        utterance.rate = BreathingCoachScript.voiceRate
        utterance.preUtteranceDelay = BreathingCoachScript.preLineDelay
        #if DEBUG
        if let volume = BreathingDetectLog.coachVolume { utterance.volume = volume }   // simulator runs only
        #endif
        current = ObjectIdentifier(utterance)
        onSpeakingChange?(true)
        // The engine reports to whoever spoke last (the delegate is weak, so a closed screen's voice just drops out).
        synthesizer.delegate = self
        synthesizer.speak(utterance)
    }

    func stop() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        onSpeakingChange?(false)
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Plays through the silent switch and lowers other audio (music) while the coach speaks. When the microphone
    /// already runs (play-and-record, BreathingSession), the coach speaks through that session and leaves it alone:
    /// switching to playback would stop the microphone.
    private func prepareAudioSession() {
        guard !ownsAudioSession else { return }
        if SystemBreathingMicrophone.isRunning { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try session.setActive(true)
            ownsAudioSession = true
        } catch {
            ownsAudioSession = false
        }
    }

    private func ended(_ id: ObjectIdentifier) {
        guard current == id else { return }
        current = nil
        onSpeakingChange?(false)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }
}

// MARK: Portrait (round 3, unchanged apart from the name)

/// The portrait glow while the coach speaks. `level` runs from 0 (settled) to 1 (fullest swell). Pure, so tested.
nonisolated enum AlexPortraitGlow {
    /// One full swell and settle, in seconds.
    static let period: Double = 1.6
    /// Reduce Motion gets this steady glow while the coach speaks: lit, but no pulse.
    static let staticSpeakingLevel: Double = 0.6
    /// The pulse never dips below this while the coach speaks, so the glow does not vanish mid-line.
    static let floorLevel: Double = 0.3

    static func level(speaking: Bool, reduceMotion: Bool, time: Double) -> Double {
        guard speaking else { return 0 }
        guard !reduceMotion, time.isFinite else { return staticSpeakingLevel }
        let wave = (1 - cos(2 * Double.pi * time / period)) / 2
        return floorLevel + (1 - floorLevel) * wave
    }

    static func ringOpacity(_ level: Double) -> Double { 0.45 + 0.5 * level }
    static func haloOpacity(_ level: Double) -> Double { 0.9 * level }
}

/// The coach's picture in a circle with a cyan ring and a soft blue halo that swell while the coach speaks.
struct BreathingCoachPortrait: View {
    let coach: BreathingVoiceChoice
    let size: CGFloat
    var speaking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !speaking || reduceMotion)) { context in
            let level = AlexPortraitGlow.level(speaking: speaking, reduceMotion: reduceMotion,
                                               time: context.date.timeIntervalSinceReferenceDate)
            ZStack {
                Circle()
                    .fill(Color.blue)
                    .scaleEffect(1 + 0.08 * level)
                    .blur(radius: size / 16)
                    .opacity(AlexPortraitGlow.haloOpacity(level))
                if let imageName = coach.portraitImageName {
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
        .accessibilityHidden(true)
    }
}
