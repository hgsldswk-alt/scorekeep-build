import Foundation

enum ScoreMilestone: Equatable {
    case tenthTable
    case roundRecord(player: String, points: Int, round: Int)

    var key: String {
        switch self {
        case .tenthTable: return "milestone.ten"
        case .roundRecord: return "milestone.record"
        }
    }
}

struct MilestoneProgress: Codable, Equatable {
    private(set) var completedCount = 0
    private var completedTables: Set<UUID> = []
    private(set) var bestPoints = 0

    init(tables: [ScoreTable] = []) {
        for table in tables where table.closedAt != nil { _ = complete(table) }
    }

    mutating func complete(_ table: ScoreTable) -> [ScoreMilestone] {
        let localRounds = table.rounds.enumerated().filter { $0.element.imported != true }
        guard !localRounds.isEmpty else { return [] }
        var milestones: [ScoreMilestone] = []
        if completedTables.insert(table.id).inserted {
            completedCount += 1
            if completedCount == 10 { milestones.append(.tenthTable) }
        }

        var record: ScoreMilestone?
        for (index, round) in localRounds {
            for player in table.players {
                let points = round.deltas[player.id] ?? 0
                if points > bestPoints {
                    bestPoints = points
                    record = .roundRecord(player: player.name, points: points, round: index + 1)
                }
            }
        }
        if let record { milestones.append(record) }
        return milestones
    }

    mutating func forgetTable(_ id: UUID) {
        completedTables.remove(id)
    }
}
