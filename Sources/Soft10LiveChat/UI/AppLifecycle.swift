import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Tells the core when the app goes to the background or comes back (stops and restarts unread polling,
/// refreshes the count, and sends `visibility` to a visible chat).
enum PlatformSupport {
    #if canImport(UIKit)
    private static var observers: [NSObjectProtocol] = []
    private static let observerLock = NSLock()

    static func startObservingLifecycle(_ core: Soft10LiveChatCore) {
        observerLock.lock()
        defer { observerLock.unlock() }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak core] _ in
            core?.setAppActive(true)
        })
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak core] _ in
            core?.setAppActive(false)
        })
        // The first configure may run before the app became active (cold start): read the current state.
        DispatchQueue.main.async { [weak core] in
            core?.setAppActive(UIApplication.shared.applicationState != .background && UIApplication.shared.applicationState != .inactive)
        }
    }
    #else
    static func startObservingLifecycle(_ core: Soft10LiveChatCore) {}
    #endif
}
