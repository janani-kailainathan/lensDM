import Observation
import StoreKit

/// The person's plan, and buying one from the App Store. The server decides
/// what is paid; this only passes on what Apple signed.
@Observable
final class PlanModel {
    /// One monthly plan at launch. The one with AI comes later.
    static let productID = (Bundle.main.bundleIdentifier ?? "") + ".basic.monthly"

    @ObservationIgnored private let service: LivePlanService
    init(service: LivePlanService) { self.service = service }

    private(set) var info: PlanInfo?
    private(set) var product: Product?
    /// The App Store didn't answer, so there is no price to show.
    private(set) var priceFailed = false
    /// Buying or restoring.
    private(set) var isBusy = false

    @ObservationIgnored private var accountID: UUID?
    @ObservationIgnored private var updates: Task<Void, Never>?

    func reset() { (info, accountID) = (nil, nil) }

    /// The plan as it is now. Also passes on payments the server may have
    /// missed, such as a renewal.
    func refresh() async {
        listen()
        do {
            if accountID == nil { accountID = try await service.accountID() }
            info = try await service.plan()
        } catch { return }
        for await payment in StoreKit.Transaction.unfinished { try? await take(payment) }
        if info?.active == false {
            for await payment in StoreKit.Transaction.currentEntitlements { try? await take(payment) }
        }
    }

    func loadPrice() async {
        guard product == nil else { return }
        priceFailed = false
        product = try? await Product.products(for: [Self.productID]).first
        priceFailed = product == nil
    }

    enum Purchase { case paid, waiting, cancelled }

    func buy(with purchase: (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult) async throws -> Purchase {
        guard let product, !isBusy else { return .cancelled }
        isBusy = true
        defer { isBusy = false }
        // The purchase carries the account, so the server knows whose it is
        // even if this phone never gets to tell it.
        if accountID == nil { accountID = try await service.accountID() }
        guard let accountID else { throw APIError.unexpected }
        switch try await purchase(product, [.appAccountToken(accountID)]) {
        case let .success(payment):
            do {
                // If this Apple Account already pays for another LensDM
                // account, Apple returns that payment and the server refuses it.
                try await take(payment, anyOwner: true)
            } catch APIError.offline {
                throw InputProblem(tr("You've paid, but we can't reach LensDM. It will be confirmed when you're connected."))
            }
            return .paid
        case .pending: return .waiting // such as a parent who must agree
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    /// True when there was something to restore.
    func restore() async throws -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        if try await takeCurrent() { return true }
        try await AppStore.sync() // asks for the Apple Account's password
        return try await takeCurrent()
    }

    private func takeCurrent() async throws -> Bool {
        var problem: Error?
        for await payment in StoreKit.Transaction.currentEntitlements {
            do { try await take(payment, anyOwner: true) } catch { problem = error }
        }
        if info?.isPaid == true { return true }
        if let problem { throw problem }
        return false
    }

    /// Gives a payment to the server. Apple repeats it until it is finished,
    /// which is only after the server has it.
    private func take(_ payment: VerificationResult<StoreKit.Transaction>, anyOwner: Bool = false) async throws {
        let transaction = payment.unsafePayloadValue // the server checks the signature
        guard let accountID else { return }
        // Someone else's on this phone. The server may still move it when the
        // person asks, if that account was deleted.
        if !anyOwner, let owner = transaction.appAccountToken, owner != accountID { return }
        let new = try await service.submit(payment.jwsRepresentation)
        guard accountID == self.accountID else { return }
        info = new
        await transaction.finish()
    }

    /// Renewals, approvals and purchases made elsewhere, while the app is open.
    private func listen() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await payment in StoreKit.Transaction.updates { try? await self?.take(payment) }
        }
    }
}
