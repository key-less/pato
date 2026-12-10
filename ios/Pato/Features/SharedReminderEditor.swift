import SwiftUI
import PatoCore

struct SharedReminderDraft: Identifiable {
    let space: UUID
    let original: SharedReminder?
    let initial: SharedReminder

    var id: UUID { initial.id }

    init(space: UUID, original: SharedReminder? = nil) {
        self.space = space
        self.original = original
        self.initial = original ?? SharedReminder(date: .now.addingTimeInterval(3600))
    }
}

struct SharedReminderEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: SharedReminderDraft
    @State private var reminder: SharedReminder
    @State private var alert: SharedReminderAlert = .off
    @State private var saving = false
    @State private var confirmDelete = false

    init(draft: SharedReminderDraft) {
        self.draft = draft
        _reminder = State(initialValue: draft.initial)
    }

    private var title: String { reminder.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Para los dos") {
                    TextField("Nombre del plan", text: $reminder.title)
                    DatePicker("Cuándo", selection: $reminder.date, in: min(draft.initial.date, .now)...)
                    TextField("Lugar (opcional)", text: $reminder.place)
                    Toggle("Repetir cada año", isOn: $reminder.repeatsYearly)
                }

                Section {
                    Picker("Aviso", selection: $alert) {
                        Text("Sin aviso").tag(SharedReminderAlert.off)
                        Text("A la hora del plan").tag(SharedReminderAlert.atTime)
                        Text("Una hora antes").tag(SharedReminderAlert.hourBefore)
                        Text("Un día antes").tag(SharedReminderAlert.dayBefore)
                        Text("Una semana antes").tag(SharedReminderAlert.weekBefore)
                    }
                    if alert != .off, reminder.alertDate(for: alert) == nil {
                        Text("Este plan no tiene un aviso futuro con esa opción.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                } header: {
                    Text("En este iPhone")
                } footer: {
                    Text("Cada persona elige su aviso. Los cambios de tu pareja se aplican al sincronizar Pato.")
                }

                if let original = draft.original {
                    Section {
                        if let occurrence = original.occurrence() {
                            Button("Marcar como completado") {
                                model.completeSharedReminder(original, in: draft.space)
                                dismiss()
                            }
                            if original.repeatsYearly {
                                Text("Se completará la cita del \(occurrence.formatted(date: .abbreviated, time: .omitted)).")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        Button("Eliminar recordatorio", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(draft.original == nil ? "Nuevo plan" : "Editar plan")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { Task { await save() } }
                        .disabled(title.isEmpty || title.count > 120 || saving)
                }
            }
            .onAppear { alert = model.sharedReminderAlert(for: draft.id) }
            .confirmationDialog("¿Eliminar este recordatorio para los dos?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                if let original = draft.original {
                    Button("Eliminar", role: .destructive) {
                        model.deleteSharedReminder(original, in: draft.space)
                        dismiss()
                    }
                }
            }
        }
    }

    @MainActor private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        reminder.title = title
        reminder.place = reminder.place.trimmingCharacters(in: .whitespacesAndNewlines)
        if let original = draft.original,
           (original.date != reminder.date || original.repeatsYearly != reminder.repeatsYearly) {
            reminder.completedOccurrence = nil
            if original.date != reminder.date { reminder.timeZoneID = TimeZone.current.identifier }
        }
        if draft.original != reminder {
            guard model.saveSharedReminder(reminder, replacing: draft.original, in: draft.space) else {
                dismiss()
                return
            }
        }
        let allowed = await model.setSharedReminderAlert(alert, for: reminder.id, in: draft.space)
        if !allowed && alert != .off && model.local.coupleID == draft.space {
            model.lastError = "Guardamos el plan. Activa las notificaciones de Pato en Ajustes para recibir el aviso en este iPhone."
        }
        dismiss()
    }
}
