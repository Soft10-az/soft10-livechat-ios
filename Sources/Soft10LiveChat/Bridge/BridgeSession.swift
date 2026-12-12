import Foundation

/// The bridge state machine, free of UIKit so it can be unit tested.
///
/// Rules (design doc section 2):
/// - EVERY `ready` is answered with `init` (the page reloads on `set_language` and after crashes).
/// - Nothing is sent before the first `ready`; other messages wait in a queue.
/// - `visibility` and `set_insets` are state, not events: while the page is not ready they are
///   dropped, because the next `init` carries the current values.
final class BridgeSession {
    private let initProvider: () -> InitPayload
    private let evaluate: (String) -> Void
    private let onEvent: (BridgeInbound) -> Void
    private let onUnsupportedVersion: (Int?) -> Void

    private(set) var isReady = false
    private var queue: [BridgeOutbound] = []

    /// - Parameters:
    ///   - initProvider: builds the `init` payload from the current state, called for every `ready`.
    ///   - evaluate: runs a JavaScript string in the page (main thread).
    ///   - onEvent: receives every decoded message from the page, `ready` included (after `init` was sent).
    init(
        initProvider: @escaping () -> InitPayload,
        evaluate: @escaping (String) -> Void,
        onEvent: @escaping (BridgeInbound) -> Void,
        onUnsupportedVersion: @escaping (Int?) -> Void = { _ in }
    ) {
        self.initProvider = initProvider
        self.evaluate = evaluate
        self.onEvent = onEvent
        self.onUnsupportedVersion = onUnsupportedVersion
    }

    /// The page started loading (first load, reload, language change): it will send `ready` again.
    func pageDidStartLoading() {
        isReady = false
    }

    /// Handles one raw string posted by the page.
    func receive(raw: String) {
        switch BridgeCodec.decode(raw) {
        case .ignored:
            return
        case .unsupportedVersion(let version):
            onUnsupportedVersion(version)
        case .message(let message):
            if case .ready = message {
                deliverInit()
                isReady = true
                flushQueue()
            }
            onEvent(message)
        }
    }

    /// Sends a message now when the page is ready, otherwise queues it (state messages are dropped).
    func send(_ message: BridgeOutbound) {
        if isReady {
            transmit(message)
            return
        }
        switch message {
        case .visibility, .setInsets, .initialize:
            return
        default:
            queue.append(message)
        }
    }

    private func deliverInit() {
        transmit(.initialize(initProvider()))
    }

    private func flushQueue() {
        let pending = queue
        queue.removeAll()
        pending.forEach(transmit)
    }

    private func transmit(_ message: BridgeOutbound) {
        evaluate(BridgeCodec.javascript(forEnvelopeJSON: BridgeCodec.encode(message)))
    }
}
