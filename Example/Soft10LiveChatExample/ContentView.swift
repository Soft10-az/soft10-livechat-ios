import SwiftUI
import Combine
import Soft10LiveChat

/// Holds what the screen shows: the unread badge, the identity state and the last event.
@MainActor
final class ChatModel: ObservableObject {
    @Published var unread = Soft10LiveChat.unreadCount
    @Published var userId: String? = Soft10LiveChat.userId
    @Published var status = "Anonymous visitor"
    private var cancellables = Set<AnyCancellable>()

    init() {
        Soft10LiveChat.unreadCountPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.unread = $0 }
            .store(in: &cancellables)

        Soft10LiveChat.eventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in self?.handle(event) }
            .store(in: &cancellables)
    }

    private func handle(_ event: Soft10LiveChatEvent) {
        switch event {
        case .identityChanged(.identified(let id)):
            userId = id
            status = "Signed in as \(id)"
        case .identityChanged(.anonymous):
            userId = nil
            status = "Anonymous visitor"
        case .messageReceived(let message):
            status = "New message from \(message.from.rawValue): \(message.preview)"
        case .error(let error):
            status = "Error: \(error.code.rawValue)"
        default:
            break
        }
    }

    func signIn() async {
        // In a real app the hash comes from YOUR server after the user signs in.
        // This placeholder is not a valid hash, so a real widget answers INVALID_USER_HASH.
        let identity = Soft10Identity(
            userId: "demo-user-1",
            userHash: String(repeating: "0", count: 64),
            name: "Demo User",
            email: "demo@example.com"
        )
        do {
            try await Soft10LiveChat.identify(identity)
        } catch let error as Soft10LiveChatError {
            status = "Identify failed: \(error.code.rawValue)"
        } catch {
            status = "Identify failed"
        }
    }

    func signOut() async {
        await Soft10LiveChat.logout()
    }
}

struct ContentView: View {
    @StateObject private var model = ChatModel()
    @State private var showChat = false

    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                Text(model.status)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    showChat = true
                } label: {
                    HStack {
                        Text("Chat")
                        if model.unread > 0 {
                            Text("\(model.unread)")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.red))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor))
                    .foregroundColor(.white)
                }

                if model.userId == nil {
                    Button("Sign in (dummy hash)") { Task { await model.signIn() } }
                } else {
                    Button("Log out") { Task { await model.signOut() } }
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Soft10 Live Chat")
        }
        .navigationViewStyle(.stack)
        .soft10LiveChat(isPresented: $showChat)
    }
}
