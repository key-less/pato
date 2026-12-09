import SwiftUI
import PatoCore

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
                            model.completeReminder(entry)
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
        model.saveReminders((entries + [item]).sorted { $0.date < $1.date })
        title = ""
        warning = !(await model.scheduleReminder(item, askingPermission: true))
    }
}
