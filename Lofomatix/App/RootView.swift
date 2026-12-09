import SwiftUI
import UIKit

/// Switches between the first-launch intro, launch, first-launch setup (automatic guest account) and the main app.
struct RootView: View {
    @Environment(SessionViewModel.self) private var session
    @Environment(AppContainer.self) private var container
    @Environment(AppCoordinator.self) private var coordinator
    /// Cleared by Profile → "Replay the intro", which brings the intro back.
    @AppStorage(OnboardingViewModel.completedKey) private var onboardingDone = false
    /// The opening splash (app mark) stays up for 2.5 s, or until the launch page answer is in (and the page has
    /// loaded) if that takes longer.
    @State private var splashDone = false
    /// The launch page has finished its first load (or failed).
    @State private var pageReady = false

    var body: some View {
        ZStack {
            if showsOnboarding {
                // The anonymous sign-in carries on underneath (`session.start()` runs at launch).
                OnboardingView(model: OnboardingViewModel(favorites: container.favorites)) {
                    // After "Delete account" the coordinator still remembers the old tab (Profile): start on Home.
                    coordinator.selectedTab = .home
                    onboardingDone = true
                }
                .transition(.opacity)
            } else {
                switch session.authState {
                case .launching:
                    SplashView()
                case .signedOut:
                    // No sign-in screen: the session creates an anonymous account on its own.
                    GuestSetupView()
                        .transition(.opacity)
                case .signedIn:
                    MainTabView()
                        .transition(.opacity)
                }
            }

            // The launch announcement page (PLAN.md §P.22): after the splash, before the intro. It loads under the
            // splash, so the splash fades straight into it; the sign-in carries on underneath.
            if let page = container.launchPages.page {
                LaunchPageView(page: page) { pageReady = true }
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }

            if !splashDone {
                SplashView()
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: session.authState)
        .animation(.easeInOut(duration: 0.35), value: onboardingDone)
        .animation(.easeInOut(duration: 0.35), value: container.launchPages.page)
        .animation(.easeInOut(duration: 0.4), value: splashDone)
        .task {
            let clock = ContinuousClock()
            let start = clock.now
            await container.launchPages.load()
            let shown = start.duration(to: clock.now)
            if shown < .milliseconds(2500) {
                try? await Task.sleep(for: .milliseconds(2500) - shown)
            }
            // With a launch page, the splash also stays until the page has loaded (at most 5 s more).
            if container.launchPages.page != nil {
                let limit = clock.now + .seconds(5)
                while !pageReady, clock.now < limit {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            splashDone = true
        }
    }

    private var showsOnboarding: Bool {
        !onboardingDone && !AppConfig.skipOnboarding
    }
}

struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            PitchBackground()
            VStack(spacing: 18) {
                StumpsMark()
                    .fill(Theme.leather)
                    .frame(width: 52, height: 66)
                Text("LOFOMATIX")
                    .font(Typeface.eyebrow(.subheadline))
                    .kerning(2)
                    .foregroundStyle(Theme.primary)
                // With Reduce Motion the ball turns slowly instead of spinning.
                SpinningBall(secondsPerTurn: reduceMotion ? 2.4 : 0.6)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue("Loading")
        }
    }
}

/// The splash's loading mark: a two-tone cricket ball (leather, a stitched seam band, a dark cap) turning clockwise.
/// The turn is a Core Animation layer animation, as with `LivePulseDot`: the system compositor spins it, so it stays
/// smooth while launch work keeps the main thread busy, and the app does no work per frame.
struct SpinningBall: UIViewRepresentable {
    var secondsPerTurn: Double = 0.6
    var leather: Color = Theme.leather
    var cap: Color = Theme.primary

    func makeUIView(context: Context) -> SpinView { SpinView() }

    func updateUIView(_ view: SpinView, context: Context) {
        view.face.leather = UIColor(leather)
        view.face.cap = UIColor(cap)
        view.secondsPerTurn = secondsPerTurn
    }

    final class SpinView: UIView {
        private static let key = "ball.spin"
        let face = BallFace()
        var secondsPerTurn: CFTimeInterval = 0.6 {
            didSet {
                guard secondsPerTurn != oldValue else { return }
                face.layer.removeAnimation(forKey: Self.key)
                spin()
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            addSubview(face)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Bounds and centre rather than frame: the face's layer is the one that turns.
            let side = min(bounds.width, bounds.height)
            face.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            face.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        // Layer animations are dropped when a view leaves the window: add it back on return.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            spin()
        }

        private func spin() {
            guard window != nil, face.layer.animation(forKey: Self.key) == nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 2 * Double.pi
            turn.duration = secondsPerTurn
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            // Phase-locked to the clock, so every ball is at the same angle: RootView can stack two splashes (the
            // launching state under the timed one), and they cross-fade without a double image.
            let now = face.layer.convertTime(CACurrentMediaTime(), from: nil)
            turn.timeOffset = now.truncatingRemainder(dividingBy: secondsPerTurn)
            face.layer.add(turn, forKey: Self.key)
        }
    }

    /// The ball itself, drawn flat in a unit circle (radius 1, y down) with the dark cap on top. The seam edges are arcs
    /// of big circles centred well below the ball and slightly apart, so the band tapers (thin on the left, thick on the
    /// right): that taper is what makes the flat ball read as round while it turns.
    final class BallFace: UIView {
        var leather = UIColor(Theme.leather) { didSet { setNeedsDisplay() } }
        var cap = UIColor(Theme.primary) { didSet { setNeedsDisplay() } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            backgroundColor = .clear
            contentMode = .redraw
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let radius = min(bounds.width, bounds.height) / 2
            ctx.translateBy(x: bounds.midX, y: bounds.midY)
            ctx.scaleBy(x: radius, y: radius)
            let ball = CGRect(x: -1, y: -1, width: 2, height: 2)
            ctx.addEllipse(in: ball)
            ctx.clip()

            ctx.setFillColor(leather.cgColor)
            ctx.fill(ball)

            // The seam, from the leather outward. Each step paints the part of the ball outside one big circle, so what
            // is left between the steps is: leather | white line | dark band | white line | dark cap.
            let seam: [(color: UIColor, x: CGFloat, y: CGFloat, r: CGFloat)] = [
                (.white, -0.358, 2.287, 2.522),
                (cap, -0.358, 2.287, 2.604),
                (.white, -0.073, 1.955, 2.513),
                (cap, -0.074, 1.971, 2.589),
            ]
            for step in seam {
                let outside = CGMutablePath()
                outside.addRect(ball)
                outside.addEllipse(in: CGRect(x: step.x - step.r, y: step.y - step.r, width: 2 * step.r, height: 2 * step.r))
                ctx.addPath(outside)
                ctx.setFillColor(step.color.cgColor)
                ctx.fillPath(using: .evenOdd)
            }

            ctx.setFillColor(UIColor.white.cgColor)

            // Stitches: dots down the middle of the band (the ones past the edge are clipped).
            let dot: CGFloat = 0.08
            for index in -7...7 {
                let angle = -1.4864 + CGFloat(index) * 0.061
                let x = -0.2155 + 2.5585 * cos(angle)
                let y = 2.121 + 2.5585 * sin(angle)
                ctx.fillEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
            }

            // Two shine marks on the leather: crescents, thickest in the middle and tapering to points.
            let shines: [(start: CGPoint, end: CGPoint, outer: CGPoint, inner: CGPoint)] = [
                (CGPoint(x: -0.583, y: 0.308), CGPoint(x: 0.816, y: 0.323), CGPoint(x: 0.112, y: 0.929), CGPoint(x: 0.112, y: 0.845)),
                (CGPoint(x: -0.519, y: 0.561), CGPoint(x: 0.753, y: 0.464), CGPoint(x: 0.151, y: 1.012), CGPoint(x: 0.151, y: 0.928)),
            ]
            for shine in shines {
                ctx.move(to: shine.start)
                ctx.addQuadCurve(to: shine.end, control: shine.outer)
                ctx.addQuadCurve(to: shine.start, control: shine.inner)
                ctx.fillPath()
            }
        }
    }
}

#Preview("Splash") {
    SplashView()
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    return RootView()
        .environment(container)
        .environment(SessionViewModel(auth: container.auth, users: container.users))
        .environment(AppCoordinator())
}