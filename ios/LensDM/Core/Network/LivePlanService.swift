import Foundation

/// The free month and the paid plan, on the backend.
final class LivePlanService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    func onPlanRequired(_ action: @escaping () -> Void) { api.onPlanRequired = action }

    func accountID() async throws -> UUID {
        struct Account: Decodable { let id: UUID }
        let account: Account = try await api.get("me")
        return account.id
    }

    func plan() async throws -> PlanInfo {
        let data: PlanData = try await api.get("me/plan")
        return data.info
    }

    /// Tells the server about a payment, with Apple's signature as the proof.
    func submit(_ signedTransaction: String) async throws -> PlanInfo {
        struct Input: Encodable { let signedTransaction: String }
        let data: PlanData = try await api.send("POST", "me/plan/apple", Input(signedTransaction: signedTransaction))
        return data.info
    }

    private nonisolated struct PlanData: Decodable, Sendable {
        let active, renews, grace: Bool
        let plan: String
        let until, source: String?

        @MainActor var info: PlanInfo {
            PlanInfo(active: active, kind: .init(rawValue: plan) ?? .none, until: until.flatMap(ServerTime.date),
                     renews: renews, grace: grace, source: source)
        }
    }
}
