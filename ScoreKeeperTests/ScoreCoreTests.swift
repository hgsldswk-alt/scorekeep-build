import CoreImage
import Vision
import XCTest

final class ScoreCoreTests: XCTestCase {
    func testTrucoIsTwoTeamRaceToTwelve() {
        XCTAssertEqual(GameKind.truco.defaultPlayers, 2)
        XCTAssertFalse(GameKind.truco.isZeroSum)
        XCTAssertTrue(GameKind.truco.isRace)
        XCTAssertEqual(GameKind.truco.targetScore, 12)
        XCTAssertEqual(GameKind.truco.quickScores, [1, 3, 6, 9, 12])
        XCTAssertNil(GameKind.mahjong.targetScore)
        let us = Player(name: "Nós", color: 0), them = Player(name: "Eles", color: 1)
        var table = ScoreTable(name: "Truco", kind: .truco, players: [us, them])
        XCTAssertTrue(table.add([us.id: 3]), "a race round credits only the team that scored")
        XCTAssertTrue(table.add([them.id: 1]))
        XCTAssertTrue(table.add([us.id: 9]))
        XCTAssertEqual(table.totals[us.id], 12)
        XCTAssertEqual(table.totals[them.id], 1)
        XCTAssertEqual(table.raceStage, .normal, "a finished game has no hand of eleven")
    }

    func testTrucoHandOfElevenAndIronHand() {
        let us = Player(name: "Nós", color: 0), them = Player(name: "Eles", color: 1)
        var table = ScoreTable(name: "Truco", kind: .truco, players: [us, them])
        XCTAssertTrue(table.add([us.id: 9]))
        XCTAssertEqual(table.raceStage, .normal)
        XCTAssertEqual(table.quickScores, [1, 3, 6, 9, 12])
        XCTAssertTrue(table.add([us.id: 2]))
        XCTAssertEqual(table.raceStage, .handOfEleven)
        XCTAssertEqual(table.quickScores, [1, 3])
        XCTAssertTrue(table.add([them.id: 11]))
        XCTAssertEqual(table.raceStage, .ironHand)
        var mahjong = ScoreTable(name: "M", kind: .mahjong, players: [us, them])
        mahjong.rounds = [Round(deltas: [us.id: 11, them.id: -11])]
        XCTAssertEqual(mahjong.raceStage, .normal)
        XCTAssertEqual(mahjong.quickScores, GameKind.mahjong.quickScores)
    }

    func testLeaderboardMergesNamesAndCountsOnlyClearWins() {
        let a = Player(name: "Ann", color: 0), b = Player(name: "Bo", color: 1)
        var t1 = ScoreTable(name: "1", kind: .general, players: [a, b])
        t1.rounds = [Round(deltas: [a.id: 30, b.id: 10])]
        let a2 = Player(name: " ann ", color: 0), b2 = Player(name: "Bo", color: 1)
        var t2 = ScoreTable(name: "2", kind: .general, players: [a2, b2])
        t2.rounds = [Round(deltas: [a2.id: 5, b2.id: 5])]
        let empty = ScoreTable(name: "3", kind: .general, players: [a, b])
        let rows = Leaderboard.rows([t1, t2, empty])
        XCTAssertEqual(rows.map(\.name), ["Ann", "Bo"])
        XCTAssertEqual(rows[0].played, 2)
        XCTAssertEqual(rows[0].wins, 1)
        XCTAssertEqual(rows[0].points, 35)
        XCTAssertEqual(rows[1].wins, 0)
    }

    private func table(_ kind: GameKind = .mahjong, names: [String] = ["阿明", "小玲", "大强", "阿芳"]) -> ScoreTable {
        ScoreTable(name: "周五麻将局", kind: kind, players: names.enumerated().map { Player(name: $1, color: $0) })
    }

    func testSplitEvenIsZeroSumWithRemainder() {
        let t = table(), ids = t.players.map(\.id)
        let d = ScoreMath.splitEven(winner: ids[1], amount: 25, players: ids)
        XCTAssertEqual(d[ids[1]], 25)
        XCTAssertEqual(d.values.reduce(0, +), 0)
        XCTAssertEqual(Set([d[ids[0]]!, d[ids[2]]!, d[ids[3]]!]), [-9, -8])
        let neg = ScoreMath.splitEven(winner: ids[0], amount: -10, players: ids)
        XCTAssertEqual(neg.values.reduce(0, +), 0)
        XCTAssertTrue(ScoreMath.splitEven(winner: ids[0], amount: 0, players: ids).isEmpty)
    }

    func testAutofillOnlyWhenExactlyOneMissing() {
        let ids = table().players.map(\.id)
        let filled = ScoreMath.autofill([ids[0]: 24, ids[1]: -8, ids[2]: -8], players: ids)
        XCTAssertEqual(filled[ids[3]], -8)
        let two = ScoreMath.autofill([ids[0]: 24, ids[1]: -8], players: ids)
        XCTAssertEqual(two[ids[2]], 0)
        XCTAssertEqual(two[ids[3]], 0)
    }

    func testAddRejectsNonZeroSumAndUndo() {
        var t = table()
        let ids = t.players.map(\.id)
        XCTAssertFalse(t.add([ids[0]: 10, ids[1]: -5]))
        XCTAssertTrue(t.add([ids[0]: 10, ids[1]: -10]))
        XCTAssertFalse(t.add([ids[0]: 0]))
        XCTAssertFalse(t.add([UUID(): 5, ids[0]: -5]))
        var g = table(.general)
        XCTAssertTrue(g.add([g.players[0].id: 7]))
        XCTAssertEqual(t.undo()?.deltas[ids[0]], 10)
        XCTAssertTrue(t.rounds.isEmpty)
    }

    func testTotalsRankingAndSettlementMatchDesign() {
        var t = table()
        let ids = t.players.map(\.id)
        XCTAssertTrue(t.add([ids[0]: 86, ids[1]: 12, ids[2]: -30, ids[3]: -68]))
        XCTAssertEqual(t.ranking.map(\.name), ["阿明", "小玲", "大强", "阿芳"])
        let s = ScoreMath.settle(t.totals, order: ids)
        XCTAssertEqual(s, [Transfer(from: ids[3], to: ids[0], amount: 68),
                           Transfer(from: ids[2], to: ids[0], amount: 18),
                           Transfer(from: ids[2], to: ids[1], amount: 12)])
        XCTAssertLessThanOrEqual(s.count, ids.count - 1)
        XCTAssertEqual(ScoreMath.money(-68, rate: 0.5), -34)
        XCTAssertEqual(t.wins(ids[0]), 1)
    }

    func testSettlementBalancesRandomTables() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var t = table()
            let ids = t.players.map(\.id)
            for _ in 0..<Int.random(in: 1...20, using: &rng) {
                let w = ids.randomElement(using: &rng)!
                t.add(ScoreMath.splitEven(winner: w, amount: Int.random(in: 1...300, using: &rng), players: ids))
            }
            var bal = t.totals
            for tr in ScoreMath.settle(bal, order: ids) {
                XCTAssertGreaterThan(tr.amount, 0)
                bal[tr.from]! += tr.amount
                bal[tr.to]! -= tr.amount
            }
            XCTAssertTrue(bal.values.allSatisfy { $0 == 0 })
        }
    }

    func testSettlementFindsExactMinimumAndRejectsUnbalancedScores() {
        let ids = (0..<6).map { _ in UUID() }
        var outstanding = Dictionary(uniqueKeysWithValues: zip(ids, [-8, -7, -5, 10, 8, 2]))
        let transfers = ScoreMath.settle(outstanding, order: ids)
        XCTAssertEqual(transfers.count, 4)
        for transfer in transfers {
            outstanding[transfer.from, default: 0] += transfer.amount
            outstanding[transfer.to, default: 0] -= transfer.amount
        }
        XCTAssertTrue(outstanding.values.allSatisfy { $0 == 0 })
        XCTAssertTrue(ScoreMath.settle([ids[0]: -3, ids[1]: 5], order: ids).isEmpty)
    }

    func testRoundAndImportRejectUnsupportedScores() {
        var t = table()
        let ids = t.players.map(\.id)
        XCTAssertFalse(t.add([ids[0]: Int.max, ids[1]: -Int.max]))
        t.rounds = [Round(deltas: [ids[0]: Int.max, ids[1]: -Int.max])]
        XCTAssertNil(TableCode.decode(TableCode.code(for: t)))
        t.rounds = [Round(deltas: [ids[0]: 10, ids[1]: -8])]
        XCTAssertNil(TableCode.decode(TableCode.code(for: t)))
        t.kind = .general
        XCTAssertNotNil(TableCode.decode(TableCode.code(for: t)))
    }

    func testCodeRoundTripFromLinkMessageAndRawCode() throws {
        var t = table()
        t.rate = 1
        let ids = t.players.map(\.id)
        t.add([ids[0]: 30, ids[1]: -10, ids[2]: -10, ids[3]: -10])
        t.add([ids[0]: -8, ids[1]: 24, ids[2]: -8, ids[3]: -8])
        for text in [TableCode.link(for: t), "看结果 " + TableCode.message(for: t) + " 下周见", TableCode.code(for: t)] {
            let back = try XCTUnwrap(TableCode.decode(text), text)
            XCTAssertEqual(back.name, t.name)
            XCTAssertEqual(back.players.map(\.name), t.players.map(\.name))
            XCTAssertEqual(back.ranking.map(\.name), t.ranking.map(\.name))
            XCTAssertEqual(back.players.map { back.total($0.id) }, t.players.map { t.total($0.id) })
            XCTAssertEqual(back.rate, 1)
        }
        let web = try XCTUnwrap(TableCode.decode("https://hgsldswk-alt.github.io/score-support/j.html#q1YqU7Iy1FHKU7JSejpxxZNdU17u2v10Q9vTjQ1KOkrZQNHcxIys_Lx0IK9AySpa6eWM_c9m9AF5Tzf0P-_bBGIsWf50zy4gAyj1omuzUqyOUjJQpYGOoY6RjjGQVwTkRRsb6OgawnGsTrSpmY6RkY6uEZBvahELVJYLdEgtAA"))
        XCTAssertEqual(web.players.map { web.total($0.id) }, [86, 12, -30, -68])
        XCTAssertNil(TableCode.decode("随便一段话"))
        XCTAssertNil(TableCode.decode(TableCode.marker + "abc#"))
    }

    func testHundredRoundQRCodeScansAndDecodesEveryScore() throws {
        var t = table(names: (1...12).map { "玩家\($0)" })
        let ids = t.players.map(\.id)
        for round in 0..<100 {
            let amount = [8, 16, 24, 32, 48, 64][(round / 5 + round) % 6]
            XCTAssertTrue(t.add(ScoreMath.splitEven(winner: ids[round % ids.count], amount: amount, players: ids)))
        }
        let code = TableCode.code(for: t)
        let scan = try XCTUnwrap(TableCode.scanLink(for: code))
        XCTAssertNil(scan.reference)
        XCTAssertLessThanOrEqual(scan.url.absoluteString.utf8.count, TableCode.maximumQRBytes)
        XCTAssertEqual(scan.url.query, "scan=1")
        let scanned = try readQR(scan.url)
        let appURL = try XCTUnwrap(URL(string: "scorekeep://j#" + (URL(string: scanned)?.fragment ?? "")))
        XCTAssertEqual(TableCode.incomingCode(from: appURL), code)
        let back = try XCTUnwrap(TableCode.decode(scanned))
        XCTAssertEqual(back.players.map(\.name), t.players.map(\.name))
        XCTAssertEqual(rows(back), rows(t))
    }

    func testDenseHundredRoundTableUsesScannableReferenceAndCompleteLink() throws {
        var t = table(.general, names: (1...12).map { "Player \($0)" })
        let ids = t.players.map(\.id)
        var seed: UInt32 = 42
        for _ in 0..<100 {
            var scores: [UUID: Int] = [:]
            for id in ids {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                scores[id] = Int(seed % 999_999_999) * (seed.isMultiple(of: 2) ? 1 : -1)
            }
            XCTAssertTrue(t.add(scores))
        }
        let scan = try XCTUnwrap(TableCode.scanLink(for: TableCode.code(for: t)))
        let ref = try XCTUnwrap(scan.reference)
        XCTAssertEqual(ref.count, 12)
        XCTAssertEqual(try readQR(scan.url), scan.url.absoluteString)
        XCTAssertNil(TableCode.incomingCode(from: scan.url))
        XCTAssertNil(TableCode.decode(scan.url.absoluteString))
        let full = TableCode.link(for: t)
        XCTAssertEqual(URL(string: full)?.query, "ref=\(ref)")
        XCTAssertEqual(rows(try XCTUnwrap(TableCode.decode(full))), rows(t))
    }

    func testIncomingLinkChecksSchemeRouteAndPayload() {
        XCTAssertEqual(TableCode.incomingCode(from: URL(string: "scorekeep://j#abc")!), "abc")
        XCTAssertNil(TableCode.incomingCode(from: URL(string: "scorekeep://settings#abc")!))
        XCTAssertNil(TableCode.incomingCode(from: URL(string: "https://example.com/j.html#abc")!))
        XCTAssertNil(TableCode.incomingCode(from: URL(string: "scorekeep://j")!))
    }

    func testReportPagesCoverEveryRoundAndSeatExactlyOnce() {
        let pages = ScoreReport.pages(rounds: 103, seats: 12)
        XCTAssertTrue(pages[0].showsSummary)
        XCTAssertNil(pages[0].detail)
        XCTAssertEqual(pages.count, 11)
        let cells = pages.compactMap(\.detail).flatMap { detail in
            detail.rounds.flatMap { round in detail.seats.map { seat in [round, seat] } }
        }
        XCTAssertEqual(cells.count, 103 * 12)
        XCTAssertEqual(Set(cells), Set((0..<103).flatMap { round in (0..<12).map { [round, $0] } }))
        XCTAssertEqual(ScoreReport.pages(rounds: 20, seats: 4).count, 1)
        XCTAssertEqual(ScoreReport.pages(rounds: 100, seats: 12).count, 9)
        XCTAssertEqual(ScoreReport.pages(rounds: 0, seats: 4).count, 1)
    }

    private func rows(_ table: ScoreTable) -> [[Int]] {
        table.rounds.map { round in table.players.map { round.deltas[$0.id] ?? 0 } }
    }

    private func readQR(_ url: URL) throws -> String {
        let image = try XCTUnwrap(ShareQR.image(for: url))
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        if let s = request.results?.first?.payloadStringValue { return s }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let feature = detector?.features(in: CIImage(cgImage: image)).compactMap { $0 as? CIQRCodeFeature }.first
        return try XCTUnwrap(feature?.messageString)
    }
}
