import SwiftUI
import UIKit
import WebKit

/// The launch announcement page (PLAN.md §P.22): a page from the owner's own website under a pavilion header that
/// names the site. Not a browser: other sites open in Safari.
struct LaunchPageView: View {
    @Environment(AppContainer.self) private var container
    let page: LaunchPage
    /// Called when the page has finished loading or failed, so the splash can wait for it.
    var onReady: () -> Void = {}

    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var controller = LaunchWebController()

    var body: some View {
        VStack(spacing: 0) {
            // header (top box) removed at the owner's request; the `header` view below is kept.
            // header
            ZStack {
                Theme.surface
                LaunchPageWebView(
                    page: page,
                    attempt: attempt,
                    controller: controller,
                    onLoading: { isLoading in
                        loading = isLoading
                        if isLoading {
                            failed = false
                        } else {
                            onReady()
                        }
                    },
                    onFailure: {
                        loading = false
                        failed = true
                        onReady()
                    }
                )
                .opacity(failed ? 0 : 1)

                if failed {
                    failureNotice
                } else if loading {
                    ProgressView()
                        .tint(Theme.primary)
                        .controlSize(.large)
                }
            }
            browserBar
            // continueBar
        }
        .background(Theme.surface)
    }

    /// Back / forward / home / reload. Back and forward stay greyed out until there is somewhere to go.
    private var browserBar: some View {
        HStack {
            barButton("chevron.left", label: "Back", enabled: controller.canGoBack) { controller.goBack() }
            Spacer()
            barButton("chevron.right", label: "Forward", enabled: controller.canGoForward) { controller.goForward() }
            Spacer()
            barButton("house.fill", label: "Home", enabled: !failed) { controller.goHome(page) }
            Spacer()
            barButton("arrow.clockwise", label: "Reload", enabled: !failed) { controller.reload() }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 10)
        .background(Theme.surface)
    }

    private func barButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 44, height: 36)
        }
        .foregroundStyle(enabled ? Theme.ink : Theme.ink.opacity(0.28))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// A pavilion board below the status bar (the app keeps dark status-bar text, so the board doesn't run under it).
    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                // App-name mark and label removed at the owner's request (kept commented, not deleted).
                // StumpsMark()
                //     .fill(Theme.goldLeaf)
                //     .frame(width: 13, height: 17)
                // Eyebrow("Lofomatix", color: Theme.goldLeaf)
                Spacer(minLength: 12)
                Label(page.domain, systemImage: "lock.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.onPavilionSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            SeamDivider(color: Theme.goldLeaf.opacity(0.45))
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(Theme.pavilion, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Page from \(page.domain)")
    }

    /// Always available, even while the page loads or after it fails: the player is never stuck here.
    private var continueBar: some View {
        Button("Continue") {
            container.launchPages.dismiss()
        }
        .buttonStyle(PrimaryButtonStyle())
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Theme.surface)
    }

    private var failureNotice: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.sky)
            Text("This page didn't load")
                .font(Typeface.title(.title3))
                .foregroundStyle(Theme.ink)
            Text("Check your connection and try again.")
                .font(Typeface.story(.callout))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("Try again") {
                loading = true
                failed = false
                attempt += 1
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: 220)
            .padding(.top, 4)
        }
        .padding(32)
    }
}

/// Lets the bar under the page drive its web view and shows whether back / forward are possible.
@MainActor
@Observable
final class LaunchWebController {
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    @ObservationIgnored fileprivate weak var webView: WKWebView?

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        guard let webView else { return }
        if webView.url == nil { return }
        webView.reload()
    }
    func goHome(_ page: LaunchPage) { webView?.load(URLRequest(url: page.url)) }

    fileprivate func sync() {
        canGoBack = webView?.canGoBack ?? false
        canGoForward = webView?.canGoForward ?? false
    }
}

/// The page itself. Pages on the site's domain load here; a link the player taps to anywhere else opens in Safari
/// (or Mail / Phone); anything else trying to leave the domain is stopped. Nothing is kept between launches.
private struct LaunchPageWebView: UIViewRepresentable {
    let page: LaunchPage
    /// Bumped by "Try again": loads the page again from the start.
    let attempt: Int
    let controller: LaunchWebController
    let onLoading: (Bool) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(domain: page.domain, initialAttempt: attempt)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .white
        webView.scrollView.backgroundColor = .white

        controller.webView = webView
        context.coordinator.update(from: self)
        context.coordinator.loadPage(page, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let shouldReload = context.coordinator.hasNewAttempt(attempt) || context.coordinator.loadedURL != page.url
        context.coordinator.update(from: self)
        if shouldReload {
            context.coordinator.loadPage(page, in: webView)
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let domain: String
        private var lastAttempt: Int
        private(set) var loadedURL: URL?
        private var onLoading: (Bool) -> Void = { _ in }
        private var onFailure: () -> Void = {}
        private var controller: LaunchWebController?

        init(domain: String, initialAttempt: Int) {
            self.domain = domain
            self.lastAttempt = initialAttempt
        }

        func hasNewAttempt(_ currentAttempt: Int) -> Bool {
            currentAttempt != lastAttempt
        }

        func update(from view: LaunchPageWebView) {
            lastAttempt = view.attempt
            onLoading = view.onLoading
            onFailure = view.onFailure
            controller = view.controller
        }

        func loadPage(_ page: LaunchPage, in webView: WKWebView) {
            loadedURL = page.url
            onLoading(true)
            webView.load(URLRequest(url: page.url))
        }

        // MARK: Where links may go

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
            // Frames inside the page (an embedded video or map) load as the page asks.
            if let frame = navigationAction.targetFrame, !frame.isMainFrame { return decisionHandler(.allow) }
            if LaunchPage.isOnDomain(url, domain: domain) { return decisionHandler(.allow) }
            if navigationAction.navigationType == .linkActivated {
                openOutside(url)
            }
            decisionHandler(.cancel)
        }

        /// `target="_blank"` links on the site open in this page instead of a new window.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url, LaunchPage.isOnDomain(url, domain: domain) {
                webView.load(navigationAction.request)
            }
            return nil
        }

        private func openOutside(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(), ["https", "http", "mailto", "tel"].contains(scheme) else { return }
            UIApplication.shared.open(url)
        }

        // MARK: Loading state

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onLoading(true)
            controller?.sync()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoading(false)
            controller?.sync()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        private func report(_ error: Error) {
            let error = error as NSError
            // Replaced by a newer navigation (a quick second tap): that one reports for itself.
            if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
            onFailure()
        }
    }
}

#Preview {
    LaunchPageView(page: LaunchPage(id: "preview", url: URL(string: "https://example.com/")!))
        .preferredColorScheme(.light)
        .environment(AppContainer.mock(signedIn: true))
}