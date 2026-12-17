import Charts
import SwiftUI
import UIKit

struct SettlementFlow: View {
    @ObservedObject var access: StoreAccess
    @ObservedObject var store: TableStore
    var onRecordedTableClosed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var milestones: MilestoneSheet.Content?

    var body: some View {
        if let milestones {
            MilestoneSheet(content: milestones, watermark: !access.hasPro)
        } else if let table = store.current {
            SettleSheet(table: table, live: true, access: access, store: store) { content in
                if !table.rounds.isEmpty { onRecordedTableClosed() }
                if let content { milestones = content }
                else { dismiss() }
            }
        }
    }
}

struct SettleSheet: View {
    var table: ScoreTable
    var live: Bool
    @ObservedObject var access: StoreAccess
    @ObservedObject var store: TableStore
    var previewOnly = false
    var onClosed: ((MilestoneSheet.Content?) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var rateText = ""
    @State private var copied = false
    @State private var gate = PremiumGate()
    @State private var showChart = false
    @State private var maySetRate = false
    @State private var export: ReportShare?

    private var enteredRate: Double? {
        guard let value = Double(rateText.replacingOccurrences(of: ",", with: ".")),
              ScoreTable.rateRange.contains(value) else { return nil }
        return value
    }
    private var rate: Double {
        guard !previewOnly, access.hasPro || maySetRate else { return table.rate }
        return rateText.isEmpty ? 0 : enteredRate ?? table.rate
    }
    private var priced: ScoreTable { var t = table; t.rate = rate; return t }
    private var transfers: [Transfer] { ScoreMath.settle(table.totals, order: table.players.map(\.id)) }
    private func name(_ id: UUID) -> Player? { table.players.first { $0.id == id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHeader(key: "settle.title") { dismiss() }
                Text(L.f("settle.meta", table.name, table.rounds.count)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                if !previewOnly { rateRow }
                if transfers.isEmpty {
                    Text(L.t(table.totals.values.allSatisfy { $0 == 0 } ? "settle.even" : "settle.unbalanced"))
                        .font(.headline).card()
                }
                ForEach(Array(transfers.enumerated()), id: \.offset) { i, t in
                    if let from = name(t.from), let to = name(t.to) {
                        HStack(spacing: 12) {
                            Avatar(player: from)
                            Spacer()
                            VStack(spacing: 2) {
                                Text(L.t("settle.gives")).font(.caption).foregroundStyle(Palette.muted)
                                Text(rate > 0 ? L.f("money", Fmt.money(ScoreMath.money(t.amount, rate: rate))) : L.f("points", t.amount))
                                    .font(.title2.weight(.heavy).monospacedDigit())
                                    .accessibilityIdentifier("settle.amount.\(i)")
                                Text("\(from.name) → \(to.name)").font(.caption2).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Avatar(player: to)
                        }.card()
                    }
                }
                if transfers.count > 1 {
                    Text(L.f("settle.fewest", transfers.count)).font(.footnote).foregroundStyle(Palette.muted)
                }
                if !live { roundDetails }
                if !previewOnly { sharing }
            }
            .padding(20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if live {
                PrimaryButton(key: "settle.close", id: "settle.close", icon: "flag.checkered", fill: Palette.ink) {
                    var milestones: MilestoneSheet.Content?
                    let saved = store.close(rate: rate == table.rate ? nil : rate) { table, unlocked in
                        milestones = MilestoneSheet.Content(table: table, unlocked: unlocked)
                    }
                    guard saved else { return }
                    if let onClosed { onClosed(milestones) }
                    else { dismiss() }
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Palette.paper)
            }
        }
        .onAppear {
            if rateText.isEmpty, table.rate > 0 { rateText = Fmt.money(table.rate) }
        }
        .onChange(of: rateText) { _, _ in
            if maySetRate && rate != table.rate { access.usePreview(.money) }
        }
        .sheet(isPresented: $showChart) { ScoreChartSheet(table: table) }
        .reportShare($export) { access.usePreview($0) }
        .premiumGate($gate, access: access)
    }

    private var roundDetails: some View {
        DisclosureGroup(L.t("rounds.all")) {
            ForEach(Array(table.rounds.enumerated()), id: \.element.id) { i, round in
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.f("round.n", i + 1)).font(.subheadline.bold())
                    ForEach(table.players) { player in
                        HStack {
                            Text(player.name)
                            Spacer()
                            Text(Fmt.signed(round.deltas[player.id] ?? 0)).monospacedDigit()
                        }.font(.footnote)
                    }
                }.padding(.vertical, 5)
            }
        }.card()
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !table.rounds.isEmpty {
                Button {
                    gate.request(.chart, access: access) {
                        access.usePreview(.chart)
                        showChart = true
                    }
                } label: {
                    Label(L.t("pro.f.stats"), systemImage: access.hasPro ? "chart.xyaxis.line" : "lock")
                        .foregroundStyle(Palette.ink).card()
                }.buttonStyle(.plain).accessibilityIdentifier("settle.chart")
            }
            Text(L.t("share.title")).font(.headline).padding(.top, 6)
            HStack(spacing: 10) {
                Button {
                    self.share { try ReportExport.images(for: self.priced, watermark: !self.access.hasPro) }
                } label: {
                    tile(icon: "photo.fill", key: "share.image", sub: "share.image.sub", color: Palette.red)
                }.buttonStyle(.plain).accessibilityIdentifier("share.image")
                Button {
                    self.share { try ReportExport.link(for: self.priced) }
                } label: {
                    tile(icon: "link", key: "share.link", sub: "share.link.sub", color: Palette.indigo)
                }.buttonStyle(.plain).accessibilityIdentifier("share.link")
            }
            Button {
                let code = TableCode.code(for: priced)
                guard !code.isEmpty else { store.message = "error.storage"; return }
                UIPasteboard.general.string = TableCode.message(name: table.name, code: code)
                copied = true
            } label: {
                Label(L.t(copied ? "share.copied" : "share.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.felt)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("share.copy")
            VStack(spacing: 8) {
                Button {
                    gate.request(.csv, access: access) {
                        self.share { try ReportExport.csv(for: self.table) }
                    }
                } label: {
                    Label(L.t("share.csv"), systemImage: access.hasPro ? "tablecells" : "lock")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("share.csv")
                if !access.hasPro {
                    Button {
                        gate.request(.cleanReport, access: access) {
                            self.share { try ReportExport.images(for: self.priced, watermark: false, feature: .cleanReport) }
                        }
                    } label: {
                        Label(L.t("share.cleanReport"), systemImage: "lock").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("share.cleanReport")
                }
                if store.message == "error.storage" { Text(L.t("error.storage")).font(.footnote).foregroundStyle(Palette.red) }
            }.card(Palette.feltTint)
        }
    }

    private var rateRow: some View {
        HStack {
            Image(systemName: "yensign.circle.fill").foregroundStyle(Palette.gold)
            Text(L.t("settle.rate")).font(.headline)
            Spacer()
            if access.hasPro || maySetRate {
                TextField("0", text: $rateText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .font(.title3.weight(.heavy)).frame(width: 90).accessibilityIdentifier("settle.rate")
            } else {
                if rate > 0 { Text(Fmt.money(rate)).monospacedDigit() }
                Button(L.t("pro.unlock")) {
                    gate.request(.money, access: access) { maySetRate = true }
                }.font(.subheadline.weight(.bold)).accessibilityIdentifier("settle.rate.pro")
            }
        }
        .card(Palette.goldTint)
    }

    private func tile(icon: String, key: String, sub: String, color: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3).foregroundStyle(color)
                .frame(width: 44, height: 44).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Text(L.t(key)).font(.headline).foregroundStyle(Palette.ink)
            Text(L.t(sub)).font(.caption2).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }

    @MainActor private func share(_ makeReport: () throws -> ReportShare) {
        guard export == nil else { return }
        do { export = try makeReport() }
        catch { store.message = "error.storage" }
    }
}

private struct ScoreChartSheet: View {
    var table: ScoreTable
    @Environment(\.dismiss) private var dismiss

    private struct Point: Identifiable {
        var round: Int
        var score: Int
        var id: Int { round }
    }

    private func points(for player: Player) -> [Point] {
        var total = 0
        return [Point(round: 0, score: 0)] + table.rounds.enumerated().map { i, round in
            total += round.deltas[player.id] ?? 0
            return Point(round: i + 1, score: total)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeader(key: "pro.f.stats") { dismiss() }
                Chart {
                    ForEach(Array(table.players.enumerated()), id: \.element.id) { i, player in
                        ForEach(points(for: player)) { point in
                            LineMark(x: .value(L.t("share.csvRound"), point.round), y: .value(L.t("chart.score"), point.score))
                                .foregroundStyle(by: .value(L.t("new.players"), "\(i + 1) · \(player.name)"))
                        }
                    }
                }.frame(minHeight: 260).card()
                ForEach(table.ranking) { player in
                    HStack {
                        Avatar(player: player, size: 32)
                        Text(player.name).font(.headline)
                        Spacer()
                        Text(L.f("player.wins", table.wins(player.id))).font(.subheadline)
                        Text(Fmt.signed(table.total(player.id))).font(.headline.monospacedDigit())
                    }.card()
                }
            }.padding(20)
        }.background(Palette.paper.ignoresSafeArea())
    }
}

