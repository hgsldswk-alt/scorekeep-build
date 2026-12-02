import SwiftUI
import UserNotifications

struct ReminderSheet: View {
    @ObservedObject var access: StoreAccess
    @Environment(\.dismiss) private var dismiss
    @AppStorage("gameReminderDate") private var savedDate: Double = 0
    @AppStorage("gameReminderAdvance") private var savedAdvance = false
    @State private var date = Date().addingTimeInterval(2 * 86_400)
    @State private var gate = PremiumGate()
    @State private var working = false
    @State private var message: String?

    private var scheduled: Bool { savedDate > Date().timeIntervalSince1970 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeader(key: "settings.reminders") { dismiss() }
                DatePicker(L.t("settings.reminder.date"), selection: $date, in: Date()...)
                    .card()
                if scheduled {
                    Label(L.f(savedAdvance ? "settings.reminder.scheduledAdvanced" : "settings.reminder.scheduled",
                              Date(timeIntervalSince1970: savedDate).formatted(date: .abbreviated, time: .shortened)),
                          systemImage: "bell.fill")
                        .font(.footnote).card(Palette.feltTint)
                }
                PrimaryButton(key: "settings.reminder.basic", id: "reminder.basic", icon: "bell") {
                    save(advance: false)
                }
                SecondaryButton(key: "settings.reminder.advance", id: "reminder.advance",
                                icon: access.hasPro ? "bell.badge" : "lock") {
                    gate.request(.reminders, access: access) { save(advance: true) }
                }
                Text(L.t("settings.reminder.advanceDetail")).font(.footnote).foregroundStyle(Palette.ink)
                if scheduled {
                    Button(L.t("settings.reminder.remove"), role: .destructive) {
                        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ReminderScheduler.ids)
                        savedDate = 0
                        savedAdvance = false
                        message = nil
                    }.accessibilityIdentifier("reminder.remove")
                }
                if let message { Text(L.t(message)).font(.footnote).foregroundStyle(Palette.ink) }
            }
            .disabled(working)
            .padding(20)
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.paper.ignoresSafeArea())
        .tint(Palette.felt)
        .onAppear { if scheduled { date = Date(timeIntervalSince1970: savedDate) } }
        .premiumGate($gate, access: access)
    }

    private func save(advance: Bool) {
        guard !working else { return }
        working = true
        message = nil
        Task { @MainActor in
            defer { working = false }
            do {
                try await ReminderScheduler.schedule(date: date, advance: advance)
                savedDate = date.timeIntervalSince1970
                savedAdvance = advance
                if advance { access.usePreview(.reminders) }
            } catch let error as ReminderScheduler.Failure {
                message = error.rawValue
            } catch {
                message = "settings.reminder.failed"
            }
        }
    }
}

private enum ReminderScheduler {
    enum Failure: String, Error {
        case tooSoon = "settings.reminder.tooSoon"
        case denied = "settings.reminder.denied"
    }

    static let offsets: [TimeInterval] = [0, 3_600, 86_400]
    static let ids = offsets.indices.map { "game-reminder-\($0)" }

    static func schedule(date: Date, advance: Bool) async throws {
        let dates = (advance ? offsets : [0]).map { date.addingTimeInterval(-$0) }
        guard let earliest = dates.last, earliest.timeIntervalSinceNow >= 60 else { throw Failure.tooSoon }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else { throw Failure.denied }
        guard earliest.timeIntervalSinceNow >= 60 else { throw Failure.tooSoon }
        let pending = await center.pendingNotificationRequests()
        let previous = pending.filter { ids.contains($0.identifier) }
        do {
            for (id, triggerDate) in zip(ids, dates) {
                let content = UNMutableNotificationContent()
                content.title = L.t("app.title")
                content.body = L.t(id == ids[0] ? "settings.reminder.notification" : "settings.reminder.advanceNotification")
                content.sound = .default
                let calendar = Calendar.current
                let components = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: triggerDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
            center.removePendingNotificationRequests(withIdentifiers: Array(ids.dropFirst(dates.count)))
        } catch {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            for request in previous { try? await center.add(request) }
            throw error
        }
    }
}
