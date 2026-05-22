import Foundation
import UserNotifications
import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

extension Notification.Name {
    static let hiveAPNSToken = Notification.Name("HiveAPNSToken")
    static let hiveOpenEvent = Notification.Name("HiveOpenEvent")
    static let hiveOpenCheckIn = Notification.Name("HiveOpenCheckIn")
}

struct NotificationPreferences: Codable, Equatable {
    var allowBadges: Bool = true
    var eventRemindersEnabled: Bool = true
    var checkInRemindersEnabled: Bool = true
    var groupUpdatesEnabled: Bool = true
    var soundsEnabled: Bool = true
    var leadTimeMinutes: Int = 30 // minutes before event start
    var mutedGroupIDs: Set<String> = []
}

final class NotificationManager: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var preferences: NotificationPreferences { didSet { savePreferences() } }

    private let center = UNUserNotificationCenter.current()
    private let prefsKey = "hive.notification.preferences"

    override init() {
        if let data = UserDefaults.standard.data(forKey: prefsKey),
           let loaded = try? JSONDecoder().decode(NotificationPreferences.self, from: data) {
            self.preferences = loaded
        } else {
            self.preferences = NotificationPreferences()
        }
        super.init()
        center.delegate = self
        NotificationCenter.default.addObserver(forName: .hiveAPNSToken, object: nil, queue: .main) { [weak self] note in
            if let token = note.userInfo?["token"] as? Data {
                self?.handleDeviceToken(token)
            }
        }
        refreshAuthorizationStatus()
        registerCategories()
    }

    func configure() {
        // Called on app launch to ensure categories and status are current
        refreshAuthorizationStatus()
        registerCategories()
    }

    func refreshAuthorizationStatus() {
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.authorizationStatus = settings.authorizationStatus
            }
        }
    }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            DispatchQueue.main.async {
                self.refreshAuthorizationStatus()
            }
        }
    }

    func openSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }

    func registerForPushNotifications() {
        #if canImport(UIKit)
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }
        #endif
    }

    func handleDeviceToken(_ token: Data) {
        // Convert to string for your backend; store if needed
        let tokenString = token.map { String(format: "%02.2hhx", $0) }.joined()
        print("APNs token: \(tokenString)")
    }

    func updateAppBadge(count: Int) {
        guard preferences.allowBadges else { return }
        #if canImport(UIKit)
        UIApplication.shared.applicationIconBadgeNumber = count
        #endif
    }

    func isGroupMuted(_ groupID: String) -> Bool {
        preferences.mutedGroupIDs.contains(groupID)
    }

    func setGroup(_ groupID: String, muted: Bool) {
        if muted {
            preferences.mutedGroupIDs.insert(groupID)
        } else {
            preferences.mutedGroupIDs.remove(groupID)
        }
    }

    // MARK: - Scheduling

    func scheduleEventNotifications(for events: [HiveEvent], myGroupIDs: Set<String>) {
        guard authorizationStatus == .authorized else { return }
        let filtered = events.filter { myGroupIDs.contains($0.groupID) && !preferences.mutedGroupIDs.contains($0.groupID) && $0.start > Date() }
        // Remove any existing pending for these events to avoid duplicates
        let ids = filtered.flatMap { ["event_\($0.id)_reminder", "event_\($0.id)_checkin"] }
        center.removePendingNotificationRequests(withIdentifiers: ids)

        for event in filtered {
            if preferences.eventRemindersEnabled { scheduleEventReminder(for: event) }
            if preferences.checkInRemindersEnabled { scheduleCheckInReminder(for: event) }
        }
    }

    private func scheduleEventReminder(for event: HiveEvent) {
        let fireDate = event.start.addingTimeInterval(TimeInterval(-60 * max(preferences.leadTimeMinutes, 0)))
        guard fireDate > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Upcoming: \(event.title)"
        content.body = "Starts at \(event.start.formatted(date: .omitted, time: .shortened)) at \(event.location)."
        if preferences.soundsEnabled { content.sound = .default }
        content.categoryIdentifier = "HIVE_EVENT"
        content.userInfo = ["eventID": event.id, "groupID": event.groupID]

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: "event_\(event.id)_reminder", content: content, trigger: trigger)
        center.add(req)
    }

    private func scheduleCheckInReminder(for event: HiveEvent) {
        guard event.start > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Check-in now: \(event.title)"
        content.body = "Open Hive to check in and earn +\(event.credits) credits."
        if preferences.soundsEnabled { content.sound = .default }
        content.categoryIdentifier = "HIVE_EVENT"
        content.userInfo = ["eventID": event.id, "groupID": event.groupID]

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: event.start)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: "event_\(event.id)_checkin", content: content, trigger: trigger)
        center.add(req)
    }

    // MARK: - Categories
    private func registerCategories() {
        let checkIn = UNNotificationAction(identifier: "CHECK_IN_ACTION", title: "Open Check-In", options: [.foreground])
        let viewEvent = UNNotificationAction(identifier: "VIEW_EVENT_ACTION", title: "View Event", options: [.foreground])
        let snooze = UNNotificationAction(identifier: "SNOOZE_10_ACTION", title: "Snooze 10 min", options: [])
        let category = UNNotificationCategory(identifier: "HIVE_EVENT", actions: [checkIn, viewEvent, snooze], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    // MARK: - Preferences persistence
    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: prefsKey)
        }
    }
    
    // Post an immediate local notification (used for in-app generated updates)
    func postLocalNow(title: String, body: String) {
        guard authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if preferences.soundsEnabled { content.sound = .default }
        content.categoryIdentifier = "HIVE_EVENT"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request)
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    // Show banners in foreground
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let userInfo = content.userInfo
        let eventID = userInfo["eventID"] as? String
        switch response.actionIdentifier {
        case "SNOOZE_10_ACTION":
            // Re-schedule same content 10 minutes later
            let newContent = UNMutableNotificationContent()
            newContent.title = content.title
            newContent.body = content.body
            newContent.categoryIdentifier = content.categoryIdentifier
            newContent.userInfo = userInfo
            if preferences.soundsEnabled { newContent.sound = .default }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false)
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: newContent, trigger: trigger)
            center.add(req)
        case "CHECK_IN_ACTION":
            if let eventID { NotificationCenter.default.post(name: .hiveOpenCheckIn, object: nil, userInfo: ["eventID": eventID]) }
        case "VIEW_EVENT_ACTION":
            if let eventID { NotificationCenter.default.post(name: .hiveOpenEvent, object: nil, userInfo: ["eventID": eventID]) }
        default: break
        }
        completionHandler()
    }
}

