//
//  BreathingAirflow.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing: the airflow overlay over the breathing figure
//*======================================================================*//
// Joel, 2026-12-05. The figure (a 6-second video loop of a person with lungs in a translucent chest, holding a
// phone at chest level) shows no airflow, so the app draws it on top. In-breath: a bright path with small arrows
// from the nose, down the windpipe, into both lungs. Out-breath: from the lungs, up the windpipe, out through the
// mouth with the lips slightly parted.
//
// The overlay follows the fixed cue timer only (BreathingPlan's phases, the same ones the cues announce). It is
// made from the plan and the elapsed time, never from the microphone, and it never changes the timing.
// Reduce Motion: no moving path, only still arrows and a phase label. VoiceOver: decorative (hidden); the
// phase announcements already exist.
//
// Since 2026-12-07 the figure is Joel's real-breathing video (Jabe_breath_cloud.mp4) at all three paces, kept on
// the session clock (BreathingFigure.videoTime). If the file is missing, the drawn figure is used (one switch,
// BreathingFigure.videoFileName). All drawing is in normalised coordinates (0...1 across and down the figure's
// frame), unchanged from the drawn figure.

import SwiftUI
import AVFoundation

// MARK: Figure (the one switch)

nonisolated enum BreathingFigure {
    /// THE SWITCH. nil = the drawn placeholder. Once the 6-second loop is in the app, put its file name here
    /// (for example "breathing-figure.mp4"); the video then replaces the placeholder and the airflow is drawn
    /// over it unchanged. If the named file is missing, the placeholder is shown.
    ///
    /// Joel, 2026-12-07: the real-breathing video, the same file as the "How it works" guide (BreathingGuide), at
    /// all three paces. The airflow line and the 3D lungs stay on top of it, unchanged, on Standard and Slower.
    static let videoFileName: String? = BreathingGuide.videoFileName

    /// Width over height of the figure's frame. Kept at the drawn figure's 0.9 so the airflow and the 3D lungs land
    /// exactly where they did; the video (960 x 878) fills the frame and its sides are trimmed a little.
    static let aspectRatio = 0.9

    /// The video's own breath: 0-3 s in, 3-6 s out (Jabe_breath_cloud.mp4 is exactly 6.0 s, 30 fps).
    static let videoLoopSeconds = 6.0

    /// The video's URL, or nil (so the drawn figure is shown) when no name is set or the file is not in the app.
    static func videoURL(named name: String? = videoFileName, in bundle: Bundle = .main) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        return bundle.url(forResource: name, withExtension: nil)
    }

    /// Playback speed: the video's 6 s breath stretched to one in-and-out cycle of the pace. Standard 6/6 = 1,
    /// Slower 6/8 = 0.75. Natural has no cycle, so it loops at normal speed.
    static func videoRate(for pace: BreathingPace) -> Double {
        guard let half = pace.phaseSeconds, half > 0 else { return 1 }
        return videoLoopSeconds / (half * 2)
    }

    /// Where in the video the figure is at `t` seconds of the session clock. It starts at the first breath, so the
    /// video's breath in lines up with "Breathe in" (Standard, Slower); Natural is a plain loop from the same start,
    /// tied to nothing but the clock. The first frame during the lead-in. Under Reduce Motion, a still frame that
    /// shows the phase (the guide's: the cloud going in, the cloud coming out).
    static func videoTime(plan: BreathingPlan, elapsed t: Double, reduceMotion: Bool = false) -> Double {
        guard t.isFinite else { return 0 }
        if reduceMotion {
            switch plan.phase(at: t) {
            case .breatheIn:  return BreathingGuide.stillSeconds.first ?? 0
            case .breatheOut: return BreathingGuide.stillSeconds.last ?? 0
            case .gettingReady, .natural, .finished: return 0
            }
        }
        let breathing = max(0, t - BreathingPlan.leadInSeconds)
        let time = (breathing * videoRate(for: plan.pace)).truncatingRemainder(dividingBy: videoLoopSeconds)
        return time.isFinite ? time : 0
    }

    /// The video moves only while the session runs past the lead-in, and never under Reduce Motion.
    static func videoPlays(plan: BreathingPlan, elapsed t: Double, running: Bool, reduceMotion: Bool) -> Bool {
        guard running, !reduceMotion else { return false }
        switch plan.phase(at: t) {
        case .breatheIn, .breatheOut, .natural: return true
        case .gettingReady, .finished: return false
        }
    }
}

// MARK: What to draw (pure, tested)

nonisolated enum BreathingAirflowDirection: Equatable, Sendable { case inward, outward }

nonisolated struct BreathingAirflow: Equatable, Sendable {
    /// The path finishes drawing at this share of the phase, then stays until it fades.
    static let drawFraction = 0.7
    /// The path fades out over the last part of the phase.
    static let fadeSeconds = 0.6

    let phase: BreathingPhase
    /// nil before the first breath, after the last one, and in natural breathing: nothing is drawn.
    let direction: BreathingAirflowDirection?
    /// 0...1 through the current in or out phase, on the cue timer.
    let progress: Double
    /// False under Reduce Motion (and when nothing is drawn).
    let animatesPath: Bool
    /// How much of the path is drawn, 0...1.
    let trimEnd: Double
    let opacity: Double
    /// The phase label, shown with the still arrows under Reduce Motion only.
    let caption: String?

    init(plan: BreathingPlan, elapsed t: Double, reduceMotion: Bool) {
        let phase = plan.phase(at: t)
        self.phase = phase
        let direction: BreathingAirflowDirection?
        switch phase {
        case .breatheIn:  direction = .inward
        case .breatheOut: direction = .outward
        case .gettingReady, .natural, .finished: direction = nil
        }
        self.direction = direction
        let window = plan.phaseWindow(at: t)
        let length = window.end - window.start
        guard let direction, length.isFinite, length > 0 else {
            progress = 0; animatesPath = false; trimEnd = 0; opacity = 0; caption = nil
            return
        }
        let progress = min(1, max(0, (t - window.start) / length))
        self.progress = progress
        if reduceMotion {
            animatesPath = false
            trimEnd = 1
            opacity = 1
            caption = direction == .inward ? BreathingCopy.airflowIn : BreathingCopy.airflowOut
        } else {
            animatesPath = true
            let drawn = min(1, progress / Self.drawFraction)
            trimEnd = (1 - cos(Double.pi * drawn)) / 2
            let fadeFrom = max(0, 1 - Self.fadeSeconds / length)
            opacity = progress <= fadeFrom ? 1 : max(0, (1 - progress) / (1 - fadeFrom))
            caption = nil
        }
    }

    /// Whether the arrow at `fraction` along the path is on screen: once the path has reached it, or always
    /// (still) under Reduce Motion.
    func showsArrow(at fraction: Double) -> Bool {
        guard direction != nil else { return false }
        return !animatesPath || trimEnd >= fraction
    }
}

// MARK: Style

nonisolated enum BreathingAirflowStyle {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// The airflow: pale, bright and thick, so it reads clearly over the red lungs and their vessels.
    static let pathRGB: RGB = (0.80, 0.98, 1.0)
    static let pathWidth: CGFloat = 4.5
    static let glowWidth: CGFloat = 12
    static let arrowWidth: CGFloat = 3
    /// The lung vessels in the placeholder: dark red and thin.
    static let vesselRGB: RGB = (0.50, 0.06, 0.10)
    static let vesselWidth: CGFloat = 1.2

    static func luminance(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
    static func color(_ c: RGB) -> Color { Color(red: c.r, green: c.g, blue: c.b) }
}

// MARK: Geometry (normalised, 0...1 across and down)

nonisolated struct BreathingEllipse: Sendable {
    let center: CGPoint
    let rx: CGFloat
    let ry: CGFloat

    func contains(_ p: CGPoint) -> Bool {
        let dx = (p.x - center.x) / rx, dy = (p.y - center.y) / ry
        return dx * dx + dy * dy <= 1
    }

    func rect(in size: CGSize) -> CGRect {
        CGRect(x: (center.x - rx) * size.width, y: (center.y - ry) * size.height,
               width: rx * 2 * size.width, height: ry * 2 * size.height)
    }
}

nonisolated enum BreathingAirflowGeometry {
    static let head = BreathingEllipse(center: CGPoint(x: 0.5, y: 0.19), rx: 0.13, ry: 0.14)
    static let nose = CGPoint(x: 0.5, y: 0.205)
    static let mouth = CGPoint(x: 0.5, y: 0.268)
    static let leftLung = BreathingEllipse(center: CGPoint(x: 0.38, y: 0.69), rx: 0.10, ry: 0.15)
    static let rightLung = BreathingEllipse(center: CGPoint(x: 0.62, y: 0.69), rx: 0.10, ry: 0.15)

    /// Where the windpipe splits; both lungs' routes share everything above it.
    private static let split = CGPoint(x: 0.5, y: 0.53)
    /// Windpipe and the left bronchus, top to bottom.
    private static let windpipe: [CGPoint] = [CGPoint(x: 0.5, y: 0.32), CGPoint(x: 0.5, y: 0.42), split]
    private static let leftBranch: [CGPoint] = [CGPoint(x: 0.465, y: 0.565), CGPoint(x: 0.43, y: 0.60),
                                                CGPoint(x: 0.405, y: 0.65), CGPoint(x: 0.39, y: 0.72)]

    /// In: from the air in front of the face, into the nose, down the windpipe, into the left lung.
    /// Out: from the left lung, up the windpipe, out through the mouth. With `rightLung`, the same route with only
    /// the branch below the split mirrored, so both routes share the nose, windpipe and mouth exactly.
    static func rawRoute(_ direction: BreathingAirflowDirection, rightLung: Bool = false) -> [CGPoint] {
        let branch = rightLung ? mirrored(leftBranch) : leftBranch
        switch direction {
        case .inward:
            return [CGPoint(x: 0.76, y: 0.14), CGPoint(x: 0.66, y: 0.17), CGPoint(x: 0.575, y: 0.195), nose,
                    CGPoint(x: 0.5, y: 0.25)] + windpipe + branch
        case .outward:
            return branch.reversed() + windpipe.reversed() + [mouth, CGPoint(x: 0.57, y: 0.276),
                    CGPoint(x: 0.68, y: 0.292), CGPoint(x: 0.80, y: 0.31)]
        }
    }

    static let smoothing = 8

    /// The route, smoothed through every point (Catmull-Rom), for drawing and for placing arrows.
    static func route(_ direction: BreathingAirflowDirection, rightLung: Bool = false) -> [CGPoint] {
        smooth(rawRoute(direction, rightLung: rightLung))
    }

    static func mirrored(_ points: [CGPoint]) -> [CGPoint] { points.map { CGPoint(x: 1 - $0.x, y: $0.y) } }

    /// Share of the route's length at which it reaches the split (the two lungs' routes overlap past it on the
    /// way in, and before it on the way out).
    static func splitFraction(_ direction: BreathingAirflowDirection, in size: CGSize) -> Double {
        let raw = rawRoute(direction)
        guard let index = raw.firstIndex(of: split) else { return 0 }
        let points = scaled(route(direction), to: size)
        let lengths = cumulativeLengths(points)
        guard let total = lengths.last, total > 0 else { return 0 }
        return Double(lengths[min(index * smoothing, lengths.count - 1)] / total)
    }

    /// Where the arrows sit, as shares of the route's length.
    static func arrowFractions(_ direction: BreathingAirflowDirection) -> [Double] {
        switch direction {
        case .inward:  return [0.1, 0.45, 0.62, 0.92]    // before the nose, windpipe twice, in the lung
        case .outward: return [0.1, 0.4, 0.55, 0.86]     // in the lung, windpipe twice, past the mouth
        }
    }

    static func scaled(_ points: [CGPoint], to size: CGSize) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
    }

    static func smooth(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var result: [CGPoint] = []
        for i in 0..<(points.count - 1) {
            let p0 = points[max(0, i - 1)], p1 = points[i], p2 = points[i + 1], p3 = points[min(points.count - 1, i + 2)]
            for step in 0..<smoothing {
                let t = CGFloat(step) / CGFloat(smoothing), t2 = t * t, t3 = t2 * t
                func axis(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3)
                }
                result.append(CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        if let last = points.last { result.append(last) }
        return result
    }

    static func cumulativeLengths(_ points: [CGPoint]) -> [CGFloat] {
        var lengths: [CGFloat] = [0]
        for i in 1..<max(1, points.count) {
            lengths.append(lengths[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y))
        }
        return lengths
    }

    /// The point at `fraction` of the route's length, and the direction of travel there (radians).
    static func placement(on points: [CGPoint], at fraction: Double) -> (point: CGPoint, angle: Double) {
        let lengths = cumulativeLengths(points)
        guard points.count > 1, let total = lengths.last, total > 0 else { return (points.first ?? .zero, 0) }
        let target = CGFloat(min(1, max(0, fraction))) * total
        let i = max(1, min(points.count - 1, lengths.firstIndex { $0 >= target } ?? points.count - 1))
        let a = points[i - 1], b = points[i]
        let span = lengths[i] - lengths[i - 1]
        let k = span > 0 ? (target - lengths[i - 1]) / span : 0
        return (CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), Double(atan2(b.y - a.y, b.x - a.x)))
    }

    /// A small open arrowhead with its tip at `point`, pointing along `angle`.
    static func chevron(at point: CGPoint, angle: Double, size: CGFloat) -> Path {
        var path = Path()
        for wing in [angle + .pi * 0.8, angle - .pi * 0.8] {
            path.move(to: point)
            path.addLine(to: CGPoint(x: point.x + size * CGFloat(cos(wing)), y: point.y + size * CGFloat(sin(wing))))
        }
        return path
    }
}

// MARK: Views

/// The figure with the airflow on top. Decorative: hidden from VoiceOver (the cues are announced already).
struct BreathingAirflowPanel: View {
    let airflow: BreathingAirflow
    let reduceMotion: Bool
    /// The airflow at a screen frame's date (BreathingSessionModel.airflow(at:)). When given, the line is drawn every
    /// frame from the session clock (revision 2, 2026-12-11: it used to step at the 10 Hz tick); nil uses `airflow`.
    var airflowAt: ((Date) -> BreathingAirflow)? = nil
    /// How full the 3D lungs are (BreathingFigureLungs.air); nil draws the figure's flat lungs instead.
    var lungsAir: Double? = nil
    var paused = false
    /// The pace, the video's place on the session clock and whether it moves (BreathingFigure.videoTime/videoPlays).
    var pace: BreathingPace = .standard
    var videoTime: Double = 0
    var videoPlaying = false

    var body: some View {
        // 2026-12-08: the same lungs as the "How it works" guide: the video's own lungs when the video is there; the
        // 3D lungs, under the airflow line, only on the drawn fallback (which then leaves out its flat lungs).
        let figureIsVideo = BreathingFigure.videoURL() != nil
        let lungs = BreathingFigureLungs.shown(pace: pace, figureIsVideo: figureIsVideo) ? lungsAir : nil
        VStack(spacing: 8) {
            ZStack {
                BreathingFigureBackground(drawsLungs: lungs == nil, videoTime: videoTime,
                                          videoRate: BreathingFigure.videoRate(for: pace), videoPlaying: videoPlaying)
                if let lungs {
                    GeometryReader { geo in
                        let frame = BreathingFigureLungs.frame(in: geo.size)
                        BreathingLungs3DView(air: lungs, paused: paused)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
                if let airflowAt, !reduceMotion {
                    TimelineView(.animation(paused: paused)) { context in
                        BreathingAirflowOverlay(airflow: airflowAt(context.date), stepped: false)
                    }
                } else {
                    BreathingAirflowOverlay(airflow: airflow)
                }
            }
            .aspectRatio(BreathingFigure.aspectRatio, contentMode: .fit)
            .frame(maxHeight: 260)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            if reduceMotion {
                Text(airflow.caption ?? " ")
                    .font(.subheadline).fontWeight(.semibold).foregroundColor(.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

struct BreathingAirflowOverlay: View {
    let airflow: BreathingAirflow
    /// True when `airflow` only changes at the 10 Hz tick, so each change slides over 0.1 s. False when it is drawn
    /// every frame (no slide needed, it would only lag).
    var stepped = true

    var body: some View {
        GeometryReader { geo in
            if let direction = airflow.direction {
                flow(direction, size: geo.size)
                    .id(direction)
                    .transition(.identity)
            }
        }
    }

    private func flow(_ direction: BreathingAirflowDirection, size: CGSize) -> some View {
        let style = BreathingAirflowStyle.self
        let bright = style.color(style.pathRGB)
        let routes = [BreathingAirflowGeometry.route(direction),
                      BreathingAirflowGeometry.route(direction, rightLung: true)]
        let split = BreathingAirflowGeometry.splitFraction(direction, in: size)
        let arrowSize = size.width * 0.045
        return ZStack {
            if airflow.animatesPath {
                ForEach(0..<routes.count, id: \.self) { i in
                    BreathingRouteShape(points: routes[i]).trim(from: 0, to: airflow.trimEnd)
                        .stroke(bright.opacity(0.4), style: StrokeStyle(lineWidth: style.glowWidth, lineCap: .round, lineJoin: .round))
                        .blur(radius: 4)
                    BreathingRouteShape(points: routes[i]).trim(from: 0, to: airflow.trimEnd)
                        .stroke(bright, style: StrokeStyle(lineWidth: style.pathWidth, lineCap: .round, lineJoin: .round))
                }
            }
            ForEach(0..<routes.count, id: \.self) { i in
                let points = BreathingAirflowGeometry.scaled(routes[i], to: size)
                // The second lung's route only adds arrows where it doesn't overlap the first.
                let fractions = BreathingAirflowGeometry.arrowFractions(direction).filter { f in
                    i == 0 || (direction == .inward ? f > split : f < split)
                }
                ForEach(fractions, id: \.self) { f in
                    let place = BreathingAirflowGeometry.placement(on: points, at: f)
                    BreathingAirflowGeometry.chevron(at: place.point, angle: place.angle, size: arrowSize)
                        .stroke(bright, style: StrokeStyle(lineWidth: style.arrowWidth, lineCap: .round, lineJoin: .round))
                        .shadow(color: .black.opacity(0.6), radius: 1.5)
                        .opacity(airflow.showsArrow(at: f) ? 1 : 0)
                }
            }
            if direction == .outward { partedLips(size: size) }
        }
        .opacity(airflow.opacity)
        .animation(airflow.animatesPath && stepped ? .linear(duration: 0.1) : nil, value: airflow.trimEnd)
        .animation(airflow.animatesPath && stepped ? .linear(duration: 0.1) : nil, value: airflow.opacity)
    }

    /// Lips slightly parted for the out-breath.
    private func partedLips(size: CGSize) -> some View {
        let m = BreathingAirflowGeometry.mouth
        return Ellipse()
            .fill(Color(red: 0.12, green: 0.05, blue: 0.08))
            .overlay(Ellipse().stroke(Color(red: 0.85, green: 0.55, blue: 0.58), lineWidth: 1.5))
            .frame(width: size.width * 0.06, height: size.height * 0.02)
            .position(x: m.x * size.width, y: m.y * size.height)
    }
}

/// A route in normalised coordinates, stretched to the frame; trimmable, so it can draw itself over the phase.
struct BreathingRouteShape: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let scaled = BreathingAirflowGeometry.scaled(points, to: rect.size)
        guard let first = scaled.first else { return path }
        path.move(to: first)
        path.addLines(Array(scaled.dropFirst()))
        return path
    }
}

/// The figure behind the airflow: the real-breathing video (BreathingFigure.videoFileName), or the drawn figure
/// when the file is missing.
struct BreathingFigureBackground: View {
    /// False when the 3D lungs are drawn on top (BreathingLungs3D.swift): the drawn figure then leaves out its flat
    /// lungs and bronchi.
    var drawsLungs = true
    var videoTime: Double = 0
    var videoRate: Double = 1
    var videoPlaying = false

    var body: some View {
        if let url = BreathingFigure.videoURL() {
            BreathingLoopingVideo(url: url, time: videoTime, rate: videoRate, playing: videoPlaying)
        } else {
            BreathingFigurePlaceholder(drawsLungs: drawsLungs)
        }
    }
}

/// A drawn stand-in with the video's framing: head, shoulders, red lungs in a translucent chest, and a phone held
/// at chest level. Deliberately plain: no real person's likeness.
struct BreathingFigurePlaceholder: View {
    var drawsLungs = true

    var body: some View {
        Canvas { context, size in
            let g = BreathingAirflowGeometry.self
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
            let body = Color(red: 0.78, green: 0.84, blue: 0.94)

            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.15),
                                                                 Color(red: 0.10, green: 0.14, blue: 0.24)]),
                                               startPoint: .zero, endPoint: p(0, 1)))

            // Shoulders and chest (translucent), then the neck.
            var torso = Path()
            torso.move(to: p(0.04, 1.02))
            torso.addLine(to: p(0.06, 0.60))
            torso.addQuadCurve(to: p(0.30, 0.445), control: p(0.08, 0.47))
            torso.addLine(to: p(0.44, 0.415))
            torso.addLine(to: p(0.56, 0.415))
            torso.addLine(to: p(0.70, 0.445))
            torso.addQuadCurve(to: p(0.94, 0.60), control: p(0.92, 0.47))
            torso.addLine(to: p(0.96, 1.02))
            torso.closeSubpath()
            context.fill(torso, with: .color(body.opacity(0.14)))
            context.stroke(torso, with: .color(body.opacity(0.35)), lineWidth: 1.5)
            let neck = Path(CGRect(x: 0.45 * size.width, y: 0.31 * size.height,
                                   width: 0.10 * size.width, height: 0.11 * size.height))
            context.fill(neck, with: .color(body.opacity(0.14)))

            // Head, closed eyes, nose, closed lips.
            let head = Path(ellipseIn: g.head.rect(in: size))
            context.fill(head, with: .color(body.opacity(0.20)))
            context.stroke(head, with: .color(body.opacity(0.45)), lineWidth: 1.5)
            var face = Path()
            for x in [0.45, 0.55] as [CGFloat] {
                face.move(to: p(x - 0.025, 0.165))
                face.addQuadCurve(to: p(x + 0.025, 0.165), control: p(x, 0.18))
            }
            face.move(to: p(0.5, 0.165))
            face.addLine(to: p(0.49, 0.20))
            face.addLine(to: p(0.505, 0.207))
            context.stroke(face, with: .color(body.opacity(0.55)), lineWidth: 1.2)
            var lips = Path()
            lips.move(to: p(0.47, 0.266))
            lips.addQuadCurve(to: p(0.53, 0.266), control: p(0.5, 0.276))
            context.stroke(lips, with: .color(Color(red: 0.85, green: 0.55, blue: 0.58).opacity(0.8)), lineWidth: 1.5)

            // Windpipe and the two bronchi (pale, under the lungs' colour).
            // With the 3D lungs on top, only the top of the windpipe is drawn: the 3D windpipe carries on from it.
            var airway = Path()
            airway.move(to: p(0.5, 0.30))
            airway.addLine(to: p(0.5, drawsLungs ? 0.53 : 0.43))
            if drawsLungs {
                airway.move(to: p(0.5, 0.53)); airway.addLine(to: p(0.43, 0.60))
                airway.move(to: p(0.5, 0.53)); airway.addLine(to: p(0.57, 0.60))
            }
            context.stroke(airway, with: .color(Color(red: 0.95, green: 0.75, blue: 0.78).opacity(0.35)),
                           style: StrokeStyle(lineWidth: size.width * 0.03, lineCap: .round))

            // Lungs: red, translucent, with thin dark vessels (left out when the 3D lungs are drawn on top).
            for lung in (drawsLungs ? [g.leftLung, g.rightLung] : []) {
                let shape = Path(ellipseIn: lung.rect(in: size))
                context.fill(shape, with: .color(Color(red: 0.82, green: 0.16, blue: 0.20).opacity(0.55)))
                context.stroke(shape, with: .color(Color(red: 0.90, green: 0.30, blue: 0.32).opacity(0.8)), lineWidth: 1.2)
            }
            let leftVessels: [[CGPoint]] = [
                [CGPoint(x: 0.43, y: 0.60), CGPoint(x: 0.39, y: 0.64), CGPoint(x: 0.34, y: 0.70), CGPoint(x: 0.31, y: 0.76)],
                [CGPoint(x: 0.39, y: 0.64), CGPoint(x: 0.40, y: 0.74), CGPoint(x: 0.37, y: 0.80)],
                [CGPoint(x: 0.34, y: 0.70), CGPoint(x: 0.31, y: 0.64)],
                [CGPoint(x: 0.40, y: 0.74), CGPoint(x: 0.43, y: 0.79)],
                [CGPoint(x: 0.36, y: 0.61), CGPoint(x: 0.33, y: 0.58)]
            ]
            var vessels = Path()
            for line in drawsLungs ? leftVessels + leftVessels.map(g.mirrored) : [] {
                guard let first = line.first else { continue }
                vessels.move(to: p(first.x, first.y))
                for point in line.dropFirst() { vessels.addLine(to: p(point.x, point.y)) }
            }
            context.stroke(vessels, with: .color(BreathingAirflowStyle.color(BreathingAirflowStyle.vesselRGB)),
                           lineWidth: BreathingAirflowStyle.vesselWidth)

            // The phone, held at chest level.
            let phone = Path(roundedRect: CGRect(x: 0.40 * size.width, y: 0.86 * size.height,
                                                 width: 0.20 * size.width, height: 0.18 * size.height),
                             cornerRadius: size.width * 0.03)
            context.fill(phone, with: .color(Color(red: 0.07, green: 0.07, blue: 0.09)))
            context.stroke(phone, with: .color(body.opacity(0.5)), lineWidth: 1.2)
            let screen = Path(roundedRect: CGRect(x: 0.415 * size.width, y: 0.875 * size.height,
                                                  width: 0.17 * size.width, height: 0.16 * size.height),
                              cornerRadius: size.width * 0.02)
            context.fill(screen, with: .color(Color.teal.opacity(0.35)))
        }
    }
}

/// The figure video, muted, kept on the session clock: it plays at the pace's speed and, whenever it is more than
/// `maxDrift` away from where the clock says it should be (a loop's end, a pause, a hiccup), it jumps back into
/// place. So it can never run ahead of or behind the cues, and it never moves the timer.
struct BreathingLoopingVideo: UIViewRepresentable {
    let url: URL
    var time: Double = 0
    var rate: Double = 1
    var playing = false

    func makeUIView(context: Context) -> BreathingLoopingVideoView {
        let view = BreathingLoopingVideoView(url: url)
        view.follow(time: time, rate: rate, playing: playing)
        return view
    }

    func updateUIView(_ uiView: BreathingLoopingVideoView, context: Context) {
        uiView.follow(time: time, rate: rate, playing: playing)
    }
}

final class BreathingLoopingVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    /// How far the video may stray from the clock before it is put back (the screen updates ten times a second).
    static let maxDrift = 0.15

    private let player: AVPlayer

    init(url: URL) {
        player = AVPlayer(url: url)
        super.init(frame: .zero)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        if let playerLayer = layer as? AVPlayerLayer {
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
        }
    }

    required init?(coder: NSCoder) { nil }

    func follow(time: Double, rate: Double, playing: Bool) {
        let target = time.isFinite ? max(0, time) : 0
        let now = player.currentTime().seconds
        if !now.isFinite || abs(now - target) > Self.maxDrift {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        let speed = Float(rate.isFinite && rate > 0 ? rate : 1)
        if playing {
            if player.rate != speed { player.rate = speed }
        } else if player.rate != 0 {
            player.pause()
        }
    }
}
