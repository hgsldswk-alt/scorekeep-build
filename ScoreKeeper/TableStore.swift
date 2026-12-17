import Foundation
import SwiftUI

enum ScoreError: String, Error { case storage }

struct SavedState: Codable, Equatable {
    var tables: [ScoreTable] = []
    var lastNames: [String] = []
    var lastKind: GameKind = .mahjong
    var defaultRate: Double = 0
    var grandfatheredTables: Set<UUID>?
    var pinnedTables: Set<UUID>?
    var reviewProgress: ReviewProgress?
    var milestoneProgress: MilestoneProgress?
}

@MainActor final class TableStore: ObservableObject {
    @Published private(set) var state = SavedState()
    @Published var message: String?
    private let url: URL

    init(url: URL? = nil) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.url = url ?? folder.appendingPathComponent("tables.json")
        if Launch.has("-reset") { try? FileManager.default.removeItem(at: self.url) }
        if let data = try? Data(contentsOf: self.url), let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            state = saved
            if state.grandfatheredTables == nil { state.grandfatheredTables = Set(state.tables.map(\.id)) }
        } else {
            state.grandfatheredTables = []
        }
        if Launch.has("-demo") { state = Self.demo(); state.grandfatheredTables = [] }
        if Launch.has("-milestone-demo") { state = Self.milestoneDemo() }
        if state.milestoneProgress == nil { state.milestoneProgress = MilestoneProgress(tables: state.tables) }
    }

    var current: ScoreTable? { state.tables.last { $0.closedAt == nil } }
    var active: [ScoreTable] { state.tables.reversed().filter { $0.closedAt == nil } }
    var closed: [ScoreTable] { state.tables.filter { $0.closedAt != nil }.sorted { ($0.closedAt ?? .distantPast) > ($1.closedAt ?? .distantPast) } }

    func canAddTable(players: Int = 0, premium: Bool) -> Bool {
        FreePlan.canAddTable(count: state.tables.count, players: players, premium: premium)
    }

    func showsDetails(_ table: ScoreTable, at now: Date, premium: Bool) -> Bool {
        guard let closedAt = table.closedAt else { return true }
        return FreePlan.showsHistory(closedAt: closedAt, now: now,
                                     grandfathered: state.grandfatheredTables?.contains(table.id) == true,
                                     premium: premium)
    }

    func isPinned(_ id: UUID) -> Bool { state.pinnedTables?.contains(id) == true }

    func canPin(_ id: UUID, premium: Bool) -> Bool {
        premium || isPinned(id) || (state.pinnedTables?.count ?? 0) < FreePlan.pinLimit
    }

    func togglePin(_ id: UUID, premium: Bool) {
        guard canPin(id, premium: premium), state.tables.contains(where: { $0.id == id }) else { return }
        mutate {
            var pins = $0.pinnedTables ?? []
            if pins.remove(id) == nil { pins.insert(id) }
            $0.pinnedTables = pins
        }
    }

    @discardableResult
    static func defaultName(kind: GameKind, seat: Int) -> String {
        if kind == .truco && seat < 2 { return L.t(seat == 0 ? "truco.team.us" : "truco.team.them") }
        return L.f("player.default", seat + 1)
    }

    func start(name: String, kind: GameKind, names: [String], rate: Double, premium: Bool) -> Bool {
        guard canAddTable(players: names.count, premium: premium) else { return false }
        let clean = names.map { $0.trimmingCharacters(in: .whitespaces) }.enumerated()
            .map { $1.isEmpty ? Self.defaultName(kind: kind, seat: $0) : String($1.prefix(16)) }
        var table = ScoreTable(name: name.isEmpty ? L.t("kind." + kind.rawValue) : String(name.prefix(30)), kind: kind,
                               players: clean.enumerated().map { Player(name: $1, color: $0 % 12) })
        table.rate = rate
        return mutate {
            if !premium { Self.archiveOpenTables(in: &$0) }
            $0.tables.append(table)
            $0.lastNames = clean
            $0.lastKind = kind
            $0.defaultRate = rate
        }
    }

    @discardableResult
    func addRound(_ deltas: [UUID: Int]) -> Bool {
        guard let id = current?.id else { return false }
        var ok = false
        return update(id) { ok = $0.add(deltas) } && ok
    }

    func undo() { if let id = current?.id { update(id) { $0.undo() } } }

    func close(rate: Double? = nil, onMilestones: (ScoreTable, [ScoreMilestone]) -> Void = { _, _ in }) -> Bool {
        guard let id = current?.id, let index = state.tables.firstIndex(where: { $0.id == id }) else { return false }
        let now = Launch.usageDate
        var milestones: [ScoreMilestone] = []
        let saved = mutate { state in
            if let rate {
                state.tables[index].rate = rate
                state.defaultRate = rate
            }
            state.tables[index].closedAt = now
            let completed = state.tables[index]
            milestones = state.milestoneProgress?.complete(completed) ?? []
            if let lastRound = state.tables[index].rounds.last {
                var progress = state.reviewProgress ?? ReviewProgress()
                progress.recordCompletion(on: lastRound.date)
                state.reviewProgress = progress
            }
        }
        if saved && !milestones.isEmpty { onMilestones(state.tables[index], milestones) }
        return saved
    }

    func takeReviewRequest(version: String) -> Bool {
        guard var progress = state.reviewProgress, progress.takeRequest(version: version) else { return false }
        return mutate { $0.reviewProgress = progress }
    }

    func reopen(_ id: UUID, at now: Date, premium: Bool) {
        guard let table = state.tables.first(where: { $0.id == id }),
              showsDetails(table, at: now, premium: premium) else { return }
        mutate {
            $0.tables.removeAll { $0.id == id }
            if !premium { Self.archiveOpenTables(in: &$0) }
            var reopened = table
            reopened.closedAt = nil
            $0.tables.append(reopened)
        }
    }

    func delete(_ id: UUID) {
        mutate {
            $0.tables.removeAll { $0.id == id }
            $0.pinnedTables?.remove(id)
            $0.grandfatheredTables?.remove(id)
            $0.milestoneProgress?.forgetTable(id)
        }
    }

    @discardableResult
    func importTable(_ table: ScoreTable, premium: Bool) -> Bool {
        guard canAddTable(players: table.players.count, premium: premium) else { return false }
        var imported = table
        for index in imported.rounds.indices { imported.rounds[index].imported = true }
        let saved = mutate {
            if !premium { Self.archiveOpenTables(in: &$0) }
            $0.tables.append(imported)
        }
        if saved { message = "import.done" }
        return saved
    }

    @discardableResult
    private func update(_ id: UUID, _ change: (inout ScoreTable) -> Void) -> Bool {
        mutate { s in if let i = s.tables.firstIndex(where: { $0.id == id }) { change(&s.tables[i]) } }
    }

    private static func archiveOpenTables(in state: inout SavedState) {
        for i in state.tables.indices where state.tables[i].closedAt == nil { state.tables[i].closedAt = Date() }
    }

    @discardableResult
    private func mutate(_ change: (inout SavedState) -> Void) -> Bool {
        var copy = state
        change(&copy)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(copy).write(to: url, options: .atomic)
            state = copy
            return true
        } catch {
            message = "error.storage"
            return false
        }
    }

    static func demo() -> SavedState {
        let names = L.t("demo.names").components(separatedBy: ",")
        var t = ScoreTable(name: L.t("demo.table"), kind: .mahjong,
                           players: names.prefix(4).enumerated().map { Player(name: $1, color: $0) })
        t.rate = 1
        let ids = t.players.map(\.id)
        for row in [[30, -10, -10, -10], [-8, 24, -8, -8], [48, -16, -16, -16], [-12, -12, 36, -12], [16, 34, -20, -30], [12, -8, -12, 8]] {
            t.add(Dictionary(uniqueKeysWithValues: zip(ids, row)))
        }
        var old = ScoreTable(name: L.t("demo.old"), kind: .doudizhu,
                             players: names.prefix(3).enumerated().map { Player(name: $1, color: $0) })
        let o = old.players.map(\.id)
        old.add([o[0]: 40, o[1]: -20, o[2]: -20])
        old.closedAt = Date().addingTimeInterval(-86_400 * 3)
        var past: [ScoreTable] = [old]
        for (i, rows) in [[[24, -8, -8, -8], [-16, 48, -16, -16]], [[-6, -6, 18, -6]], [[10, -30, 10, 10], [32, -8, -16, -8]]].enumerated() {
            var p = ScoreTable(name: L.t(["demo.p1", "demo.p2", "demo.p3"][i]), kind: i == 1 ? .poker : .mahjong,
                               players: names.prefix(4).enumerated().map { Player(name: $1, color: $0) })
            let ids = p.players.map(\.id)
            for r in rows { p.add(Dictionary(uniqueKeysWithValues: zip(ids, r))) }
            p.closedAt = Date().addingTimeInterval(-86_400 * Double(7 * (i + 1)))
            past.append(p)
        }
        return SavedState(tables: past + [t], lastNames: Array(names.prefix(4)), lastKind: .mahjong, defaultRate: 1)
    }

    private static func milestoneDemo() -> SavedState {
        var state = Self.demo()
        guard let active = state.tables.last else { return state }
        let ids = active.players.map(\.id)
        let history = (1...9).map { i in
            var table = ScoreTable(name: "Table \(i)", kind: active.kind, players: active.players)
            table.add(ScoreMath.splitEven(winner: ids[0], amount: 20, players: ids))
            table.closedAt = Date().addingTimeInterval(-Double(i) * 86_400)
            return table
        }
        state.tables = history + [active]
        return state
    }
}
