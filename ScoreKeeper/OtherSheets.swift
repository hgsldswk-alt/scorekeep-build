import SwiftUI

struct NewTableSheet: View {
    @ObservedObject var store: TableStore
    @ObservedObject var access: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @State private var kind: GameKind
    @State private var names: [String]
    @State private var title = ""
    @State private var showPaywall = false

    init(store: TableStore, access: StoreAccess) {
        self.store = store
        self.access = access
        let kind = store.state.lastKind
        _kind = State(initialValue: kind)
        var names = access.hasPro ? store.state.lastNames : Array(store.state.lastNames.prefix(FreePlan.playerLimit))
        while names.count < kind.defaultPlayers { names.append("") }
        _names = State(initialValue: names)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHeader(key: "table.new") { dismiss() }
                Text(L.t("new.kind")).font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(GameKind.allCases, id: \.self) { k in
                        Button { pick(k) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: k.icon).font(.headline).foregroundStyle(k.tint)
                                    .frame(width: 36, height: 36).background(k.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L.t("kind." + k.rawValue)).font(.subheadline.weight(.bold)).foregroundStyle(Palette.ink)
                                    Text(L.t(k.isZeroSum ? "kind.zeroSum" : (k.isRace ? "kind.race" : "kind.free"))).font(.caption2).foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10).frame(minHeight: 60)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(kind == k ? k.tint : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityIdentifier("kind.\(k.rawValue)")
                    }
                }
                HStack {
                    Text(L.t("new.players")).font(.headline)
                    Spacer()
                    Button { if names.count > 2 { names.removeLast() } } label: { Image(systemName: "minus.circle.fill") }
                        .accessibilityIdentifier("players.minus").accessibilityLabel(L.t("players.minus"))
                    Text("\(names.count)").font(.headline.monospacedDigit()).frame(minWidth: 24)
                    Button {
                        if !access.hasPro && names.count >= FreePlan.playerLimit { showPaywall = true }
                        else if names.count < 12 { names.append("") }
                    } label: { Image(systemName: "plus.circle.fill") }
                        .accessibilityIdentifier("players.plus").accessibilityLabel(L.t("players.plus"))
                }.font(.title2).tint(Palette.felt)
                ForEach(names.indices, id: \.self) { i in
                    HStack(spacing: 12) {
                        Avatar(player: Player(name: names[i].isEmpty ? L.f("player.default", i + 1) : names[i], color: i), size: 34)
                        TextField(L.f("player.default", i + 1), text: $names[i]).font(.headline)
                            .accessibilityIdentifier("player.name.\(i)")
                    }
                    .padding(.horizontal, 14).frame(minHeight: 52)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                TextField(L.t("kind." + kind.rawValue), text: $title)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityIdentifier("table.title")
                PrimaryButton(key: "new.start", id: "new.start", icon: "play.fill") {
                    guard store.canAddTable(players: names.count, premium: access.hasPro) else { showPaywall = true; return }
                    if store.start(name: title, kind: kind, names: names,
                                   rate: access.hasPro ? store.state.defaultRate : 0, premium: access.hasPro) { dismiss() }
                }
                if store.message == "error.storage" { Text(L.t("error.storage")).font(.footnote).foregroundStyle(Palette.red) }
            }
            .padding(20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .sheet(isPresented: $showPaywall) { Paywall(access: access) }
    }

    private func pick(_ k: GameKind) {
        kind = k
        while names.count < k.defaultPlayers { names.append("") }
        if names.count > k.defaultPlayers && names.suffix(names.count - k.defaultPlayers).allSatisfy(\.isEmpty) {
            names = Array(names.prefix(k.defaultPlayers))
        }
    }
}

struct HistorySheet: View {
    @ObservedObject var store: TableStore
    @ObservedObject var access: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @State private var open: HistoryDetail?
    @State private var showingDetail = false
    @State private var gate = PremiumGate()
    @State private var export: ReportShare?
    @State private var exportFailed = false

    private struct HistoryDetail {
        var table: ScoreTable
        var preview = false
    }

    var body: some View {
        NavigationStack {
            historyList
                .navigationDestination(isPresented: $showingDetail) {
                    if let detail = open {
                        SettleSheet(table: detail.table, live: false, access: access, store: store, previewOnly: detail.preview)
                            .toolbar(.hidden, for: .navigationBar)
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var historyList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                SheetHeader(key: "history") { dismiss() }
                if exportFailed { Text(L.t("error.storage")).font(.footnote).foregroundStyle(Palette.red) }
                if store.active.count > 1 {
                    Text(L.t("history.active")).font(.headline).padding(.top, 6)
                    ForEach(store.active) { t in
                        Button {
                            store.reopen(t.id, at: access.now, premium: access.hasPro)
                            dismiss()
                        } label: {
                            Label(t.name, systemImage: t.kind.icon).foregroundStyle(Palette.ink).card()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("history.active.\(t.id)")
                    }
                }
                let closed = store.closed
                let ordered = closed.filter { store.isPinned($0.id) } + closed.filter { !store.isPinned($0.id) }
                if closed.isEmpty && store.active.count <= 1 {
                    VStack(spacing: 10) {
                        Chips(size: 40)
                        Text(L.t("history.empty")).font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                let leaders = Array(Leaderboard.rows(closed).prefix(10))
                if leaders.count >= 2 {
                    Text(L.t("leader.title")).font(.headline).padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(leaders.enumerated()), id: \.offset) { i, row in
                            HStack(spacing: 10) {
                                Text("\(i + 1)").font(.subheadline.weight(.heavy).monospacedDigit())
                                    .foregroundStyle(i == 0 ? Palette.gold : Palette.muted).frame(width: 22)
                                Text(row.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer()
                                Text(L.f("leader.line", row.wins, row.played)).font(.caption).foregroundStyle(Palette.muted)
                                Text(Fmt.signed(row.points)).font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Palette.score(row.points)).frame(minWidth: 56, alignment: .trailing)
                            }
                            .padding(.vertical, 9)
                            if i < leaders.count - 1 { Divider() }
                        }
                    }
                    .card()
                    .accessibilityIdentifier("leaderboard.card")
                }
                ForEach(Array(ordered.enumerated()), id: \.element.id) { i, t in
                    historyRow(t, index: i)
                }
            }
            .padding(20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .reportShare($export)
        .premiumGate($gate, access: access)
    }

    private func historyRow(_ t: ScoreTable, index: Int) -> some View {
        let locked = !store.showsDetails(t, at: access.now, premium: access.hasPro)
        return VStack(spacing: 6) {
            Button {
                if locked {
                    gate.request(.history, access: access) {
                        let preview = !self.access.hasPro
                        self.access.usePreview(.history)
                        self.open = HistoryDetail(table: t, preview: preview)
                        self.showingDetail = true
                    }
                } else {
                    open = HistoryDetail(table: t)
                    showingDetail = true
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: t.kind.icon).foregroundStyle(t.kind.tint)
                        .frame(width: 40, height: 40).background(t.kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        let date = (t.closedAt ?? t.createdAt).formatted(date: .abbreviated, time: .omitted)
                        Text(t.name).font(.headline).foregroundStyle(Palette.ink)
                        Text(locked ? date : L.f("history.meta", date, t.rounds.count))
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    if store.isPinned(t.id) { Image(systemName: "pin.fill").foregroundStyle(Palette.felt) }
                    if locked { Image(systemName: "lock.fill").foregroundStyle(Palette.gold) }
                    else if let top = t.ranking.first {
                        Text("🥇 \(top.name)").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("history.row.\(index)")
            .contextMenu {
                Button {
                    if self.store.showsDetails(t, at: self.access.now, premium: self.access.hasPro) {
                        self.store.reopen(t.id, at: self.access.now, premium: self.access.hasPro)
                        self.dismiss()
                    } else { self.gate.showPaywall = true }
                } label: { Label(L.t("history.continue"), systemImage: locked ? "lock" : "play") }
                Button {
                    if self.store.canPin(t.id, premium: self.access.hasPro) { self.store.togglePin(t.id, premium: self.access.hasPro) }
                    else { self.gate.showPaywall = true }
                } label: { Label(L.t(self.store.isPinned(t.id) ? "history.unpin" : "history.pin"), systemImage: "pin") }
                Button(role: .destructive) { self.store.delete(t.id) } label: { Label(L.t("delete"), systemImage: "trash") }
            }
            if !locked {
                HStack(spacing: 8) {
                    historyShareButton("share.image", icon: "photo.fill", color: Palette.red, index: index) {
                        try ReportExport.images(for: t, watermark: !self.access.hasPro)
                    }
                    historyShareButton("share.link", icon: "link", color: Palette.indigo, index: index) {
                        try ReportExport.link(for: t)
                    }
                    if access.hasPro {
                        historyShareButton("share.csv", icon: "tablecells", color: Palette.felt, index: index) {
                            try ReportExport.csv(for: t)
                        }
                    }
                }
            }
        }.card()
    }

    private func historyShareButton(_ key: String, icon: String, color: Color, index: Int,
                                    report: @escaping @MainActor () throws -> ReportShare) -> some View {
        Button {
            guard self.export == nil else { return }
            self.exportFailed = false
            do { self.export = try report() }
            catch { self.exportFailed = true }
        } label: {
            Label(L.t(key), systemImage: icon)
                .font(.footnote.weight(.semibold)).foregroundStyle(color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("history.\(key).\(index)")
    }
}

struct SettingsSheet: View {
    @ObservedObject var access: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("tableTheme") private var theme = TableTheme.felt
    @State private var gate = PremiumGate()
    @State private var showReminders = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHeader(key: "settings") { dismiss() }
                Button { gate.showPaywall = true } label: {
                    PremiumHero(title: L.t(access.value.purchasedPro ? "store.unlocked" : "pro.title"),
                                subtitle: access.remainingDays > 0 ? L.f("pro.remaining", access.remainingDays) : L.t("store.lifetime"))
                }.buttonStyle(.plain).accessibilityIdentifier("settings.pro")
                VStack(alignment: .leading, spacing: 10) {
                    Label(L.t("pro.f.theme"), systemImage: "paintpalette.fill").font(.headline)
                    ForEach(TableTheme.allCases, id: \.self) { option in
                        Button { selectTheme(option) } label: {
                            HStack {
                                Circle().fill(option.color).frame(width: 22, height: 22)
                                Text(L.t("pro.theme." + option.rawValue))
                                Spacer()
                                if theme == option { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.felt) }
                                else if option != .felt && !access.hasPro { Image(systemName: "lock.fill") }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("theme.\(option.rawValue)")
                    }
                }
                .foregroundStyle(Palette.ink).card()
                row("bell.fill", Palette.felt, "settings.reminders") { showReminders = true }
                if !Launch.isFree {
                    row("arrow.clockwise", Palette.felt, "store.restore") { Task { await access.restore() } }
                        .disabled(access.working)
                    if let message = access.message { Text(L.t(message)).font(.footnote).foregroundStyle(Palette.muted) }
                }
                row("star.fill", Palette.red, "settings.rate") {
                    if let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String,
                       let url = ShareQR.storeURL(id).flatMap({ URL(string: $0.absoluteString + "?action=write-review") }) { openURL(url) }
                }
                row("envelope.fill", Palette.felt, "settings.feedback") {
                    if let url = Launch.feedbackURL(version: Launch.version) { openURL(url) }
                }
                Text(Launch.feedbackEmail).font(.caption).foregroundStyle(Palette.muted)
                row("lock.shield.fill", Palette.indigo, "settings.privacy") {
                    if let url = URL(string: "https://hgsldswk-alt.github.io/score-support/") { openURL(url) }
                }
                Text(L.t("settings.local")).font(.footnote).foregroundStyle(Palette.muted)
            }
            .padding(20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .sheet(isPresented: $showReminders) { ReminderSheet(access: access) }
        .premiumGate($gate, access: access)
    }

    private func selectTheme(_ option: TableTheme) {
        guard option != theme else { return }
        if option == .felt { theme = option; return }
        gate.request(.theme, access: access) {
            theme = option
            access.usePreview(.theme)
        }
    }

    private func row(_ icon: String, _ color: Color, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(color)
                    .frame(width: 40, height: 40).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                Text(L.t(key)).font(.headline).foregroundStyle(Palette.ink)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
            }.card()
        }.buttonStyle(.plain).accessibilityIdentifier(key)
    }
}
