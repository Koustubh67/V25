import SwiftUI
import UIKit

// Drawn, animated cricketers for the pitch scene: a side-on batter (stance, backlift, drive, loft, leave, out) and
// front/back-view figures for the bowler (run-up, gather, windmill delivery, follow-through), keeper, umpire,
// non-striker and fielders. Everything is built from joints in "figure heights" (H): x to the right, y up is negative,
// origin between the feet on the ground. Outlines are drawn as one silhouette pass, then the fills.

// MARK: - Kits

struct FigureKit {
    var shirt: Color
    var shirtShade: Color
    var trim: Color
    var trousers: Color
    var trousersShade: Color
    var skin: Color
    var skinShade: Color
    var hair: Color
    var headwear: Color
    var outline: Color

    /// The nation's playing kit (coloured clothing, as in limited-overs cricket).
    static func team(_ code: String) -> FigureKit {
        if let cached = cache[code] { return cached }
        let colors = TeamKit.colors(code)
        let look = TeamFigureLook.of(code)
        let kit = FigureKit(
            shirt: colors.shirt,
            shirtShade: colors.shirt.scaled(brightness: 0.72),
            trim: colors.trim,
            trousers: colors.shirt.scaled(brightness: 0.82),
            trousersShade: colors.shirt.scaled(brightness: 0.62),
            skin: Theme.hex(look.skin),
            skinShade: Theme.hex(look.skin).scaled(brightness: 0.8),
            hair: Theme.hex(look.hair),
            headwear: colors.shirt.scaled(brightness: 0.9),
            outline: Color(red: 0.07, green: 0.1, blue: 0.1).opacity(0.85)
        )
        cache[code] = kit
        return kit
    }

    static let umpire = FigureKit(
        shirt: Color(white: 0.97), shirtShade: Color(white: 0.82), trim: Color(white: 0.7),
        trousers: Color(white: 0.16), trousersShade: Color(white: 0.08),
        skin: Theme.hex(0xB07A55), skinShade: Theme.hex(0x8A5E40), hair: Theme.hex(0x2A2420),
        headwear: Color(white: 0.95), outline: Color(red: 0.07, green: 0.1, blue: 0.1).opacity(0.85)
    )

    nonisolated(unsafe) private static var cache: [String: FigureKit] = [:]
}

/// Skin and hair for the drawn players, so the two sides look like different people (the avatars carry the full look).
enum TeamFigureLook {
    static func of(_ code: String) -> (skin: UInt32, hair: UInt32) {
        switch code {
        case "IN": (0x8D5B3E, 0x1C1714)
        case "PK", "AF", "NP": (0xA06C49, 0x1C1714)
        case "AU": (0xE2B08C, 0xB08850)
        case "EN", "NZ": (0xEDC4A4, 0x6B4A2B)
        case "ZA", "WI", "ZW": (0x5E3A22, 0x14100D)
        case "LK": (0x7A4D32, 0x1C1714)
        case "BD", "AE", "OM": (0x93613F, 0x1C1714)
        case "US", "CA": (0x9A6844, 0x2A1E16)
        case "IE": (0xEBC09E, 0x9A4A22)
        case "SC": (0xEBC09E, 0xB08850)
        case "NL": (0xEBC09E, 0x6B4A2B)
        case "NA": (0xC99A70, 0xD9B35F)
        default: (0xA8754F, 0x1C1714)
        }
    }
}

extension Color {
    /// The same hue with its brightness multiplied (shades for the far-side limbs and trousers).
    func scaled(brightness factor: CGFloat) -> Color {
        let ui = UIColor(self)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        return Color(hue: Double(h), saturation: Double(s), brightness: Double(min(1, max(0, b * factor))), opacity: Double(a))
    }
}

// MARK: - Sketch: silhouette outline, then fills

struct FigureSketch {
    enum Shape {
        case capsule(CGPoint, CGPoint, CGFloat)
        case circle(CGPoint, CGFloat)
        case polygon([CGPoint])
        case ellipse(CGRect)
    }

    struct Item {
        var shape: Shape
        var fill: GraphicsContext.Shading
        var outlined: Bool
    }

    private(set) var items: [Item] = []
    /// Detail strokes drawn on top (helmet grille, pad straps, bat edge).
    private(set) var details: [(Path, Color, CGFloat)] = []

    mutating func capsule(_ a: CGPoint, _ b: CGPoint, _ width: CGFloat, _ color: Color, outlined: Bool = true) {
        items.append(Item(shape: .capsule(a, b, width), fill: .color(color), outlined: outlined))
    }

    mutating func circle(_ c: CGPoint, _ r: CGFloat, _ color: Color, outlined: Bool = true) {
        items.append(Item(shape: .circle(c, r), fill: .color(color), outlined: outlined))
    }

    mutating func circle(_ c: CGPoint, _ r: CGFloat, shading: GraphicsContext.Shading, outlined: Bool = true) {
        items.append(Item(shape: .circle(c, r), fill: shading, outlined: outlined))
    }

    mutating func polygon(_ points: [CGPoint], _ shading: GraphicsContext.Shading, outlined: Bool = true) {
        items.append(Item(shape: .polygon(points), fill: shading, outlined: outlined))
    }

    mutating func ellipse(_ rect: CGRect, _ color: Color, outlined: Bool = true) {
        items.append(Item(shape: .ellipse(rect), fill: .color(color), outlined: outlined))
    }

    mutating func detail(_ path: Path, _ color: Color, _ width: CGFloat) {
        details.append((path, color, width))
    }

    func render(in context: GraphicsContext, outline: Color, width: CGFloat) {
        // 1. One silhouette outline under everything.
        for item in items where item.outlined {
            switch item.shape {
            case .capsule(let a, let b, let w):
                context.stroke(line(a, b), with: .color(outline), style: StrokeStyle(lineWidth: w + width * 2, lineCap: .round))
            case .circle(let c, let r):
                context.fill(Path(ellipseIn: CGRect(x: c.x - r - width, y: c.y - r - width, width: (r + width) * 2, height: (r + width) * 2)),
                             with: .color(outline))
            case .polygon(let points):
                context.stroke(polygon(points), with: .color(outline), style: StrokeStyle(lineWidth: width * 2, lineJoin: .round))
            case .ellipse(let rect):
                context.fill(Path(ellipseIn: rect.insetBy(dx: -width, dy: -width)), with: .color(outline))
            }
        }
        // 2. Fills in order.
        for item in items {
            switch item.shape {
            case .capsule(let a, let b, let w):
                context.stroke(line(a, b), with: item.fill, style: StrokeStyle(lineWidth: w, lineCap: .round))
            case .circle(let c, let r):
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: item.fill)
            case .polygon(let points):
                context.fill(polygon(points), with: item.fill)
            case .ellipse(let rect):
                context.fill(Path(ellipseIn: rect), with: item.fill)
            }
        }
        for (path, color, w) in details {
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
        }
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private func polygon(_ points: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(points)
        p.closeSubpath()
        return p
    }
}

// MARK: - Geometry helpers

private func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
}

private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// Two-bone IK: the joint between `root` and `end`, choosing between the two solutions with `prefer`.
private func joint(_ root: CGPoint, _ end: CGPoint, _ l1: CGFloat, _ l2: CGFloat, prefer: (CGPoint, CGPoint) -> Bool) -> CGPoint {
    let dx = end.x - root.x, dy = end.y - root.y
    let d = max(0.0001, min(sqrt(dx * dx + dy * dy), (l1 + l2) * 0.999))
    let ux = dx / d, uy = dy / d
    let a = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
    let h = sqrt(max(0, l1 * l1 - a * a))
    let px = root.x + ux * a, py = root.y + uy * a
    let j1 = CGPoint(x: px - uy * h, y: py + ux * h)
    let j2 = CGPoint(x: px + uy * h, y: py - ux * h)
    return prefer(j1, j2) ? j1 : j2
}

func smoothstep(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t * t * (3 - 2 * t)
}

// MARK: - Batter (side-on)

/// A batting pose. Points are in figure heights relative to the feet, x towards the bowler-facing side the batter
/// faces (their chest faces the off side). `bat`: 0 = pointing down, π/2 = forward, π = straight up, beyond = behind.
struct BatterPose: Equatable {
    var hip: CGPoint
    var neck: CGPoint
    var frontFoot: CGPoint
    var backFoot: CGPoint
    var hands: CGPoint
    var bat: Double
    var headDrop: Double = 0

    static let stance = BatterPose(hip: .init(x: 0, y: -0.46), neck: .init(x: 0.05, y: -0.76), frontFoot: .init(x: 0.12, y: 0),
                                   backFoot: .init(x: -0.09, y: 0), hands: .init(x: 0.09, y: -0.47), bat: 0.35)
    static let backlift = BatterPose(hip: .init(x: -0.01, y: -0.46), neck: .init(x: 0.03, y: -0.76), frontFoot: .init(x: 0.13, y: 0),
                                     backFoot: .init(x: -0.09, y: 0), hands: .init(x: -0.02, y: -0.64), bat: -2.3)
    static let driveContact = BatterPose(hip: .init(x: 0.05, y: -0.43), neck: .init(x: 0.13, y: -0.71), frontFoot: .init(x: 0.23, y: 0),
                                         backFoot: .init(x: -0.08, y: 0), hands: .init(x: 0.16, y: -0.43), bat: 0.12)
    static let driveFinish = BatterPose(hip: .init(x: 0.06, y: -0.44), neck: .init(x: 0.12, y: -0.73), frontFoot: .init(x: 0.23, y: 0),
                                        backFoot: .init(x: -0.05, y: 0), hands: .init(x: 0.14, y: -0.86), bat: 3.25)
    static let loftContact = BatterPose(hip: .init(x: 0.03, y: -0.45), neck: .init(x: 0.08, y: -0.74), frontFoot: .init(x: 0.18, y: 0),
                                        backFoot: .init(x: -0.1, y: 0), hands: .init(x: 0.15, y: -0.48), bat: 0.65)
    static let loftFinish = BatterPose(hip: .init(x: 0.02, y: -0.46), neck: .init(x: 0.01, y: -0.76), frontFoot: .init(x: 0.19, y: 0),
                                       backFoot: .init(x: -0.1, y: 0), hands: .init(x: -0.03, y: -0.95), bat: 4.3)
    static let leave = BatterPose(hip: .init(x: 0, y: -0.46), neck: .init(x: 0.03, y: -0.76), frontFoot: .init(x: 0.14, y: 0),
                                  backFoot: .init(x: -0.09, y: 0), hands: .init(x: 0.02, y: -0.97), bat: 3.05)
    static let out = BatterPose(hip: .init(x: 0, y: -0.45), neck: .init(x: 0.08, y: -0.72), frontFoot: .init(x: 0.11, y: 0),
                                backFoot: .init(x: -0.09, y: 0), hands: .init(x: 0.07, y: -0.45), bat: 0.2, headDrop: 1)

    static func contact(_ shot: ShotType) -> BatterPose { shot == .loft ? loftContact : driveContact }
    static func finish(_ shot: ShotType) -> BatterPose { shot == .loft ? loftFinish : driveFinish }

    func lerp(_ other: BatterPose, _ t: Double) -> BatterPose {
        BatterPose(hip: mix(hip, other.hip, t), neck: mix(neck, other.neck, t), frontFoot: mix(frontFoot, other.frontFoot, t),
                   backFoot: mix(backFoot, other.backFoot, t), hands: mix(hands, other.hands, t),
                   bat: mix(bat, other.bat, t), headDrop: mix(headDrop, other.headDrop, t))
    }

    /// The swing `elapsed` seconds after the press: down onto the ball fast, then the follow-through.
    static func swing(_ shot: ShotType, elapsed: Double) -> BatterPose {
        let down = 0.07, through = 0.3
        if elapsed < down { return backlift.lerp(contact(shot), smoothstep(elapsed / down)) }
        return contact(shot).lerp(finish(shot), smoothstep((elapsed - down) / through))
    }
}

enum Figures {
    // MARK: Batter

    /// Draws a side-on batter with feet at `base`, `height` tall, facing right (`facing` 1) or left (−1).
    static func batter(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, facing f: CGFloat,
                       pose: BatterPose, kit: FigureKit) {
        func P(_ p: CGPoint) -> CGPoint { CGPoint(x: base.x + p.x * f * H, y: base.y + p.y * H) }
        let thigh = 0.25 * H, shin = 0.245 * H, upper = 0.15 * H, fore = 0.15 * H

        let hip = P(pose.hip), neck = P(pose.neck)
        let frontFoot = P(pose.frontFoot), backFoot = P(pose.backFoot)
        let batDir = CGPoint(x: sin(pose.bat) * f, y: cos(pose.bat))
        let topHand = P(pose.hands)
        let bottomHand = CGPoint(x: topHand.x + batDir.x * 0.035 * H, y: topHand.y + batDir.y * 0.035 * H)
        let frontShoulder = P(CGPoint(x: pose.neck.x + 0.01, y: pose.neck.y + 0.025))
        let backShoulder = P(CGPoint(x: pose.neck.x - 0.035, y: pose.neck.y + 0.03))
        let forward: (CGPoint, CGPoint) -> Bool = { a, b in a.x * f > b.x * f }
        let lower: (CGPoint, CGPoint) -> Bool = { a, b in a.y > b.y }
        let frontKnee = joint(hip, frontFoot, thigh, shin, prefer: forward)
        let backKnee = joint(hip, backFoot, thigh, shin, prefer: forward)
        let frontElbow = joint(frontShoulder, topHand, upper, fore, prefer: lower)
        let backElbow = joint(backShoulder, bottomHand, upper, fore, prefer: lower)

        var s = FigureSketch()
        // Back leg, back arm (behind the body).
        s.capsule(hip, backKnee, 0.085 * H, kit.trousersShade)
        s.capsule(backKnee, backFoot.offset(0, -0.025 * H), 0.075 * H, Color(white: 0.86))
        shoe(&s, backFoot, H, f)
        s.capsule(backShoulder, backElbow, 0.055 * H, kit.shirtShade)
        s.capsule(backElbow, bottomHand, 0.048 * H, kit.skinShade)

        // Torso.
        let spine = CGPoint(x: neck.x - hip.x, y: neck.y - hip.y)
        let len = max(0.001, sqrt(spine.x * spine.x + spine.y * spine.y))
        let n = CGPoint(x: -spine.y / len, y: spine.x / len)
        let torso = [
            hip.offset(n.x * 0.065 * H, n.y * 0.065 * H), hip.offset(-n.x * 0.065 * H, -n.y * 0.065 * H),
            neck.offset(-n.x * 0.08 * H, -n.y * 0.08 * H), neck.offset(n.x * 0.075 * H, n.y * 0.075 * H),
        ]
        s.polygon(torso, .linearGradient(Gradient(colors: [kit.shirt, kit.shirtShade]), startPoint: neck, endPoint: hip))
        // Trim stripe down the side.
        s.detail(Path { p in p.move(to: mix(neck, hip, 0.08)); p.addLine(to: mix(neck, hip, 0.92)) }, kit.trim, 0.018 * H)

        // Front leg with pad.
        s.capsule(hip, frontKnee, 0.09 * H, kit.trousers)
        s.capsule(frontKnee.offset(0, -0.01 * H), frontFoot.offset(0, -0.025 * H), 0.08 * H, .white)
        s.detail(Path { p in
            for t in [0.3, 0.55, 0.8] {
                let c = mix(frontKnee, frontFoot, t)
                p.move(to: c.offset(-0.03 * H * f, 0))
                p.addLine(to: c.offset(0.03 * H * f, 0))
            }
        }, Color(white: 0.8), 0.008 * H)
        shoe(&s, frontFoot, H, f)

        // Head with helmet and grille.
        let drop = pose.headDrop
        let head = neck.offset((0.03 + 0.025 * drop) * f * H, (-0.095 + 0.035 * drop) * H)
        s.capsule(neck, head, 0.05 * H, kit.skin)
        let r = 0.072 * H
        s.circle(head, r * 1.08, shading: .radialGradient(Gradient(colors: [kit.headwear.scaled(brightness: 1.25), kit.headwear]),
                                                            center: head.offset(-0.03 * H * f, -0.03 * H), startRadius: 0, endRadius: r * 1.3))
        s.ellipse(CGRect(x: head.x + (f > 0 ? 0.005 : -0.06) * H, y: head.y - 0.01 * H, width: 0.055 * H, height: 0.07 * H), kit.skin,
                  outlined: false)
        // Peak.
        s.polygon([head.offset(0.01 * H * f, -0.045 * H), head.offset(0.1 * H * f, -0.03 * H), head.offset(0.09 * H * f, -0.015 * H),
                   head.offset(0.01 * H * f, -0.025 * H)], .color(kit.headwear.scaled(brightness: 0.75)))
        s.detail(Path { p in
            let gx = head.x + 0.07 * H * f
            p.move(to: CGPoint(x: gx, y: head.y - 0.012 * H))
            p.addQuadCurve(to: CGPoint(x: head.x + 0.035 * H * f, y: head.y + 0.07 * H), control: CGPoint(x: gx + 0.015 * H * f, y: head.y + 0.05 * H))
            p.move(to: CGPoint(x: head.x + 0.03 * H * f, y: head.y + 0.01 * H))
            p.addLine(to: CGPoint(x: gx + 0.008 * H * f, y: head.y + 0.012 * H))
            p.move(to: CGPoint(x: head.x + 0.03 * H * f, y: head.y + 0.04 * H))
            p.addLine(to: CGPoint(x: gx, y: head.y + 0.042 * H))
        }, Color(white: 0.55), 0.012 * H)

        // Front arm.
        s.capsule(frontShoulder, frontElbow, 0.06 * H, kit.shirt)
        s.capsule(frontElbow, topHand, 0.05 * H, kit.skin)

        // Bat: grip, then blade.
        let gripEnd = bottomHand.offset(batDir.x * 0.07 * H, batDir.y * 0.07 * H)
        let toe = gripEnd.offset(batDir.x * 0.27 * H, batDir.y * 0.27 * H)
        let side = CGPoint(x: -batDir.y, y: batDir.x)
        let blade = [
            gripEnd.offset(side.x * 0.026 * H, side.y * 0.026 * H), toe.offset(side.x * 0.03 * H, side.y * 0.03 * H),
            toe.offset(-side.x * 0.03 * H, -side.y * 0.03 * H), gripEnd.offset(-side.x * 0.026 * H, -side.y * 0.026 * H),
        ]
        s.capsule(topHand.offset(-batDir.x * 0.02 * H, -batDir.y * 0.02 * H), gripEnd, 0.024 * H, Color(red: 0.12, green: 0.12, blue: 0.14))
        s.polygon(blade, .linearGradient(Gradient(colors: [Color(red: 0.95, green: 0.84, blue: 0.6), Color(red: 0.8, green: 0.62, blue: 0.36)]),
                                         startPoint: blade[0], endPoint: blade[3]))
        s.detail(Path { p in p.move(to: gripEnd); p.addLine(to: toe) }, Color(red: 0.7, green: 0.52, blue: 0.3), 0.01 * H)
        // Gloves over the handle.
        s.circle(topHand, 0.034 * H, .white)
        s.circle(bottomHand, 0.034 * H, Color(white: 0.93))

        shadow(context, base: base, H: H)
        s.render(in: context, outline: kit.outline, width: max(0.8, 0.012 * H))
    }

    private static func shoe(_ s: inout FigureSketch, _ foot: CGPoint, _ H: CGFloat, _ f: CGFloat) {
        s.ellipse(CGRect(x: foot.x - 0.04 * H + 0.025 * H * f, y: foot.y - 0.035 * H, width: 0.085 * H, height: 0.04 * H), .white)
    }

    static func shadow(_ context: GraphicsContext, base: CGPoint, H: CGFloat, width: CGFloat = 0.45) {
        context.fill(Path(ellipseIn: CGRect(x: base.x - width * H / 2, y: base.y - 0.03 * H, width: width * H, height: 0.06 * H)),
                     with: .color(.black.opacity(0.22)))
    }

    // MARK: Front / back view figures

    /// Joints in figure heights; x is screen-right.
    struct FrontJoints {
        var leftHip = CGPoint(x: -0.055, y: -0.47), rightHip = CGPoint(x: 0.055, y: -0.47)
        var leftKnee = CGPoint(x: -0.06, y: -0.23), rightKnee = CGPoint(x: 0.06, y: -0.23)
        var leftFoot = CGPoint(x: -0.065, y: 0), rightFoot = CGPoint(x: 0.065, y: 0)
        var neck = CGPoint(x: 0, y: -0.78)
        var leftShoulder = CGPoint(x: -0.11, y: -0.755), rightShoulder = CGPoint(x: 0.11, y: -0.755)
        var leftElbow = CGPoint(x: -0.14, y: -0.6), rightElbow = CGPoint(x: 0.14, y: -0.6)
        var leftHand = CGPoint(x: -0.15, y: -0.46), rightHand = CGPoint(x: 0.15, y: -0.46)
        var head = CGPoint(x: 0, y: -0.875)

        mutating func shift(_ dx: CGFloat, _ dy: CGFloat) {
            for path in [\FrontJoints.leftHip, \.rightHip, \.leftKnee, \.rightKnee, \.leftFoot, \.rightFoot, \.neck,
                         \.leftShoulder, \.rightShoulder, \.leftElbow, \.rightElbow, \.leftHand, \.rightHand, \.head] {
                self[keyPath: path] = self[keyPath: path].offset(dx, dy)
            }
        }
    }

    enum Headwear { case cap, hat, bare, umpireHat }

    struct FrontStyle {
        var towardCamera = true
        var headwear: Headwear = .cap
        var gloves = false
        var bigGloves = false
        var ballInHand: CGPoint?
        var bat: (from: CGPoint, to: CGPoint)?
    }

    static func front(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, joints j: FrontJoints,
                      kit: FigureKit, style: FrontStyle) {
        func P(_ p: CGPoint) -> CGPoint { CGPoint(x: base.x + p.x * H, y: base.y + p.y * H) }
        var s = FigureSketch()
        // Legs.
        for (hip, knee, foot) in [(j.leftHip, j.leftKnee, j.leftFoot), (j.rightHip, j.rightKnee, j.rightFoot)] {
            s.capsule(P(hip), P(knee), 0.085 * H, kit.trousers)
            s.capsule(P(knee), P(foot).offset(0, -0.02 * H), 0.07 * H, kit.trousersShade)
            s.ellipse(CGRect(x: P(foot).x - 0.035 * H, y: P(foot).y - 0.035 * H, width: 0.07 * H, height: 0.045 * H), .white)
        }
        // Bat behind (non-striker) — drawn before the body.
        if let bat = style.bat {
            s.capsule(P(bat.from), P(bat.to), 0.05 * H, Color(red: 0.88, green: 0.75, blue: 0.5))
        }
        // Torso.
        let torso = [P(j.leftHip).offset(-0.01 * H, 0), P(j.rightHip).offset(0.01 * H, 0),
                     P(j.rightShoulder).offset(0.01 * H, 0), P(j.leftShoulder).offset(-0.01 * H, 0)]
        s.polygon(torso, .linearGradient(Gradient(colors: [kit.shirt, kit.shirtShade]), startPoint: P(j.neck), endPoint: P(j.leftHip)))
        let collar = P(j.neck)
        s.detail(Path { p in
            p.move(to: collar.offset(-0.035 * H, 0.0))
            p.addLine(to: collar.offset(0, 0.04 * H))
            p.addLine(to: collar.offset(0.035 * H, 0.0))
        }, kit.trim, 0.016 * H)
        // Arms: sleeve, forearm, hand.
        for (shoulder, elbow, hand) in [(j.leftShoulder, j.leftElbow, j.leftHand), (j.rightShoulder, j.rightElbow, j.rightHand)] {
            s.capsule(P(shoulder), P(elbow), 0.06 * H, kit.shirt)
            s.capsule(P(elbow), P(hand), 0.048 * H, kit.skin)
            if style.gloves {
                s.circle(P(hand), (style.bigGloves ? 0.05 : 0.034) * H, .white)
            } else {
                s.circle(P(hand), 0.03 * H, kit.skin)
            }
        }
        // Head.
        let head = P(j.head)
        let r = 0.07 * H
        s.capsule(P(j.neck), head, 0.05 * H, kit.skinShade)
        if style.towardCamera {
            s.circle(head, r, shading: .radialGradient(Gradient(colors: [kit.skin.scaled(brightness: 1.12), kit.skin]),
                                                     center: head.offset(-0.02 * H, -0.02 * H), startRadius: 0, endRadius: r * 1.2))
            s.detail(Path { p in
                p.addEllipse(in: CGRect(x: head.x - 0.032 * H, y: head.y - 0.005 * H, width: 0.014 * H, height: 0.014 * H))
                p.addEllipse(in: CGRect(x: head.x + 0.018 * H, y: head.y - 0.005 * H, width: 0.014 * H, height: 0.014 * H))
            }, kit.outline, 0.01 * H)
        } else {
            s.circle(head, r, kit.hair)
        }
        switch style.headwear {
        case .cap:
            s.polygon(capPoints(head, r, towardCamera: style.towardCamera), .color(kit.headwear))
        case .hat, .umpireHat:
            let brim = style.headwear == .umpireHat ? 1.7 : 1.5
            s.ellipse(CGRect(x: head.x - r * brim, y: head.y - r * 0.75, width: r * brim * 2, height: r * 0.5), kit.headwear)
            s.polygon([head.offset(-r * 0.85, -r * 0.55), head.offset(r * 0.85, -r * 0.55), head.offset(r * 0.7, -r * 1.25),
                       head.offset(-r * 0.7, -r * 1.25)], .color(kit.headwear))
        case .bare:
            s.polygon([head.offset(-r * 0.95, -r * 0.25), head.offset(-r * 0.8, -r * 0.85), head.offset(0, -r * 1.15),
                       head.offset(r * 0.8, -r * 0.85), head.offset(r * 0.95, -r * 0.25), head.offset(0, -r * 0.6)],
                      .color(kit.hair))
        }
        if let ball = style.ballInHand {
            s.circle(P(ball), 0.03 * H, Theme.leather)
        }
        shadow(context, base: base.offset(0, 0), H: H, width: 0.38)
        s.render(in: context, outline: kit.outline, width: max(0.7, 0.012 * H))
    }

    private static func capPoints(_ head: CGPoint, _ r: CGFloat, towardCamera: Bool) -> [CGPoint] {
        let peak: CGFloat = towardCamera ? r * 0.45 : -r * 0.1
        return [head.offset(-r * 1.02, -r * 0.2), head.offset(-r * 0.85, -r * 0.85), head.offset(0, -r * 1.12),
                head.offset(r * 0.85, -r * 0.85), head.offset(r * 1.02, -r * 0.2), head.offset(r * 0.6, -r * 0.2 + peak * 0.4),
                head.offset(0, -r * 0.2 + peak), head.offset(-r * 0.6, -r * 0.2 + peak * 0.4)]
    }

    // MARK: Bowler

    /// Bowler animation parameters (see `PitchScene.bowlerMotion`).
    struct BowlerAnim {
        /// Running stride phase (radians).
        var cycle = 0.0
        /// 0 standing … 1 full sprint.
        var run = 0.0
        /// Bowling arm angle: 0 down by the side, π straight up (release), 2π down again in front.
        var arm = 0.0
        /// Front arm raised for the gather (0…1), then pulled down (`pull`).
        var frontArm = 0.0
        var pull = 0.0
        /// Jump at the gather, in figure heights.
        var lift = 0.0
        /// Bend after release (0…1).
        var lean = 0.0
        /// Follow-through: the bowling arm sweeps across the body (0…1).
        var follow = 0.0
        var ballInHand = true
    }

    /// Joints of a right-arm bowler. Seen from the front (`towardCamera`) the bowling arm is on screen-left.
    static func bowlerJoints(_ a: BowlerAnim, towardCamera: Bool) -> FrontJoints {
        var j = FrontJoints()
        let armSide: CGFloat = towardCamera ? -1 : 1
        // Legs: the leg coming through lifts (foreshortened), the other pushes back.
        func leg(_ phase: Double, _ side: CGFloat) -> (knee: CGPoint, foot: CGPoint) {
            let swing = sin(phase) * a.run
            if swing > 0 {
                let knee = CGPoint(x: side * 0.07, y: 0.25 * (1 - 0.45 * swing))
                return (knee, knee.offset(side * 0.005, 0.24 * (1 - 0.55 * swing)))
            }
            let knee = CGPoint(x: side * 0.065, y: 0.24)
            return (knee, knee.offset(side * 0.01, 0.24 - 0.07 * -swing))
        }
        let l = leg(a.cycle, -1), r = leg(a.cycle + .pi, 1)
        let drop = max(l.foot.y, r.foot.y) // hip-to-ground
        let hipY = -drop - a.lift
        j.leftHip = CGPoint(x: -0.055, y: hipY)
        j.rightHip = CGPoint(x: 0.055, y: hipY)
        j.leftKnee = j.leftHip.offset(l.knee.x + 0.055, l.knee.y)
        j.rightKnee = j.rightHip.offset(r.knee.x - 0.055, r.knee.y)
        j.leftFoot = j.leftHip.offset(l.foot.x + 0.055, l.foot.y)
        j.rightFoot = j.rightHip.offset(r.foot.x - 0.055, r.foot.y)

        let torsoLength = 0.31 * (1 - 0.22 * a.lean)
        j.neck = CGPoint(x: armSide * -0.02 * a.follow, y: hipY - torsoLength)
        j.leftShoulder = j.neck.offset(-0.11, 0.025)
        j.rightShoulder = j.neck.offset(0.11, 0.025)
        j.head = j.neck.offset(armSide * -0.015 * a.follow, -0.095 * (1 - 0.25 * a.lean))

        // Bowling arm: a straight-arm windmill seen side-on-ish, sweeping across the body in the follow-through.
        let bowlShoulder = armSide < 0 ? j.leftShoulder : j.rightShoulder
        let reach: CGFloat = 0.3
        let hand = bowlShoulder.offset(armSide * (0.035 + 0.1 * sin(a.arm)) - armSide * 0.2 * a.follow, reach * cos(a.arm))
        let elbow = mix(bowlShoulder, hand, 0.5)
        // Front arm: pumping when running, up high at the gather, pulled down through the delivery.
        let frontShoulder = armSide < 0 ? j.rightShoulder : j.leftShoulder
        let fs = -armSide
        let pumpHand = frontShoulder.offset(fs * 0.03, 0.2 - 0.07 * sin(a.cycle))
        let pumpElbow = frontShoulder.offset(fs * 0.07, 0.12)
        let upHand = frontShoulder.offset(fs * 0.05, -0.29)
        let upElbow = frontShoulder.offset(fs * 0.05, -0.145)
        let downHand = frontShoulder.offset(fs * 0.13, 0.19)
        let downElbow = frontShoulder.offset(fs * 0.11, 0.09)
        var fHand = mix(pumpHand, upHand, a.frontArm)
        var fElbow = mix(pumpElbow, upElbow, a.frontArm)
        fHand = mix(fHand, downHand, a.pull)
        fElbow = mix(fElbow, downElbow, a.pull)

        if armSide < 0 {
            j.leftHand = hand; j.leftElbow = elbow; j.rightHand = fHand; j.rightElbow = fElbow
        } else {
            j.rightHand = hand; j.rightElbow = elbow; j.leftHand = fHand; j.leftElbow = fElbow
        }
        return j
    }

    static func bowler(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, anim: BowlerAnim,
                       towardCamera: Bool, kit: FigureKit) {
        let j = bowlerJoints(anim, towardCamera: towardCamera)
        let hand = towardCamera ? j.leftHand : j.rightHand
        var style = FrontStyle(towardCamera: towardCamera, headwear: .cap)
        if anim.ballInHand { style.ballInHand = hand }
        front(context, base: base, height: H, joints: j, kit: kit, style: style)
    }

    /// Where the ball is in the bowler's hand (figure heights from the feet), for the release point.
    static func bowlerHand(_ anim: BowlerAnim, towardCamera: Bool) -> CGPoint {
        let j = bowlerJoints(anim, towardCamera: towardCamera)
        return towardCamera ? j.leftHand : j.rightHand
    }

    // MARK: Keeper, umpire, non-striker, fielder

    /// Crouched wicketkeeper; `rise` 0 crouched … 1 standing with gloves up (taking the ball / celebrating).
    static func keeper(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, rise: Double, kit: FigureKit) {
        var j = FrontJoints()
        let crouch = 1 - rise
        let hipY = -0.47 + 0.2 * crouch
        j.leftHip = CGPoint(x: -0.06, y: hipY); j.rightHip = CGPoint(x: 0.06, y: hipY)
        j.leftKnee = CGPoint(x: -0.14 * crouch - 0.06 * rise, y: -0.23 + 0.06 * crouch)
        j.rightKnee = CGPoint(x: 0.14 * crouch + 0.06 * rise, y: -0.23 + 0.06 * crouch)
        j.leftFoot = CGPoint(x: -0.1, y: 0); j.rightFoot = CGPoint(x: 0.1, y: 0)
        j.neck = CGPoint(x: 0, y: hipY - 0.29)
        j.leftShoulder = j.neck.offset(-0.11, 0.03); j.rightShoulder = j.neck.offset(0.11, 0.03)
        j.head = j.neck.offset(0, -0.09)
        let handsY = mix(0.24, -0.25, rise)
        j.leftHand = j.leftShoulder.offset(0.06, handsY); j.rightHand = j.rightShoulder.offset(-0.06, handsY)
        j.leftElbow = mix(j.leftShoulder, j.leftHand, 0.5).offset(-0.05, 0)
        j.rightElbow = mix(j.rightShoulder, j.rightHand, 0.5).offset(0.05, 0)
        front(context, base: base, height: H, joints: j, kit: kit,
              style: FrontStyle(towardCamera: true, headwear: .cap, gloves: true, bigGloves: true))
    }

    /// The umpire's signals, as in the Laws: out = finger raised; four = an arm waved across the chest; six = both arms
    /// above the head; wide = both arms straight out. One arm straight out is a **no-ball**, which this game never bowls,
    /// so no signal may look like it. Dots and 1–3 runs get no signal (umpires don't signal those).
    enum UmpireSignal: Equatable {
        case none, out, four, six, wide

        static func `for`(_ result: ShotResult) -> UmpireSignal {
            switch result {
            case .four: .four
            case .six: .six
            case .wide: .wide
            case .bowled, .lbw, .caught: .out
            case .dot, .runs: .none
            }
        }
    }

    static func umpire(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, signal: UmpireSignal, time: Double,
                       towardCamera: Bool = true) {
        front(context, base: base, height: H, joints: umpireJoints(signal, time: time), kit: .umpire,
              style: FrontStyle(towardCamera: towardCamera, headwear: .umpireHat))
    }

    /// The umpire's arms for a signal at `time` (seconds; the four signal moves).
    static func umpireJoints(_ signal: UmpireSignal, time: Double) -> FrontJoints {
        var j = FrontJoints()
        switch signal {
        case .none:
            j.leftHand = j.leftShoulder.offset(0.03, 0.27); j.rightHand = j.rightShoulder.offset(-0.03, 0.27)
            j.leftElbow = j.leftShoulder.offset(-0.01, 0.14); j.rightElbow = j.rightShoulder.offset(0.01, 0.14)
        case .out:
            j.leftHand = j.leftShoulder.offset(0.03, 0.27); j.leftElbow = j.leftShoulder.offset(-0.01, 0.14)
            j.rightHand = j.rightShoulder.offset(0.02, -0.3); j.rightElbow = j.rightShoulder.offset(0.01, -0.15)
        case .six:
            j.leftHand = j.leftShoulder.offset(-0.03, -0.3); j.leftElbow = j.leftShoulder.offset(-0.02, -0.15)
            j.rightHand = j.rightShoulder.offset(0.03, -0.3); j.rightElbow = j.rightShoulder.offset(0.02, -0.15)
        case .four:
            // The forearm sweeps to and fro across the chest, below the shoulders (never held out flat to the side).
            let sweep = (sin(time * 2 * .pi * 1.5) + 1) / 2
            j.leftHand = j.leftShoulder.offset(0.03, 0.27); j.leftElbow = j.leftShoulder.offset(-0.01, 0.14)
            j.rightElbow = j.rightShoulder.offset(0.07, 0.15)
            j.rightHand = CGPoint(x: j.rightShoulder.x + 0.13 - 0.33 * sweep, y: j.rightShoulder.y + 0.09 + 0.03 * sweep)
        case .wide:
            j.leftHand = j.leftShoulder.offset(-0.29, 0.01); j.leftElbow = j.leftShoulder.offset(-0.145, 0.005)
            j.rightHand = j.rightShoulder.offset(0.29, 0.01); j.rightElbow = j.rightShoulder.offset(0.145, 0.005)
        }
        return j
    }

    /// The other batter, at the bowler's end, bat in hand; `backingUp` 0…1 leans them down the pitch.
    static func nonStriker(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, kit: FigureKit) {
        var j = FrontJoints()
        j.rightHand = j.rightShoulder.offset(0.02, 0.27)
        j.rightElbow = j.rightShoulder.offset(0.03, 0.14)
        j.leftHand = j.leftShoulder.offset(0.04, 0.27)
        var style = FrontStyle(towardCamera: true, headwear: .cap, gloves: true)
        style.bat = (from: j.rightHand, to: j.rightHand.offset(0.04, 0.33))
        front(context, base: base, height: H, joints: j, kit: kit, style: style)
    }

    /// A fielder; `armsUp` for a catch.
    static func fielder(_ context: GraphicsContext, base: CGPoint, height H: CGFloat, kit: FigureKit, armsUp: Bool) {
        var j = FrontJoints()
        if armsUp {
            j.leftHand = j.leftShoulder.offset(-0.06, -0.29); j.leftElbow = j.leftShoulder.offset(-0.04, -0.15)
            j.rightHand = j.rightShoulder.offset(0.06, -0.29); j.rightElbow = j.rightShoulder.offset(0.04, -0.15)
        }
        front(context, base: base, height: H, joints: j, kit: kit, style: FrontStyle(towardCamera: true, headwear: .cap))
    }
}

extension CGPoint {
    func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
}
