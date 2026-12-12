#if canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
import UIKit

/// The chat as a SwiftUI view. Use it inside `fullScreenCover`, or just use `.soft10LiveChat(isPresented:)`.
///
/// `onClose` is called when the user taps the close button in the chat header.
public struct Soft10LiveChatView: UIViewControllerRepresentable {
    private let onClose: () -> Void
    private let prefillMessage: String?

    public init(prefillMessage: String? = nil, onClose: @escaping () -> Void) {
        self.prefillMessage = prefillMessage
        self.onClose = onClose
    }

    public func makeUIViewController(context: Context) -> UIViewController {
        let controller = ChatViewController(prefillMessage: prefillMessage)
        controller.onDismissRequest = onClose
        return controller
    }

    public func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        (uiViewController as? ChatViewController)?.onDismissRequest = onClose
    }
}

extension View {
    /// Shows the Soft10 live chat full screen while `isPresented` is true.
    ///
    /// ```swift
    /// Button("Chat") { showChat = true }
    ///     .soft10LiveChat(isPresented: $showChat)
    /// ```
    public func soft10LiveChat(isPresented: Binding<Bool>, prefillMessage: String? = nil) -> some View {
        fullScreenCover(isPresented: isPresented) {
            Soft10LiveChatView(prefillMessage: prefillMessage) { isPresented.wrappedValue = false }
                .ignoresSafeArea()
        }
    }
}
#endif
