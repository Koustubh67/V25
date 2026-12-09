import SwiftUI
import UIKit
@preconcurrency import GoogleMobileAds

/// One inline AdMob banner. Used on Home and on the match-over screen only, never while a ball is being played.
///
/// Takes no space until an ad has actually loaded (so there's never an empty box, and no stray gap: `topPadding`
/// only applies once an ad is showing), disappears if no ad is available, and carries an "Advertisement" label so it
/// can't be mistaken for app content.
struct BannerAdSlot: View {
    /// The banner's height cap. Inline adaptive banners may otherwise be much taller.
    var maxHeight: CGFloat = 100
    /// Space above the slot, added only while an ad is showing.
    var topPadding: CGFloat = 0
    var labelColor: Color = Theme.secondaryText

    @Environment(AppContainer.self) private var container
    @State private var width: CGFloat = 0
    @State private var state: BannerLoadState = .loading

    var body: some View {
        if container.ads.canShowAds, let unitID = container.ads.bannerUnitID, state != .failed {
            VStack(alignment: .leading, spacing: 4) {
                if case .loaded = state {
                    Text("Advertisement")
                        .font(.caption2)
                        .foregroundStyle(labelColor)
                }
                if width > 0 {
                    BannerAdView(unitID: unitID, width: width, maxHeight: maxHeight) { state = $0 }
                        .frame(height: loadedHeight)
                        .id(Int(width))  // a new width needs a new ad size
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .padding(.top, loadedHeight > 0 ? topPadding : 0)
        }
    }

    private var loadedHeight: CGFloat {
        if case .loaded(let height) = state { height } else { 0 }
    }
}

enum BannerLoadState: Equatable {
    case loading
    case loaded(height: CGFloat)
    case failed
}

/// Bridges Google's UIKit `BannerView` into SwiftUI.
private struct BannerAdView: UIViewRepresentable {
    let unitID: String
    let width: CGFloat
    let maxHeight: CGFloat
    let onResult: @MainActor (BannerLoadState) -> Void

    func makeUIView(context: Context) -> BannerContainerView {
        BannerContainerView(unitID: unitID, width: width, maxHeight: maxHeight, onResult: onResult)
    }

    func updateUIView(_ view: BannerContainerView, context: Context) {
        view.onResult = onResult
    }
}

/// Holds the banner and requests an ad once it's on screen, so it can find the view controller to open the
/// advertiser's page from.
private final class BannerContainerView: UIView, BannerViewDelegate {
    private let banner: BannerView
    var onResult: @MainActor (BannerLoadState) -> Void
    private var hasRequested = false

    init(unitID: String, width: CGFloat, maxHeight: CGFloat, onResult: @escaping @MainActor (BannerLoadState) -> Void) {
        banner = BannerView(adSize: inlineAdaptiveBanner(width: width, maxHeight: maxHeight))
        self.onResult = onResult
        super.init(frame: .zero)
        clipsToBounds = true
        banner.adUnitID = unitID
        banner.delegate = self
        addSubview(banner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasRequested else { return }
        hasRequested = true
        banner.rootViewController = owningViewController
        adsLog.notice("Requesting banner ad \(self.banner.adUnitID ?? "", privacy: .public)")
        banner.load(Request())
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        banner.frame.origin = CGPoint(x: max(0, (bounds.width - banner.frame.width) / 2), y: 0)
    }

    /// The SwiftUI hosting controller this banner lives in (also correct inside sheets and full-screen covers).
    private var owningViewController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
    }

    // MARK: - BannerViewDelegate

    func bannerViewDidReceiveAd(_ bannerView: BannerView) {
        let height = bannerView.adSize.size.height
        adsLog.notice("Banner ad loaded (\(bannerView.adSize.size.width)x\(height) pt)")
        onResult(.loaded(height: height > 0 ? height : bannerView.frame.height))
        setNeedsLayout()
    }

    func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
        adsLog.notice("Banner ad didn't load: \(error.localizedDescription, privacy: .public)")
        onResult(.failed)
    }
}
