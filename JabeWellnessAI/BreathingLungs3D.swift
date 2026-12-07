//
//  BreathingLungs3D.swift
//  JabeWellnessAI
//
//*======================================================================*//
// MARK: - Breathing: the 3D lungs inside the airflow figure
//*======================================================================*//
// Joel, 2026-12-07: "Bring back the 3D lungs during Breathe in and Breathe out", keeping the airflow figure.
// The model, the air shader and the scene are round 3's (fix/breathing-voice-round-3, 3d662a1, 83063d4, 77bc5da),
// copied without the holds and without round 3's timer (TimerLungs). Here the lungs sit INSIDE the airflow figure,
// in place of its flat drawn lungs, so the airflow line runs down the windpipe into them.
//
// They follow the fixed cue timer only: BreathingFigureLungs.air is worked out from the plan and the elapsed time
// (the same inputs as the circle and the cues), never from the microphone, and nothing here can move the timer.
// They fill over "Breathe in" and empty over "Breathe out", in step with the circle; they rest empty before the
// first breath and after the last; paused, they stay where they are. Reduce Motion: a steady half-full look with
// nothing moving (round 3's rule). The figure is decorative and hidden from VoiceOver, and nothing here is text,
// so the word "lung" never reaches the screen.

import SwiftUI
import SceneKit
import simd

// MARK: Where the lungs sit in the figure, and how full they are (pure, tested)

nonisolated enum BreathingFigureLungs {
    /// The 3D view is square; its width as a share of the figure's width.
    static let viewWidth: CGFloat = 0.64
    /// Where the windpipe splits in the drawn figure (BreathingAirflowGeometry's split). The 3D windpipe splits here
    /// too, so the airflow line runs into the 3D lungs.
    static let splitY: CGFloat = 0.53
    /// The top of the phone the drawn figure holds; the lungs stay above it even at a full breath.
    static let phoneTopY: CGFloat = 0.86

    /// The view's side as a share of the figure's height (the figure is BreathingFigure.aspectRatio wide per 1 tall).
    static var viewHeightShare: CGFloat { viewWidth * CGFloat(BreathingFigure.aspectRatio) }

    /// The view's centre, as a share of the figure's height, placed so the 3D windpipe splits at `splitY`.
    static var centreY: CGFloat {
        splitY + CGFloat(Lungs3D.carina.y) / CGFloat(2 * Lungs3D.viewHalfExtent) * viewHeightShare
    }

    /// Where a point of the 3D model lands in the figure (0...1 across and down), facing front.
    static func normalized(_ p: SIMD3<Float>) -> CGPoint {
        let half = CGFloat(Lungs3D.viewHalfExtent)
        return CGPoint(x: 0.5 + CGFloat(p.x) / half * viewWidth / 2,
                       y: centreY - CGFloat(p.y) / half * viewHeightShare / 2)
    }

    /// The box a mesh covers in the figure (0...1 across and down).
    static func normalizedBounds(of mesh: Lungs3D.Mesh) -> CGRect {
        let points = mesh.positions.map(normalized)
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The 3D view's frame inside a figure of `size`.
    static func frame(in size: CGSize) -> CGRect {
        let side = viewWidth * size.width
        return CGRect(x: (size.width - side) / 2, y: centreY * size.height - side / 2, width: side, height: side)
    }

    /// How full the lungs are: 0 empty, 1 full. In step with the circle (the same eased curve over each phase).
    /// 0 before the first breath, after the last, in natural breathing and on a broken time. Reduce Motion: 0.5.
    static func air(plan: BreathingPlan, elapsed t: Double, reduceMotion: Bool) -> Double {
        if reduceMotion { return 0.5 }
        guard t.isFinite else { return 0 }
        let scale = BreathingDisplay(plan: plan, elapsed: t, reduceMotion: false).circleScale
        let growth = BreathingPlan.fullScale - 1
        guard growth > 0 else { return 0 }
        return min(1, max(0, (scale - 1) / growth))
    }

    /// Joel, 2026-12-08: the lungs look the same as in the "How it works" guide. Like the guide, the figure shows the
    /// video's own lungs when the video is there (the video follows the cue timer, so they fill on "Breathe in" and
    /// empty on "Breathe out"), and these 3D lungs only on the drawn fallback. Natural has no in and out: none.
    static func shown(pace: BreathingPace, figureIsVideo: Bool) -> Bool { pace.phaseSeconds != nil && !figureIsVideo }
}

// MARK: The model (round 3, unchanged apart from dropping the round-3 timer hooks)

/// The lungs' size: at rest (breathed out) and full (breathed in).
nonisolated enum LungsMotion {
    static let restScale: CGFloat = 1.0
    static let fullScale: CGFloat = 1.5

    /// The scale for an air level from 0 (empty) to 1 (full).
    static func scale(forAir air: Double) -> CGFloat {
        let a = air.isFinite ? min(1, max(0, air)) : 0
        return restScale + (fullScale - restScale) * CGFloat(a)
    }
}

nonisolated enum LungsMath {
    /// Exponential smoothing weight for a step of `dt` seconds with time constant `tau`.
    static func alpha(dt: Double, tau: Double) -> Double { dt <= 0 ? 0 : 1 - exp(-dt / tau) }
}

/// Round 6 (round 3 branch): the lungs as a 3D model, built in code with SceneKit (no model file, no licensed
/// asset). Scene units: at rest the model spans about -1...1; the camera shows -1.5...1.5, so the lungs still fit
/// at full size (1.5x). The viewer's left is the person's right lung; the person's left lung has the cardiac notch
/// on its inner edge.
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

    /// Where the windpipe splits in two. The lungs grow from here.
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

    /// The lobes are red.
    static let lobeRed = UIColor(red: 0.74, green: 0.18, blue: 0.20, alpha: 1)

    /// The lungs' scale (rest 1.0 to full 1.5) as the lobes' 3D scale: the full amount in width, half as much in
    /// height, a little in depth. A bad value counts as rest.
    static func lobeScale(for scale: CGFloat) -> SIMD3<Float> {
        let rest = LungsMotion.restScale, full = LungsMotion.fullScale
        let clamped = scale.isNaN ? rest : min(full, max(rest, scale))
        let grow = Float(clamped - rest)
        return SIMD3(1 + grow, 1 + grow * 0.5, 1 + grow * 0.6)
    }

    private static let rows = 48, columns = 64

    /// One lobe: a sphere reshaped into a lung (narrow apex, broad flat base, flatter inner side, a shallow
    /// fissure, and the cardiac notch on the person's left lung).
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
        let y = uy < -0.5 ? -0.5 + (uy + 0.5) * 0.35 : uy       // a flatter base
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

/// The air inside the lobes (round 3, 83063d4 and 35432b4): a shader on the lobe draws a soft surface at an exact
/// height, a paler lit-from-inside red below it, a rim light, a drifting highlight and small rising bubbles. The
/// shown level glides toward the target every frame. The wave and bubbles move only while the air rises or falls.
nonisolated enum LungsAir {
    /// Half the height of the soft surface, in scene units (the lobes are about 1.6 tall).
    static let edgeWidth: Float = 0.03
    /// How quickly the shown level catches up with the target.
    static let easeSeconds = 0.12
    /// The bubbles' clock never jumps more than this in one frame (for example after the app was away).
    static let maximumStep = 0.1
    /// A frame-to-frame change in the shown level smaller than this counts as still.
    static let stillChange = 0.001

    /// The wave and bubbles move only while the shown air rises or falls, so still air looks still.
    static func airMoves(previous: Double?, shown: Double) -> Bool {
        guard let previous, previous.isFinite, shown.isFinite else { return false }
        return abs(shown - previous) >= stillChange
    }

    /// The lowest and highest point of a lobe, where the air starts and where it is full.
    static func heightRange(of mesh: Lungs3D.Mesh) -> (bottom: Float, top: Float) {
        let ys = mesh.positions.map { $0.y }
        return (ys.min() ?? 0, ys.max() ?? 0)
    }

    /// The height of the air's surface for a level from 0 to 1. It starts two edge-widths below the lobe and ends
    /// two above it, so no air shows when empty and none is missing at the top. A bad level counts as no air.
    static func surfaceHeight(level: Double, bottom: Float, top: Float) -> Float {
        let margin = 2 * edgeWidth
        let clamped = level.isNaN ? 0 : min(1, max(0, level))
        return bottom - margin + Float(clamped) * (top - bottom + 2 * margin)
    }

    /// The level shown this frame: a glide toward the target over `dt` seconds. Reduce Motion shows the level as
    /// it is. The first frame starts at the target; a bad time step changes nothing.
    static func shown(previous: Double?, target: Double, dt: Double, reduceMotion: Bool) -> Double {
        guard target.isFinite else { return previous ?? 0 }
        guard let previous, !reduceMotion else { return target }
        guard dt.isFinite, dt > 0 else { return previous }
        return previous + (target - previous) * LungsMath.alpha(dt: dt, tau: easeSeconds)
    }

    /// 1 when the wave, the drifting highlight and the bubbles show; 0 under Reduce Motion.
    static func liveliness(reduceMotion: Bool) -> Float { reduceMotion ? 0 : 1 }

    /// The clock the wave, highlight and bubbles run on. It stands still unless the air is moving.
    static func advance(clock: Double, dt: Double, moving: Bool) -> Double {
        guard moving, dt.isFinite, dt > 0 else { return clock }
        return clock + min(dt, maximumStep)
    }

    /// The values the app sets on the shader each frame (`Lungs3DScene.update`).
    static let shaderKeys = ["airSurface", "airBottom", "airEdge", "airClock", "airLively"]

    /// SceneKit surface shader (Metal) for the lobe material, unchanged from round 3. Colours are linear.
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

    float wave = airLively * 0.012 * (sin(p.x * 9.0 + airClock * 1.6) + sin(p.z * 11.0 - airClock * 1.2));
    float surfaceY = airSurface + wave;
    float inAir = 1.0 - smoothstep(surfaceY - edge, surfaceY + edge, p.y);

    float depth = saturate((surfaceY - p.y) / max(surfaceY - airBottom, 0.05));

    float3 airColour = mix(float3(0.83, 0.07, 0.07), float3(0.48, 0.018, 0.022), depth);
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb * 0.8, airColour, inAir * 0.75);
    float3 glow = float3(0.17, 0.007, 0.007) * (1.0 - 0.6 * depth) * inAir;

    float facing = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    float rim = (1.0 - facing) * (1.0 - facing);
    glow += float3(0.22, 0.018, 0.018) * rim * inAir;

    float b = (p.y - surfaceY) / edge;
    glow += float3(0.39, 0.10, 0.10) * exp(-b * b);

    float sheenY = mix(airBottom, surfaceY, fract(airClock * 0.18));
    float s = (p.y + 0.2 * p.z - sheenY) / 0.09;
    glow += float3(0.17, 0.03, 0.03) * exp(-s * s) * inAir * airLively;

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

// MARK: The scene (round 3)

/// The SceneKit scene for `Lungs3D`: lit, softly translucent lobes with the airway tree inside and a ringed
/// windpipe. Inside the airflow figure the lungs face front and never turn, so they stay lined up with the drawn
/// airflow route (round 3's idle turn is off here).
final class Lungs3DScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let lungs = SCNNode()            // both lobes and the bronchi; they grow from the carina
    private let lobeMaterial = SCNMaterial()
    private let airwayMaterial = SCNMaterial()
    private let tracheaMaterial = SCNMaterial()
    private let ringMaterial = SCNMaterial()
    private var lastScale: SIMD3<Float>?
    private let lobeHeights: (bottom: Float, top: Float)
    private var shownAir: Double?
    private(set) var airClock = 0.0
    private var lastFrame: TimeInterval?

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

        let holder = SCNNode()
        scene.rootNode.addChildNode(holder)
        lungs.simdPosition = Lungs3D.carina
        lungs.simdPivot = simd_float4x4(lungsTranslation: Lungs3D.carina)
        holder.addChildNode(lungs)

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
        ringMaterial.diffuse.contents    = UIColor(red: 0.85, green: 0.93, blue: 0.95, alpha: 1)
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
        holder.addChildNode(trachea)
        for y in stride(from: Lungs3D.carina.y + 0.06, through: Lungs3D.tracheaTop - 0.04, by: 0.06) {
            let ring = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(Lungs3D.tracheaRadius) + 0.004, pipeRadius: 0.012))
            ring.geometry?.firstMaterial = ringMaterial
            ring.simdPosition = SIMD3(0, y, 0)
            holder.addChildNode(ring)
        }
    }

    /// Called on every SwiftUI update and animation frame: the lobes' size (eased over 0.12 s), the air (gliding
    /// toward `air`), and the air's clock, which runs only while the air rises or falls and `moving` is set (not
    /// paused, not Reduce Motion).
    func update(air: Double, moving: Bool, time: TimeInterval, reduceMotion: Bool) {
        let target = Lungs3D.lobeScale(for: LungsMotion.scale(forAir: air))
        if target != lastScale {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = lastScale == nil || reduceMotion ? 0 : 0.12
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .linear)
            lungs.simdScale = target
            SCNTransaction.commit()
            lastScale = target
        }
        let dt = lastFrame.map { time - $0 } ?? 0
        lastFrame = time
        let level = LungsAir.shown(previous: shownAir, target: air, dt: dt, reduceMotion: reduceMotion)
        let airMoving = moving && !reduceMotion && LungsAir.airMoves(previous: shownAir, shown: level)
        shownAir = level
        airClock = LungsAir.advance(clock: airClock, dt: dt, moving: airMoving)
        setAir(level: level, lively: LungsAir.liveliness(reduceMotion: reduceMotion))
    }

    private func setAir(level: Double, lively: Float) {
        let surface = LungsAir.surfaceHeight(level: level, bottom: lobeHeights.bottom, top: lobeHeights.top)
        let values: [String: Float] = ["airSurface": surface, "airBottom": lobeHeights.bottom,
                                       "airEdge": LungsAir.edgeWidth, "airClock": Float(airClock), "airLively": lively]
        for (key, value) in values { lobeMaterial.setValue(NSNumber(value: value), forKey: key) }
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

    static func geometry(_ mesh: Lungs3D.Mesh, _ material: SCNMaterial) -> SCNGeometry {
        let sources = [SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }),
                       SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) })]
        let element  = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.firstMaterial = material
        return geometry
    }
}

private extension simd_float4x4 {
    init(lungsTranslation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t.x, t.y, t.z, 1)
    }
}

// MARK: Views

/// Hosts the SceneKit view. It never takes touches.
struct Lungs3DView: UIViewRepresentable {
    let air: Double
    let moving: Bool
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
        context.coordinator.update(air: air, moving: moving, time: time, reduceMotion: reduceMotion)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.update(air: air, moving: moving, time: time, reduceMotion: reduceMotion)
    }
}

/// The 3D lungs, redrawn up to 30 times a second so the air glides and its bubbles rise. Paused or under Reduce
/// Motion nothing is redrawn, so nothing moves. Decorative: hidden from VoiceOver.
struct BreathingLungs3DView: View {
    let air: Double
    var paused = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || paused)) { context in
            Lungs3DView(air: air, moving: !paused, time: context.date.timeIntervalSinceReferenceDate,
                        reduceMotion: reduceMotion)
        }
        .accessibilityHidden(true)
    }
}
