import SwiftUI

/// Big-moment effects over the pitch: fire for a six, confetti for a four, our duck for a wicket. Everything is
/// drawn from the seconds since the ball was struck, so a moment plays the same every time and costs nothing
/// between balls. Sits under the result banner, so the words stay on top.
struct CelebrationLayer: View {
    let celebration: Celebration
    /// Seconds since the bat met the ball (or the ball reached the stumps).
    let elapsed: Double
    /// The batting side's colours: confetti, and the duck's cap (first colour).
    let colors: [Color]

    var body: some View {
        Canvas { context, size in
            guard elapsed >= 0 else { return }
            switch celebration {
            case .six:
                Fire.draw(&context, size: size, t: elapsed)
            case .four:
                Confetti.draw(&context, size: size, t: elapsed, colors: colors)
            case .out:
                WicketFlash.draw(&context, size: size, t: elapsed)
                Duck.draw(&context, size: size, t: elapsed, sign: celebration.duckSign ?? "OUT",
                          golden: celebration.isGoldenDuck, cap: colors.first ?? Theme.primary)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Six: fire

private enum Fire {
    static func draw(_ context: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let strength = smooth(t / 0.12) * (1 - smooth((t - 1.7) / 0.8))
        guard strength > 0.001 else { return }

        // Where the result banner's word sits.
        let word = CGPoint(x: w / 2, y: h / 2 - 34)
        let wordX = w / 2
        let flicker = 0.85 + 0.15 * sin(t * 23) * sin(t * 7)
        context.fill(Path(ellipseIn: CGRect(x: word.x - 160, y: word.y - 100, width: 320, height: 200)),
                     with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.5, blue: 0.08).opacity(0.6 * strength * flicker), .clear]),
                                           center: word, startRadius: 8, endRadius: 160))

        var fire = context
        fire.blendMode = .plusLighter
        // The word burns: flames lick up behind it.
        // Starting orange rather than white-hot, so the letters stay readable over them.
        flames(&fire, span: (wordX - 64)...(wordX + 64), baseY: h / 2 - 12, height: 74, count: 64, size: 9,
               salt: 1, t: t, strength: strength * 0.85, cool: 0.3)
        // Jets from the bottom of the picture, two at a time, clear of the batter.
        for (j, fx) in [0.06, 0.18, 0.82, 0.94].enumerated() {
            let lit = strength * smooth((t - 0.07 * Double(j % 2)) / 0.1)
            flames(&fire, span: (w * fx - 16)...(w * fx + 16), baseY: h + 8, height: h * 0.44, count: 48, size: 15,
                   salt: 10 + j * 7, t: t, strength: lit)
        }
        // Embers drifting up across the picture.
        for i in 0..<64 {
            let age = t - jitter(i, 50) * 1.4
            guard age > 0, age < 1.7 else { continue }
            let x = w * jitter(i, 51) + sin(age * 3 + Double(i)) * 14
            let y = h + 6 - age * h * (0.45 + 0.4 * jitter(i, 52))
            let r = 1 + 1.8 * jitter(i, 53)
            fire.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                      with: .color(Color(red: 1, green: 0.7 + 0.25 * jitter(i, 54), blue: 0.25).opacity((1 - age / 1.7) * strength)))
        }
    }

    /// A continuous stream of flame blobs rising from `span` at `baseY`: white-hot at the base, then yellow, orange,
    /// red, fading as they rise and narrow towards the middle of the jet. `cool` skips the start of that ramp.
    private static func flames(_ context: inout GraphicsContext, span: ClosedRange<Double>, baseY: Double, height: Double,
                               count: Int, size: Double, salt: Int, t: Double, strength: Double, cool: Double = 0) {
        guard strength > 0.001 else { return }
        let mid = (span.lowerBound + span.upperBound) / 2
        for i in 0..<count {
            let r1 = jitter(i, salt), r2 = jitter(i, salt + 31), r3 = jitter(i, salt + 67)
            let life = 0.42 + 0.3 * r3
            let age = (t / life + r1).truncatingRemainder(dividingBy: 1)
            let x0 = span.lowerBound + (span.upperBound - span.lowerBound) * r2
            let x = x0 + (mid - x0) * age * 0.55 + sin(t * 9 + Double(i) * 1.3) * 4 * age
            let y = baseY - height * age * (0.65 + 0.35 * r1)
            let radius = (1 - age) * size * (0.7 + 0.6 * r3) + 1.5
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius * 1.4, width: radius * 2, height: radius * 2.8)),
                         with: .color(fireColor(cool + age * (1 - cool)).opacity(strength * (1 - age) * 0.9)))
        }
    }

    private static func fireColor(_ age: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (0, (1, 0.97, 0.75)), (0.2, (1, 0.82, 0.3)), (0.45, (1, 0.5, 0.1)), (0.75, (0.9, 0.2, 0.05)), (1, (0.5, 0.05, 0.02)),
        ]
        for k in 1..<stops.count where age <= stops[k].0 {
            let (a, ca) = stops[k - 1], (b, cb) = stops[k]
            let u = (age - a) / (b - a)
            return Color(red: ca.0 + (cb.0 - ca.0) * u, green: ca.1 + (cb.1 - ca.1) * u, blue: ca.2 + (cb.2 - ca.2) * u)
        }
        return Color(red: 0.5, green: 0.05, blue: 0.02)
    }
}

// MARK: - Four: confetti

private enum Confetti {
    static func draw(_ context: inout GraphicsContext, size: CGSize, t: Double, colors: [Color]) {
        let w = Double(size.width), h = Double(size.height)
        // A shock ring from the middle.
        if t < 0.6 {
            let u = t / 0.6
            let c = CGPoint(x: w / 2, y: h / 2 - 34)
            let rx = 40 + u * w * 0.75, ry = rx * 0.55
            context.stroke(Path(ellipseIn: CGRect(x: c.x - rx, y: c.y - ry, width: rx * 2, height: ry * 2)),
                           with: .color(Color(red: 0.4, green: 0.95, blue: 0.55).opacity(0.85 * (1 - u))), lineWidth: 2 + 7 * (1 - u))
        }
        let fade = 1 - smooth((t - 1.9) / 0.5)
        guard fade > 0, !colors.isEmpty else { return }
        // Fired up and inwards from both bottom corners; air drag, gravity, flutter and spin.
        let drag = 1.7, gravity = h * 1.25
        for i in 0..<120 {
            let s = t - jitter(i, 70) * 0.18
            guard s > 0 else { continue }
            let fromLeft = i.isMultiple(of: 2)
            let angle = (52 + 30 * jitter(i, 71)) * .pi / 180
            let speed = (0.9 + 0.7 * jitter(i, 72)) * h * 1.5
            let vx = cos(angle) * speed * (fromLeft ? 1 : -1), vy = -sin(angle) * speed
            let travel = (1 - exp(-drag * s)) / drag
            let x = (fromLeft ? -6 : w + 6) + vx * travel + sin(s * 5 + Double(i)) * 9 * min(1, s)
            let y = h * 0.95 + gravity * s / drag + (vy - gravity / drag) * travel
            guard y < h + 20 else { continue }
            let spin = s * (5 + 7 * jitter(i, 73)) + jitter(i, 74) * 6
            let pieceWidth = 7 * abs(cos(spin)) + 1.2, pieceHeight = 4.5 + 3 * jitter(i, 75)
            var piece = context
            piece.translateBy(x: x, y: y)
            piece.rotate(by: .radians(spin * 0.6 + jitter(i, 76) * 3))
            piece.fill(Path(CGRect(x: -pieceWidth / 2, y: -pieceHeight / 2, width: pieceWidth, height: pieceHeight)),
                       with: .color(colors[i % colors.count].opacity(fade)))
        }
    }
}

// MARK: - Wicket: red flash and the duck

private enum WicketFlash {
    static func draw(_ context: inout GraphicsContext, size: CGSize, t: Double) {
        let pulse = exp(-t / 0.5) * (0.75 + 0.25 * cos(t * 18))
        guard pulse > 0.02 else { return }
        let w = Double(size.width), h = Double(size.height)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(colors: [.clear, Color(red: 0.9, green: 0.1, blue: 0.08).opacity(0.55 * pulse)]),
                                           center: CGPoint(x: w / 2, y: h / 2), startRadius: min(w, h) * 0.3, endRadius: max(w, h) * 0.75))
    }
}

/// Our duck: a cricket cap in the batting side's colours, a tear, and a sign. Waddles on, stops, waddles off.
private enum Duck {
    static func draw(_ context: inout GraphicsContext, size: CGSize, t: Double, sign: String, golden: Bool, cap: Color) {
        let w = Double(size.width), h = Double(size.height)
        let scale = min(1.2, w / 320)
        let stand = w * 0.74, offstage = w + 80 * scale
        let groundY = h * 0.93
        let enter = (from: 0.3, to: 1.0), leave = (from: 2.05, to: 2.75)

        let x: Double, walking: Bool, facingLeft: Bool
        switch t {
        case ..<enter.from:
            return
        case ..<enter.to:
            let u = (t - enter.from) / (enter.to - enter.from)
            x = offstage + (stand - offstage) * (1 - pow(1 - u, 2))
            walking = true
            facingLeft = true
        case ..<leave.from:
            x = stand
            walking = false
            facingLeft = true
        case ..<leave.to:
            let u = (t - leave.from) / (leave.to - leave.from)
            x = stand + (offstage - stand) * u * u
            walking = true
            facingLeft = false
        default:
            return
        }

        let stride = walking ? sin(t * 9 * .pi) : 0
        let bob = walking ? abs(stride) * 4 * scale : 0
        let baseY = groundY - bob

        if golden { sparkles(&context, center: CGPoint(x: x, y: baseY - 40 * scale), radius: 52 * scale, t: t) }

        // The sign on its stick, held up behind the wing (drawn unmirrored so it reads): stick, duck, then board.
        let stickX = x + (facingLeft ? 1 : -1) * 8 * scale
        let stickTop = baseY - 96 * scale
        var stick = Path()
        stick.move(to: CGPoint(x: stickX, y: baseY - 30 * scale))
        stick.addLine(to: CGPoint(x: stickX, y: stickTop))
        context.stroke(stick, with: .color(Color(red: 0.55, green: 0.38, blue: 0.2)), style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))

        var duck = context
        duck.translateBy(x: x, y: baseY)
        duck.scaleBy(x: facingLeft ? scale : -scale, y: scale)
        duck.rotate(by: .radians(walking ? stride * 0.1 : 0))
        body(&duck, step: stride, golden: golden, cap: cap, crying: !walking, t: t)

        let text = context.resolve(Text(sign)
            .font(.system(size: 13 * scale, weight: .black, design: .rounded))
            .foregroundStyle(golden ? Color(red: 0.75, green: 0.5, blue: 0.05) : Color(red: 0.75, green: 0.12, blue: 0.08)))
        let measured = text.measure(in: CGSize(width: w, height: 60))
        let textSize = (width: Double(measured.width), height: Double(measured.height))
        // Centred on the stick, but kept on screen (a long sign on a narrow phone).
        let boardWidth = textSize.width + 18 * scale
        let boardX = min(max(stickX - boardWidth / 2, 6), w - boardWidth - 6)
        let board = CGRect(x: boardX, y: stickTop - textSize.height - 10 * scale,
                           width: boardWidth, height: textSize.height + 10 * scale)
        let boardShape = Path(roundedRect: board, cornerRadius: 6 * scale)
        context.fill(boardShape.offsetBy(dx: 0, dy: 2), with: .color(.black.opacity(0.25)))
        context.fill(boardShape, with: .color(.white))
        context.stroke(boardShape, with: .color(golden ? Color(red: 0.9, green: 0.68, blue: 0.15) : Color(red: 0.75, green: 0.12, blue: 0.08)),
                       lineWidth: 2 * scale)
        context.draw(text, at: CGPoint(x: board.midX, y: board.midY))
    }

    /// In the duck's own frame: feet at the origin, facing left (beak towards −x), about 80 × 75 points.
    private static func body(_ c: inout GraphicsContext, step: Double, golden: Bool, cap: Color, crying: Bool, t: Double) {
        let feathers = golden
            ? [Color(red: 1, green: 0.87, blue: 0.4), Color(red: 0.88, green: 0.62, blue: 0.12)]
            : [Color(red: 1, green: 0.94, blue: 0.5), Color(red: 0.98, green: 0.78, blue: 0.22)]
        let orange = Color(red: 0.98, green: 0.55, blue: 0.1)

        // Legs and webbed feet, stepping in turn.
        for (legX, side) in [(-6.0, 1.0), (7.0, -1.0)] {
            let swing = step * side * 6
            var leg = Path()
            leg.move(to: CGPoint(x: legX, y: -16))
            leg.addLine(to: CGPoint(x: legX + swing, y: -2))
            c.stroke(leg, with: .color(orange), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            var foot = Path()
            foot.move(to: CGPoint(x: legX + swing + 3, y: 0))
            foot.addLine(to: CGPoint(x: legX + swing - 9, y: 1))
            foot.addLine(to: CGPoint(x: legX + swing - 7, y: -4))
            foot.closeSubpath()
            c.fill(foot, with: .color(orange))
        }
        // Tail, body, wing.
        var tail = Path()
        tail.move(to: CGPoint(x: 20, y: -38))
        tail.addLine(to: CGPoint(x: 35, y: -50))
        tail.addLine(to: CGPoint(x: 27, y: -27))
        tail.closeSubpath()
        c.fill(tail, with: .color(feathers[1]))
        c.fill(Path(ellipseIn: CGRect(x: -24, y: -47, width: 50, height: 35)),
               with: .linearGradient(Gradient(colors: feathers), startPoint: CGPoint(x: 0, y: -47), endPoint: CGPoint(x: 0, y: -12)))
        var wing = c
        wing.translateBy(x: 7, y: -30)
        wing.rotate(by: .radians(-0.25 + step * 0.12))
        wing.fill(Path(ellipseIn: CGRect(x: -12, y: -7, width: 24, height: 14)), with: .color(feathers[1]))

        // Head, beak, eye with a sad brow.
        c.fill(Path(ellipseIn: CGRect(x: -34, y: -71, width: 28, height: 28)),
               with: .linearGradient(Gradient(colors: feathers), startPoint: CGPoint(x: 0, y: -71), endPoint: CGPoint(x: 0, y: -43)))
        c.fill(Path(roundedRect: CGRect(x: -47, y: -57, width: 18, height: 9), cornerRadius: 4.5), with: .color(orange))
        var mouth = Path()
        mouth.move(to: CGPoint(x: -45, y: -52))
        mouth.addQuadCurve(to: CGPoint(x: -31, y: -52), control: CGPoint(x: -38, y: -50))
        c.stroke(mouth, with: .color(Color(red: 0.7, green: 0.35, blue: 0.05)), lineWidth: 1)
        c.fill(Path(ellipseIn: CGRect(x: -29, y: -64, width: 9, height: 9)), with: .color(.white))
        c.fill(Path(ellipseIn: CGRect(x: -28, y: -61, width: 4.6, height: 4.6)), with: .color(.black))
        var brow = Path()
        brow.move(to: CGPoint(x: -30, y: -66))
        brow.addLine(to: CGPoint(x: -20.5, y: -68.5))
        c.stroke(brow, with: .color(Color(red: 0.35, green: 0.25, blue: 0.05)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

        // Cricket cap in the batting side's colours, peak over the beak.
        var crown = Path()
        crown.move(to: CGPoint(x: -34.5, y: -62))
        crown.addCurve(to: CGPoint(x: -5.5, y: -62), control1: CGPoint(x: -34.5, y: -82), control2: CGPoint(x: -5.5, y: -82))
        crown.closeSubpath()
        c.fill(crown, with: .color(cap))
        c.fill(Path(ellipseIn: CGRect(x: -46, y: -65, width: 22, height: 6)), with: .color(cap))
        c.stroke(crown, with: .color(.black.opacity(0.15)), lineWidth: 1)

        // A tear, over and over while it stands.
        if crying {
            let u = (t * 1.3).truncatingRemainder(dividingBy: 1)
            let p = CGPoint(x: -24, y: -54 + u * 22)
            var tear = Path()
            tear.move(to: CGPoint(x: p.x, y: p.y - 5))
            tear.addQuadCurve(to: CGPoint(x: p.x, y: p.y + 3), control: CGPoint(x: p.x + 5, y: p.y + 2))
            tear.addQuadCurve(to: CGPoint(x: p.x, y: p.y - 5), control: CGPoint(x: p.x - 5, y: p.y + 2))
            c.fill(tear, with: .color(Color(red: 0.45, green: 0.75, blue: 1).opacity(1 - u * 0.7)))
        }
    }

    /// Twinkling four-point stars around a golden duck.
    private static func sparkles(_ context: inout GraphicsContext, center: CGPoint, radius: Double, t: Double) {
        for i in 0..<8 {
            let angle = Double(i) / 8 * 2 * .pi + t * 0.8
            let twinkle = 0.5 + 0.5 * sin(t * 7 + Double(i) * 2.1)
            let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius * 0.7)
            let s = 3 + 4 * twinkle
            var star = Path()
            star.move(to: CGPoint(x: p.x, y: p.y - s))
            star.addLine(to: CGPoint(x: p.x + s * 0.25, y: p.y - s * 0.25))
            star.addLine(to: CGPoint(x: p.x + s, y: p.y))
            star.addLine(to: CGPoint(x: p.x + s * 0.25, y: p.y + s * 0.25))
            star.addLine(to: CGPoint(x: p.x, y: p.y + s))
            star.addLine(to: CGPoint(x: p.x - s * 0.25, y: p.y + s * 0.25))
            star.addLine(to: CGPoint(x: p.x - s, y: p.y))
            star.addLine(to: CGPoint(x: p.x - s * 0.25, y: p.y - s * 0.25))
            star.closeSubpath()
            context.fill(star, with: .color(Color(red: 1, green: 0.9, blue: 0.45).opacity(0.5 + 0.5 * twinkle)))
        }
    }
}

// MARK: - Helpers

/// A repeatable 0…1 "random" number for particle `i` (the same every frame, so particles keep their paths).
private func jitter(_ i: Int, _ salt: Int) -> Double {
    let x = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return x - floor(x)
}

private func smooth(_ x: Double) -> Double {
    let u = min(max(x, 0), 1)
    return u * u * (3 - 2 * u)
}
