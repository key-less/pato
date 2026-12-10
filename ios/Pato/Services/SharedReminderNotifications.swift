import Foundation
import UserNotifications

@MainActor
final class SharedReminderNotifications {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "pato-shared-reminder-"
    private var planned: [String: Date] = [:]
    private var worker: Task<Void, Never>?
    private var needsUpdate = false

    func update(_ dates: [UUID: Date]) {
        planned = Dictionary(uniqueKeysWithValues: dates.map { (prefix + $0.key.uuidString, $0.value) })
        needsUpdate = true
        guard worker == nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            repeat {
                needsUpdate = false
                await reconcile()
            } while needsUpdate
            worker = nil
        }
    }

    func cancel(ids: Set<UUID>) {
        let keys = ids.map { prefix + $0.uuidString }
        for key in keys { planned.removeValue(forKey: key) }
        center.removePendingNotificationRequests(withIdentifiers: keys)
        center.removeDeliveredNotifications(withIdentifiers: keys)
    }

    private func reconcile() async {
        let existing = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }
        let obsolete = existing.filter { planned[$0.identifier] == nil }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: obsolete)

        let authorization = await center.notificationSettings().authorizationStatus
        guard [.authorized, .provisional, .ephemeral].contains(authorization) else { return }

        let pending = Dictionary(uniqueKeysWithValues: existing.map { ($0.identifier, $0) })
        for (key, date) in planned.sorted(by: { $0.value < $1.value }) {
            guard planned[key] == date, date > .now else { continue }
            let trigger = UNCalendarNotificationTrigger(dateMatching: components(for: date), repeats: false)
            if let current = pending[key]?.trigger as? UNCalendarNotificationTrigger,
               current.dateComponents == trigger.dateComponents { continue }

            let content = UNMutableNotificationContent()
            content.title = "Pato"
            content.body = "Tienen un plan pendiente."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
            if planned[key] != date { center.removePendingNotificationRequests(withIdentifiers: [key]) }
        }
    }

    private func components(for date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return components
    }
}
