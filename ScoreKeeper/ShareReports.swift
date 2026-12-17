import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ReportShare: Identifiable {
    enum Content {
        case image(UIImage)
        case pages([URL])
        case link(URL)
        case csv(URL)
    }

    let id = UUID()
    var content: Content
    var feature: PremiumFeature? = nil

    func cleanUp() {
        switch content {
        case let .pages(files):
            for file in files { try? FileManager.default.removeItem(at: file) }
        case let .csv(file): try? FileManager.default.removeItem(at: file)
        case .image, .link: break
        }
    }

    @MainActor func makeActivity() -> UIActivityViewController {
        switch content {
        case let .image(image): return UIActivityViewController(activityItems: [image], applicationActivities: nil)
        case let .link(url), let .csv(url): return UIActivityViewController(activityItems: [url], applicationActivities: nil)
        case let .pages(files):
            let providers = files.map { file in
                let provider = NSItemProvider()
                provider.suggestedName = file.lastPathComponent
                provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { complete in
                    complete(file, false, nil)
                    return nil
                }
                return provider
            }
            return UIActivityViewController(activityItemsConfiguration: UIActivityItemsConfiguration(itemProviders: providers))
        }
    }
}

extension View {
    func reportShare(_ report: Binding<ReportShare?>, onComplete: @escaping (PremiumFeature) -> Void = { _ in }) -> some View {
        background {
            ActivityPresenter(report: report, onComplete: onComplete)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct ActivityPresenter: UIViewControllerRepresentable {
    @Binding var report: ReportShare?
    var onComplete: (PremiumFeature) -> Void

    final class Coordinator {
        var presentedID: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ anchor: UIViewController, context: Context) {
        guard let report, context.coordinator.presentedID != report.id else { return }
        context.coordinator.presentedID = report.id
        Task { @MainActor in
            guard self.report?.id == report.id else { return }
            let presenter = await self.presenter(above: anchor)
            guard self.report?.id == report.id else { return }
            guard let presenter else {
                report.cleanUp()
                self.report = nil
                return
            }
            let activity = report.makeActivity()
            activity.view.accessibilityIdentifier = "system.share"
            activity.popoverPresentationController?.sourceView = presenter.view
            activity.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            activity.completionWithItemsHandler = { _, completed, _, _ in
                Task { @MainActor in
                    if completed, let feature = report.feature { self.onComplete(feature) }
                    report.cleanUp()
                    if self.report?.id == report.id { self.report = nil }
                }
            }
            presenter.present(activity, animated: true)
        }
    }

    @MainActor private func presenter(above anchor: UIViewController) async -> UIViewController? {
        for _ in 0..<10 {
            if var top = anchor.viewIfLoaded?.window?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                if top.viewIfLoaded?.window != nil, !(top is UIAlertController),
                   !top.isBeingPresented, !top.isBeingDismissed { return top }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}

enum ReportExport {
    @MainActor static func images(for table: ScoreTable, watermark: Bool, feature: PremiumFeature? = nil) throws -> ReportShare {
        let pages = ScoreReport.pages(rounds: table.rounds.count, seats: table.players.count)
        let footer = CardScan(table: table, watermark: watermark)
        if pages.count == 1 {
            let card = ResultCard(table: table, page: pages[0], number: 1, count: 1, footer: footer)
            let image = try renderedImage(card, width: ScoreReport.standardWidth)
            return ReportShare(content: .image(image), feature: feature)
        }
        var files: [URL] = []
        let name = "scores-\(UUID().uuidString)"
        do {
            for (index, page) in pages.enumerated() {
                let file = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(name)-\(index + 1).png")
                try autoreleasepool {
                    let card = ResultCard(table: table, page: page, number: index + 1, count: pages.count, footer: footer)
                    let width = (page.detail?.seats.count ?? 0) > 4 ? ScoreReport.wideDetailWidth : ScoreReport.standardWidth
                    let image = try renderedImage(card, width: width)
                    guard let png = image.pngData() else { throw ScoreError.storage }
                    try png.write(to: file, options: .atomic)
                }
                files.append(file)
            }
        } catch {
            for file in files { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        return ReportShare(content: .pages(files), feature: feature)
    }

    @MainActor static func milestone(_ milestone: ScoreMilestone, table: ScoreTable, footer: CardScan) throws -> ReportShare {
        let image = try renderedImage(MilestoneCard(milestone: milestone, table: table, footer: footer), width: ScoreReport.standardWidth)
        return ReportShare(content: .image(image))
    }

    static func link(for table: ScoreTable) throws -> ReportShare {
        let code = TableCode.code(for: table)
        guard !code.isEmpty, let url = URL(string: TableCode.link(for: code)) else { throw ScoreError.storage }
        return ReportShare(content: .link(url))
    }

    static func csv(for table: ScoreTable) throws -> ReportShare {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("scores-\(UUID().uuidString).csv")
        try ScoreReport.csv(for: table, heading: L.t("share.csvRound")).write(to: file, atomically: true, encoding: .utf8)
        return ReportShare(content: .csv(file), feature: .csv)
    }

    @MainActor private static func renderedImage(_ card: some View, width: Int) throws -> UIImage {
        let renderer = ImageRenderer(content: card.frame(width: CGFloat(width)).environment(\.colorScheme, .light))
        renderer.scale = 3
        guard let image = renderer.uiImage else { throw ScoreError.storage }
        return image
    }
}

struct CardScan: View {
    var watermark: Bool
    private let scan: TableCode.ScanLink?
    private let qr: CGImage?
    private let storeQR: CGImage?

    init(table: ScoreTable, watermark: Bool) {
        self.watermark = watermark
        let scan = TableCode.scanLink(for: TableCode.code(for: table))
        self.scan = scan
        self.qr = scan.flatMap { ShareQR.image(for: $0.url, scale: 5) }
        self.storeQR = self.qr == nil ? Self.downloadQR() : nil
    }

    private static func downloadQR() -> CGImage? {
        let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String ?? ""
        return ShareQR.storeURL(id).flatMap { ShareQR.image(for: $0) }
    }

    var body: some View {
        HStack(spacing: 12) {
            if let image = qr ?? storeQR {
                Image(decorative: image, scale: 1).interpolation(.none).resizable()
                    .frame(width: qr == nil ? 100 : 192, height: qr == nil ? 100 : 192)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(L.t(qr == nil ? "card.download" : scan?.reference == nil ? "card.scan" : "card.scanReference"))
                    .font(.footnote.weight(.semibold))
                if let reference = scan?.reference, qr != nil {
                    Text(reference).font(.caption.monospaced())
                }
                Text(L.t("card.tags")).font(.caption).foregroundStyle(Palette.felt)
                if watermark { Text(L.t("card.watermark")).font(.caption2).foregroundStyle(Palette.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ResultCard: View {
    var table: ScoreTable
    var page: ScoreReport.Page
    var number: Int
    var count: Int
    var footer: CardScan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if page.showsSummary { summary }
            if let detail = page.detail { rounds(detail) }
            if page.showsSummary { footer }
            else if footer.watermark {
                Text(L.t("card.watermark")).font(.caption2).foregroundStyle(Palette.muted)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .background(Palette.paper)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(table.name).font(.title2.weight(.heavy))
                if page.showsSummary {
                    Text(L.f("card.meta", table.rounds.count, table.createdAt.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption).opacity(0.85)
                }
                if count > 1 { Text(L.f("card.page", number, count)).font(.caption.weight(.semibold)) }
            }
            Spacer()
            Chips(size: 26).accessibilityHidden(true)
        }
        .foregroundStyle(.white).padding(16)
        .background(TableTheme.felt.gradient, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var summary: some View {
        let totals = table.totals
        let transfers = ScoreMath.settle(totals, order: table.players.map(\.id))
        ForEach(Array(table.ranking.enumerated()), id: \.element.id) { rank, p in
            let v = totals[p.id] ?? 0
            HStack(spacing: 10) {
                Text(["🥇", "🥈", "🥉"].indices.contains(rank) ? ["🥇", "🥈", "🥉"][rank] : "  ").font(.title3)
                Avatar(player: p, size: 32)
                Text(p.name).font(.headline)
                Spacer()
                Text(Fmt.signed(v)).font(.title2.weight(.heavy).monospacedDigit()).foregroundStyle(Palette.score(v))
            }
        }
        if !transfers.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L.t("settle.title")).font(.subheadline.weight(.bold))
                ForEach(Array(transfers.enumerated()), id: \.offset) { _, t in
                    let from = table.players.first { $0.id == t.from }?.name ?? ""
                    let to = table.players.first { $0.id == t.to }?.name ?? ""
                    Text("\(from) → \(to)  " + (table.rate > 0 ? L.f("money", Fmt.money(ScoreMath.money(t.amount, rate: table.rate))) : L.f("points", t.amount)))
                        .font(.subheadline.monospacedDigit())
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.goldTint, in: RoundedRectangle(cornerRadius: 14))
        } else if totals.values.contains(where: { $0 != 0 }) {
            Text(L.t("settle.unbalanced")).font(.footnote)
        }
    }

    private func rounds(_ detail: ScoreReport.Detail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("rounds.all")).font(.subheadline.bold())
            if table.players.count > detail.seats.count {
                Text(L.f("card.seats", detail.seats.lowerBound + 1, detail.seats.upperBound, table.players.count))
                    .font(.caption).foregroundStyle(Palette.muted)
            }
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Text("#").frame(width: 36)
                    ForEach(detail.seats, id: \.self) { i in
                        Text(table.players[i].name).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                    }
                }.font(.caption.weight(.bold))
                ForEach(detail.rounds, id: \.self) { index in
                    GridRow {
                        Text(String(index + 1)).foregroundStyle(Palette.muted).frame(width: 36)
                        ForEach(detail.seats, id: \.self) { i in
                            let score = table.rounds[index].deltas[table.players[i].id] ?? 0
                            Text(Fmt.signed(score)).lineLimit(1).minimumScaleFactor(0.65)
                                .foregroundStyle(score == 0 ? Palette.muted : Palette.score(score))
                                .frame(maxWidth: .infinity)
                        }
                    }.font(.system(size: 12, weight: .medium, design: .monospaced))
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
