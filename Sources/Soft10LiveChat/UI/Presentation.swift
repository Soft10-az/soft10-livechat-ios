#if canImport(UIKit)
import UIKit

extension Soft10LiveChat {
    /// Presents the chat full screen from `presenter`. Does nothing if the chat is already open.
    @MainActor
    public static func present(from presenter: UIViewController, animated: Bool = true, prefillMessage: String? = nil, completion: (() -> Void)? = nil) {
        let core = Soft10LiveChatCore.shared
        guard core.isConfigured else {
            core.reportNotConfigured()
            return
        }
        guard !core.isShown else { return }
        let chat = ChatViewController(core: core, prefillMessage: prefillMessage)
        topMost(from: presenter).present(chat, animated: animated, completion: completion)
    }

    /// Presents the chat from the top most view controller of the active window scene.
    /// Prefer `present(from:)` when you have a view controller at hand.
    public static func show(animated: Bool = true, prefillMessage: String? = nil) {
        Task { @MainActor in
            guard let presenter = activeRootViewController() else {
                Soft10LiveChatCore.shared.reportNotConfigured()
                return
            }
            present(from: presenter, animated: animated, prefillMessage: prefillMessage)
        }
    }

    @MainActor
    private static func topMost(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    @MainActor
    private static func activeRootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        return window?.rootViewController
    }
}
#endif
