import SwiftUI
import UserNotifications

struct PrivateReminder: Codable, Identifiable {
    var id = UUID()
    let title: String
    let date: Date
}

struct ReminderList: View {
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var date = Date.now.addingTimeInterval(3600)
    @State private var busy = false
    @State private var warning = false

    private var entries: [PrivateReminder] { model.local.reminders ?? [] }
    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("Solo para mí · En este iPhone") {
                TextField("¿Qué quieres recordar?", text: $title)
                DatePicker("Cuándo", selection: $date, in: Date.now...)
                Button("Guardar") { Task { await add() } }
                    .disabled(busy || trimmed.isEmpty || date <= .now)
                if warning { Text("Guardado sin aviso. Revisa los permisos de notificaciones.") }
            }
            Section("Pendientes") {
                ForEach(entries) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.title)
                            Text(entry.date.formatted()).font(.caption)
                        }
                        Spacer()
                        Button("Completar") {
                            let center = UNUserNotificationCenter.current()
                            center.removePendingNotificationRequests(withIdentifiers: [entry.id.uuidString])
                            center.removeDeliveredNotifications(withIdentifiers: [entry.id.uuidString])
                            model.saveReminders(entries.filter { $0.id != entry.id })
                        }
                    }
                }
            }
        }
        .navigationTitle("Recordatorios")
        .toolbar(.visible, for: .navigationBar)
    }

    @MainActor private func add() async {
        guard !busy, !trimmed.isEmpty, date > .now else { return }
        busy = true
        defer { busy = false }
        let item = PrivateReminder(title: trimmed, date: date)
        let owner = model.local.myProfileID
        model.saveReminders((entries + [item]).sorted { $0.date < $1.date })
        title = ""
        warning = true
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]),
                  owner == model.local.myProfileID, entries.contains(where: { $0.id == item.id }),
                  item.date > .now else { return }
            let content = UNMutableNotificationContent()
            content.title = "Pato"
            content.body = "Tienes un recordatorio pendiente."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.date.timeIntervalSinceNow), repeats: false)
            try await center.add(UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: trigger))
            if owner != model.local.myProfileID || !entries.contains(where: { $0.id == item.id }) {
                center.removePendingNotificationRequests(withIdentifiers: [item.id.uuidString])
            }
            warning = false
        } catch { warning = true }
    }
}
