import Foundation
import XCTest

final class EntitlementTests: XCTestCase {
    private let firstOpen = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let day: TimeInterval = 86_400

    func testOldInstallKeepsItsOriginalThirtyDays() throws {
        let oldData = Data(#"{"firstOpen":1000000,"purchasedPro":false}"#.utf8)
        let value = try JSONDecoder().decode(Entitlement.self, from: oldData)
        XCTAssertEqual(value.trialDays, 30)
        XCTAssertEqual(value.trialEnd, firstOpen.addingTimeInterval(30 * day))
        XCTAssertEqual(value.remainingDays(at: firstOpen), 30)
        XCTAssertTrue(value.hasPro(at: firstOpen.addingTimeInterval(30 * day - 1), free: false))
        XCTAssertFalse(value.hasPro(at: firstOpen.addingTimeInterval(30 * day), free: false))
    }

    func testNewInstallHasZeroDaysEvenWithClockSetBack() throws {
        var value = Entitlement(firstOpen: firstOpen)
        let stored = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(Entitlement.self, from: stored).trialDays, 0)
        let earlier = firstOpen.addingTimeInterval(-day)
        XCTAssertEqual(value.remainingDays(at: earlier), 0)
        XCTAssertFalse(value.hasPro(at: earlier, free: false))
        XCTAssertFalse(value.hasPro(at: firstOpen, free: false))
        value.applyVerified(trial: false, originalDate: firstOpen, revoked: false)
        XCTAssertTrue(value.hasPro(at: firstOpen.addingTimeInterval(90 * day), free: false))
    }

    func testVerifiedOldTransactionCanBeRestoredButNeverRestartsItsWindow() {
        let reinstall = firstOpen.addingTimeInterval(10 * day)
        var value = Entitlement(firstOpen: reinstall)
        value.applyVerified(trial: true, originalDate: firstOpen, revoked: false)
        value.applyVerified(trial: true, originalDate: reinstall, revoked: false)
        XCTAssertEqual(value.remainingDays(at: reinstall), 20)
        value.latestSeen = firstOpen.addingTimeInterval(31 * day)
        XCTAssertFalse(value.hasPro(at: reinstall, free: false))
        value.applyVerified(trial: true, originalDate: firstOpen, revoked: true)
        XCTAssertEqual(value.remainingDays(at: reinstall), 0)
    }

    func testEachPreviewIsIndependentAndPersistsLocally() throws {
        let name = "ScoreKeeperTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let usage = PreviewUsage(defaults: defaults)
        XCTAssertTrue(usage.canUse(.chart))
        usage.use(.chart)
        XCTAssertFalse(PreviewUsage(defaults: defaults).canUse(.chart))
        XCTAssertTrue(usage.canUse(.csv))
        XCTAssertTrue(usage.canUse(.theme))
    }

    func testFreeCapsAndGrandfatheredHistory() {
        XCTAssertTrue(FreePlan.canAddTable(count: 4, players: 4, premium: false))
        XCTAssertFalse(FreePlan.canAddTable(count: 5, players: 4, premium: false))
        XCTAssertFalse(FreePlan.canAddTable(count: 0, players: 5, premium: false))
        XCTAssertTrue(FreePlan.canAddTable(count: 9, players: 12, premium: true))
        let now = firstOpen.addingTimeInterval(14 * day)
        XCTAssertTrue(FreePlan.showsHistory(closedAt: firstOpen, now: now, grandfathered: false, premium: false))
        let older = firstOpen.addingTimeInterval(-1)
        XCTAssertFalse(FreePlan.showsHistory(closedAt: older, now: now, grandfathered: false, premium: false))
        XCTAssertTrue(FreePlan.showsHistory(closedAt: older, now: now, grandfathered: true, premium: false))
        XCTAssertTrue(FreePlan.showsHistory(closedAt: older, now: now, grandfathered: false, premium: true))
    }

    func testCSVQuotesNamesAndExportsEachRound() {
        let players = [Player(name: "A,\"B\"", color: 0), Player(name: "=1+1", color: 1)]
        var table = ScoreTable(name: "Game", kind: .mahjong, players: players)
        table.add([players[0].id: 12, players[1].id: -12])
        XCTAssertEqual(ScoreReport.csv(for: table, heading: "Round"), "\u{FEFF}\"Round\",\"A,\"\"B\"\"\",\"'=1+1\"\r\n1,12,-12\r\n")
    }

    func testReviewRequiresTwoScoreDaysAndPersistsOneAttemptPerVersion() throws {
        var progress = ReviewProgress()
        let calendar = Calendar(identifier: .gregorian)
        progress.recordCompletion(on: firstOpen, calendar: calendar)
        progress.recordCompletion(on: firstOpen, calendar: calendar)
        XCTAssertFalse(progress.takeRequest(version: "1.0"))
        progress.recordCompletion(on: firstOpen.addingTimeInterval(day), calendar: calendar)
        XCTAssertTrue(progress.takeRequest(version: "1.0"))
        let saved = try JSONEncoder().encode(progress)
        var reloaded = try JSONDecoder().decode(ReviewProgress.self, from: saved)
        XCTAssertFalse(reloaded.takeRequest(version: "1.0"))
        XCTAssertTrue(reloaded.takeRequest(version: "1.1"))
    }

    func testFeedbackEmailIncludesEnglishNameAndAppVersion() throws {
        let url = try XCTUnwrap(Launch.feedbackURL(version: "1.2.3"))
        XCTAssertEqual(url.absoluteString, "mailto:2522855586@qq.com?subject=Score%20Keeper%201.2.3%20Feedback")
    }
}
