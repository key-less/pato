import SwiftUI
import PatoCore

struct ReminderList: View {
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var date = Date.now.addingTimeInterval(3600)
    @State private var busy = false
    @State private var warning = false
    @State private var sharedEditor: SharedReminderDraft?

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
            Section("Pendientes personales") {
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
            Section {
                if let space = model.local.coupleID {
                    Button {
                        sharedEditor = SharedReminderDraft(space: space)
                    } label: {
                        Label("Nuevo recordatorio compartido", systemImage: "plus.circle")
                    }
                    ForEach(model.sharedReminders) { reminder in
                        Button {
                            sharedEditor = SharedReminderDraft(space: space, original: reminder)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(reminder.title).foregroundStyle(Palette.ink)
                                if let occurrence = reminder.occurrence() {
                                    Text(occurrence.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(Palette.muted)
                                } else {
                                    Label("Completado", systemImage: "checkmark.circle")
                                        .font(.caption).foregroundStyle(Palette.muted)
                                }
                                if !reminder.place.isEmpty {
                                    Label(reminder.place, systemImage: "mappin")
                                        .font(.caption).foregroundStyle(Palette.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("Vincula a tu pareja desde Nosotros para crear recordatorios compartidos.")
                        .foregroundStyle(Palette.muted)
                }
            } header: {
                Text("Para los dos")
            }
        }
        .sheet(item: $sharedEditor) { draft in
            SharedReminderEditor(draft: draft)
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
