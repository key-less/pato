import Foundation
import CoreLocation
import Observation
import WidgetKit
import UserNotifications
import PatoCore

/// Estado local que no se comparte tal cual con la pareja.
struct LocalState: Codable {
    var accountID: UUID?
    var pairingFlowFinished: Bool?
    var finishedPairingFlow: Bool { pairingFlowFinished == true }
    var reminders: [PrivateReminder]?
    var sharedReminderAlerts: [UUID: SharedReminderAlert]?
    var onboarded = false
    var myProfileID = UUID()
    var cycle = CycleSettings()
    var periodLogs: [PeriodLog] = []
    var myPresence = Presence()
    var partnerPresence: Presence?
    var coupleID: UUID?
    var inviteCode: String?
    var uploadedMedia: Set<String> = []

    var personalData: PersonalData {
        PersonalData(reminders: reminders ?? [], cycle: cycle, periodLogs: periodLogs)
    }
}

@MainActor
@Observable
final class AppModel {
    private(set) var store = ItemStore()
    private(set) var local = LocalState()
    private(set) var signedInEmail: String?
    private(set) var isSyncing = false
    private(set) var spotifyConnected = false
    private(set) var locationStatus: CLAuthorizationStatus = .notDetermined
    var lastError: String?
    private(set) var pendingInvite: String?

    @ObservationIgnored let backend = Backend.makeFromBundle()
    @ObservationIgnored let spotify = SpotifyService.makeFromBundle()
    @ObservationIgnored private let location = LocationService()
    @ObservationIgnored private let sharedReminderNotifications = SharedReminderNotifications()
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var syncRequestedAgain = false
    @ObservationIgnored private var lastPublishedLocation: CLLocation?

    init() {
        load()
        signedInEmail = backend?.email
        if let accountID = local.accountID, accountID != backend?.userID {
            resetSpace(keepingAccount: false)
        }
        if let userID = backend?.userID {
            activateAccount(userID)
        }
        spotifyConnected = spotify?.isConnected ?? false
        locationStatus = location.status
        location.onLocation = { [weak self] place in
            Task { @MainActor in self?.handle(location: place) }
        }
        location.onAuthorizationChange = { [weak self] status in
            Task { @MainActor in self?.locationStatus = status }
        }
        if local.myPresence.sharingLocation {
            location.start()
        }
    }

    // MARK: - Lecturas

    var hasBackend: Bool { backend != nil }
    var isPaired: Bool { local.coupleID != nil }

    var memories: [Memory] {
        store.all(Memory.self, kind: .memory).sorted { $0.date > $1.date }
    }

    var sharedReminders: [SharedReminder] {
        guard isPaired else { return [] }
        let now = Date()
        return store.all(SharedReminder.self, kind: .sharedReminder).sorted {
            ($0.occurrence(asOf: now) ?? .distantFuture) < ($1.occurrence(asOf: now) ?? .distantFuture)
        }
    }

    var specialDates: [SpecialDate] {
        store.all(SpecialDate.self, kind: .specialDate).sorted { $0.date > $1.date }
    }

    var letters: [Letter] {
        store.all(Letter.self, kind: .letter).sorted { $0.createdAt > $1.createdAt }
    }

    var couple: CoupleInfo {
        store.get(CoupleInfo.self, id: CoupleInfo.recordID) ?? CoupleInfo()
    }

    private var profileID: UUID { local.accountID ?? local.myProfileID }

    var myProfile: PartnerProfile {
        if let saved = store.get(PartnerProfile.self, id: profileID) { return saved }
        var profile = store.get(PartnerProfile.self, id: local.myProfileID) ?? PartnerProfile()
        profile.id = profileID
        return profile
    }

    var partnerProfile: PartnerProfile? {
        store.all(PartnerProfile.self, kind: .profile)
            .first { $0.id != profileID && $0.id != local.myProfileID }
    }

    var partnerName: String {
        let name = partnerProfile?.name ?? local.partnerPresence?.displayName ?? ""
        return name.isEmpty ? "Tu pato" : name
    }

    var partner: Presence? { local.partnerPresence }
    var me: Presence { local.myPresence }

    var distanceMeters: Double? {
        guard let mine = local.myPresence.coordinate, let theirs = local.partnerPresence?.coordinate else { return nil }
        return mine.distance(to: theirs)
    }

    var cycleStatus: CycleStatus? {
        guard local.cycle.trackingEnabled else { return nil }
        return CyclePredictor.status(logs: local.periodLogs, settings: local.cycle)
    }

    var upcomingDates: [(date: SpecialDate, when: Date, daysLeft: Int)] {
        Together.upcoming(specialDates)
    }

    // MARK: - Escrituras compartidas

    func completeOnboarding(name: String, metSince: Date?) {
        var profile = myProfile
        profile.name = name
        store.put(profile, id: profile.id, kind: .profile)
        if let metSince {
            var info = couple
            info.metSince = metSince
            store.put(info, id: CoupleInfo.recordID, kind: .couple)
        }
        local.onboarded = true
        local.myPresence.displayName = name
        changed()
    }

    func save(profile: PartnerProfile) {
        store.put(profile, id: profile.id, kind: .profile)
        if profile.id == profileID {
            local.myPresence.displayName = profile.name
        }
        changed()
    }

    func save(couple info: CoupleInfo) {
        store.put(info, id: CoupleInfo.recordID, kind: .couple)
        changed()
    }

    func addPhoto(data: Data, date: Date = Date()) {
        guard let fileName = MediaStore.save(imageData: data) else {
            lastError = "No se pudo guardar la foto."
            return
        }
        let memory = Memory(fileName: fileName, date: date)
        store.put(memory, id: memory.id, kind: .memory)
        changed()
    }

    func save(memory: Memory) {
        store.put(memory, id: memory.id, kind: .memory)
        changed()
    }

    func delete(memory: Memory) {
        store.remove(id: memory.id)
        MediaStore.delete(memory.fileName)
        changed()
    }

    func save(date: SpecialDate) {
        store.put(date, id: date.id, kind: .specialDate)
        changed()
    }

    func delete(date: SpecialDate) {
        store.remove(id: date.id)
        changed()
    }

    func save(letter: Letter) {
        var copy = letter
        if copy.authorProfileID == nil { copy.authorProfileID = profileID }
        store.put(copy, id: copy.id, kind: .letter)
        changed()
    }

    func delete(letter: Letter) {
        store.remove(id: letter.id)
        changed()
    }

    // MARK: - Ánimo y ciclo

    func setMood(_ mood: Mood?, note: String) {
        local.myPresence.mood = mood
        local.myPresence.moodNote = note
        local.myPresence.moodUpdatedAt = mood == nil ? nil : Date()
        changed()
    }

    func updateCycle(_ settings: CycleSettings) {
        local.cycle = settings
        refreshCycleSummary()
        changed()
    }

    func logPeriod(start: Date) {
        let day = Calendar.current.startOfDay(for: start)
        guard !local.periodLogs.contains(where: { Calendar.current.isDate($0.start, inSameDayAs: day) }) else { return }
        local.periodLogs.append(PeriodLog(start: day))
        local.periodLogs.sort { $0.start < $1.start }
        refreshCycleSummary()
        changed()
    }

    func deletePeriod(_ log: PeriodLog) {
        local.periodLogs.removeAll { $0.id == log.id }
        refreshCycleSummary()
        changed()
    }

    func importPeriodsFromHealth() async {
        do {
            let starts = try await HealthCycleImporter.periodStarts()
            if starts.isEmpty {
                lastError = "Salud no tiene periodos registrados o no diste permiso de lectura."
            }
            for start in starts { logPeriod(start: start) }
        } catch {
            lastError = "No se pudo leer Salud: \(error.localizedDescription)"
        }
    }

    private func refreshCycleSummary() {
        local.myPresence.cycle = CyclePredictor.summary(logs: local.periodLogs, settings: local.cycle)
    }

    // MARK: - Ubicación

    func setSharingLocation(_ enabled: Bool) {
        local.myPresence.sharingLocation = enabled
        if enabled {
            location.start()
        } else {
            location.stop()
            local.myPresence.latitude = nil
            local.myPresence.longitude = nil
            local.myPresence.locationUpdatedAt = nil
            lastPublishedLocation = nil
        }
        changed()
    }

    private func handle(location place: CLLocation) {
        guard local.myPresence.sharingLocation else { return }
        if let last = lastPublishedLocation, place.distance(from: last) < 60,
           place.timestamp.timeIntervalSince(last.timestamp) < 300 { return }
        lastPublishedLocation = place
        local.myPresence.latitude = place.coordinate.latitude
        local.myPresence.longitude = place.coordinate.longitude
        local.myPresence.locationUpdatedAt = place.timestamp
        saveToDisk()
        refreshWidget()
        // Un cambio de ubicación despierta la app en segundo plano: aprovechamos
        // para refrescar también música y datos de la pareja.
        Task { await refreshLive() }
    }

    // MARK: - Música

    func connectSpotify() async {
        guard let spotify else { return }
        do {
            try await spotify.connect()
            spotifyConnected = true
            await refreshLive()
        } catch {
            lastError = "No se pudo conectar Spotify."
        }
    }

    func disconnectSpotify() {
        spotify?.disconnect()
        spotifyConnected = false
        local.myPresence.nowPlaying = nil
        changed()
    }

    // MARK: - Cuenta y pareja

    private var inviteScheme: String {
        Bundle.main.object(forInfoDictionaryKey: "PatoURLScheme") as? String ?? "pato"
    }

    func inviteMessage(code: String) -> String {
        "Únete a mi estanque en Pato: \(inviteScheme)://join/\(code) · Código: \(code)"
    }

    func receiveInvite(_ url: URL) {
        let code = url.lastPathComponent.uppercased()
        guard hasBackend, url.scheme == inviteScheme, url.host == "join",
              url.pathComponents.count == 2, code.count == 6,
              code.utf8.allSatisfy({ (65...90).contains($0) || (50...57).contains($0) }) else { return }
        pendingInvite = code
    }

    func clearInvite() {
        pendingInvite = nil
    }

    func finishPairingFlow() {
        clearInvite()
        local.pairingFlowFinished = true
        if !myProfile.name.isEmpty {
            local.onboarded = true
            local.myPresence.displayName = myProfile.name
        }
        changed()
    }

    func sendLoginCode(email: String) async -> Bool {
        guard let backend else { return false }
        do {
            try await backend.sendCode(to: email.trimmingCharacters(in: .whitespacesAndNewlines))
            return true
        } catch {
            lastError = "No se pudo enviar el código: \(error.localizedDescription)"
            return false
        }
    }

    func verifyLogin(email: String, code: String) async {
        guard let backend else { return }
        do {
            try await backend.verify(email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                     code: code.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            lastError = "Código incorrecto o vencido."
            return
        }
        if let previous = local.accountID, previous != backend.userID {
            resetSpace(keepingAccount: false)
        }
        signedInEmail = backend.email
        if let userID = backend.userID {
            activateAccount(userID)
        }
        await syncNow()
        startLive()
    }

    func signOut() async {
        do {
            try await backend?.signOut()
        } catch {
            // Supabase removes the local session before asking the server to revoke it.
            guard backend?.userID == nil else {
                lastError = "No se pudo cerrar sesión. Inténtalo de nuevo."
                return
            }
            clearLocalSession()
            lastError = "Cerraste sesión en este iPhone. No pudimos confirmar el cierre con el servidor."
            return
        }
        clearLocalSession()
    }

    private func clearLocalSession() {
        signedInEmail = nil
        clearInvite()
        resetSpace(keepingAccount: false)
    }

    func createCouple() async {
        guard let backend else { return }
        do {
            try await backend.createCouple()
            try await refreshCouple()
            await syncNow()
            startLive()
        } catch {
            lastError = "No se pudo crear el estanque: \(error.localizedDescription)"
        }
    }

    func joinCouple(code: String) async {
        guard let backend else { return }
        do {
            try await backend.joinCouple(code: code.trimmingCharacters(in: .whitespacesAndNewlines))
            try await refreshCouple()
            clearInvite()
            await syncNow()
            startLive()
        } catch {
            lastError = "El código no está disponible. Comprueba que sea correcto y que hayas salido de tu estanque anterior."
        }
    }

    func leaveCouple() async {
        guard let backend else { return }
        do {
            try await backend.leaveCouple()
            resetSpace(keepingAccount: true)
        } catch {
            lastError = "No se pudo salir del estanque."
        }
    }

    private struct SavedSpace: Codable {
        let items: ItemStore
        let state: LocalState
    }

    private func resetSpace(keepingAccount: Bool) {
        stopLive()
        location.stop()
        lastPublishedLocation = nil
        spotify?.disconnect()
        spotifyConnected = false

        let previous = local
        sharedReminderNotifications.cancel(ids: Set((previous.sharedReminderAlerts ?? [:]).keys))
        let profile = myProfile
        if !keepingAccount {
            if let account = previous.accountID {
                do { try Self.personalDataStore.save(previous.personalData, for: account) }
                catch { lastError = "No se pudo guardar la copia de tus datos personales." }
            }
            let center = UNUserNotificationCenter.current()
            let ids = (previous.reminders ?? []).map { $0.id.uuidString }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        // Keep records outside the active space so they cannot sync to a new partner.
        let archive = Self.folder.appendingPathComponent("archive-\(UUID())", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            let data = try PatoJSON.encoder.encode(SavedSpace(items: store, state: previous))
            try data.write(to: archive.appendingPathComponent("space.json"), options: [.atomic, .completeFileProtection])
            try MediaStore.archive(in: archive)
        } catch {
            lastError = "No se pudo guardar la copia local del estanque anterior."
        }
        store = ItemStore()
        local = LocalState()
        if keepingAccount {
            local.accountID = previous.accountID
            local.onboarded = previous.onboarded
            local.pairingFlowFinished = previous.pairingFlowFinished
            local.reminders = previous.reminders
            local.periodLogs = previous.periodLogs
            local.cycle = previous.cycle
            local.cycle.shareLevel = .nada
            let newProfile = PartnerProfile(id: profileID, name: profile.name)
            if !newProfile.name.isEmpty {
                store.put(newProfile, id: newProfile.id, kind: .profile)
                local.myPresence.displayName = newProfile.name
            }
        }
        saveToDisk()
        refreshWidget()
        refreshSharedReminderAlerts()
    }

    private static var personalDataStore: PersonalDataStore {
        PersonalDataStore(directory: folder.appendingPathComponent("personal", isDirectory: true))
    }

    private func activateAccount(_ account: UUID) {
        guard local.accountID != account else { return }
        local.accountID = account
        do {
            var data = try Self.personalDataStore.load(for: account)
            if data == nil, let archived = Self.archivedPersonalData(for: account) {
                data = archived
                try? Self.personalDataStore.save(archived, for: account)
            }
            if let data {
                local.reminders = data.reminders
                local.periodLogs = data.periodLogs
                local.cycle = data.cycle
                local.cycle.shareLevel = .nada
                Task { await restoreReminderNotifications(for: account) }
            }
        } catch {
            lastError = "No se pudieron recuperar tus datos personales de este iPhone."
        }
        saveToDisk()
    }

    private static func archivedPersonalData(for account: UUID) -> PersonalData? {
        struct ArchivedState: Decodable { let state: LocalState }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )) ?? []
        let archives = folders.filter { $0.lastPathComponent.hasPrefix("archive-") }.sorted { one, two in
            let first = (try? one.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
            let second = (try? two.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
            return first > second
        }
        for archive in archives {
            guard let bytes = try? Data(contentsOf: archive.appendingPathComponent("space.json")),
                  let saved = try? PatoJSON.decoder.decode(ArchivedState.self, from: bytes),
                  saved.state.accountID == account else { continue }
            return saved.state.personalData
        }
        return nil
    }

    private var reminderOwner: UUID { local.accountID ?? local.myProfileID }

    private func restoreReminderNotifications(for account: UUID) async {
        guard account == local.accountID else { return }
        for reminder in local.reminders ?? [] where reminder.date > .now {
            guard account == local.accountID else { return }
            _ = await scheduleReminder(reminder, askingPermission: false)
        }
    }

    func scheduleReminder(_ reminder: PrivateReminder, askingPermission: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let owner = reminderOwner
        do {
            let allowed: Bool
            if askingPermission {
                allowed = try await center.requestAuthorization(options: [.alert, .sound])
            } else {
                let status = await center.notificationSettings().authorizationStatus
                allowed = [.authorized, .provisional, .ephemeral].contains(status)
            }
            guard allowed, owner == reminderOwner,
                  local.reminders?.contains(reminder) == true, reminder.date > .now else { return false }
            let content = UNMutableNotificationContent()
            content.title = "Pato"
            content.body = "Tienes un recordatorio pendiente."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.date.timeIntervalSinceNow), repeats: false)
            let id = reminder.id.uuidString
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            guard owner == reminderOwner, local.reminders?.contains(reminder) == true else {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                center.removeDeliveredNotifications(withIdentifiers: [id])
                return false
            }
            return true
        } catch {
            return false
        }
    }

    func completeReminder(_ reminder: PrivateReminder) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reminder.id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [reminder.id.uuidString])
        saveReminders((local.reminders ?? []).filter { $0.id != reminder.id })
    }

    func saveReminders(_ entries: [PrivateReminder]) {
        local.reminders = entries
        saveToDisk()
    }

    func saveSharedReminder(_ reminder: SharedReminder, replacing original: SharedReminder?, in space: UUID) -> Bool {
        guard local.coupleID == space, signedInEmail != nil else {
            lastError = "Este estanque ya no está disponible."
            return false
        }
        guard store.get(SharedReminder.self, id: reminder.id) == original else {
            lastError = "El recordatorio cambió. Ábrelo de nuevo para ver la versión del estanque."
            return false
        }
        store.put(reminder, id: reminder.id, kind: .sharedReminder)
        refreshSharedReminderAlerts()
        changed()
        return true
    }

    func completeSharedReminder(_ reminder: SharedReminder, in space: UUID) {
        guard let occurrence = reminder.occurrence() else { return }
        var updated = reminder
        updated.completedOccurrence = occurrence
        if saveSharedReminder(updated, replacing: reminder, in: space) {
            sharedReminderNotifications.cancel(ids: [reminder.id])
            refreshSharedReminderAlerts()
        }
    }

    func deleteSharedReminder(_ reminder: SharedReminder, in space: UUID) {
        guard local.coupleID == space,
              store.get(SharedReminder.self, id: reminder.id) == reminder else {
            lastError = "El recordatorio cambió. Ábrelo de nuevo para ver la versión del estanque."
            return
        }
        store.remove(id: reminder.id)
        local.sharedReminderAlerts?.removeValue(forKey: reminder.id)
        sharedReminderNotifications.cancel(ids: [reminder.id])
        refreshSharedReminderAlerts()
        changed()
    }

    func sharedReminderAlert(for reminder: UUID) -> SharedReminderAlert {
        local.sharedReminderAlerts?[reminder] ?? .off
    }

    func setSharedReminderAlert(_ alert: SharedReminderAlert, for reminder: UUID, in space: UUID) async -> Bool {
        guard local.coupleID == space, store.get(SharedReminder.self, id: reminder) != nil else { return false }
        var choices = local.sharedReminderAlerts ?? [:]
        choices[reminder] = alert == .off ? nil : alert
        local.sharedReminderAlerts = choices
        saveToDisk()
        if alert == .off { sharedReminderNotifications.cancel(ids: [reminder]) }
        refreshSharedReminderAlerts()
        guard alert != .off else { return true }
        let allowed = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) == true
        guard local.coupleID == space else { return false }
        refreshSharedReminderAlerts()
        return allowed
    }

    private func refreshSharedReminderAlerts() {
        let alerts = local.sharedReminderAlerts ?? [:]
        let now = Date()
        let planned = sharedReminders.compactMap { reminder -> (UUID, Date)? in
            guard let alert = alerts[reminder.id], let fire = reminder.alertDate(for: alert, asOf: now) else { return nil }
            return (reminder.id, fire)
        }
        sharedReminderNotifications.update(Dictionary(uniqueKeysWithValues: planned))
    }

    private func refreshCouple() async throws {
        guard let backend else { return }
        let previous = local.coupleID
        let identity = local.myProfileID
        let current = try await backend.currentCoupleID()
        guard identity == local.myProfileID, previous == local.coupleID else { return }
        if previous != nil && previous != current { resetSpace(keepingAccount: true) }
        if local.coupleID != current {
            local.coupleID = current
            local.inviteCode = nil
            saveToDisk()
        }
        if let current {
            let space = local.myProfileID
            do {
                let code = try await backend.inviteCode(coupleID: current)
                guard space == local.myProfileID, local.coupleID == current else { return }
                local.inviteCode = code
            } catch {
                // Membership was already confirmed. Updates can sync while the code is unavailable.
            }
        }
    }

    // MARK: - Sincronización

    /// Se llama al abrir la app y al volver a primer plano.
    func appBecameActive() async {
        refreshCycleSummary()
        await syncNow()
        startLive()
    }

    func appWentToBackground() {
        stopLive()
    }

    func syncNow() async {
        guard !isSyncing else {
            syncRequestedAgain = true
            return
        }
        isSyncing = true
        repeat {
            syncRequestedAgain = false
            if signedInEmail != nil {
                do { try await refreshCouple() }
                catch { break }
            }
            await syncItems()
            await refreshLive()
        } while syncRequestedAgain
        refreshSharedReminderAlerts()
        isSyncing = false
    }

    private func syncItems() async {
        guard let backend, signedInEmail != nil, let coupleID = local.coupleID else { return }
        do {
            // 1. Fotos pendientes de subir.
            for memory in memories where !local.uploadedMedia.contains(memory.fileName) {
                guard let data = MediaStore.data(for: memory.fileName) else { continue }
                try await backend.uploadMedia(fileName: memory.fileName, data: data, coupleID: coupleID)
                guard local.coupleID == coupleID else { return }
                local.uploadedMedia.insert(memory.fileName)
            }
            // 2. Subir cambios locales.
            let pending = store.dirtyRecords
            let results = try await backend.push(pending, coupleID: coupleID)
            guard local.coupleID == coupleID else { return }
            let sent = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
            for result in results {
                guard let draft = sent[result.record.id] else { continue }
                store.acknowledge(draft, server: result.record, applied: result.applied)
            }
            if results.contains(where: { !$0.applied }) {
                lastError = "Algunos datos cambiaron en el otro iPhone. Conservamos la versión del estanque. Revísala antes de volver a editar."
            }
            saveToDisk()
            // 3. Traer lo de la pareja.
            let remote = try await backend.pull(coupleID: coupleID)
            guard local.coupleID == coupleID else { return }
            store.merge(remote: remote)
            // Revoke alerts for plans removed or completed on the other phone.
            if let alerts = local.sharedReminderAlerts {
                let keep = Set(sharedReminders.filter { $0.occurrence() != nil }.map(\.id))
                sharedReminderNotifications.cancel(ids: Set(alerts.keys).subtracting(keep))
                local.sharedReminderAlerts = alerts.filter { keep.contains($0.key) }
            }
            // 4. Descargar fotos que aún no están en este teléfono.
            for memory in memories where !MediaStore.exists(memory.fileName) {
                if let data = try? await backend.downloadMedia(fileName: memory.fileName, coupleID: coupleID) {
                    guard local.coupleID == coupleID else { return }
                    MediaStore.write(data, fileName: memory.fileName)
                    local.uploadedMedia.insert(memory.fileName)
                }
            }
        } catch {
            lastError = "Sin conexión con el estanque. Tus cambios se guardan aquí y se suben después."
        }
    }

    /// Publica mi presencia y lee la de mi pareja.
    func refreshLive() async {
        if let spotify, spotifyConnected {
            let identity = local.myProfileID
            let song = await spotify.nowPlaying()
            guard identity == local.myProfileID, spotifyConnected else { return }
            local.myPresence.nowPlaying = song
        }
        if let backend, signedInEmail != nil, let coupleID = local.coupleID {
            try? await backend.publish(local.myPresence, coupleID: coupleID)
            if let theirs = try? await backend.partnerPresence(coupleID: coupleID), local.coupleID == coupleID {
                local.partnerPresence = theirs
            }
        }
        saveToDisk()
        refreshWidget()
    }

    private func startLive() {
        guard liveTask == nil, let backend, signedInEmail != nil, local.coupleID != nil else { return }
        liveTask = Task { [weak self] in
            for await _ in backend.presenceChanges() {
                await self?.readPartner()
            }
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                await self?.syncNow()
            }
        }
    }

    private func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        pollTask?.cancel()
        pollTask = nil
    }

    private func readPartner() async {
        guard let backend, let coupleID = local.coupleID,
              let theirs = try? await backend.partnerPresence(coupleID: coupleID), local.coupleID == coupleID else { return }
        local.partnerPresence = theirs
        saveToDisk()
        refreshWidget()
    }

    private func changed() {
        saveToDisk()
        refreshWidget()
        Task { await syncNow() }
    }

    // MARK: - Widget

    private func refreshWidget() {
        let next = upcomingDates.first
        let song = local.partnerPresence?.nowPlaying.map { "\($0.title) · \($0.artist)" }
        let snapshot = WidgetSnapshot(myName: myProfile.name, partnerName: partnerName, metSince: couple.metSince,
                                      distanceMeters: distanceMeters,
                                      distanceUpdatedAt: local.partnerPresence?.locationUpdatedAt,
                                      partnerMood: local.partnerPresence?.mood, partnerSong: song,
                                      nextDateTitle: next?.date.title, nextDate: next?.when)
        guard snapshot != WidgetSnapshot.load() else { return }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Disco

    private static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.folder.appendingPathComponent("active-space.json")),
           let saved = try? PatoJSON.decoder.decode(SavedSpace.self, from: data) {
            store = saved.items
            local = saved.state
            return
        }
        if let data = try? Data(contentsOf: Self.folder.appendingPathComponent("items.json")),
           let saved = try? PatoJSON.decoder.decode(ItemStore.self, from: data) {
            store = saved
        }
        if let data = try? Data(contentsOf: Self.folder.appendingPathComponent("local.json")),
           let saved = try? PatoJSON.decoder.decode(LocalState.self, from: data) {
            local = saved
        }
    }

    private func saveToDisk() {
        do {
            let data = try PatoJSON.encoder.encode(SavedSpace(items: store, state: local))
            try data.write(to: Self.folder.appendingPathComponent("active-space.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("items.json"))
            try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("local.json"))
        } catch {
            lastError = "No se pudieron guardar los cambios en este iPhone."
        }
    }
}
