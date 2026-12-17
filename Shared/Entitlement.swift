import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30
    var firstOpen = Date()
    var proStartedAt: Date?
    var trialClaimedAt: Date?
    var purchasedPro = false
    var latestSeen: Date?
    var trialRevoked: Bool?
    var trialDays = 0

    private enum CodingKeys: String, CodingKey {
        case firstOpen, proStartedAt, trialClaimedAt, purchasedPro, latestSeen, trialRevoked, trialDays
    }

    init(firstOpen: Date = Date()) { self.firstOpen = firstOpen }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try values.decode(Date.self, forKey: .firstOpen)
        proStartedAt = try values.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialClaimedAt = try values.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try values.decode(Bool.self, forKey: .purchasedPro)
        latestSeen = try values.decodeIfPresent(Date.self, forKey: .latestSeen)
        trialRevoked = try values.decodeIfPresent(Bool.self, forKey: .trialRevoked)
        trialDays = try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date { min(proStartedAt ?? firstOpen, trialClaimedAt ?? firstOpen) }
    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    mutating func applyVerified(trial: Bool, originalDate: Date, revoked: Bool) {
        if trial {
            trialDays = Self.legacyTrialDays
            trialClaimedAt = min(trialClaimedAt ?? originalDate, originalDate)
            trialRevoked = revoked
        } else {
            purchasedPro = !revoked
        }
    }

    func hasPro(at now: Date, free: Bool = Launch.isFree) -> Bool {
        free || purchasedPro || remainingDays(at: now) > 0
    }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, trialRevoked != true else { return 0 }
        let days = ceil(trialEnd.timeIntervalSince(max(now, latestSeen ?? now)) / 86_400)
        return Int(max(0, min(Double(trialDays), days)))
    }
}

enum PremiumFeature: String, CaseIterable {
    case history, chart, csv, cleanReport, money, theme, reminders
}

struct PreviewUsage {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func canUse(_ feature: PremiumFeature) -> Bool {
        !defaults.bool(forKey: key(for: feature))
    }

    func use(_ feature: PremiumFeature) {
        defaults.set(true, forKey: key(for: feature))
    }

    func reset() { for feature in PremiumFeature.allCases { defaults.removeObject(forKey: key(for: feature)) } }
    private func key(for feature: PremiumFeature) -> String { "premiumPreview." + feature.rawValue }
}

enum FreePlan {
    static let tableLimit = 5
    static let playerLimit = 4
    static let pinLimit = 1
    static let historyDays = 14

    static func canAddTable(count: Int, players: Int, premium: Bool) -> Bool {
        premium || (count < tableLimit && players <= playerLimit)
    }

    static func showsHistory(closedAt: Date, now: Date, grandfathered: Bool, premium: Bool) -> Bool {
        premium || grandfathered || closedAt >= now.addingTimeInterval(-Double(historyDays) * 86_400)
    }
}

struct ReviewProgress: Codable, Equatable {
    private(set) var useDays: Set<Date> = []
    private(set) var attemptedVersions: Set<String> = []

    mutating func recordCompletion(on date: Date, calendar: Calendar = .current) {
        if useDays.count < 2 { useDays.insert(calendar.startOfDay(for: date)) }
    }

    mutating func takeRequest(version: String) -> Bool {
        guard useDays.count >= 2 else { return false }
        return attemptedVersions.insert(version).inserted
    }
}
