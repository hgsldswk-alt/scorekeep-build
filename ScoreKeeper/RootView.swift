import Combine
import StoreKit
import SwiftUI

@main struct ScoreKeeperApp: App {
    @StateObject private var store = TableStore()
    @StateObject private var access = StoreAccess()

    var body: some Scene {
        WindowGroup {
            RootView(store: store, access: access)
                .task { await access.run() }
        }
    }
}

enum Sheet: String, Identifiable {
    case record, settle, newTable, history, settings, paywall, reminders
    var id: String { rawValue }
}

struct RootView: View {
    @ObservedObject var store: TableStore
    @ObservedObject var access: StoreAccess
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @AppStorage("tableTheme") private var tableTheme = TableTheme.felt
    @State private var sheet: Sheet?
    @State private var showWelcome = false
    @State private var ready = false
    @State private var incomingCode: String?
    @State private var reviewPending = false

    var body: some View {
        Group {
            if ready && !showWelcome { main }
            else { Palette.paper.ignoresSafeArea().overlay(ProgressView()) }
        }
        .tint(tableTheme.color)
        .onChange(of: access.startupComplete, initial: true) { _, complete in
            guard complete, !ready else { return }
            if let link = Launch.value("-incoming-link"), let url = URL(string: link) { openShareURL(url) }
            showWelcome = incomingCode == nil && access.takeWelcome(hasExistingTables: !store.state.tables.isEmpty)
            ready = true
            if !showWelcome {
                if let scene = Launch.value("-scene") { sheet = Sheet(rawValue: scene) }
                openIncomingCode()
            }
        }
        .onOpenURL(perform: openShareURL)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && access.startupComplete { Task { await access.refresh() } }
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in access.updateClock() }
        .fullScreenCover(isPresented: $showWelcome, onDismiss: openIncomingCode) {
            Paywall(access: access, welcome: true)
        }
        .sheet(item: $sheet, onDismiss: {
            openIncomingCode()
            if reviewPending, !Launch.testing, scenePhase == .active, sheet == nil, !showWelcome, store.message == nil {
                reviewPending = false
                if store.takeReviewRequest(version: Launch.version) { requestReview() }
            }
        }) { which in
            switch which {
            case .record:
                if let table = store.current { RecordSheet(table: table) { store.addRound($0) } }
            case .settle:
                SettlementFlow(access: access, store: store) { self.reviewPending = true }
            case .newTable: NewTableSheet(store: store, access: access)
            case .history: HistorySheet(store: store, access: access)
            case .settings: SettingsSheet(access: access)
            case .paywall: Paywall(access: access)
            case .reminders: ReminderSheet(access: access)
            }
        }
    }

    private var main: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let table = store.current {
                        TableBoard(table: table, theme: tableTheme) { player, score in
                            store.addRound(table.kind.isRace ? [player: score] : ScoreMath.splitEven(winner: player, amount: score, players: table.players.map(\.id)))
                        }
                        if table.kind.isRace, !table.rounds.isEmpty {
                            Button { store.undo() } label: {
                                Label(L.t("round.undo"), systemImage: "arrow.uturn.backward")
                                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain).foregroundStyle(Palette.ink)
                            .accessibilityIdentifier("race.undo")
                        }
                    } else {
                        StartBoard(store: store, theme: tableTheme, onNew: openNewTable)
                    }
                    if let message = store.message {
                        Text(L.t(message)).font(.footnote.weight(.semibold)).foregroundStyle(Palette.felt)
                            .accessibilityIdentifier("store.message")
                            .task { try? await Task.sleep(for: .seconds(3)); store.message = nil }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 120)
            }
            .background(Palette.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { bottomBar }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sheet = .history } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityIdentifier("open.history").accessibilityLabel(L.t("history"))
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PasteButton(payloadType: String.self) { strings in
                        if let text = strings.first { Task { @MainActor in importCode(text) } }
                    }
                    .labelStyle(.iconOnly).tint(tableTheme.color)
                    .accessibilityIdentifier("import.paste")
                    Menu {
                        if store.current?.rounds.isEmpty == false {
                            Button(role: .destructive) { store.undo() } label: {
                                Label(L.t("round.undo"), systemImage: "arrow.uturn.backward")
                            }.accessibilityIdentifier("menu.undo")
                        }
                        Button { sheet = .reminders } label: { Label(L.t("settings.reminders"), systemImage: "bell") }
                            .accessibilityIdentifier("menu.reminders")
                        Button { sheet = .settings } label: { Label(L.t("settings"), systemImage: "gearshape") }
                            .accessibilityIdentifier("menu.settings")
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityIdentifier("open.menu").accessibilityLabel(L.t("more"))
                    if store.current != nil {
                        Button(action: openNewTable) { Image(systemName: "plus") }
                            .accessibilityIdentifier("table.new.active").accessibilityLabel(L.t("table.new"))
                    }
                }
            }
            .tint(tableTheme.color)
        }
    }

    private func openNewTable() {
        sheet = store.canAddTable(premium: access.hasPro) ? .newTable : .paywall
    }

    private func openIncomingCode() {
        guard ready, !showWelcome, sheet == nil, let code = incomingCode else { return }
        incomingCode = nil
        importCode(code)
    }

    private func openShareURL(_ url: URL) {
        guard let code = TableCode.incomingCode(from: url) else { return }
        incomingCode = code
        if showWelcome { showWelcome = false }
        else { openIncomingCode() }
    }

    private func importCode(_ code: String) {
        guard let table = TableCode.decode(code) else { store.message = "import.bad"; return }
        guard store.canAddTable(players: table.players.count, premium: access.hasPro) else { sheet = .paywall; return }
        store.importTable(table, premium: access.hasPro)
    }

    @ViewBuilder private var bottomBar: some View {
        if store.current != nil {
            HStack(spacing: 10) {
                PrimaryButton(key: "round.record", id: "round.record", icon: "plus.circle.fill", fill: tableTheme.color) { sheet = .record }
                    .frame(maxWidth: .infinity)
                SecondaryButton(key: "settle", id: "settle.open", icon: "checkmark.seal") { sheet = .settle }
                    .frame(width: 128)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
            .background(Palette.paper.opacity(0.96))
        }
    }
}

struct TableBoard: View {
    var table: ScoreTable
    var theme: TableTheme
    var recordWinner: (UUID, Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(table.name).font(.title2.weight(.heavy)).accessibilityIdentifier("table.name")
                Text(L.f("table.meta", L.t("kind." + table.kind.rawValue), table.players.count, table.rounds.count + 1))
                    .font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
            }
            if table.raceStage != .normal {
                Label(L.t(table.raceStage == .ironHand ? "race.ironHand" : "race.handOfEleven"), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.red)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("race.stage")
            }
            hero
            TableTools(players: table.players)
            let totals = table.totals
            ForEach(Array(table.ranking.enumerated()), id: \.element.id) { rank, player in
                let total = totals[player.id] ?? 0
                HStack(spacing: 12) {
                    Avatar(player: player)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(player.name).font(.headline)
                            if rank == 0 && total > 0 {
                                Text(L.t("rank.first")).font(.caption2.weight(.bold)).foregroundStyle(Palette.gold)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Palette.goldTint, in: Capsule())
                            }
                        }
                        if let target = table.kind.targetScore {
                            Text(total >= target ? L.t("race.won") : L.f("race.progress", total, target))
                                .font(.caption.weight(total >= target ? .bold : .regular))
                                .foregroundStyle(total >= target ? Palette.gold : Palette.muted)
                                .accessibilityIdentifier("race.progress.\(rank)")
                        } else {
                            Text(L.f("player.wins", table.wins(player.id))).font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer()
                    Text(Fmt.signed(total)).font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundStyle(Palette.score(total)).monospacedDigit()
                        .accessibilityIdentifier("total.\(rank)")
                    if table.kind.isZeroSum || table.kind.isRace {
                        Menu {
                            ForEach(table.quickScores, id: \.self) { score in
                                Button(Fmt.signed(score)) { recordWinner(player.id, score) }
                                    .accessibilityIdentifier("quick.score.\(score)")
                            }
                        } label: {
                            Image(systemName: "plus.circle").font(.title2).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(L.f("record.quickWinner", player.name))
                        .accessibilityIdentifier("quick.winner.\(rank)")
                    }
                }
                .card()
            }
            if !table.rounds.isEmpty {
                Text(L.t("rounds.recent")).font(.subheadline.weight(.bold)).foregroundStyle(Palette.muted).padding(.top, 6)
                VStack(spacing: 0) {
                    ForEach(Array(table.rounds.enumerated().reversed().prefix(5)), id: \.element.id) { index, round in
                        HStack {
                            Text(L.f("round.n", index + 1)).font(.caption.weight(.bold)).foregroundStyle(Palette.muted)
                                .frame(width: 52, alignment: .leading)
                            ForEach(table.players) { p in
                                let v = round.deltas[p.id] ?? 0
                                Text(Fmt.signed(v)).font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(v == 0 ? Palette.muted : Palette.score(v)).frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
                .card()
            }
        }
    }

    private var hero: some View {
        let leader = table.ranking.first
        let lead = leader.map { table.total($0.id) } ?? 0
        return ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t(lead > 0 ? "hero.leading" : "hero.even")).font(.subheadline).opacity(0.85)
                Text(lead > 0 ? "\(leader?.name ?? "")  \(Fmt.signed(lead))" : L.t("hero.start"))
                    .font(.system(size: 32, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(table.rate > 0 ? L.f("hero.rounds.rate", table.rounds.count, Fmt.money(table.rate)) : L.f("hero.rounds", table.rounds.count))
                    .font(.footnote).opacity(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Chips()
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(theme.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: theme.color.opacity(0.22), radius: 10, y: 6)
    }
}

struct StartBoard: View {
    @ObservedObject var store: TableStore
    var theme: TableTheme
    var onNew: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("app.title")).font(.largeTitle.weight(.heavy)).padding(.top, 8)
            VStack(alignment: .leading, spacing: 10) {
                Chips(size: 34)
                Text(L.t("start.title")).font(.title3.bold())
                Text(L.t("start.body")).font(.subheadline).opacity(0.9)
                Button(action: onNew) {
                    Text(L.t("table.new")).font(.headline).foregroundStyle(theme.color)
                        .frame(maxWidth: .infinity, minHeight: 50).background(.white, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).accessibilityIdentifier("table.new")
            }
            .foregroundStyle(.white).padding(18)
            .background(theme.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            HStack(spacing: 10) {
                tip("square.and.arrow.up", "start.tip.share", Palette.red)
                tip("doc.on.clipboard", "start.tip.paste", Palette.indigo)
            }
        }
    }

    private func tip(_ icon: String, _ key: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.headline).foregroundStyle(color)
                .frame(width: 36, height: 36).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            Text(L.t(key)).font(.footnote).foregroundStyle(Palette.ink)
        }.card()
    }
}
