// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import Combine
import StoreKit
#if os(iOS)
import UIKit

typealias ProPurchasePresenter = UIViewController
#else
import AppKit

typealias ProPurchasePresenter = NSWindow
#endif

/// Answers "may Pro features be configured?" for the whole app, and runs the
/// purchase when the answer is no.
///
/// Builds without the `STORE_GATING` compilation condition (every dev build)
/// are permanently unlocked and never talk to StoreKit. Store builds are
/// unlocked in the App Store sandbox (TestFlight, development and ad hoc
/// installs, App Review) and by the one-time Pro purchase everywhere else.
/// The decision itself is `ProAccessPolicy`; this type feeds it.
///
/// All state is read and written on the main queue.
final class ProEntitlement: ObservableObject {
    static let shared = ProEntitlement()

    /// Posted on the main queue whenever `access` changes, for UIKit screens.
    static let didChangeNotification = Notification.Name("ProEntitlementDidChangeNotification")

    // iOS only: the macOS app ships outside the Mac App Store, where StoreKit
    // cannot sell anything, and it has no upgrade sheet.
    #if STORE_GATING && os(iOS)
    static let isGatingCompiled = true
    #else
    static let isGatingCompiled = false
    #endif

    enum ProductState: Equatable {
        case notLoaded
        case loading
        case loaded(displayPrice: String)
        /// The App Store did not return the product (offline, or the product
        /// is not set up for this bundle identifier).
        case unavailable
    }

    enum PurchaseState: Equatable {
        case idle
        case inProgress
        /// Waiting on something outside the app, such as Ask to Buy approval.
        case pending
        /// Something to tell the user: an error, or a restore that found nothing.
        case notice(String)
    }

    private enum Keys {
        /// Last known purchase state, so a paying user never sees locked UI
        /// while StoreKit is still answering at launch.
        static let purchased = "wgnext.pro.purchased"
        /// `-ProForceLocked YES` as a launch argument makes a test build of a
        /// store build behave like a production install.
        static let forceLocked = "ProForceLocked"
    }

    @Published private(set) var access: ProAccess
    @Published private(set) var productState: ProductState = .notLoaded
    @Published private(set) var purchaseState: PurchaseState = .idle

    let productIdentifier = ProAccessPolicy.productIdentifier(bundleIdentifier: Bundle.main.bundleIdentifier)

    private var hasPurchase: Bool
    /// The app was not installed from the App Store: TestFlight, development,
    /// simulator, or App Review.
    private(set) var isTestEnvironment: Bool
    private let forceLocked: Bool
    private var product: StoreKit.Product?
    private var updatesTask: Task<Void, Never>?
    private var isStarted = false

    var isUnlocked: Bool { access.isUnlocked }

    /// Shorthand for `shared.isUnlocked`.
    static var isUnlocked: Bool { shared.isUnlocked }

    private init() {
        let gating = ProEntitlement.isGatingCompiled
        let purchased = gating && UserDefaults.standard.bool(forKey: Keys.purchased)
        let testEnvironment = ProEntitlement.receiptIndicatesTestEnvironment()
        let locked = UserDefaults.standard.bool(forKey: Keys.forceLocked)
        hasPurchase = purchased
        isTestEnvironment = testEnvironment
        forceLocked = locked
        access = ProAccessPolicy.access(gatingCompiled: gating, isTestEnvironment: testEnvironment,
                                        hasPurchase: purchased, forceLocked: locked)
    }

    deinit {
        updatesTask?.cancel()
    }

    // MARK: - Start-up

    /// Begin listening for transactions and reconcile the cached state with
    /// StoreKit. Call once at launch. Does nothing in ungated builds.
    func start() {
        guard ProEntitlement.isGatingCompiled, !isStarted else { return }
        isStarted = true
        wg_log(.info, message: "Pro: store gating active, access at launch: \(access)")

        // Purchases made outside the app, Ask to Buy approvals and refunds.
        updatesTask = Task(priority: .background) { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self = self else { return }
                await self.handle(update: update)
            }
        }
        Task { [weak self] in
            await self?.refreshEnvironment()
            await self?.refreshEntitlement()
        }
    }

    // MARK: - Product

    /// Fetch the Pro product so the paywall can show its price.
    func loadProduct() {
        guard ProEntitlement.isGatingCompiled, product == nil, productState != .loading else { return }
        productState = .loading
        let identifier = productIdentifier
        Task { @MainActor [weak self] in
            let products = try? await StoreKit.Product.products(for: [identifier])
            guard let self = self else { return }
            if let product = products?.first {
                self.product = product
                self.productState = .loaded(displayPrice: product.displayPrice)
            } else {
                wg_log(.error, message: "Pro: the App Store returned no product for \(identifier)")
                self.productState = .unavailable
            }
        }
    }

    // MARK: - Purchase and restore

    /// Buy the Pro unlock. `presenter` anchors the App Store's confirmation
    /// sheet where the system supports that.
    func purchase(from presenter: ProPurchasePresenter? = nil) {
        guard ProEntitlement.isGatingCompiled, purchaseState != .inProgress else { return }
        guard let product = product else {
            loadProduct()
            return
        }
        purchaseState = .inProgress
        Task { @MainActor [weak self] in
            do {
                let result = try await ProEntitlement.runPurchase(of: product, from: presenter)
                switch result {
                case .success(let verification):
                    if case .verified(let transaction) = verification {
                        await transaction.finish()
                        self?.purchaseState = .idle
                        self?.setPurchased(transaction.revocationDate == nil)
                    } else {
                        self?.purchaseState = .notice(tr("proNoticeUnverified"))
                    }
                case .pending:
                    self?.purchaseState = .pending
                case .userCancelled:
                    self?.purchaseState = .idle
                @unknown default:
                    self?.purchaseState = .idle
                }
            } catch {
                wg_log(.error, message: "Pro: purchase failed: \(error)")
                self?.purchaseState = .notice(error.localizedDescription)
            }
        }
    }

    /// Ask the App Store to resend this account's purchases. Required by App
    /// Review for non-consumables; normally the entitlement arrives by itself.
    func restore() {
        guard ProEntitlement.isGatingCompiled, purchaseState != .inProgress else { return }
        purchaseState = .inProgress
        Task { @MainActor [weak self] in
            do {
                try await AppStore.sync()
            } catch {
                if let storeError = error as? StoreKitError, case .userCancelled = storeError {
                    self?.purchaseState = .idle
                } else {
                    wg_log(.error, message: "Pro: restore failed: \(error)")
                    self?.purchaseState = .notice(error.localizedDescription)
                }
                return
            }
            await self?.refreshEntitlement()
            guard let self = self else { return }
            self.purchaseState = self.hasPurchase ? .idle : .notice(tr("proNoticeNothingToRestore"))
        }
    }

    #if os(iOS)
    /// Whether this system can show the App Store's offer code sheet. On
    /// older systems a code can still be redeemed in the App Store app.
    static var canRedeemOfferCode: Bool {
        if #available(iOS 16.0, *) {
            return isGatingCompiled
        }
        return false
    }

    /// Show the App Store's sheet for redeeming an offer code, which is how a
    /// comped Pro unlock is handed out. The redeemed purchase arrives through
    /// `Transaction.updates` like any other, possibly after the sheet closes,
    /// so nothing here waits on it; the entitlement is re-read once the sheet
    /// is gone in case it already arrived.
    func redeemOfferCode(in scene: UIWindowScene) {
        guard ProEntitlement.canRedeemOfferCode, purchaseState != .inProgress else { return }
        guard #available(iOS 16.0, *) else { return }
        Task { @MainActor [weak self] in
            do {
                try await AppStore.presentOfferCodeRedeemSheet(in: scene)
            } catch {
                wg_log(.error, message: "Pro: offer code sheet failed: \(error)")
                self?.purchaseState = .notice(error.localizedDescription)
                return
            }
            await self?.refreshEntitlement()
        }
    }
    #endif

    /// Drop a stale error or "nothing to restore" message (the paywall calls
    /// this when it appears).
    func clearNotice() {
        if case .notice = purchaseState {
            purchaseState = .idle
        }
    }

    @MainActor
    private static func runPurchase(of product: StoreKit.Product,
                                    from presenter: ProPurchasePresenter?) async throws -> StoreKit.Product.PurchaseResult {
        #if os(iOS)
        if #available(iOS 18.2, *), let presenter = presenter {
            return try await product.purchase(confirmIn: presenter)
        }
        #endif
        return try await product.purchase()
    }

    // MARK: - StoreKit state

    private func handle(update: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = update, transaction.productID == productIdentifier else { return }
        await transaction.finish()
        await refreshEntitlement()
    }

    /// Recompute ownership from StoreKit's current entitlements, which cover
    /// Family Sharing and drop refunded or revoked purchases.
    private func refreshEntitlement() async {
        var owned = false
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement else { continue }
            if transaction.productID == productIdentifier && transaction.revocationDate == nil {
                owned = true
            }
        }
        let result = owned
        await MainActor.run { self.setPurchased(result) }
    }

    /// Second opinion on the environment where the system offers one. The
    /// receipt file name already answered synchronously in `init`; this only
    /// ever adds "it is a test build", never takes it away.
    private func refreshEnvironment() async {
        guard #available(iOS 16.0, macOS 13.0, *) else { return }
        guard let result = try? await AppTransaction.shared,
              case .verified(let appTransaction) = result else { return }
        let environment = appTransaction.environment
        guard environment == .sandbox || environment == .xcode else { return }
        await MainActor.run {
            self.isTestEnvironment = true
            self.recomputeAccess()
        }
    }

    /// Calls back on the main queue once both environment signals are in, for
    /// decisions that must not mistake a test install for an App Store one.
    /// Ungated builds never ask StoreKit and answer from the receipt name.
    func resolveTestEnvironment(_ completion: @escaping (Bool) -> Void) {
        guard ProEntitlement.isGatingCompiled else {
            completion(isTestEnvironment)
            return
        }
        Task { @MainActor in
            await self.refreshEnvironment()
            completion(self.isTestEnvironment)
        }
    }

    private static func receiptIndicatesTestEnvironment() -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return ProAccessPolicy.receiptIndicatesSandbox(Bundle.main.appStoreReceiptURL)
        #endif
    }

    private func setPurchased(_ purchased: Bool) {
        hasPurchase = purchased
        UserDefaults.standard.set(purchased, forKey: Keys.purchased)
        if purchased, purchaseState == .pending {
            purchaseState = .idle
        }
        recomputeAccess()
    }

    private func recomputeAccess() {
        let newAccess = ProAccessPolicy.access(gatingCompiled: ProEntitlement.isGatingCompiled,
                                               isTestEnvironment: isTestEnvironment,
                                               hasPurchase: hasPurchase,
                                               forceLocked: forceLocked)
        guard newAccess != access else { return }
        wg_log(.info, message: "Pro: access changed to \(newAccess)")
        access = newAccess
        NotificationCenter.default.post(name: ProEntitlement.didChangeNotification, object: self)
    }
}
