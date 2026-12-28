import StoreKit
import SwiftUI

/// The plan: what it is now, and buying one. It is the only page of the app
/// when the plan has ended.
struct PlanView: View {
    /// The plan has ended, so there is nothing to go back to.
    let required: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.purchase) private var purchase
    @State private var managing = false
    @State private var confirmsDelete = false

    var body: some View {
        if let plan = app.plan { content(plan) }
    }

    private func content(_ plan: PlanModel) -> some View {
        let c = theme.colors
        let info = plan.info
        return NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 10) {
                        Image(systemName: info?.grace == true ? "exclamationmark.triangle.fill" : "heart.fill")
                            .font(.system(size: 40)).foregroundStyle(c.pri).accessibilityHidden(true)
                        Text(title(info)).textStyle(theme.type.h1).foregroundStyle(c.fg)
                            .accessibilityAddTraits(.isHeader)
                        if let info {
                            Text(info.detail).textStyle(theme.type.body).foregroundStyle(c.mut)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)

                    if info?.isPaid != true {
                        VStack(alignment: .leading, spacing: 14) {
                            point("photo.on.rectangle", tr("Browse profiles and share your photos"))
                            point("cloud.moon.fill", tr("See how well your horoscopes fit"))
                            point(Icon.interest.rawValue, tr("Send interests and chat with your matches, once your ID is checked"))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(c.fill))
                    }
                    actions(plan)
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .background(c.bg.ignoresSafeArea())
            .toolbar {
                if !required {
                    ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
                }
            }
        }
        .tint(c.pri)
        .task { await plan.loadPrice() }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { _, open in if !open { Task { await plan.refresh() } } }
        // Also when it was paid elsewhere, or a parent agreed.
        .onChange(of: plan.info?.active) { _, active in
            if required, active == true { Task { await app.start() } }
        }
        .alert("Delete your account?", isPresented: $confirmsDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete account", role: .destructive) { Task { await app.deleteAccount() } }
        } message: {
            Text("Your profile, photos, matches and messages will be erased. This can't be undone. An Apple subscription is not cancelled by this: cancel it in your iPhone's Settings.")
        }
    }

    private func title(_ info: PlanInfo?) -> String {
        if required { return tr("Keep using LensDM") }
        if info?.grace == true { return tr("Payment failed") }
        return info?.isPaid == true ? tr("Your plan") : tr("Your free month")
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(symbol: symbol).foregroundStyle(theme.colors.pri).frame(width: 26).accessibilityHidden(true)
            Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
        }
    }

    @ViewBuilder
    private func actions(_ plan: PlanModel) -> some View {
        let c = theme.colors
        VStack(spacing: 12) {
            if plan.info?.isPaid == true {
                if plan.info?.source == "apple" {
                    Button(plan.info?.grace == true ? "Fix the payment" : "Manage subscription") { managing = true }
                        .buttonStyle(.ld(plan.info?.grace == true ? .primary : .tonal))
                }
            } else {
                if let product = plan.product {
                    Button { Task { await buy(plan) } } label: {
                        if plan.isBusy { ProgressView().tint(c.pfg) } else { Text("Subscribe for \(product.displayPrice) a month") }
                    }
                    .buttonStyle(.ld(.primary))
                    .disabled(plan.isBusy)
                } else if plan.priceFailed {
                    Text("The App Store can't be reached.").textStyle(theme.type.label).foregroundStyle(c.err)
                    Button("Try again") { Task { await plan.loadPrice() } }.buttonStyle(.ld(.tonal))
                } else {
                    ProgressView().frame(height: 50)
                }
                Text((plan.info?.kind == .trial ? tr("If you subscribe now, your paid month starts today. ") : "")
                    + tr("Your Apple Account is charged every month until you cancel. Cancel in your iPhone's Settings at least 24 hours before the month ends."))
                    .textStyle(theme.type.footnote).foregroundStyle(c.mut).multilineTextAlignment(.center)
                Button("Restore purchase") { Task { await restore(plan) } }
                    .buttonStyle(.ld(.link, size: .compact)).disabled(plan.isBusy)
            }
            HStack(spacing: 24) {
                Button("Terms of use") { openURL(AppConfig.websiteURL.appending(path: "terms")) }
                Button("Privacy policy") { openURL(AppConfig.websiteURL.appending(path: "privacy")) }
            }
            .font(.footnote).frame(minHeight: 44)
            if required {
                NavigationLink("Download my data") { DownloadDataView() }
                    .font(.footnote).frame(minHeight: 44)
                HStack(spacing: 24) {
                    Button("Sign out") { Task { await app.signOut() } }
                    Button("Delete account", role: .destructive) { confirmsDelete = true }
                }
                .font(.footnote).frame(minHeight: 44)
            }
        }
    }

    private func buy(_ plan: PlanModel) async {
        do {
            switch try await plan.buy(with: { try await purchase($0, options: $1) }) {
            case .paid:
                Haptics.success()
                app.showToast(tr("Thank you. Your plan has started."))
            case .waiting: app.showToast(tr("Waiting for approval. Your plan starts as soon as it's approved."))
            case .cancelled: break
            }
        } catch {
            app.showError(error)
        }
    }

    private func restore(_ plan: PlanModel) async {
        do {
            app.showToast(try await plan.restore() ? tr("Your plan is restored") : tr("No active purchase was found for this Apple Account."))
        } catch StoreKitError.userCancelled {
        } catch {
            app.showError(error)
        }
    }
}
