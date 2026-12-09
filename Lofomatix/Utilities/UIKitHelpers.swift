import UIKit

extension UIApplication {
    var activeWindowScene: UIWindowScene? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    var currentKeyWindow: UIWindow? {
        activeWindowScene?.keyWindow ?? activeWindowScene?.windows.first
    }

    /// The top-most presented view controller, used to present Google Sign-In.
    var topViewController: UIViewController? {
        var top = currentKeyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
