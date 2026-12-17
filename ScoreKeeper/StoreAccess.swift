import Combine
import Foundation
import Security
import StoreKit

private actor EntitlementRepository {
    private let service = "com.hgsldswk.scorekeep.entitlement"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "local-v1"]
    }

    func load() throws -> Entitlement {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return Entitlement() }
        guard status == errSecSuccess, let data = item as? Data else { throw ScoreError.storage }
        return try JSONDecoder().decode(Entitlement.self, from: data)
    }

    func save(_ value: Entitlement) throws {
        let data = try JSONEncoder().encode(value)
        let attributes = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var request = query
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw ScoreError.storage }
        } else if status != errSecSuccess { throw ScoreError.storage }
    }
}

@MainActor final class StoreAccess: ObservableObject {
    static let proID = "com.hgsldswk.scorekeep.pro"
    private static let legacyTrialID = "com.hgsldswk.scorekeep.trial"
    @Published private(set) var value = Entitlement()
    @Published private(set) var loaded = Launch.testing
    @Published private(set) var startupComplete = Launch.testing
    @Published private(set) var price: String?
    @Published private(set) var working = false
    @Published private(set) var productsLoading = false
    @Published private(set) var pending = false
    @Published private(set) var now = Date()
    @Published var message: String?
    private var product: Product?
    private let repository = EntitlementRepository()
    private var starting = false
    private var refreshing = false
    private var dirty = false
    private let defaults = UserDefaults.standard
    private let previews = PreviewUsage()
    private let welcomeKey = "premiumWelcomeSeen"

    init() {
        if Launch.has("-reset") {
            defaults.removeObject(forKey: welcomeKey)
            previews.reset()
            defaults.removeObject(forKey: "tableTheme")
        }
        if Launch.has("-pro") { value.purchasedPro = true }
        now = Launch.usageDate
        if Launch.has("-legacy") {
            value = Entitlement(firstOpen: now)
            value.trialDays = Entitlement.legacyTrialDays
        }
    }

    var hasPro: Bool {
        loaded && value.hasPro(at: now)
    }

    var remainingDays: Int { hasPro && !value.purchasedPro ? value.remainingDays(at: now) : 0 }

    func takeWelcome(hasExistingTables: Bool) -> Bool {
        guard startupComplete, loaded, !hasExistingTables, !Launch.has("-skip-first-paywall"),
              !hasPro, value.trialDays == 0, !defaults.bool(forKey: welcomeKey) else { return false }
        defaults.set(true, forKey: welcomeKey)
        return true
    }

    func canPreview(_ feature: PremiumFeature) -> Bool { previews.canUse(feature) }
    func usePreview(_ feature: PremiumFeature) {
        if !hasPro { previews.use(feature) }
    }

    func updateClock() { if !Launch.testing { now = max(now, Date()) } }

    func run() async {
        guard !Launch.testing, !starting else { return }
        starting = true
        do {
            let previous = try await repository.load()
            var initial = previous
            let date = Date()
            initial.proStartedAt = previous.proStartedAt ?? previous.firstOpen
            initial.latestSeen = max(date, previous.latestSeen ?? date)
            value = previous
            now = date
            loaded = true
            dirty = true
            await persist(initial)
        } catch { message = "error.storage" }
        await refresh()
        startupComplete = true
        await listen()
    }

    private func listen() async {
        for await result in Transaction.updates {
            if case let .verified(transaction) = result { await record(transaction, finish: true) }
            else { message = "store.verification" }
        }
    }

    func refresh() async {
        guard loaded, !Launch.testing, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        updateClock()
        var copy = value
        copy.latestSeen = max(now, copy.latestSeen ?? now)
        await persist(copy)
        await readTransactions()
    }

    private func readTransactions() async {
        for id in [Self.proID, Self.legacyTrialID] {
            if case let .verified(transaction)? = await Transaction.latest(for: id) {
                await record(transaction, finish: false)
            }
        }
    }

    func loadProducts() async {
        guard !Launch.testing, !productsLoading, product == nil else { return }
        productsLoading = true
        defer { productsLoading = false }
        do {
            product = try await Product.products(for: [Self.proID]).first
            price = product?.displayPrice
            if product == nil { message = "store.offline" }
            else if message == "store.offline" { message = nil }
        } catch { message = "store.offline" }
    }

    func purchasePro() async {
        guard !working, !pending else { return }
        if Launch.testing {
            value.purchasedPro = true
            return
        }
        guard loaded else { message = "error.storage"; return }
        working = true
        defer { working = false }
        message = nil
        if product == nil { await loadProducts() }
        guard let product else { message = "store.offline"; return }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)): await record(transaction, finish: true)
            case .success(.unverified): message = "store.verification"
            case .pending:
                pending = true
                message = "store.pending"
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = "store.offline" }
    }

    func restore() async {
        guard !Launch.testing, !working else { return }
        guard loaded else { message = "error.storage"; return }
        working = true
        defer { working = false }
        message = nil
        do {
            try await AppStore.sync()
            await readTransactions()
            if message == nil {
                message = value.purchasedPro || remainingDays > 0 ? "store.restored" : "store.noPurchase"
            }
        } catch { message = "store.offline" }
    }

    private func record(_ transaction: Transaction, finish: Bool) async {
        guard loaded, [Self.proID, Self.legacyTrialID].contains(transaction.productID) else { return }
        var copy = value
        copy.applyVerified(trial: transaction.productID == Self.legacyTrialID,
                           originalDate: transaction.originalPurchaseDate, revoked: transaction.revocationDate != nil)
        guard await persist(copy) else { return }
        if transaction.productID == Self.proID {
            pending = false
            if message == "store.pending" { message = nil }
        }
        if finish { await transaction.finish() }
    }

    @discardableResult private func persist(_ copy: Entitlement) async -> Bool {
        guard copy != value || dirty else { return true }
        value = copy
        dirty = true
        do {
            try await repository.save(copy)
            if value == copy { dirty = false }
            return true
        } catch {
            message = "error.storage"
            return false
        }
    }
}
