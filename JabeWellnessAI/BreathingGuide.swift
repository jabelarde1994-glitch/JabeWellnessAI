//
//  BreathingGuide.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing: the "How it works" guide
//*======================================================================*//
// The guide comes from round 3 (fix/breathing-voice-round-3: bff0de6, then 7dd535d), ported to Paced Breathing
// on 2026-12-07. It shows on the first open of Breathing and again from the "How it works" button, which only
// appears while no session runs, so it can never interrupt a breath. Skip and Got it both close it and mark it
// seen (one on-device Bool, `breathingGuideSeen`). Reduce Motion and VoiceOver get the steps as still panels.
//
// Joel, 2026-12-07: "replace the Stickman with Human 3D Animation". Round 3's 3D stick figure (BreathingGuideScene
// and BreathingGuideFigure) is not ported. Joel's video plays in its place: Jabe_breath_cloud.mp4, a person holding
// a phone, 6 s, no sound: 3 s breathing in through the nose (a soft cloud goes in, the lungs in the video fill),
// 3 s breathing out through the mouth (the cloud comes out, they empty). Measured on the file: the lungs are
// fullest at 3.0 s. The step words follow the video's own clock, so they change exactly when its breath does.
// If the file is missing, the 3D lungs (BreathingLungs3D.swift) fill and empty on the same 3 s + 3 s loop instead.
//
// Changed from round 3: no holds, no "lung" in any word (the Breathing wording rules), and the words no longer say
// "Nothing is measured", because breathing activity detection is now an option. Nothing here touches the timer.

import SwiftUI
import AVFoundation
import Combine

nonisolated enum BreathingGuide {
    struct Step: Equatable {
        let title: String
        let sentence: String
        /// What VoiceOver reads for the step: one sentence-like line.
        var spoken: String { title + ". " + sentence }
    }

    enum Presentation: Equatable { case animated, still }

    /// The only thing saved: whether the guide has been seen (one Bool).
    static let seenKey = "breathingGuideSeen"

    static let heading = "How breathing works"
    static let intro   = "Jabe paces each breath with a timer. Breathe in as the circle grows and out as it gets smaller, gently, at a pace that feels comfortable."
    static let steps: [Step] = [
        Step(title: "Breathe in", sentence: "Breathe in gently through your nose while the circle grows."),
        Step(title: "Breathe out", sentence: "Breathe out gently through your mouth while the circle gets smaller."),
    ]
    static let buttonTitle = "How it works"
    static let skipTitle   = "Skip"
    static let doneTitle   = "Got it"

    /// Every word the guide can show or VoiceOver can read (checked against the Breathing wording rules).
    static var allCopy: [String] {
        [heading, intro, buttonTitle, skipTitle, doneTitle] + steps.flatMap { [$0.title, $0.sentence, $0.spoken] }
    }

    static func showsOnOpen(in defaults: UserDefaults = .standard) -> Bool { !defaults.bool(forKey: seenKey) }
    static func markSeen(in defaults: UserDefaults = .standard) { defaults.set(true, forKey: seenKey) }

    /// The "How it works" button: only while no session runs (before Start, or after it finished), and not while
    /// the guide is already showing.
    @MainActor static func buttonShown(status: BreathingSessionModel.Status, guideShowing: Bool) -> Bool {
        !guideShowing && (status == .setup || status == .finished)
    }

    /// Reduce Motion: nothing moves. VoiceOver: all the steps can be read in turn instead of one changing line.
    static func presentation(reduceMotion: Bool, voiceOver: Bool) -> Presentation {
        reduceMotion || voiceOver ? .still : .animated
    }

    // MARK: The video and its loop

    /// Joel's video. If it is missing from the app, the 3D lungs are shown instead.
    static let videoFileName: String? = "Jabe_breath_cloud.mp4"
    /// Width over height of the video (960 x 878).
    static let videoAspectRatio = 960.0 / 878.0

    static func videoURL(named name: String? = videoFileName, in bundle: Bundle = .main) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        return bundle.url(forResource: name, withExtension: nil)
    }

    /// The video's breath: 3 s in, then 3 s out.
    static let stepSeconds = 3.0
    static var loopSeconds: Double { stepSeconds * Double(steps.count) }

    /// Which step is showing at `time` seconds into the loop (the video's own time, or the fallback's clock).
    static func step(at time: Double) -> Int {
        guard time.isFinite, time >= 0 else { return 0 }
        return Int(time.truncatingRemainder(dividingBy: loopSeconds) / stepSeconds) % steps.count
    }

    /// The still panels' frames: the cloud going in at the nose, and coming out of the mouth.
    static let stillSeconds: [Double] = [2.2, 4.4]

    /// The fallback's 3D lungs: fill over step 1, empty over step 2, eased, so the loop never jumps.
    static func air(at time: Double) -> Double {
        guard time.isFinite, time >= 0 else { return 0 }
        let local = time.truncatingRemainder(dividingBy: loopSeconds)
        let index = step(at: time)
        let progress = (local - Double(index) * stepSeconds) / stepSeconds
        return index == 0 ? ease(progress) : 1 - ease(progress)
    }

    /// The fallback's still panels: full after the breath in, empty after the breath out.
    static func stillAir(_ index: Int) -> Double { index == 0 ? 1 : 0 }

    /// Smooth start and stop (smoothstep), clamped to 0...1.
    static func ease(_ x: Double) -> Double {
        let c = x.isFinite ? min(1, max(0, x)) : 0
        return c * c * (3 - 2 * c)
    }
}

// MARK: The video player

/// Plays the guide video looped and muted (the file has no sound) and tells the screen where the video is, so the
/// step words follow it. No URL: no player, and the screen uses its own clock and the 3D lungs.
@MainActor
final class BreathingGuideVideo: ObservableObject {
    let player: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    init(url: URL?) {
        guard let url else { player = nil; return }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        self.player = player
    }

    /// Seconds into the current loop, or nil without a video.
    var seconds: Double? {
        guard let player else { return nil }
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    func play() { player?.play() }
    func pause() { player?.pause() }
}

struct BreathingGuidePlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> BreathingGuidePlayerUIView {
        let view = BreathingGuidePlayerUIView()
        view.playerLayer?.player = player
        view.playerLayer?.videoGravity = .resizeAspect
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: BreathingGuidePlayerUIView, context: Context) {}
}

final class BreathingGuidePlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
}

/// One still frame of the guide video (Reduce Motion, VoiceOver). Until the frame is ready, or if it can't be read,
/// the 3D lungs show the same moment.
struct BreathingGuideStillFrame: View {
    let url: URL?
    let seconds: Double
    let fallbackAir: Double

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                BreathingLungs3DView(air: fallbackAir, paused: true).aspectRatio(1, contentMode: .fit)
            }
        }
        .task(id: seconds) {
            guard let url else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let frame = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image {
                image = UIImage(cgImage: frame)
            }
        }
    }
}

// MARK: The screen

/// The "How it works" screen: the looping video with one step's words at a time, or (Reduce Motion, VoiceOver)
/// the steps as still panels. Skip and Got it both close it and mark it seen.
struct BreathingGuideView: View {
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @StateObject private var video: BreathingGuideVideo
    @State private var start = Date()
    private let url: URL?

    init(onClose: @escaping () -> Void, url: URL? = BreathingGuide.videoURL()) {
        self.onClose = onClose
        self.url = url
        _video = StateObject(wrappedValue: BreathingGuideVideo(url: url))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                Button(BreathingGuide.skipTitle, action: onClose)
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
                Text(BreathingGuide.doneTitle).fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .accessibilityIdentifier("breathingGuideDone")
        }
    }

    private var animated: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let time = video.seconds ?? context.date.timeIntervalSince(start)
            let index = BreathingGuide.step(at: time)
            VStack(spacing: 12) {
                figure(time: time)
                    .frame(maxHeight: 300)
                    .accessibilityHidden(true)
                stepText(index)
                    .frame(minHeight: 72, alignment: .top)
                HStack(spacing: 8) {
                    ForEach(BreathingGuide.steps.indices, id: \.self) { i in
                        Circle().fill(i == index ? Color.teal : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .onAppear { video.play() }
        .onDisappear { video.pause() }
    }

    @ViewBuilder private func figure(time: Double) -> some View {
        if let player = video.player {
            BreathingGuidePlayerView(player: player)
                .aspectRatio(BreathingGuide.videoAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .accessibilityIdentifier("breathingGuideVideo")
        } else {
            BreathingLungs3DView(air: BreathingGuide.air(at: time))
                .aspectRatio(1, contentMode: .fit)
                .accessibilityIdentifier("breathingGuideLungs")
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
                        BreathingGuideStillFrame(url: url, seconds: BreathingGuide.stillSeconds[i],
                                                 fallbackAir: BreathingGuide.stillAir(i))
                            .frame(height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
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
