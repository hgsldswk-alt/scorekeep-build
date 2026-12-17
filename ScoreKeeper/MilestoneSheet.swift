import SwiftUI

struct MilestoneSheet: View {
    struct Content {
        var table: ScoreTable
        var unlocked: [ScoreMilestone]
    }

    var content: Content
    var watermark: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var export: ReportShare?
    @State private var exportFailed = false

    var body: some View {
        let footer = CardScan(table: content.table, watermark: watermark)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHeader(key: "milestone.title") { self.dismiss() }
                ForEach(content.unlocked, id: \.key) { milestone in
                    MilestoneCard(milestone: milestone, table: self.content.table, footer: footer)
                    PrimaryButton(key: "milestone.share", id: "\(milestone.key).share", icon: "square.and.arrow.up") {
                        self.share(milestone, footer: footer)
                    }
                }
                if exportFailed { Text(L.t("error.storage")).font(.footnote).foregroundStyle(Palette.red) }
            }
            .padding(20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .reportShare($export)
    }

    @MainActor private func share(_ milestone: ScoreMilestone, footer: CardScan) {
        guard export == nil else { return }
        exportFailed = false
        do { export = try ReportExport.milestone(milestone, table: content.table, footer: footer) }
        catch { exportFailed = true }
    }
}

struct MilestoneCard: View {
    var milestone: ScoreMilestone
    var table: ScoreTable
    var footer: CardScan

    private var highlight: String {
        switch milestone {
        case .tenthTable: return "10"
        case let .roundRecord(_, points, _): return Fmt.signed(points)
        }
    }

    private var detail: String {
        switch milestone {
        case .tenthTable: return table.name
        case let .roundRecord(player, _, round): return "\(player) · \(L.f("round.n", round))"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.t(milestone.key)).font(.headline).accessibilityIdentifier(milestone.key)
                    Text(highlight).font(.system(size: 44, weight: .heavy, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(detail).font(.subheadline.weight(.medium))
                }
                Spacer(minLength: 0)
                Chips(size: 26).accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(TableTheme.felt.gradient, in: RoundedRectangle(cornerRadius: 16))
            footer
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(TableTheme.felt.gradient, lineWidth: 2))
        .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
    }
}
