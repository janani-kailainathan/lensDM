import StoreKit
import StoreKitTest
import XCTest
@testable import LensDM

/// Buying the plan in Xcode's test store, against a running dev server. These
/// run inside the app, because the test store works only there. Nothing is paid.
@MainActor
final class PurchaseTests: XCTestCase {
    private var store: SKTestSession!
    private let apiURL = URL(string: ProcessInfo.processInfo.environment["LD_API"] ?? "http://localhost:8080")!

    override func setUp() async throws {
        store = try SKTestSession(configurationFileNamed: "LensDM")
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
        // Apple's simulator for iOS 26.5 refuses every test store ("not
        // installed for development" in its log).
        let products = try await Product.products(for: [PlanModel.productID])
        try XCTSkipIf(products.isEmpty, "the test store doesn't work on this simulator")
    }

    override func tearDown() async throws { store.clearTransactions() }

    private func newAccount(_ suffix: String) async throws -> PlanModel {
        let api = APIClient(baseURL: apiURL)
        _ = try await LiveAccountService(api: api).signInForTesting(name: "uitest\(Int(Date().timeIntervalSince1970))\(suffix)")
        let plan = PlanModel(service: LivePlanService(api: api))
        await plan.refresh()
        return plan
    }

    private func buy(_ plan: PlanModel) async throws -> PlanModel.Purchase {
        try await plan.buy { try await $0.purchase(options: $1) }
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<50 where !done() { try await Task.sleep(for: .milliseconds(200)) }
        XCTAssertTrue(done(), what)
    }

    func testBuyRenewAndRestore() async throws {
        let plan = try await newAccount("b")
        XCTAssertEqual(plan.info?.kind, .trial)
        await plan.loadPrice()
        XCTAssertEqual(plan.product?.displayPrice.contains("0.29"), true, plan.product?.displayPrice ?? "no price")

        try await store.setSimulatedError(.purchase(.productUnavailable), forAPI: .purchase)
        do {
            let result = try await buy(plan)
            XCTFail("a failed payment gave \(result)")
        } catch {}
        XCTAssertEqual(plan.info?.kind, .trial)
        try await store.setSimulatedError(nil, forAPI: .purchase)

        let bought = try await buy(plan)
        XCTAssertEqual(bought, .paid)
        XCTAssertEqual(plan.info?.kind, .basic)
        XCTAssertEqual(plan.info?.source, "apple")
        XCTAssertEqual(plan.info?.renews, true)
        for await left in Transaction.unfinished { XCTFail("not finished: \(left)") }

        let first = try XCTUnwrap(plan.info?.until)
        try store.forceRenewalOfSubscription(productIdentifier: PlanModel.productID)
        try await wait("the renewal didn't reach the server") { plan.info?.until ?? first > first }

        // Another account on this phone doesn't get it.
        let other = try await newAccount("c")
        XCTAssertEqual(other.info?.kind, .trial)
        await other.loadPrice()
        for attempt in [{ _ = try await other.restore() }, { _ = try await self.buy(other) }] {
            do {
                try await attempt()
                XCTFail("someone else's purchase was accepted")
            } catch {
                XCTAssertEqual((error as? APIError)?.code, "purchase_in_use", "\(error)")
            }
        }
        XCTAssertEqual(other.info?.kind, .trial)
    }

    /// A parent has to agree first.
    func testAskToBuy() async throws {
        let plan = try await newAccount("d")
        await plan.loadPrice()
        store.askToBuyEnabled = true
        let result = try await buy(plan)
        XCTAssertEqual(result, .waiting)
        XCTAssertEqual(plan.info?.kind, .trial)
        try store.approveAskToBuyTransaction(identifier: XCTUnwrap(store.allTransactions().first).identifier)
        try await wait("the approval didn't start the plan") { plan.info?.kind == .basic }
    }
}
