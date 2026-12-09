import SwiftUI

/// Everything the pitch needs to draw one frame. Pure data, so tests can render any moment of a ball.
struct PitchSceneState: Equatable {
    enum Camera: Equatable {
        /// Behind the batter (the player is batting): the bowler runs in at you.
        case batting
        /// Behind the bowler (the player is bowling): you run in and bowl at their batter.
        case bowling
    }

    var camera: Camera
    var battingCode: String
    var bowlingCode: String
    var phase: PlayPhase
    var delivery: Delivery?
    /// The player's delivery was called wide (drawn well outside the line).
    var isWide = false
    var swingAt: Date?
    var swingShot: ShotType?
    var runUpDuration = 1.0
    /// Batting camera: the "good" timing window, for the glow at the batter's feet.
    var hitWindow: Double?
    /// Bowling camera: where the chosen plan and line will pitch, shown while aiming.
    var aim: (length: Double, line: Double)?
    /// Batting camera: how far the player's batter has moved across the crease from guard (pitch half-widths,
    /// + = off side). The batter and the ring at their feet move with it.
    var batterShift = 0.0
    /// Batting camera: mark where the coming ball will reach the batter (from "get set" until it arrives).
    var lineMarker = false

    static func == (a: PitchSceneState, b: PitchSceneState) -> Bool {
        a.camera == b.camera && a.battingCode == b.battingCode && a.bowlingCode == b.bowlingCode && a.phase == b.phase
            && a.delivery == b.delivery && a.isWide == b.isWide && a.swingAt == b.swingAt && a.swingShot == b.swingShot
            && a.hitWindow == b.hitWindow && a.aim?.length == b.aim?.length && a.aim?.line == b.aim?.line
            && a.batterShift == b.batterShift && a.lineMarker == b.lineMarker
    }
}

/// Screen projection of the pitch for one camera. `z` runs along the pitch from the far stumps (0) to the near stumps
/// (1); `lateral` is −1 … +1 in pitch half-widths, screen-left to screen-right. Heights are in stump heights.
struct PitchGeometry {
    let size: CGSize
    let camera: PitchSceneState.Camera

    init(size: CGSize, camera: PitchSceneState.Camera = .batting) {
        self.size = size
        self.camera = camera
    }

    private var batting: Bool { camera == .batting }
    var cx: CGFloat { size.width / 2 }
    var boundaryY: CGFloat { size.height * (batting ? 0.17 : 0.18) }
    var farY: CGFloat { size.height * (batting ? 0.31 : 0.36) }
    var nearY: CGFloat { size.height * (batting ? 0.88 : 0.8) }
    var stumpHeight: CGFloat { size.height * 0.085 }
    /// Perspective strength: broadcast cameras use long lenses, so the far end isn't tiny.
    private var k: Double { batting ? 1.25 : 1.0 }
    private var minScale: CGFloat { batting ? 0.44 : 0.5 }

    /// 0 at the far stumps, 1 at the near stumps; extrapolated beyond either end.
    func depth(_ z: Double) -> CGFloat {
        if z <= 1 {
            let clamped = max(z, -0.6)
            return CGFloat(clamped / (1 + k * (1 - clamped)))
        }
        return CGFloat(1 + (z - 1) * (1 + k))
    }

    func groundY(_ z: Double) -> CGFloat { farY + (nearY - farY) * depth(z) }
    func scale(_ z: Double) -> CGFloat { minScale + (1 - minScale) * depth(z) }
    func halfWidth(_ z: Double) -> CGFloat {
        batting ? size.width * (0.085 + 0.15 * depth(z)) : size.width * (0.11 + 0.125 * depth(z))
    }

    func point(z: Double, lateral: Double, height: Double = 0) -> CGPoint {
        CGPoint(x: cx + CGFloat(lateral) * halfWidth(z), y: groundY(z) - CGFloat(height) * stumpHeight * scale(z))
    }

    /// How tall a player stands at `z`. Far players are drawn a little larger than true perspective so you can see
    /// what they're doing.
    func figureHeight(_ z: Double) -> CGFloat {
        let d = min(1, max(0, depth(z)))
        return 2.6 * stumpHeight * scale(z) * (1 + 0.5 * (1 - d))
    }

    /// Player height for someone standing at screen row `y` (fielders, catchers).
    func figureHeight(atScreenY y: CGFloat) -> CGFloat {
        let d = Double((y - farY) / (nearY - farY))
        let z = d <= 0 ? d : d * (1 + k) / (1 + k * d) // inverse of `depth` for 0…1
        return figureHeight(min(z, 1.1))
    }
}

/// Where the ball is during the delivery, in the batter's frame: `z` from the bowler's crease (0) to the batter (1),
/// `lateral` positive towards the off side.
enum BallFlight {
    static let releaseHeight = 2.7
    static let releaseLateral = 0.12

    static func height(z: Double, delivery: Delivery, wide: Bool = false) -> Double {
        let wide = wide || delivery.isWide
        let bounce = delivery.length.bounceHeight * (wide && delivery.length == .bouncer ? 1.7 : 1)
        let pitch = delivery.length.pitchPoint
        if delivery.length == .fullToss {
            // Never bounces: a flattening dip to waist height.
            let u = min(max(z, 0), 1.3)
            return releaseHeight + (bounce - releaseHeight) * (1 - pow(1 - min(u, 1), 1.6)) - max(0, u - 1) * 1.2
        }
        if z < pitch {
            let u = max(0, z / pitch)
            return releaseHeight * (1 - u) * (1 - 0.25 * u)
        }
        let u = (z - pitch) / max(0.0001, 1 - pitch)
        return bounce * sin(min(u, 1.6) * .pi / 2 * 0.92)
    }

    static func lateral(z: Double, delivery: Delivery, wide: Bool = false) -> Double {
        var delivery = delivery
        if wide { delivery.isWide = true }
        // Ends where the batter's line-up and the crease marker expect it: `Delivery.arrivalLateral`.
        let end = delivery.targetLateral
        let drift = delivery.swing * Delivery.swingDrift * max(0, z - 0.45) / 0.55
        return releaseLateral + (end - releaseLateral) * z + drift
    }
}

/// The game field for one frame: stadium, pitch, players, ball.
struct PitchScene: View {
    let state: PitchSceneState
    let now: Date

    var body: some View {
        Canvas { context, size in
            PitchRenderer(state: state, now: now, g: PitchGeometry(size: size, camera: state.camera)).draw(&context)
        }
    }
}

// MARK: - Renderer

private struct PitchRenderer {
    let state: PitchSceneState
    let now: Date
    let g: PitchGeometry

    private var battingKit: FigureKit { .team(state.battingCode) }
    private var bowlingKit: FigureKit { .team(state.bowlingCode) }
    private var batCam: Bool { state.camera == .batting }

    // Pitch frame (batter's frame) → screen.
    private func screenZ(_ z: Double) -> Double { batCam ? z : 1 - z }
    private func screenLateral(_ l: Double) -> Double { batCam ? l : -l }
    private func point(z: Double, lateral: Double, height: Double = 0) -> CGPoint {
        g.point(z: screenZ(z), lateral: screenLateral(lateral), height: height)
    }

    // MARK: Timeline of the current ball

    private var release: Date? {
        switch state.phase {
        case .inFlight(let release), .result(_, let release, _): release
        default: nil
        }
    }

    private var event: BallEvent? {
        if case .result(let event, _, _) = state.phase { return event }
        return nil
    }

    private var sinceContact: Double? {
        if case .result(_, _, let contact) = state.phase { return now.timeIntervalSince(contact) }
        return nil
    }

    /// How hard the crowd is jumping, 0…1: most for a six, then a four, then a wicket (half the ground cheers it).
    private var crowdExcitement: Double {
        guard let event, let since = sinceContact, since >= 0 else { return 0 }
        let peak: Double
        switch event.result {
        case .six: peak = 1
        case .four: peak = 0.75
        case .bowled, .lbw, .caught: peak = 0.6
        default: return 0
        }
        return peak * (1 - smoothstep((since - 2.0) / 0.7))
    }

    /// What the boundary boards scroll during a big moment.
    private var boardMessage: (text: String, color: Color)? {
        guard let event, let since = sinceContact, since >= 0, since < 2.7 else { return nil }
        switch event.result {
        case .six: return ("SIX", Color(red: 0.95, green: 0.45, blue: 0.05))
        case .four: return ("FOUR", Color(red: 0.1, green: 0.6, blue: 0.3))
        case .bowled, .lbw, .caught: return ("WICKET", Color(red: 0.8, green: 0.12, blue: 0.1))
        default: return nil
        }
    }

    /// 0…1 through the run-up, 1 after release, 0 before.
    private var runUpProgress: Double {
        switch state.phase {
        case .runUp(let start): min(1, max(0, now.timeIntervalSince(start) / state.runUpDuration))
        case .inFlight, .result: 1
        case .waiting, .aiming: 0
        }
    }

    private var sinceRelease: Double? { release.map { now.timeIntervalSince($0) } }

    // MARK: Draw

    func draw(_ context: inout GraphicsContext) {
        drawStadium(&context)
        drawPitch(&context)
        if batCam { drawBattingCamera(&context) } else { drawBowlingCamera(&context) }
    }

    private func drawBattingCamera(_ context: inout GraphicsContext) {
        drawFielders(&context)
        drawHitZone(&context)
        // Far end: umpire behind the stumps, non-striker, bowler (sorted far to near).
        let bowler = bowlerPlacement()
        var far: [(Double, (inout GraphicsContext) -> Void)] = []
        far.append((-0.14, { c in self.drawUmpire(&c, z: -0.14, lateral: -0.05, towardCamera: true) }))
        far.append((-0.03, { c in
            let z = -0.03
            Figures.nonStriker(c, base: self.point(z: z, lateral: -0.85), height: self.g.figureHeight(self.screenZ(z)), kit: self.battingKit)
        }))
        far.append((bowler.z, { c in self.drawBowler(&c, bowler) }))
        far.append((0, { c in self.drawStumps(&c, z: 0, scatter: 0) }))
        for item in far.sorted(by: { $0.0 < $1.0 }) { item.1(&context) }

        drawCatcher(&context)
        let ball = ballSprite()
        if let ball, ball.z < 0.9 { drawBall(&context, ball) }
        drawStumps(&context, z: 1.03, scatter: stumpScatter)
        drawBatter(&context, base: point(z: 0.99, lateral: -0.62 + state.batterShift), height: g.figureHeight(0.99) * 1.05, facing: 1)
        if let ball, ball.z >= 0.9 { drawBall(&context, ball) }
    }

    private func drawBowlingCamera(_ context: inout GraphicsContext) {
        drawFielders(&context)
        // Far end: keeper, stumps, batter.
        Figures.keeper(context, base: point(z: 1.16, lateral: 0.3), height: g.figureHeight(screenZ(1.16)), rise: keeperRise,
                       kit: bowlingKit)
        drawStumps(&context, z: 1.03, scatter: stumpScatter)
        let ball = ballSprite()
        if let ball, ball.z > 1.0 { drawBall(&context, ball) }
        drawBatter(&context, base: point(z: 0.99, lateral: -0.75), height: g.figureHeight(screenZ(0.99)), facing: -1)
        if let ball, ball.z > 0.3, ball.z <= 1.0 { drawBall(&context, ball) }
        drawCatcher(&context)
        drawAimMarker(&context)

        // Near end: stumps, non-striker, umpire, bowler.
        drawStumps(&context, z: 0, scatter: 0)
        let bowler = bowlerPlacement()
        var near: [(Double, (inout GraphicsContext) -> Void)] = []
        near.append((-0.05, { c in
            let z = -0.05
            Figures.nonStriker(c, base: self.point(z: z, lateral: -0.92), height: self.g.figureHeight(self.screenZ(z)), kit: self.battingKit)
        }))
        near.append((-0.13, { c in self.drawUmpire(&c, z: -0.13, lateral: -0.4, towardCamera: false) }))
        near.append((bowler.z, { c in self.drawBowler(&c, bowler) }))
        // Nearer to the camera = smaller z here: draw larger z first.
        for item in near.sorted(by: { $0.0 > $1.0 }) { item.1(&context) }
        if let ball, ball.z <= 0.3 { drawBall(&context, ball) }
    }

    // MARK: Background

    private func drawStadium(_ context: inout GraphicsContext) {
        let w = g.size.width, h = g.size.height
        context.fill(Path(CGRect(x: 0, y: 0, width: w, height: g.boundaryY + 4)),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.45, green: 0.74, blue: 0.93), Color(red: 0.80, green: 0.91, blue: 0.97)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: g.boundaryY * 0.45)))
        context.fill(Path(CGRect(x: 0, y: g.boundaryY * 0.34, width: w, height: g.boundaryY * 0.68)),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.48), Color(red: 0.22, green: 0.27, blue: 0.32)]),
                                           startPoint: CGPoint(x: 0, y: g.boundaryY * 0.34), endPoint: CGPoint(x: 0, y: g.boundaryY)))
        // Crowd in both sides' colours. On a big moment most of them jump.
        let palette: [Color] = [battingKit.shirt, bowlingKit.shirt, .white, battingKit.trim, bowlingKit.trim, Theme.gold, .white]
        let excitement = crowdExcitement
        let clock = now.timeIntervalSinceReferenceDate
        for i in 0..<240 {
            let fx = Double((i * 7919) % 997) / 997
            let fy = Double((i * 104_729) % 991) / 991
            let r = 1.4 + CGFloat(fy) * 1.6
            let jump = excitement > 0 && i % 10 < 7 ? CGFloat(abs(sin(clock * 13 + Double(i) * 1.7)) * 3.2 * excitement) : 0
            context.fill(Path(ellipseIn: CGRect(x: CGFloat(fx) * w, y: g.boundaryY * (0.38 + 0.56 * CGFloat(fy)) - jump, width: r * 2, height: r * 2)),
                         with: .color(palette[i % palette.count].opacity(0.6)))
        }
        // Camera flashes for a six.
        if event?.result == .six, excitement > 0 {
            for i in 0..<22 {
                let phase = (clock * 2.3 + Double((i * 7907) % 1000) / 1000).truncatingRemainder(dividingBy: 1)
                guard phase < 0.07 else { continue }
                let fx = Double((i * 6271) % 997) / 997, fy = Double((i * 3571) % 991) / 991
                let center = CGPoint(x: CGFloat(fx) * w, y: g.boundaryY * (0.4 + 0.5 * CGFloat(fy)))
                context.fill(Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)),
                             with: .radialGradient(Gradient(colors: [.white.opacity((1 - phase / 0.07) * excitement), .clear]),
                                                   center: center, startRadius: 0, endRadius: 6))
            }
        }
        for x in [w * 0.08, w * 0.92] {
            context.fill(Path(ellipseIn: CGRect(x: x - 40, y: -30, width: 80, height: 70)),
                         with: .radialGradient(Gradient(colors: [Color.white.opacity(0.5), .clear]), center: CGPoint(x: x, y: 4),
                                               startRadius: 0, endRadius: 40))
        }
        // Advertising boards; on a big moment they flash and scroll it.
        let boardRect = CGRect(x: 0, y: g.boundaryY - 6, width: w, height: 9)
        context.fill(Path(boardRect), with: .color(Theme.primary))
        if let message = boardMessage {
            var board = context
            board.clip(to: Path(boardRect))
            let flash = 0.75 + 0.25 * sin(clock * 16)
            board.fill(Path(boardRect), with: .color(message.color.opacity(flash)))
            let text = board.resolve(Text(message.text).font(.system(size: 7, weight: .black)).foregroundStyle(.white))
            let spacing: CGFloat = 46
            let scroll = CGFloat((sinceContact ?? 0) * 70).truncatingRemainder(dividingBy: spacing)
            var x = -spacing + scroll
            while x < w + spacing {
                board.draw(text, at: CGPoint(x: x, y: boardRect.midY + 1))
                x += spacing
            }
        }
        context.fill(Path(CGRect(x: 0, y: g.boundaryY - 6, width: w, height: 2)), with: .color(Theme.gold.opacity(0.9)))
        let field = CGRect(x: 0, y: g.boundaryY + 3, width: w, height: h - g.boundaryY)
        context.fill(Path(field), with: .linearGradient(Gradient(colors: [Color(red: 0.13, green: 0.42, blue: 0.20), Color(red: 0.08, green: 0.30, blue: 0.14)]),
                                                         startPoint: CGPoint(x: 0, y: field.minY), endPoint: CGPoint(x: 0, y: field.maxY)))
        var y = g.boundaryY + 3
        var band = 0
        while y < h {
            let height = 10 + (y - g.boundaryY) * 0.12
            if band.isMultiple(of: 2) {
                context.fill(Path(CGRect(x: 0, y: y, width: w, height: height)), with: .color(.white.opacity(0.035)))
            }
            y += height
            band += 1
        }
        var rope = Path()
        rope.move(to: CGPoint(x: -20, y: g.boundaryY + 14))
        rope.addQuadCurve(to: CGPoint(x: w + 20, y: g.boundaryY + 14), control: CGPoint(x: w / 2, y: g.boundaryY - 6))
        context.stroke(rope, with: .color(.white.opacity(0.75)), lineWidth: 2)
    }

    private func drawPitch(_ context: inout GraphicsContext) {
        let zFar = -0.12, zNear = 1.14
        var strip = Path()
        strip.move(to: g.point(z: zFar, lateral: -1))
        strip.addLine(to: g.point(z: zFar, lateral: 1))
        strip.addLine(to: g.point(z: zNear, lateral: 1))
        strip.addLine(to: g.point(z: zNear, lateral: -1))
        strip.closeSubpath()
        context.fill(strip, with: .linearGradient(
            Gradient(colors: [Color(red: 0.70, green: 0.62, blue: 0.42), Color(red: 0.80, green: 0.71, blue: 0.50)]),
            startPoint: CGPoint(x: g.cx, y: g.groundY(zFar)), endPoint: CGPoint(x: g.cx, y: g.groundY(zNear))
        ))
        // Worn patches where the bowlers land.
        for z in [0.1, 0.9] {
            let c = g.point(z: z, lateral: 0.05)
            let rw = g.halfWidth(z) * 0.55
            context.fill(Path(ellipseIn: CGRect(x: c.x - rw, y: c.y - rw * 0.12, width: rw * 2, height: rw * 0.24)),
                         with: .color(Color(red: 0.62, green: 0.53, blue: 0.36).opacity(0.28)))
        }
        for z in [0.04, 0.96] {
            var crease = Path()
            crease.move(to: g.point(z: z, lateral: -1.25))
            crease.addLine(to: g.point(z: z, lateral: 1.25))
            context.stroke(crease, with: .color(.white.opacity(0.85)), lineWidth: 1 + 1.5 * g.scale(z))
        }
        for (z0, z1) in [(0.9, 1.08), (-0.08, 0.1)] {
            for side in [-0.55, 0.55] {
                var returnCrease = Path()
                returnCrease.move(to: g.point(z: z0, lateral: side))
                returnCrease.addLine(to: g.point(z: z1, lateral: side))
                context.stroke(returnCrease, with: .color(.white.opacity(0.7)), lineWidth: 1 + g.scale(z0))
            }
        }
    }

    // MARK: Hit zone and aim marker

    /// Batting camera: the sweet spot in front of the batter. It moves with the batter and says how well they're lined
    /// up with the marked ball: green = in line, gold = can reach it, red = too far. Glows as the ball arrives.
    private func drawHitZone(_ context: inout GraphicsContext) {
        guard let window = state.hitWindow, let delivery = state.delivery else { return }
        var glow = 0.0
        switch state.phase {
        case .inFlight(let release):
            let offset = now.timeIntervalSince(release) - delivery.travelTime
            glow = max(0, 1 - abs(offset) / (window * 2.2))
        default:
            guard state.lineMarker else { return } // getting set / run-up: shown with the mark
            glow = 0.4 // clear enough to line up with
        }
        let center = g.point(z: 0.97, lateral: state.batterShift)
        let width = g.halfWidth(0.97) * 1.3
        let rect = CGRect(x: center.x - width / 2, y: center.y - 18, width: width, height: 36)
        let color = Self.lineUpColor(gap: delivery.arrivalLateral - state.batterShift)
        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.08 + 0.3 * glow)))
        context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.5 + 0.5 * glow)), lineWidth: 2 + 3 * glow)
        if state.lineMarker { drawLineMarker(&context, delivery) }
    }

    /// Where the coming ball will reach the batter: a ball-sized spot on the crease with a pulsing halo.
    private func drawLineMarker(_ context: inout GraphicsContext, _ delivery: Delivery) {
        let p = g.point(z: 0.97, lateral: delivery.arrivalLateral)
        let pulse = 0.5 + 0.5 * sin(now.timeIntervalSinceReferenceDate * 5)
        let halo = 11 + 4 * pulse
        context.stroke(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo * 0.55, width: halo * 2, height: halo * 1.1)),
                       with: .color(.white.opacity(0.45 + 0.35 * pulse)), lineWidth: 2)
        context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 3.5, width: 12, height: 7)), with: .color(Theme.leather))
        context.stroke(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 3.5, width: 12, height: 7)), with: .color(.white), lineWidth: 1.5)
    }

    static func lineUpColor(gap: Double) -> Color {
        if abs(gap) <= BattingEngine.inLineGap { return Color(red: 0.4, green: 0.95, blue: 0.55) }
        if BattingEngine.lineUpScale(gap: gap) == nil { return Color(red: 1, green: 0.35, blue: 0.3) }
        return Theme.gold
    }

    /// Bowling camera: a pulsing target where the chosen length and line will pitch.
    private func drawAimMarker(_ context: inout GraphicsContext) {
        guard let aim = state.aim, case .aiming(let start) = state.phase else { return }
        let pulse = 0.5 + 0.5 * sin(now.timeIntervalSince(start) * 6)
        let pitchZ = min(aim.length, 0.97)
        let c = point(z: pitchZ, lateral: aim.line)
        let rw = g.halfWidth(screenZ(pitchZ)) * 0.32
        let rect = CGRect(x: c.x - rw, y: c.y - rw * 0.3, width: rw * 2, height: rw * 0.6)
        context.fill(Path(ellipseIn: rect), with: .color(Theme.gold.opacity(0.18 + 0.2 * pulse)))
        context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.75 + 0.25 * pulse)), lineWidth: 2)
        context.stroke(Path(ellipseIn: rect.insetBy(dx: rw * 0.55, dy: rw * 0.17)), with: .color(Theme.leather), lineWidth: 2)
    }

    // MARK: Stumps

    private var stumpScatter: Double {
        guard let event, case .bowled = event.result, let since = sinceContact else { return 0 }
        return min(1, max(0, since) * 3)
    }

    /// `z` in the batter's frame (0 = bowler's end, 1.03 = behind the batter).
    private func drawStumps(_ context: inout GraphicsContext, z: Double, scatter: Double) {
        let sz = screenZ(z)
        let s = g.scale(sz)
        let base = g.point(z: sz, lateral: 0)
        let stumpH = g.stumpHeight * s
        let gap = 5 * s
        for index in -1...1 {
            var c = context
            c.translateBy(x: base.x + CGFloat(index) * gap, y: base.y)
            c.rotate(by: .degrees(Double(index) * 28 * scatter + 10 * scatter))
            c.fill(Path(roundedRect: CGRect(x: -1.6 * s, y: -stumpH, width: 3.2 * s, height: stumpH), cornerRadius: 1),
                   with: .color(Color(red: 0.98, green: 0.94, blue: 0.82)))
            c.stroke(Path(roundedRect: CGRect(x: -1.6 * s, y: -stumpH, width: 3.2 * s, height: stumpH), cornerRadius: 1),
                     with: .color(.black.opacity(0.25)), lineWidth: 0.6)
        }
        for index in [-0.5, 0.5] {
            let lift = CGFloat(scatter) * 60 * s
            let drift = CGFloat(index) * CGFloat(scatter) * 50 * s
            let rect = CGRect(x: base.x + CGFloat(index) * gap - 3 * s + drift, y: base.y - stumpH - 2 * s - lift, width: 6 * s, height: 2 * s)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Theme.gold))
        }
    }

    // MARK: Bowler

    struct BowlerPlacement {
        var z: Double
        var lateral: Double
        var anim: Figures.BowlerAnim
        var visible = true
    }

    /// The bowler's run-up, gather, delivery stride and follow-through, all from the clock.
    private func bowlerPlacement() -> BowlerPlacement {
        let H = g.figureHeight(screenZ(0))
        // Line the bowling hand up with the release point.
        let handOffset = 0.145 * H / g.halfWidth(screenZ(0))
        let lateral = BallFlight.releaseLateral + Double(handOffset)
        let markZ = batCam ? -0.42 : -0.16
        let releaseZ = -0.03
        var a = Figures.BowlerAnim()
        let p = runUpProgress

        switch state.phase {
        case .waiting, .aiming:
            let t = now.timeIntervalSinceReferenceDate
            a.cycle = t * 2
            a.run = 0.05
            return BowlerPlacement(z: markZ, lateral: lateral, anim: a)
        case .runUp:
            let runEnd = 0.72, gatherEnd = 0.86
            let travel = min(1, p / gatherEnd)
            let z = markZ + (releaseZ - markZ) * (1 - pow(1 - travel, 1.15))
            a.cycle = p * .pi * 2 * 4.2
            if p < runEnd {
                a.run = min(1, p / 0.12)
                a.arm = 0.15 * sin(a.cycle)
            } else if p < gatherEnd {
                let u = (p - runEnd) / (gatherEnd - runEnd)
                a.run = 1 - u
                a.lift = 0.07 * sin(u * .pi)
                a.frontArm = smoothstep(u)
                a.arm = 0.55 * .pi * smoothstep(u)
            } else {
                let u = (p - gatherEnd) / (1 - gatherEnd)
                a.run = 0
                a.frontArm = 1
                a.pull = smoothstep(u)
                a.arm = (0.55 + 0.45 * u) * .pi
                a.lean = 0.3 * u
            }
            return BowlerPlacement(z: z, lateral: lateral, anim: a)
        case .inFlight, .result:
            let t = max(0, sinceRelease ?? 0)
            a.ballInHand = false
            a.frontArm = 1
            a.pull = 1
            let swingThrough = min(1, t / 0.28)
            a.arm = .pi * (1 + 0.85 * smoothstep(swingThrough))
            a.follow = smoothstep(swingThrough)
            a.lean = 0.3 + 0.7 * sin(min(1, t / 0.5) * .pi / 2) * (1 - smoothstep((t - 0.9) / 0.6))
            a.run = max(0, 0.6 - t) * 0.8
            a.cycle = t * 9
            let drift = 1 - exp(-t * 1.8)
            var z = releaseZ + 0.13 * drift
            var lat = lateral + 0.55 * drift
            if let event, let since = sinceContact, since > 0.3, event.result.isWicket {
                // Wicket! Both arms up.
                a.arm = .pi
                a.frontArm = 1
                a.pull = 0
                a.lean = 0
                a.follow = 0
                a.lift = 0.04 * abs(sin(since * 7))
                z += 0.02
                lat += 0
            }
            return BowlerPlacement(z: z, lateral: lat, anim: a)
        }
    }

    private func drawBowler(_ context: inout GraphicsContext, _ b: BowlerPlacement) {
        guard b.visible else { return }
        let sz = screenZ(b.z)
        Figures.bowler(context, base: g.point(z: sz, lateral: screenLateral(b.lateral)), height: g.figureHeight(sz), anim: b.anim,
                       towardCamera: batCam, kit: bowlingKit)
    }

    /// Where the ball is in the bowler's hand (screen), for a smooth release.
    private func bowlerHandPoint() -> CGPoint {
        var b = bowlerPlacement()
        b.anim.arm = .pi
        b.anim.follow = 0
        b.anim.lean = 0.3
        b.anim.run = 0
        b.anim.lift = 0
        let sz = screenZ(-0.03)
        let H = g.figureHeight(sz)
        let base = g.point(z: sz, lateral: screenLateral(b.lateral))
        let hand = Figures.bowlerHand(b.anim, towardCamera: batCam)
        return CGPoint(x: base.x + hand.x * H, y: base.y + hand.y * H)
    }

    // MARK: Batter

    private var batterPose: BatterPose {
        let stance = BatterPose.stance
        switch state.phase {
        case .waiting, .aiming:
            let t = now.timeIntervalSinceReferenceDate
            var pose = stance
            pose.bat += 0.08 * max(0, sin(t * 3)) // tapping the bat
            return pose
        case .runUp:
            let p = runUpProgress
            return stance.lerp(.backlift, smoothstep((p - 0.6) / 0.4))
        case .inFlight:
            if let swingAt = state.swingAt {
                return BatterPose.swing(state.swingShot ?? .drive, elapsed: max(0, now.timeIntervalSince(swingAt)))
            }
            return .backlift
        case .result(let event, _, let contact):
            let since = now.timeIntervalSince(contact)
            var pose: BatterPose
            if let swingAt = state.swingAt {
                pose = BatterPose.swing(state.swingShot ?? event.shot ?? .drive, elapsed: max(0, now.timeIntervalSince(swingAt)))
            } else if event.timing == .left || event.result == .wide {
                pose = BatterPose.backlift.lerp(.leave, smoothstep((since + 0.2) / 0.25))
            } else {
                pose = .backlift
            }
            if event.result.isWicket {
                let delay = event.result == .bowled || event.result == .lbw ? 0.35 : 0.9
                pose = pose.lerp(.out, smoothstep((since - delay) / 0.5))
            }
            return pose
        }
    }

    private func drawBatter(_ context: inout GraphicsContext, base: CGPoint, height: CGFloat, facing: CGFloat) {
        Figures.batter(context, base: base, height: height, facing: facing, pose: batterPose, kit: battingKit)
    }

    // MARK: Keeper, umpire, fielders

    private var keeperRise: Double {
        guard let since = sinceRelease, let delivery = state.delivery else { return 0 }
        let toArrival = since - delivery.travelTime
        if let event {
            if event.result.isWicket, let s = sinceContact, s > 0.3 { return 1 }
            if event.timing == .missed || event.timing == .left || event.result == .wide {
                return 0.6 * smoothstep((toArrival + 0.15) / 0.2) * (1 - smoothstep((toArrival - 0.7) / 0.4))
            }
        }
        return 0.15 * smoothstep((toArrival + 0.3) / 0.3)
    }

    private func drawUmpire(_ context: inout GraphicsContext, z: Double, lateral: Double, towardCamera: Bool) {
        var signal = Figures.UmpireSignal.none
        if let event, let since = sinceContact, since > 0.6 {
            signal = .for(event.result)
        }
        let sz = screenZ(z)
        Figures.umpire(context, base: g.point(z: sz, lateral: screenLateral(lateral)), height: g.figureHeight(sz), signal: signal,
                       time: now.timeIntervalSinceReferenceDate, towardCamera: towardCamera)
    }

    /// A few fielders in the deep, in the bowling side's kit.
    private func drawFielders(_ context: inout GraphicsContext) {
        let spots: [(x: CGFloat, y: CGFloat)] = batCam
            ? [(0.12, 0.255), (0.36, 0.23), (0.7, 0.235), (0.9, 0.27)]
            : [(0.1, 0.26), (0.88, 0.25), (0.32, 0.215)]
        for spot in spots {
            let base = CGPoint(x: g.size.width * spot.x, y: g.size.height * spot.y)
            Figures.fielder(context, base: base, height: g.size.height * 0.07, kit: bowlingKit, armsUp: false)
        }
        if !batCam {
            // Two slips beside the keeper.
            for (i, lat) in [1.45, 2.35].enumerated() {
                let z = 1.2 + Double(i) * 0.03
                Figures.keeper(context, base: point(z: z, lateral: lat), height: g.figureHeight(screenZ(z)) * 0.95,
                               rise: keeperRise * 0.3, kit: bowlingKit)
            }
        }
    }

    /// A caught ball: the fielder under it, arms up.
    private func drawCatcher(_ context: inout GraphicsContext) {
        guard let event, case .caught = event.result, let since = sinceContact, let landing = hitLanding(event) else { return }
        let appear = min(1, max(0, since / 0.5))
        guard appear > 0 else { return }
        let H = landing.height
        Figures.fielder(context, base: landing.point, height: H, kit: bowlingKit, armsUp: since > 0.7)
    }

    // MARK: Ball

    struct BallSprite {
        var position: CGPoint
        var shadow: CGPoint?
        var radius: CGFloat
        /// Depth in the batter's frame, for draw order.
        var z: Double
    }

    private func ballSprite() -> BallSprite? {
        switch state.phase {
        case .inFlight(let release):
            guard let delivery = state.delivery else { return nil }
            let elapsed = now.timeIntervalSince(release)
            if !batCam, state.isWide == false, let swingAt = state.swingAt, now > swingAt, event == nil {
                // The computer's bat has met it; the result phase takes over in a moment.
                return deliveryBall(delivery, elapsed: min(elapsed, swingAt.timeIntervalSince(release)))
            }
            return deliveryBall(delivery, elapsed: elapsed)
        case .result(let event, let release, let contact):
            let since = now.timeIntervalSince(contact)
            if event.timing == .missed || event.timing == .left || event.result == .wide {
                switch event.result {
                case .bowled:
                    return since < 0.25 ? deliveryBall(event.delivery, elapsed: event.delivery.travelTime * 1.02) : nil
                case .lbw:
                    return since < 0.6 ? deliveryBall(event.delivery, elapsed: event.delivery.travelTime * 0.99) : nil
                default:
                    let elapsed = now.timeIntervalSince(release)
                    // Into the keeper's gloves.
                    return elapsed < event.delivery.travelTime * 1.22 ? deliveryBall(event.delivery, elapsed: elapsed) : nil
                }
            }
            let contactElapsed = contact.timeIntervalSince(release)
            let start = deliveryBall(event.delivery, elapsed: contactElapsed)
            return hitBall(event, from: start.position, since: since)
        default:
            return nil
        }
    }

    private func deliveryBall(_ delivery: Delivery, elapsed: Double) -> BallSprite {
        let z = max(0, elapsed / delivery.travelTime)
        let wide = state.isWide
        let lateral = BallFlight.lateral(z: z, delivery: delivery, wide: wide)
        let height = BallFlight.height(z: z, delivery: delivery, wide: wide)
        var position = point(z: z, lateral: lateral, height: height)
        // Leaves the bowler's hand, then joins the flight path.
        if z < 0.2 {
            position = mixPoint(bowlerHandPoint(), position, smoothstep(z / 0.2))
        }
        let sz = screenZ(min(z, 1.12))
        return BallSprite(position: position, shadow: point(z: z, lateral: lateral), radius: 2.6 + 7 * g.depth(min(sz, 1.12)) * (batCam ? 1 : 0.55) + (batCam ? 0 : 2), z: z)
    }

    private func mixPoint(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// Where a struck ball comes down (screen) and how tall a fielder there is drawn. Kept inside the picture.
    private func hitLanding(_ event: BallEvent) -> (point: CGPoint, height: CGFloat)? {
        let dist = min(event.distance, 0.95)
        var p: CGPoint
        if batCam {
            let reachX = g.size.width * 0.52
            let reachY = g.nearY - g.boundaryY + 10
            p = CGPoint(x: g.cx + CGFloat(sin(event.direction) * dist) * reachX, y: g.nearY - CGFloat(cos(event.direction) * dist) * reachY)
        } else {
            p = CGPoint(x: g.cx - CGFloat(sin(event.direction) * dist) * g.size.width * 0.55,
                        y: g.farY + CGFloat(cos(event.direction) * dist) * (g.size.height * 0.95 - g.farY))
            p.y = min(p.y, g.size.height * 0.7)
            // A fielder doesn't stand on the pitch: step them out to the side it went.
            let d = Double((p.y - g.farY) / (g.nearY - g.farY))
            let edge = g.halfWidth(d * 2 / (1 + d)) + g.size.width * 0.08
            if abs(p.x - g.cx) < edge {
                p.x = g.cx + (sin(event.direction) > 0 ? -edge : edge)
            }
        }
        p.x = min(max(p.x, g.size.width * 0.08), g.size.width * 0.92)
        // Below the scorebug, which covers the top of the picture.
        p.y = max(p.y, g.size.height * 0.3)
        return (p, g.figureHeight(atScreenY: p.y))
    }

    private func hitBall(_ event: BallEvent, from start: CGPoint, since: Double) -> BallSprite? {
        let duration = event.result == .six ? 1.15 : 0.95
        let u = min(1, max(0, since / duration))
        let eased = 1 - pow(1 - u, 2.2)
        let target: CGPoint
        if batCam {
            let reachX = g.size.width * 0.52
            let reachY = g.nearY - g.boundaryY + 10
            target = CGPoint(x: g.cx + CGFloat(sin(event.direction) * event.distance) * reachX,
                             y: g.nearY - CGFloat(cos(event.direction) * event.distance) * reachY)
        } else {
            // Coming back towards the camera.
            target = CGPoint(x: g.cx - CGFloat(sin(event.direction) * event.distance) * g.size.width * 0.6,
                             y: g.farY + CGFloat(cos(event.direction) * event.distance) * (g.size.height * 1.15 - g.farY))
        }
        if case .caught = event.result, let landing = hitLanding(event) {
            // Ends in the fielder's hands.
            let catchPoint = CGPoint(x: landing.point.x, y: landing.point.y - landing.height * 0.95)
            let ground = mixPoint(start, landing.point, eased)
            let lift = CGFloat(sin(u * .pi * 0.92)) * g.size.height * 0.22
            let pos = u >= 1 ? catchPoint : CGPoint(x: ground.x, y: min(ground.y - lift, ground.y))
            return BallSprite(position: u >= 1 ? catchPoint : pos, shadow: u >= 1 ? nil : ground, radius: ballRadius(at: ground.y, eased: eased), z: 0)
        }
        let ground = mixPoint(start, target, eased)
        let arcHeight: CGFloat
        switch (event.shot, event.result) {
        case (_, .six): arcHeight = g.size.height * (batCam ? 0.3 : 0.42)
        case (.loft?, _): arcHeight = g.size.height * 0.16 * CGFloat(max(0.4, event.distance))
        default: arcHeight = g.size.height * 0.015
        }
        let lift = CGFloat(sin(u * .pi)) * arcHeight
        guard u < 1 || since < duration + 0.4 else { return nil }
        return BallSprite(position: CGPoint(x: ground.x, y: ground.y - lift), shadow: ground,
                          radius: ballRadius(at: ground.y, eased: eased), z: batCam ? 1 - eased : 1 - eased)
    }

    private func ballRadius(at groundY: CGFloat, eased: Double) -> CGFloat {
        if batCam { return max(2.2, 9 - 6.5 * CGFloat(eased)) }
        let t = (groundY - g.farY) / (g.size.height - g.farY)
        return max(2.6, 4 + 9 * t)
    }

    private func drawBall(_ context: inout GraphicsContext, _ ball: BallSprite) {
        if let shadow = ball.shadow {
            context.fill(Path(ellipseIn: CGRect(x: shadow.x - ball.radius, y: shadow.y - ball.radius * 0.35,
                                                width: ball.radius * 2, height: ball.radius * 0.7)),
                         with: .color(.black.opacity(0.3)))
        }
        let rect = CGRect(x: ball.position.x - ball.radius, y: ball.position.y - ball.radius, width: ball.radius * 2, height: ball.radius * 2)
        context.fill(Path(ellipseIn: rect.insetBy(dx: -1, dy: -1)), with: .color(.white.opacity(0.55)))
        context.fill(Path(ellipseIn: rect), with: .radialGradient(
            Gradient(colors: [Color(red: 1, green: 0.45, blue: 0.4), Theme.leather, Color(red: 0.45, green: 0.05, blue: 0.08)]),
            center: CGPoint(x: rect.midX - ball.radius * 0.3, y: rect.midY - ball.radius * 0.3),
            startRadius: 0, endRadius: ball.radius * 1.3
        ))
    }
}
