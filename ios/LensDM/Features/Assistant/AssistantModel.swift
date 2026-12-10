import Foundation
import Observation

/// The LDM assistant chat. The mock answers with canned replies; the real one
/// will call the Claude API through the backend.
@Observable
final class AssistantModel {
    private let services: AppServices

    private(set) var messages: [AssistantMessage] = []
    private(set) var thinking = false
    /// Incognito chats are not saved to history.
    var incognito = false {
        didSet { messages = []; thinking = false }
    }

    init(services: AppServices) {
        self.services = services
    }

    var greeting: String {
        if incognito { return "Incognito chat" }
        let hour = Calendar.current.component(.hour, from: .now)
        return hour < 12 ? "Morning ideas" : hour < 17 ? "Afternoon plans" : "Evening thoughts"
    }

    /// Starts a new chat.
    func reset() {
        messages = []
        thinking = false
    }

    func send(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !thinking else { return }
        let history = messages
        messages.append(AssistantMessage(id: UUID().uuidString, mine: true, text: t))
        thinking = true
        let reply = try? await services.assistant.reply(to: t, history: history)
        thinking = false
        if let reply {
            messages.append(AssistantMessage(id: UUID().uuidString, mine: false, text: reply))
        }
    }
}
