import Compression
import CryptoKit
import Foundation


enum GameKind: String, Codable, CaseIterable, Sendable {
    case mahjong, doudizhu, poker, truco, general

    var defaultPlayers: Int {
        switch self {
        case .mahjong: return 4
        case .doudizhu: return 3
        case .poker: return 4
        case .truco: return 2
        case .general: return 4
        }
    }

    var isZeroSum: Bool { self != .general && self != .truco }

    var isRace: Bool { self == .truco }

    var targetScore: Int? { self == .truco ? 12 : nil }

    var quickScores: [Int] {
        switch self {
        case .mahjong: return [8, 16, 24, 32, 48, 64]
        case .doudizhu: return [2, 4, 8, 16, 32, 64]
        case .truco: return [1, 3, 6, 9, 12]
        default: return [5, 10, 20, 50, 100, 200]
        }
    }
}

struct Player: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var color: Int
}

struct Round: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var deltas: [UUID: Int]
    var date = Date()
    var imported: Bool? = nil

    var sum: Int { deltas.values.reduce(0, +) }
}

struct Transfer: Equatable, Sendable {
    var from: UUID
    var to: UUID
    var amount: Int
}

struct ScoreTable: Codable, Equatable, Identifiable, Sendable {
    static let scoreRange = -999_999_999...999_999_999
    static let rateRange = 0.0...1_000_000.0
    var id = UUID()
    var name: String
    var kind: GameKind
    var players: [Player]
    var rounds: [Round] = []
    var rate: Double = 0
    var createdAt = Date()
    var closedAt: Date? = nil


    func total(_ player: UUID) -> Int { rounds.reduce(0) { $0 + ($1.deltas[player] ?? 0) } }

    var totals: [UUID: Int] { Dictionary(uniqueKeysWithValues: players.map { ($0.id, total($0.id)) }) }

    var ranking: [Player] {
        let t = totals
        return players.enumerated().sorted { a, b in
            let x = t[a.element.id] ?? 0, y = t[b.element.id] ?? 0
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    func wins(_ player: UUID) -> Int { rounds.filter { ($0.deltas[player] ?? 0) > 0 }.count }


    @discardableResult
    mutating func add(_ deltas: [UUID: Int], date: Date = Date()) -> Bool {
        let known = Set(players.map(\.id))
        guard !deltas.isEmpty, Set(deltas.keys).isSubset(of: known),
              deltas.values.allSatisfy(Self.scoreRange.contains),
              deltas.values.contains(where: { $0 != 0 }) else { return false }
        if kind.isZeroSum && deltas.values.reduce(0, +) != 0 { return false }
        rounds.append(Round(deltas: deltas, date: date))
        return true
    }

    @discardableResult
    mutating func undo() -> Round? { rounds.popLast() }
}

enum ScoreReport {
    static let standardWidth = 390
    static let wideDetailWidth = 520

    struct Detail: Equatable {
        var rounds: Range<Int>
        var seats: Range<Int>
    }

    struct Page: Equatable {
        var showsSummary: Bool
        var detail: Detail? = nil
    }

    static func pages(rounds: Int, seats: Int) -> [Page] {
        if rounds == 0 { return [Page(showsSummary: true)] }
        if rounds <= 20 && seats <= 4 {
            return [Page(showsSummary: true, detail: Detail(rounds: 0..<rounds, seats: 0..<seats))]
        }
        let details = stride(from: 0, to: rounds, by: 25).flatMap { firstRound in
            stride(from: 0, to: seats, by: 6).map { firstSeat in
                Detail(rounds: firstRound..<min(firstRound + 25, rounds), seats: firstSeat..<min(firstSeat + 6, seats))
            }
        }
        return [Page(showsSummary: true)] + details.map { Page(showsSummary: false, detail: $0) }
    }

    static func csv(for table: ScoreTable, heading: String) -> String {
        func quote(_ value: String) -> String {
            let dangerous = value.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) } ?? false
            let text = dangerous ? "'" + value : value
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let header = ([heading] + table.players.map(\.name)).map(quote).joined(separator: ",")
        let rows = table.rounds.enumerated().map { index, round in
            ([String(index + 1)] + table.players.map { String(round.deltas[$0.id] ?? 0) }).joined(separator: ",")
        }
        return "\u{FEFF}" + ([header] + rows).joined(separator: "\r\n") + "\r\n"
    }
}

enum ScoreMath {
    static func autofill(_ entries: [UUID: Int?], players: [UUID]) -> [UUID: Int] {
        let missing = players.filter { entries[$0] == nil || entries[$0]! == nil }
        var out: [UUID: Int] = [:]
        for p in players { out[p] = (entries[p] ?? nil) ?? 0 }
        if missing.count == 1 {
            out[missing[0]] = -players.filter { $0 != missing[0] }.reduce(0) { $0 + (out[$1] ?? 0) }
        }
        return out
    }

    static func splitEven(winner: UUID, amount: Int, players: [UUID]) -> [UUID: Int] {
        let losers = players.filter { $0 != winner }
        guard !losers.isEmpty, amount != 0 else { return [:] }
        var out: [UUID: Int] = [winner: amount]
        let base = amount / losers.count, extra = abs(amount % losers.count)
        let step = amount >= 0 ? 1 : -1
        for (i, p) in losers.enumerated() {
            out[p] = -(base + (i < extra ? step : 0))
        }
        return out
    }

    static func settle(_ totals: [UUID: Int], order: [UUID]) -> [Transfer] {
        let players = order.filter { (totals[$0] ?? 0) != 0 }
        let balances = players.map { totals[$0] ?? 0 }
        guard (2...12).contains(players.count), balances.reduce(0, +) == 0 else { return [] }
        let count = 1 << players.count
        var sums = Array(repeating: 0, count: count)
        var groups = sums
        var previous = sums
        for mask in 1..<count {
            let first = mask.trailingZeroBitCount
            sums[mask] = sums[mask ^ (1 << first)] + balances[first]
            var remaining = mask
            while remaining != 0 {
                let subset = mask ^ (1 << remaining.trailingZeroBitCount)
                if groups[subset] >= groups[previous[mask]] { previous[mask] = subset }
                remaining &= remaining - 1
            }
            groups[mask] = groups[previous[mask]] + (sums[mask] == 0 ? 1 : 0)
        }
        var mask = count - 1, group = mask
        var transfers: [Transfer] = []
        while mask != 0 {
            mask = previous[mask]
            if sums[mask] == 0 {
                transfers += settleGroup(totals, order: players.indices.filter { (group ^ mask) & (1 << $0) != 0 }.map { players[$0] })
                group = mask
            }
        }
        return transfers
    }

    private static func settleGroup(_ totals: [UUID: Int], order: [UUID]) -> [Transfer] {
        var debtors = order.compactMap { id -> (UUID, Int)? in
            let v = totals[id] ?? 0; return v < 0 ? (id, -v) : nil
        }
        var creditors = order.compactMap { id -> (UUID, Int)? in
            let v = totals[id] ?? 0; return v > 0 ? (id, v) : nil
        }
        var out: [Transfer] = []
        while !debtors.isEmpty, !creditors.isEmpty {
            debtors.sort { $0.1 > $1.1 }
            creditors.sort { $0.1 > $1.1 }
            let pay = min(debtors[0].1, creditors[0].1)
            out.append(Transfer(from: debtors[0].0, to: creditors[0].0, amount: pay))
            debtors[0].1 -= pay
            creditors[0].1 -= pay
            debtors.removeAll { $0.1 == 0 }
            creditors.removeAll { $0.1 == 0 }
        }
        return out
    }

    static func money(_ points: Int, rate: Double) -> Double {
        (Double(points) * rate * 100).rounded() / 100
    }
}

enum TableCode {
    static let marker = "#SCORE1#"
    static let sharePage = "https://hgsldswk-alt.github.io/score-support/j.html"
    static let appScheme = "scorekeep"
    static let maximumQRBytes = 900
    private static let maximumJSONBytes = 2_000_000
    private static let maximumCodeBytes = (maximumJSONBytes * 4 + 2) / 3

    struct ScanLink {
        var url: URL
        var reference: String? = nil
    }

    private struct Payload: Codable {
        var v: Int
        var n: String
        var k: String
        var p: [String]
        var c: [Int]
        var r: [[Int]]
        var m: Double
    }

    static func code(for table: ScoreTable) -> String {
        let ids = table.players.map(\.id)
        let payload = Payload(v: 1, n: table.name, k: table.kind.rawValue,
                              p: table.players.map(\.name), c: table.players.map(\.color),
                              r: table.rounds.map { r in ids.map { r.deltas[$0] ?? 0 } }, m: table.rate)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let json = try? encoder.encode(payload), json.count <= maximumJSONBytes else { return "" }
        if let packed = try? (json as NSData).compressed(using: .zlib) as Data, packed.count < json.count {
            return base64url(packed)
        }
        return base64url(json)
    }

    static func link(for table: ScoreTable) -> String { link(for: code(for: table)) }

    static func link(for code: String) -> String {
        let reference = scanLink(for: code)?.reference
        return sharePage + (reference.map { "?ref=" + $0 } ?? "") + "#" + code
    }

    static func scanLink(for code: String) -> ScanLink? {
        guard !code.isEmpty else { return nil }
        let scanBase = sharePage + "?scan=1#"
        if scanBase.utf8.count + code.utf8.count <= maximumQRBytes, let url = URL(string: scanBase + code) {
            return ScanLink(url: url)
        }

        let reference = SHA256.hash(data: Data(code.utf8)).prefix(6).map { String(format: "%02X", $0) }.joined()
        guard let url = URL(string: sharePage + "#ref-" + reference) else { return nil }
        return ScanLink(url: url, reference: reference)
    }

    static func incomingCode(from url: URL) -> String? {
        let appLink = url.scheme == appScheme && url.host == "j" && url.path.isEmpty
        let webLink = url.scheme == "https" && url.host == "hgsldswk-alt.github.io" && url.path == "/score-support/j.html"
        guard appLink || webLink, let code = url.fragment, !code.isEmpty, !code.hasPrefix("ref-") else { return nil }
        return code
    }

    static func message(for table: ScoreTable) -> String { message(name: table.name, code: code(for: table)) }

    static func message(name: String, code: String) -> String { "\(name) \(marker)\(code)#" }

    static func decode(_ text: String) -> ScoreTable? {
        guard text.utf8.count <= maximumCodeBytes + 1024 else { return nil }
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = raw.range(of: marker) {
            raw = String(raw[r.upperBound...].split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        } else if raw.contains("://") {
            guard let url = URL(string: raw), let code = incomingCode(from: url) else { return nil }
            raw = code
        }
        guard !raw.isEmpty, raw.utf8.count <= maximumCodeBytes, let packed = fromBase64url(raw),
              let p = payload(from: packed),
              p.v == 1, (2...12).contains(p.p.count), p.c.count == p.p.count,
               let kind = GameKind(rawValue: p.k), ScoreTable.rateRange.contains(p.m),
               p.r.allSatisfy({ row in
                   row.count == p.p.count && row.allSatisfy(ScoreTable.scoreRange.contains)
                       && (!kind.isZeroSum || row.reduce(0, +) == 0)
               }) else { return nil }
        let players = zip(p.p, p.c).map { Player(name: String($0.prefix(16)), color: max(0, min($1, 11))) }
        var table = ScoreTable(name: String(p.n.prefix(30)), kind: kind, players: players, rate: p.m)
        table.rounds = p.r.map { row in Round(deltas: Dictionary(uniqueKeysWithValues: zip(players.map(\.id), row))) }
        return table
    }

    private static func payload(from packed: Data) -> Payload? {
        guard !packed.isEmpty, packed.count <= maximumJSONBytes else { return nil }
        let decoder = JSONDecoder()
        if packed.first == 123, let payload = try? decoder.decode(Payload.self, from: packed) { return payload }
        let capacity = maximumJSONBytes + 1
        var json = Data(count: capacity)
        let length = json.withUnsafeMutableBytes { destination in
            packed.withUnsafeBytes { source in
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          source.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard (1...maximumJSONBytes).contains(length) else { return nil }
        return try? decoder.decode(Payload.self, from: json.prefix(length))
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func fromBase64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}


struct LeaderRow: Equatable, Sendable {
    var name: String
    var played: Int
    var wins: Int
    var points: Int
}

enum Leaderboard {
    static func rows(_ tables: [ScoreTable]) -> [LeaderRow] {
        var order: [String] = []
        var rows: [String: LeaderRow] = [:]
        for table in tables where !table.rounds.isEmpty {
            let totals = table.totals
            let best = totals.values.max() ?? 0
            let leaders = table.players.filter { totals[$0.id] == best }
            for player in table.players {
                let shown = player.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !shown.isEmpty else { continue }
                let key = shown.lowercased()
                if rows[key] == nil { rows[key] = LeaderRow(name: shown, played: 0, wins: 0, points: 0); order.append(key) }
                rows[key]!.played += 1
                rows[key]!.points += totals[player.id] ?? 0
                if best > 0 && leaders.count == 1 && leaders[0].id == player.id { rows[key]!.wins += 1 }
            }
        }
        return order.compactMap { rows[$0] }.enumerated().sorted { a, b in
            if a.element.wins != b.element.wins { return a.element.wins > b.element.wins }
            if a.element.points != b.element.points { return a.element.points > b.element.points }
            return a.offset < b.offset
        }.map(\.element)
    }
}

enum RaceStage: Equatable, Sendable { case normal, handOfEleven, ironHand }

extension ScoreTable {
    var raceStage: RaceStage {
        guard let target = kind.targetScore else { return .normal }
        let values = players.map { total($0.id) }
        guard !values.contains(where: { $0 >= target }) else { return .normal }
        switch values.filter({ $0 == target - 1 }).count {
        case 0: return .normal
        case 1: return .handOfEleven
        default: return .ironHand
        }
    }

    var quickScores: [Int] { raceStage == .normal ? kind.quickScores : [1, 3] }
}
