import AudioToolbox
import SwiftUI
import UIKit

struct TableTools: View {
    var players: [Player]
    @State private var picked: Player?
    @State private var showTimer = false

    var body: some View {
        HStack(spacing: 10) {
            tool("tools.pick", icon: "dice.fill", tint: Palette.indigo, id: "tools.pick") {
                picked = players.randomElement()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            tool("tools.timer", icon: "timer", tint: Palette.red, id: "tools.timer") { showTimer = true }
        }
        .alert(L.t("tools.pickTitle"), isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } })) {
            Button(L.t("tools.again")) { picked = players.randomElement() }
            Button(L.t("tools.ok"), role: .cancel) { picked = nil }
        } message: {
            Text(L.f("tools.pickBody", picked?.name ?? ""))
        }
        .sheet(isPresented: $showTimer) { TurnTimerSheet().presentationDetents([.medium]) }
    }

    private func tool(_ key: String, icon: String, tint: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.subheadline.weight(.bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                Text(L.t(key)).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

struct TurnTimerSheet: View {
    static let choices = [30, 60, 120, 300]
    @Environment(\.dismiss) private var dismiss
    @State private var length = 60
    @State private var left = 60
    @State private var running = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            SheetHeader(key: "tools.timer") { dismiss() }
            Picker(L.t("tools.timer"), selection: $length) {
                ForEach(Self.choices, id: \.self) { Text(Self.label($0)).tag($0) }
            }
            .pickerStyle(.segmented).accessibilityIdentifier("timer.length")
            .onChange(of: length) { _, v in running = false; left = v }
            Text(Self.label(left))
                .font(.system(size: 72, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(left <= 5 && running ? Palette.red : Palette.ink)
                .accessibilityIdentifier("timer.left")
            HStack(spacing: 12) {
                SecondaryButton(key: "tools.reset", id: "timer.reset", icon: "arrow.counterclockwise") { running = false; left = length }
                PrimaryButton(key: running ? "tools.pause" : "tools.start", id: "timer.start", icon: running ? "pause.fill" : "play.fill") {
                    if left == 0 { left = length }
                    running.toggle()
                }
            }
        }
        .padding(20)
        .background(Palette.paper.ignoresSafeArea())
        .onReceive(tick) { _ in
            guard running, left > 0 else { return }
            left -= 1
            if left == 0 {
                running = false
                AudioServicesPlaySystemSound(1005)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        }
        .onDisappear { running = false }
    }

    static func label(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}
