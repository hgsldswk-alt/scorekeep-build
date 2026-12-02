import SwiftUI

struct PremiumGate {
    struct Offer {
        var feature: PremiumFeature
        var perform: () -> Void
    }

    var showPaywall = false
    var offer: Offer?

    @MainActor mutating func request(_ feature: PremiumFeature, access: StoreAccess, perform: @escaping () -> Void) {
        if access.hasPro { perform() }
        else if access.canPreview(feature) { offer = Offer(feature: feature, perform: perform) }
        else { showPaywall = true }
    }
}

extension View {
    func premiumGate(_ gate: Binding<PremiumGate>, access: StoreAccess) -> some View {
        let isOffered = Binding(
            get: { gate.wrappedValue.offer != nil },
            set: { if !$0 { gate.wrappedValue.offer = nil } }
        )
        return sheet(isPresented: gate.showPaywall) { Paywall(access: access) }
            .alert(L.t("pro.preview.title"), isPresented: isOffered, presenting: gate.wrappedValue.offer) { offer in
                Button(L.t("pro.preview.use")) {
                    if access.hasPro || access.canPreview(offer.feature) { offer.perform() }
                    else { gate.wrappedValue.showPaywall = true }
                }
                Button(L.t("pro.title")) { gate.wrappedValue.showPaywall = true }
                Button(L.t("cancel"), role: .cancel) {}
            }
    }
}

struct PremiumHero: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Chips(size: 29).accessibilityHidden(true)
            Text(title).font(.title2.bold())
            Text(subtitle).font(.subheadline)
        }
        .foregroundStyle(.white)
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TableTheme.felt.gradient, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: Palette.felt.opacity(0.16), radius: 12, y: 4)
    }
}

struct Paywall: View {
    @ObservedObject var access: StoreAccess
    var welcome = false
    @Environment(\.dismiss) private var dismiss

    private var price: String? { Launch.testing ? "$2.99" : access.price }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    if welcome {
                        Label(L.t("pro.keepFree"), systemImage: "xmark")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Image(systemName: "xmark").font(.headline).accessibilityLabel(L.t("close"))
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Palette.surface, in: Capsule())
                .accessibilityIdentifier("sheet.close")
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PremiumHero(title: L.t(access.value.purchasedPro ? "store.unlocked" : "pro.title"),
                                subtitle: L.t("pro.hero"))
                        .accessibilityIdentifier("paywall.hero")
                    if access.remainingDays > 0 {
                        Text(L.f("pro.remaining", access.remainingDays))
                            .font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
                    }
                    VStack(spacing: 8) {
                        feature("rectangle.on.rectangle", Palette.felt, "pro.f.tables", "pro.detail.tables")
                        feature("clock.arrow.circlepath", Palette.indigo, "pro.f.history", "pro.detail.history")
                        feature("chart.xyaxis.line", Palette.felt, "pro.f.stats", "pro.detail.stats")
                        feature("square.and.arrow.up", Palette.red, "pro.f.reports", "pro.detail.reports")
                        feature("yensign.circle.fill", Palette.gold, "pro.f.money", "pro.detail.money")
                        feature("paintpalette.fill", Palette.indigo, "pro.f.theme", "pro.detail.theme")
                        feature("bell.badge.fill", Palette.red, "pro.f.reminders", "pro.detail.reminders")
                    }
                    comparison
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
            footer
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.paper.ignoresSafeArea())
        .tint(Palette.felt)
        .task { if !access.value.purchasedPro { await access.loadProducts() } }
        .onChange(of: access.value.purchasedPro) { _, purchased in
            if welcome && purchased { dismiss() }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            if !access.value.purchasedPro {
                Button {
                    Task {
                        if price == nil { await access.loadProducts() }
                        else { await access.purchasePro() }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Label(price.map { L.f("store.buyPrice", $0) }
                              ?? L.t(access.productsLoading ? "loading" : "store.storePrice"),
                              systemImage: "crown.fill").font(.headline)
                        Text(L.t("store.lifetime")).font(.caption.weight(.semibold))
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white)
                    .background(Palette.felt, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .disabled(access.working || access.pending || access.productsLoading)
                .opacity(access.working || access.pending || access.productsLoading ? 0.62 : 1)
                .accessibilityIdentifier("paywall.buy")
            }
            Text(L.t("store.noAds")).font(.footnote).foregroundStyle(Palette.ink)
            Button(L.t("store.restore")) { Task { await access.restore() } }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(access.working).accessibilityIdentifier("paywall.restore")
            if let message = access.message {
                Text(L.t(message)).font(.footnote).multilineTextAlignment(.center)
                    .accessibilityIdentifier("paywall.message")
            }
        }
        .padding(.horizontal, 20).padding(.top, 10)
        .background(Palette.surface)
    }

    private func feature(_ icon: String, _ color: Color, _ title: String, _ benefit: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Palette.ink)
                .frame(width: 40, height: 40)
                .background(color.opacity(0.19), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t(title)).font(.subheadline.bold())
                Text(L.t(benefit)).font(.footnote).foregroundStyle(Palette.ink.opacity(0.76))
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 11) {
            GridRow {
                Text(L.t("pro.plan.features"))
                Text(L.t("pro.plan.free"))
                Text(L.t("pro.plan.premium")).foregroundStyle(Palette.felt)
            }.font(.subheadline.bold())
            Divider().gridCellUnsizedAxes(.horizontal)
            GridRow {
                Text(L.t("pro.f.tables"))
                Text(L.f("pro.plan.tableLimit", FreePlan.tableLimit))
                Text(L.t("pro.plan.unlimited"))
            }
            GridRow {
                Text(L.t("history"))
                Text(L.t("pro.plan.recent"))
                Text(L.t("pro.plan.all"))
            }
            GridRow {
                Text(L.t("pro.f.reports"))
                Text(L.t("pro.plan.basic"))
                Text(L.t("pro.plan.csv"))
            }
        }
        .font(.footnote)
        .card(Palette.feltTint)
    }
}
