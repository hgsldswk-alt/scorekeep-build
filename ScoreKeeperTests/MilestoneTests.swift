import XCTest

final class MilestoneTests: XCTestCase {
    func testTenthCompletedTableAndNewRecordPersistWithoutReplaying() throws {
        var past = (0..<9).map { _ -> ScoreTable in
            var table = self.table(points: 30)
            table.closedAt = Date()
            return table
        }
        var progress = MilestoneProgress(tables: past)
        XCTAssertEqual(progress.completedCount, 9)
        XCTAssertEqual(progress.bestPoints, 30)

        progress.forgetTable(past.removeLast().id)
        var tenth = table(points: 48)
        XCTAssertEqual(progress.complete(tenth), [.tenthTable, .roundRecord(player: "A", points: 48, round: 1)])
        XCTAssertEqual(progress.completedCount, 10)
        let data = try JSONEncoder().encode(progress)
        progress = try JSONDecoder().decode(MilestoneProgress.self, from: data)
        XCTAssertTrue(progress.complete(tenth).isEmpty)
        XCTAssertTrue(progress.complete(table(points: 48)).isEmpty)

        let winner = tenth.players[0].id
        XCTAssertTrue(tenth.add(ScoreMath.splitEven(winner: winner, amount: 50, players: tenth.players.map(\.id))))
        XCTAssertEqual(progress.complete(tenth), [.roundRecord(player: "A", points: 50, round: 2)])
        XCTAssertEqual(progress.completedCount, 11)
    }

    func testEmptyImportedAndUndoneRoundsDoNotSetRecords() {
        var progress = MilestoneProgress()
        var table = table(points: 99)
        table.rounds[0].imported = true
        XCTAssertTrue(progress.complete(table).isEmpty)
        XCTAssertTrue(table.add([table.players[0].id: 120, table.players[1].id: -120]))
        table.undo()
        XCTAssertTrue(progress.complete(table).isEmpty)
        XCTAssertTrue(table.add([table.players[0].id: 12, table.players[1].id: -12]))
        XCTAssertEqual(progress.complete(table), [.roundRecord(player: "A", points: 12, round: 2)])
        XCTAssertEqual(progress.completedCount, 1)
    }

    private func table(points: Int) -> ScoreTable {
        var table = ScoreTable(name: "Table", kind: .mahjong, players: [Player(name: "A", color: 0), Player(name: "B", color: 1)])
        table.add([table.players[0].id: points, table.players[1].id: -points])
        return table
    }
}
