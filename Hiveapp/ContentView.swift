import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif
import PhotosUI

// MARK: - Models

struct HiveUser: Identifiable, Hashable {
    let id: String
    var fullName: String
    var email: String
    var avatarURL: String?
    var avatarImageData: Data? = nil
}

enum MemberRole: String, CaseIterable, Codable {
    case groupAdmin = "group_admin"
    case spaceAdmin = "space_admin"
    case member = "member"

    var label: String {
        switch self {
        case .groupAdmin: return "Group Admin"
        case .spaceAdmin: return "Space Admin"
        case .member: return "Member"
        }
    }
}

struct HiveGroup: Identifiable, Hashable {
    let id: String
    var name: String
    var description: String
    var joinCode: String
    var imageURL: String?
    var bannerImageData: Data? = nil
    var chatEnabled: Bool = true
    var attendanceRules: String = "Members earn credits by checking into group events."
}

struct Membership: Identifiable, Hashable {
    let id: String
    var groupID: String
    var userEmail: String
    var userName: String
    var role: MemberRole
}

struct HiveEvent: Identifiable, Hashable {
    let id: String
    var groupID: String
    var spaceID: String?
    var title: String
    var details: String
    var start: Date
    var location: String
    var credits: Int
    var checkInCode: String
    var pinned: Bool = false
}

struct Announcement: Identifiable, Hashable {
    let id: String
    var groupID: String
    var authorName: String
    var title: String
    var content: String
    var createdAt: Date
    var pinned: Bool = false
}

struct CheckIn: Identifiable, Hashable {
    let id: String
    var eventID: String
    var groupID: String
    var userEmail: String
    var creditsEarned: Int
    var createdAt: Date
}

struct ChatMessage: Identifiable, Hashable {
    let id: String
    var groupID: String
    var spaceID: String?
    var authorID: String
    var authorName: String
    var content: String
    var createdAt: Date
}

struct HiveSpace: Identifiable, Hashable {
    let id: String
    var groupID: String
    var name: String
    var description: String
    var isPrivate: Bool
}

struct HiveNotification: Identifiable, Hashable {
    let id: String
    var userEmail: String
    var title: String
    var content: String
    var createdAt: Date
    var read: Bool = false
}

// MARK: - Store

@MainActor
final class HiveStore: ObservableObject {
    @Published var user = HiveUser(id: "u1", fullName: "Jerome Williams", email: "williams.jeromeb@gmail.com", avatarURL: nil)
    @Published var groups: [HiveGroup] = []
    @Published var memberships: [Membership] = []
    @Published var events: [HiveEvent] = []
    @Published var announcements: [Announcement] = []
    @Published var checkIns: [CheckIn] = []
    @Published var messages: [ChatMessage] = []
    @Published var spaces: [HiveSpace] = []
    @Published var notifications: [HiveNotification] = []

    init() { seed(); loadPersistedImages() }

    var myMemberships: [Membership] { memberships.filter { $0.userEmail == user.email } }
    var myGroupIDs: Set<String> { Set(myMemberships.map(\.groupID)) }
    var myGroups: [HiveGroup] { groups.filter { myGroupIDs.contains($0.id) } }
    var unreadCount: Int { notifications.filter { !$0.read && $0.userEmail == user.email }.count }
    var totalCredits: Int { checkIns.filter { $0.userEmail == user.email }.reduce(0) { $0 + $1.creditsEarned } }
    var upcomingEvents: [HiveEvent] {
        events
            .filter { myGroupIDs.contains($0.groupID) && $0.start >= Calendar.current.startOfDay(for: Date()) }
            .sorted { $0.start < $1.start }
    }
    var recentAnnouncements: [Announcement] {
        announcements
            .filter { myGroupIDs.contains($0.groupID) }
            .sorted {
                if $0.pinned != $1.pinned { return $0.pinned && !$1.pinned }
                return $0.createdAt > $1.createdAt
            }
    }

    func group(_ id: String) -> HiveGroup? { groups.first { $0.id == id } }
    func memberCount(groupID: String) -> Int { memberships.filter { $0.groupID == groupID }.count }
    func role(groupID: String) -> MemberRole { memberships.first { $0.groupID == groupID && $0.userEmail == user.email }?.role ?? .member }
    func checkedIn(eventID: String) -> Bool { checkIns.contains { $0.eventID == eventID && $0.userEmail == user.email } }

    func createGroup(name: String, description: String) {
        let code = String(UUID().uuidString.prefix(6)).uppercased()
        let group = HiveGroup(id: UUID().uuidString, name: name, description: description, joinCode: code)
        groups.insert(group, at: 0)
        memberships.append(Membership(id: UUID().uuidString, groupID: group.id, userEmail: user.email, userName: user.fullName, role: .groupAdmin))
        notifications.insert(.init(id: UUID().uuidString, userEmail: user.email, title: "Group created", content: "\(name) is ready for events, spaces, announcements, and chat.", createdAt: Date()), at: 0)
    }

    func joinGroup(code: String) -> Bool {
        guard let group = groups.first(where: { $0.joinCode.uppercased() == code.uppercased() }) else { return false }
        guard !memberships.contains(where: { $0.groupID == group.id && $0.userEmail == user.email }) else { return true }
        memberships.append(Membership(id: UUID().uuidString, groupID: group.id, userEmail: user.email, userName: user.fullName, role: .member))
        return true
    }

    func createEvent(groupID: String, title: String, details: String, start: Date, location: String, credits: Int) {
        let event = HiveEvent(id: UUID().uuidString, groupID: groupID, spaceID: nil, title: title, details: details, start: start, location: location, credits: credits, checkInCode: String(UUID().uuidString.prefix(5)).uppercased())
        events.append(event)
        memberships.filter { $0.groupID == groupID }.forEach { member in
            notifications.insert(.init(id: UUID().uuidString, userEmail: member.userEmail, title: "New event", content: "\(title) was added to \(group(groupID)?.name ?? "your group").", createdAt: Date()), at: 0)
        }
    }

    func checkIn(with code: String) -> Bool {
        guard let event = events.first(where: { $0.checkInCode.uppercased() == code.uppercased() }) else { return false }
        guard !checkedIn(eventID: event.id) else { return true }
        checkIns.append(.init(id: UUID().uuidString, eventID: event.id, groupID: event.groupID, userEmail: user.email, creditsEarned: event.credits, createdAt: Date()))
        notifications.insert(.init(id: UUID().uuidString, userEmail: user.email, title: "Checked in", content: "+\(event.credits) credits for \(event.title).", createdAt: Date()), at: 0)
        return true
    }

    func sendMessage(groupID: String, text: String) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        messages.append(.init(id: UUID().uuidString, groupID: groupID, spaceID: nil, authorID: user.id, authorName: user.fullName, content: cleanText, createdAt: Date()))
    }

    func markNotificationRead(_ id: String) {
        if let index = notifications.firstIndex(where: { $0.id == id }) { notifications[index].read = true }
    }

    // MARK: - Image Persistence
    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    private var avatarFileURL: URL { documentsURL.appendingPathComponent("avatar.jpg") }
    private func bannerFileURL(for groupID: String) -> URL {
        documentsURL.appendingPathComponent("group_\(groupID)_banner.jpg")
    }

    func setUserAvatar(data: Data?) {
        if let data {
            try? data.write(to: avatarFileURL, options: .atomic)
            user.avatarImageData = data
        } else {
            try? FileManager.default.removeItem(at: avatarFileURL)
            user.avatarImageData = nil
        }
    }

    func setGroupBanner(groupID: String, data: Data?) {
        let url = bannerFileURL(for: groupID)
        if let data {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        if let index = groups.firstIndex(where: { $0.id == groupID }) {
            groups[index].bannerImageData = data
        }
    }

    private func loadPersistedImages() {
        if let data = try? Data(contentsOf: avatarFileURL) {
            user.avatarImageData = data
        }
        for idx in groups.indices {
            let gID = groups[idx].id
            let url = bannerFileURL(for: gID)
            if let data = try? Data(contentsOf: url) {
                groups[idx].bannerImageData = data
            }
        }
    }

    private func seed() {
        let now = Date()
        groups = [
            HiveGroup(id: "g1", name: "Marketing Hive", description: "Campaigns, launches, and weekly team rituals.", joinCode: "MKT123"),
            HiveGroup(id: "g2", name: "Design Studio", description: "Critiques, workshops, and product polish.", joinCode: "DSGN8"),
            HiveGroup(id: "g3", name: "Community Crew", description: "Member events, outreach, and volunteer credits.", joinCode: "CREW5")
        ]
        memberships = [
            Membership(id: "m1", groupID: "g1", userEmail: user.email, userName: user.fullName, role: .groupAdmin),
            Membership(id: "m2", groupID: "g2", userEmail: user.email, userName: user.fullName, role: .spaceAdmin),
            Membership(id: "m3", groupID: "g3", userEmail: user.email, userName: user.fullName, role: .member),
            Membership(id: "m4", groupID: "g1", userEmail: "maya@example.com", userName: "Maya Chen", role: .member),
            Membership(id: "m5", groupID: "g1", userEmail: "sam@example.com", userName: "Sam Rivera", role: .member)
        ]
        spaces = [
            HiveSpace(id: "s1", groupID: "g1", name: "Launch Team", description: "Private planning space for release work.", isPrivate: true),
            HiveSpace(id: "s2", groupID: "g1", name: "Content Calendar", description: "Editorial schedule and content assignments.", isPrivate: false),
            HiveSpace(id: "s3", groupID: "g2", name: "Critique Room", description: "Weekly design reviews.", isPrivate: false)
        ]
        events = [
            HiveEvent(id: "e1", groupID: "g1", spaceID: nil, title: "Weekly Standup", details: "Share blockers and wins.", start: now.addingTimeInterval(3600 * 6), location: "Conference Room B", credits: 1, checkInCode: "HIVE1", pinned: true),
            HiveEvent(id: "e2", groupID: "g2", spaceID: "s3", title: "Design Critique", details: "Bring one flow for feedback.", start: now.addingTimeInterval(3600 * 28), location: "Figma Jam", credits: 2, checkInCode: "PIXEL"),
            HiveEvent(id: "e3", groupID: "g3", spaceID: nil, title: "Community Night", details: "Volunteer orientation and planning.", start: now.addingTimeInterval(3600 * 72), location: "Main Hall", credits: 3, checkInCode: "CREW3")
        ]
        announcements = [
            Announcement(id: "a1", groupID: "g1", authorName: "Maya Chen", title: "Launch assets due", content: "Please upload final social graphics before Friday afternoon.", createdAt: now.addingTimeInterval(-3600), pinned: true),
            Announcement(id: "a2", groupID: "g2", authorName: "Sam Rivera", title: "Prototype review", content: "The mobile prototype is ready for another pass in critique.", createdAt: now.addingTimeInterval(-7200)),
            Announcement(id: "a3", groupID: "g3", authorName: "Avery Brooks", title: "Volunteer slots", content: "New Saturday morning shifts are open for sign-up.", createdAt: now.addingTimeInterval(-86400))
        ]
        checkIns = [.init(id: "c1", eventID: "past1", groupID: "g1", userEmail: user.email, creditsEarned: 2, createdAt: now.addingTimeInterval(-86400 * 3))]
        messages = [
            .init(id: "msg1", groupID: "g1", spaceID: nil, authorID: "u2", authorName: "Maya Chen", content: "Can everyone review the event plan today?", createdAt: now.addingTimeInterval(-3200)),
            .init(id: "msg2", groupID: "g1", spaceID: nil, authorID: user.id, authorName: user.fullName, content: "Yes — I’ll add notes after lunch.", createdAt: now.addingTimeInterval(-2800)),
            .init(id: "msg3", groupID: "g2", spaceID: nil, authorID: "u3", authorName: "Sam Rivera", content: "Critique starts at 3pm tomorrow.", createdAt: now.addingTimeInterval(-1900))
        ]
        notifications = [
            .init(id: "n1", userEmail: user.email, title: "Check-in available", content: "Use code HIVE1 at Weekly Standup.", createdAt: now.addingTimeInterval(-600)),
            .init(id: "n2", userEmail: user.email, title: "New announcement", content: "Marketing Hive posted Launch assets due.", createdAt: now.addingTimeInterval(-1500))
        ]
    }
}

// MARK: - Root

struct RootView: View {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @EnvironmentObject private var store: HiveStore
    @StateObject private var notifications = NotificationManager()

    @State private var selectedTab: HiveTab = .home

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { HomeView() }
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(HiveTab.home)

            NavigationStack { ChatView() }
                .tabItem { Label("Chats", systemImage: "message.fill") }
                .tag(HiveTab.chats)

            NavigationStack { GroupsView() }
                .tabItem { Label("Groups", systemImage: "person.3.fill") }
                .tag(HiveTab.groups)

            NavigationStack { EventsView() }
                .tabItem { Label("Events", systemImage: "calendar") }
                .tag(HiveTab.events)

            NavigationStack { ProfileView() }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                .tag(HiveTab.profile)
        }
        .tint(Color.hiveGold)
        .environmentObject(notifications)
        .onAppear {
            notifications.configure()
            notifications.updateAppBadge(count: store.unreadCount)
            if notifications.authorizationStatus == .authorized {
                notifications.registerForPushNotifications()
            }
            notifications.scheduleEventNotifications(for: store.events, myGroupIDs: store.myGroupIDs)
        }
        .onChange(of: store.unreadCount) { count in
            notifications.updateAppBadge(count: count)
        }
        .onChange(of: store.events) { _ in
            notifications.scheduleEventNotifications(for: store.events, myGroupIDs: store.myGroupIDs)
        }
        .onChange(of: notifications.preferences) { _ in
            notifications.scheduleEventNotifications(for: store.events, myGroupIDs: store.myGroupIDs)
        }
        .onChange(of: notifications.authorizationStatus) { status in
            if status == .authorized {
                notifications.registerForPushNotifications()
                notifications.scheduleEventNotifications(for: store.events, myGroupIDs: store.myGroupIDs)
            }
        }
        .onChange(of: store.announcements.count) { _ in
            if notifications.authorizationStatus == .authorized && notifications.preferences.groupUpdatesEnabled {
                if let latest = store.announcements.first(where: { store.myGroupIDs.contains($0.groupID) }) {
                    let groupName = store.group(latest.groupID)?.name ?? "Group"
                    notifications.postLocalNow(title: "New announcement in \(groupName)", body: latest.title)
                }
            }
        }
    }
}

enum HiveTab { case home, chats, groups, events, profile }

// MARK: - Shared UI

extension Color {
    // Brand & accents
    static let hiveGold = Color(red: 0xF5/255.0, green: 0xC3/255.0, blue: 0x1D/255.0) // #f5c31d
    static let hiveAccentDeep = Color(red: 0x8A/255.0, green: 0x62/255.0, blue: 0x00/255.0) // #8A6200

    // Text
    static let hiveTextPrimary = Color(red: 0x17/255.0, green: 0x17/255.0, blue: 0x17/255.0) // #171717
    static let hiveTextSecondary = Color(red: 0x5F/255.0, green: 0x63/255.0, blue: 0x68/255.0) // #5F6368
    static let hiveTextMuted = Color(red: 0x73/255.0, green: 0x73/255.0, blue: 0x73/255.0) // #737373

    // Surfaces
    static let hivePageBackground = Color(red: 0xF7/255.0, green: 0xF4/255.0, blue: 0xED/255.0) // #F7F4ED
    static let hiveGlassBackground = Color(red: 252.0/255.0, green: 250.0/255.0, blue: 245.0/255.0).opacity(0.78) // rgba(252,250,245,0.78)
    static let hiveGlassBackgroundAlt = Color.white.opacity(0.72) // rgba(255,255,255,0.72)
    static let hiveGlassBorder = Color(red: 120.0/255.0, green: 102.0/255.0, blue: 70.0/255.0).opacity(0.18) // rgba(120,102,70,0.18)

    // Accent backgrounds
    static let hiveAccentSoft = Color(red: 245.0/255.0, green: 195.0/255.0, blue: 29.0/255.0).opacity(0.18)
    static let hiveAccentStrong = Color(red: 245.0/255.0, green: 195.0/255.0, blue: 29.0/255.0).opacity(0.32)

    // Gradient companion & legacy
    static let hiveGoldDark = Color(red: 0.91, green: 0.71, blue: 0.30) // deeper gold for gradients
    static let hiveCream = Color(red: 0.97, green: 0.95, blue: 0.92)
    static let hiveSurface = Color(.secondarySystemGroupedBackground)
}

struct HiveBackground<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Color.hivePageBackground
                .ignoresSafeArea()
            LinearGradient(colors: [.hiveCream, Color(.systemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            content()
        }
    }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .background(Color.hiveGlassBackground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.hiveGlassBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 6)
    }
}

struct AvatarView: View {
      var name: String
      var size: CGFloat = 44
      var imageData: Data? = nil

      var body: some View {
          ZStack {
              if let imageData, let uiImage = UIImage(data: imageData) {
                  Image(uiImage: uiImage)
                      .resizable()
                      .scaledToFill()
                      .frame(width: size, height: size)
                      .clipShape(Circle())
              } else {
                  Circle()
                      .fill(LinearGradient(colors: [.hiveGold, .hiveGoldDark], startPoint: .topLeading, endPoint: .bottomTrailing))
                      .frame(width: size, height: size)
                      .overlay(
                          Text(initials)
                              .font(.system(size: size * 0.34, weight: .bold))
                              .foregroundStyle(Color.hiveTextPrimary.opacity(0.9))
                      )
              }
          }
          .overlay(
              Circle().stroke(Color.hiveGlassBorder, lineWidth: 1)
          )
          .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
          .accessibilityLabel(accessibilityLabel)
      }

      private var initials: String {
          name.split(separator: " ").prefix(2).map { String($0.prefix(1)) }.joined()
      }

      private var accessibilityLabel: String {
          if imageData != nil {
              return "Profile image for \(name)"
          } else {
              return "Initials for \(name)"
          }
      }
}

struct EmptyState: View {
    var icon: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Color.hiveTextSecondary)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(Color.hiveTextSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

extension Date {
    var timeText: String { formatted(date: .omitted, time: .shortened) }
    var relativeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var showingCheckIn = false
    @State private var showingNotifications = false

    var body: some View {
        HiveBackground {
            ScrollView {
                VStack(spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(greeting).font(.largeTitle.bold())
                            Text("Welcome to your Hive").foregroundStyle(Color.hiveTextSecondary)
                        }
                        Spacer()
                        Button { showingNotifications = true } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "bell.fill")
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.hiveGlassBorder, lineWidth: 1))
                                if store.unreadCount > 0 {
                                    Text("\(store.unreadCount)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(5)
                                        .background(.red, in: Circle())
                                        .offset(x: 6, y: -6)
                                }
                            }
                        }
                        AvatarView(name: store.user.fullName, imageData: store.user.avatarImageData)
                    }
                    Button { showingCheckIn = true } label: { QuickCheckInCard() }
                        .buttonStyle(.plain)
                    CreditsCard(total: store.totalCredits, groups: store.myGroups.count, events: store.checkIns.count)
                    UpcomingEventsCard(events: Array(store.upcomingEvents.prefix(3)))
                    AnnouncementsCard(announcements: Array(store.recentAnnouncements.prefix(3)))
                }
                .padding()
            }
        }
        .navigationBarHidden(true)
        .sheet(isPresented: $showingCheckIn) { CheckInSheet() }
        .sheet(isPresented: $showingNotifications) { NotificationsView() }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = firstName
        let base: String
        if hour < 12 { base = "Good morning" }
        else if hour < 18 { base = "Good afternoon" }
        else { base = "Good evening" }
        return name.isEmpty ? base + "!" : "\(base), \(name)!"
    }

    private var firstName: String {
        let parts = (store.user.fullName as NSString).components(separatedBy: " ")
        return parts.first ?? ""
    }
}

struct QuickCheckInCard: View {
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.hiveTextPrimary)
                .frame(width: 58, height: 58)
                .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 4) {
                Text("Quick Check-In").font(.headline).foregroundStyle(Color.hiveTextPrimary)
                Text("Enter your event code").font(.subheadline).foregroundStyle(Color.hiveTextPrimary.opacity(0.8))
            }
            Spacer()
            Image(systemName: "arrow.right")
                .foregroundStyle(Color.hiveTextPrimary)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.45), in: Circle())
        }
        .padding(18)
        .background(LinearGradient(colors: [.hiveGold, .hiveGoldDark], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
    }
}

struct CreditsCard: View {
    var total: Int
    var groups: Int
    var events: Int

    var body: some View {
        GlassCard {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.hiveGold.opacity(0.2), lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: min(CGFloat(total) / 20.0, 1))
                        .stroke(Color.hiveGold, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack {
                        Text("\(total)").font(.title.bold())
                        Text("credits earned").font(.caption).foregroundStyle(Color.hiveTextSecondary)
                    }
                }
                .frame(width: 110, height: 110)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Credits Summary").font(.headline)
                    Label("\(groups) active groups", systemImage: "person.3")
                    Label("\(events) check-ins", systemImage: "checkmark.seal")
                }
                Spacer()
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.clockwise")
                .font(.caption)
                .foregroundStyle(Color.hiveTextSecondary)
                .padding(8)
                .background(Color.hiveGlassBackgroundAlt, in: Circle())
                .overlay(Circle().stroke(Color.hiveGlassBorder, lineWidth: 1))
                .padding(6)
        }
    }
}

struct UpcomingEventsCard: View {
    var events: [HiveEvent]

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Upcoming Events").font(.headline)
                    Spacer()
                    NavigationLink("View All") { EventsView() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.hiveAccentDeep)
                }
                if events.isEmpty {
                    EmptyState(icon: "calendar", title: "No upcoming events", message: "Events from your groups will appear here.")
                }
                ForEach(events) { event in EventRow(event: event, compact: true) }
            }
        }
    }
}

struct AnnouncementsCard: View {
    var announcements: [Announcement]

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Announcements").font(.headline)
                if announcements.isEmpty {
                    EmptyState(icon: "megaphone", title: "No announcements", message: "Pinned and recent posts will appear here.")
                }
                ForEach(announcements) { ann in AnnouncementRow(announcement: ann) }
            }
        }
    }
}

// MARK: - Groups

struct GroupsView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var search = ""
    @State private var createOpen = false
    @State private var joinOpen = false

    var filtered: [HiveGroup] {
        search.isEmpty ? store.myGroups : store.myGroups.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        HiveBackground {
            List {
                Section {
                    ForEach(filtered) { group in
                        NavigationLink { GroupDetailView(groupID: group.id) } label: { GroupCard(group: group) }
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .searchable(text: $search, prompt: "Search groups...")
            .navigationTitle("My Groups")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Join") { joinOpen = true } }
                ToolbarItem(placement: .topBarTrailing) { Button { createOpen = true } label: { Image(systemName: "plus") } }
            }
        }
        .sheet(isPresented: $createOpen) { CreateGroupSheet() }
        .sheet(isPresented: $joinOpen) { JoinGroupSheet() }
    }
}

struct GroupCard: View {
    @EnvironmentObject private var store: HiveStore
    var group: HiveGroup

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.hiveGold.opacity(0.85))
                .frame(width: 58, height: 58)
                .overlay(Text(String(group.name.prefix(1))).font(.title2.bold()).foregroundStyle(.black.opacity(0.7)))
            VStack(alignment: .leading, spacing: 5) {
                Text(group.name).font(.headline)
                HStack(spacing: 8) {
                    Text(store.role(groupID: group.id).label)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.hiveGold.opacity(0.18), in: Capsule())
                    Label("\(store.memberCount(groupID: group.id))", systemImage: "person.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(group.description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 6)
    }
}

struct GroupDetailView: View {
    @EnvironmentObject private var store: HiveStore
    let groupID: String
    @State private var selected = "events"
    @State private var createEvent = false
    var group: HiveGroup? { store.group(groupID) }

    var body: some View {
        HiveBackground {
            if let group {
                ScrollView {
                    VStack(spacing: 16) {
                        GroupHero(group: group)
                        Picker("Section", selection: $selected) {
                            Text("Events").tag("events")
                            Text("Spaces").tag("spaces")
                            Text("Chat").tag("chat")
                            Text("People").tag("people")
                            Text("Posts").tag("posts")
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        GroupSection(groupID: groupID, selected: selected, createEvent: { createEvent = true })
                    }
                }
            } else {
                EmptyState(icon: "exclamationmark.triangle", title: "Group not found", message: "This group may have been removed.")
            }
        }
        .navigationTitle(group?.name ?? "Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let group = group {
                    GroupMuteToggle(groupID: group.id)
                }
            }
        }
        .sheet(isPresented: $createEvent) { CreateEventSheet(groupID: groupID) }
    }
}

struct GroupMuteToggle: View {
        @EnvironmentObject private var notifications: NotificationManager
        let groupID: String
        var body: some View {
            let isMuted = notifications.isGroupMuted(groupID)
            Button { notifications.setGroup(groupID, muted: !isMuted) } label: {
                Image(systemName: isMuted ? "bell.slash.fill" : "bell.fill")
            }
            .accessibilityLabel(isMuted ? "Unmute group" : "Mute group")
        }
    }

struct GroupHero: View {
      @EnvironmentObject private var store: HiveStore
      var group: HiveGroup
      @State private var bannerItem: PhotosPickerItem? = nil
      @State private var showPreview = false
      @State private var showCropper = false
      @State private var pendingImage: UIImage? = nil

      var body: some View {
          VStack(alignment: .leading, spacing: 12) {
              ZStack(alignment: .bottomLeading) {
                  bannerBackground
                      .frame(height: 180)
                      .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                      .overlay(
                          LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.0)], startPoint: .bottom, endPoint: .top)
                              .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                      )
                      .overlay(
                          RoundedRectangle(cornerRadius: 24, style: .continuous)
                              .stroke(Color.hiveGlassBorder, lineWidth: 0.5)
                      )
                      .shadow(color: .black.opacity(0.08), radius: 18, y: 10)
                      .contentShape(Rectangle())
                      .onTapGesture {
                          if store.group(group.id)?.bannerImageData != nil {
                              showPreview = true
                          }
                      }

                  VStack(alignment: .leading, spacing: 4) {
                      Text(group.name).font(.largeTitle.bold()).foregroundStyle(.white)
                          .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                      Text("\(store.memberCount(groupID: group.id)) members").foregroundStyle(.white.opacity(0.9))
                  }
                  .padding()

                  if canEditBanner {
                      PhotosPicker(selection: $bannerItem, matching: .images) {
                          Image(systemName: "camera.fill")
                              .font(.subheadline.weight(.semibold))
                              .foregroundStyle(.white)
                              .padding(10)
                              .background(.ultraThinMaterial, in: Circle())
                              .background(Color.black.opacity(0.35), in: Circle())
                              .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                              .padding(12)
                      }
                      .accessibilityLabel("Edit group banner")
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                      .contextMenu {
                          if store.group(group.id)?.bannerImageData != nil {
                              Button("Remove Banner Photo", role: .destructive) {
                                  updateBanner(with: nil)
                              }
                          }
                      }
                  }
              }
              .padding(.horizontal)

              GlassCard {
                  VStack(alignment: .leading, spacing: 10) {
                      Text(group.description)
                      HStack {
                          Text("Join Code:").foregroundStyle(Color.hiveTextSecondary)
                          Text(group.joinCode).font(.system(.body, design: .monospaced).weight(.bold))
                          Spacer()
                          Image(systemName: "doc.on.doc")
                      }
                  }
              }
              .padding(.horizontal)
          }
          .onChange(of: bannerItem) { item in
              guard let item else { return }
              Task {
                  if let data = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: data) {
                      pendingImage = ui
                      showCropper = true
                  }
              }
          }
          .fullScreenCover(isPresented: $showPreview) {
              if let data = store.group(group.id)?.bannerImageData, let ui = UIImage(data: data) {
                  BannerPreviewView(image: ui) { showPreview = false }
              } else {
                  Color.black.ignoresSafeArea().overlay(Button("Close") { showPreview = false }.foregroundStyle(.white))
              }
          }
          .sheet(isPresented: $showCropper) {
              if let selectedImage = pendingImage {
                  BannerCropperView(image: selectedImage) {
                      showCropper = false
                      pendingImage = nil
                  } onComplete: { data in
                      updateBanner(with: data)
                      showCropper = false
                      pendingImage = nil
                  }
              } else {
                  EmptyView()
              }
          }
      }

      private var canEditBanner: Bool {
          let role = store.role(groupID: group.id)
          return role == .groupAdmin || role == .spaceAdmin
      }

      @ViewBuilder private var bannerBackground: some View {
          if let data = store.group(group.id)?.bannerImageData, let ui = UIImage(data: data) {
              Image(uiImage: ui)
                  .resizable()
                  .scaledToFill()
                  .contentShape(Rectangle())
          } else {
              LinearGradient(colors: [.hiveGold, .hiveGoldDark], startPoint: .topLeading, endPoint: .bottomTrailing)
          }
      }

      private func updateBanner(with data: Data?) {
          store.setGroupBanner(groupID: group.id, data: data)
      }
  }

struct BannerPreviewView: View {
    let image: UIImage
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .ignoresSafeArea()
            VStack {
                HStack {
                    Spacer()
                    Button { onClose() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding()
                }
                Spacer()
            }
        }
    }
}

struct BannerCropperView: View {
    let image: UIImage
    let onCancel: () -> Void
    let onComplete: (Data) -> Void

    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var cropSize: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let width = min(geo.size.width - 32, 600)
                let height = width * 9.0 / 16.0

                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack {
                        Spacer()
                        ZStack {
                            // Dimmed background
                            Color.black.opacity(0.6).ignoresSafeArea()
                            // Cropping area
                            ZStack {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: width, height: height)
                                    .scaleEffect(scale)
                                    .offset(offset)
                                    .clipped()
                            }
                            .frame(width: width, height: height)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.6), lineWidth: 1))
                        }
                        .frame(height: height)
                        Spacer()
                        Text("Pinch and drag to position")
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.bottom, 8)
                    }
                }
                .onAppear {
                    cropSize = CGSize(width: width, height: height)
                }
                .gesture(MagnificationGesture().onChanged { value in
                    scale = max(1.0, value)
                })
                .simultaneousGesture(DragGesture().onChanged { value in
                    offset = value.translation
                })
            }
            .navigationTitle("Crop Banner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Use Photo") {
                    let data = renderCroppedImage()
                    onComplete(data)
                }}
            }
        }
    }

    private func renderCroppedImage() -> Data {
        // Target export size with 16:9 aspect
        let cropAspect: CGFloat = 16.0/9.0
        let targetWidth: CGFloat = 1600
        let targetHeight: CGFloat = targetWidth / cropAspect

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetWidth, height: targetHeight))
        let data = renderer.jpegData(withCompressionQuality: 0.9) { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

            let imgSize = image.size
            let baseScale = max(targetWidth / imgSize.width, targetHeight / imgSize.height)
            let actualScale = baseScale * max(scale, 1.0)

            let drawSize = CGSize(width: imgSize.width * actualScale, height: imgSize.height * actualScale)

            // Map offset from view space (cropSize) to pixel space (target size)
            let sx = targetWidth / max(cropSize.width, 1)
            let sy = targetHeight / max(cropSize.height, 1)
            let translated = CGPoint(x: -offset.width * sx, y: -offset.height * sy)

            let origin = CGPoint(x: (targetWidth - drawSize.width) / 2.0 + translated.x,
                                 y: (targetHeight - drawSize.height) / 2.0 + translated.y)

            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return data
    }
}

struct GroupSection: View {
      @EnvironmentObject private var store: HiveStore
      var groupID: String
      var selected: String
      var createEvent: () -> Void

      var body: some View {
          VStack(spacing: 12) {
              switch selected {
              case "events":
                  Button(action: createEvent) {
                      Label("Create Event", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                  }
                  .buttonStyle(.borderedProminent)
                  .tint(Color.hiveGoldDark)
                  .padding(.horizontal)
                  ForEach(store.events.filter { $0.groupID == groupID }.sorted { $0.start < $1.start }) { EventRow(event: $0).padding(.horizontal) }
              case "spaces":
                  ForEach(store.spaces.filter { $0.groupID == groupID }) { space in SpaceRow(space: space).padding(.horizontal) }
              case "chat":
                  ChatThreadView(groupID: groupID).frame(minHeight: 500)
              case "people":
                  ForEach(store.memberships.filter { $0.groupID == groupID }) { member in MemberRow(member: member).padding(.horizontal) }
              default:
                  ForEach(store.announcements.filter { $0.groupID == groupID }) { AnnouncementRow(announcement: $0).padding(.horizontal) }
              }
          }
          .padding(.bottom, 30)
      }
  }

// MARK: - Events

struct EventsView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var filter = "upcoming"
    @State private var showingCheckIn = false

    var filteredEvents: [HiveEvent] {
        let today = Calendar.current.startOfDay(for: Date())
        let allEvents = store.events.filter { store.myGroupIDs.contains($0.groupID) }
        switch filter {
        case "today": return allEvents.filter { Calendar.current.isDateInToday($0.start) }
        case "past": return allEvents.filter { $0.start < today }
        default: return allEvents.filter { $0.start >= today }.sorted { $0.start < $1.start }
        }
    }

    var body: some View {
        HiveBackground {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Filter", selection: $filter) {
                        Text("Upcoming").tag("upcoming")
                        Text("Today").tag("today")
                        Text("Past").tag("past")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    Button { showingCheckIn = true } label: { QuickCheckInCard() }
                        .buttonStyle(.plain)
                        .padding(.horizontal)
                    ForEach(filteredEvents) { EventRow(event: $0).padding(.horizontal) }
                    if filteredEvents.isEmpty {
                        EmptyState(icon: "calendar.badge.exclamationmark", title: "No events", message: "Try a different filter or create a group event.")
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Events")
        }
        .sheet(isPresented: $showingCheckIn) { CheckInSheet() }
    }
}

struct EventRow: View {
    @EnvironmentObject private var store: HiveStore
    var event: HiveEvent
    var compact = false

    var body: some View {
        GlassCard(padding: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack {
                    Text(event.start.formatted(.dateTime.month(.abbreviated)))
                        .font(.caption2)
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                    Text(event.start.formatted(.dateTime.day()))
                        .font(.title3.bold())
                }
                .frame(width: 58, height: 58)
                .background(Color.hiveGold.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if event.pinned { Image(systemName: "pin.fill").foregroundStyle(Color.hiveGoldDark) }
                        Text(event.title).font(.headline)
                    }
                    Text(store.group(event.groupID)?.name ?? "Group").font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        Label(event.start.timeText, systemImage: "clock")
                        Label(event.location, systemImage: "mappin.and.ellipse")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    if !compact { Text(event.details).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                VStack(spacing: 6) {
                    Text("+\(event.credits)")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.hiveGold.opacity(0.18), in: Capsule())
                    if store.checkedIn(eventID: event.id) { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green) }
                }
            }
        }
    }
}

// MARK: - Chat

struct ChatView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var selectedGroupID: String?

    var body: some View {
        HiveBackground {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(store.myGroups) { group in
                            Button { selectedGroupID = group.id } label: {
                                Text(group.name)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background((selectedGroupID ?? store.myGroups.first?.id) == group.id ? Color.hiveGold : Color.hiveSurface, in: Capsule())
                                    .foregroundStyle(Color.hiveTextPrimary)
                            }
                        }
                    }
                    .padding()
                }
                if let id = selectedGroupID ?? store.myGroups.first?.id {
                    ChatThreadView(groupID: id)
                } else {
                    EmptyState(icon: "message", title: "No chats", message: "Join a group to start chatting.")
                }
            }
            .navigationTitle("Chats")
        }
    }
}

struct ChatThreadView: View {
    @EnvironmentObject private var store: HiveStore
    let groupID: String
    @State private var draft = ""

    var groupMessages: [ChatMessage] {
        store.messages.filter { $0.groupID == groupID }.sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(groupMessages) { msg in MessageBubble(message: msg).id(msg.id) }
                    }
                    .padding()
                }
                .onChange(of: groupMessages.count) { _ in
                    if let last = groupMessages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            HStack(spacing: 10) {
                TextField("Message \(store.group(groupID)?.name ?? "group")", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Button {
                    store.sendMessage(groupID: groupID, text: draft)
                    draft = ""
                } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.hiveGoldDark)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
            .background(.ultraThinMaterial)
        }
    }
}

struct MessageBubble: View {
    @EnvironmentObject private var store: HiveStore
    var message: ChatMessage
    var mine: Bool { message.authorID == store.user.id }

    var body: some View {
        HStack {
            if mine { Spacer() }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                Text(message.authorName).font(.caption).foregroundStyle(Color.hiveTextSecondary)
                Text(message.content)
                    .padding(12)
                    .background(mine ? Color.hiveGold : Color.hiveSurface, in: RoundedRectangle(cornerRadius: 18))
                Text(message.createdAt.relativeText).font(.caption2).foregroundStyle(Color.hiveTextSecondary)
            }
            if !mine { Spacer() }
        }
    }
}

// MARK: - Profile / Supporting Views

struct ProfileView: View {
    @EnvironmentObject private var store: HiveStore
    @State private var selectedItem: PhotosPickerItem? = nil

    var body: some View {
        HiveBackground {
            List {
                Section {
                    HStack(spacing: 16) {
                        PhotosPicker(selection: $selectedItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                AvatarView(name: store.user.fullName, size: 72, imageData: store.user.avatarImageData)
                                Image(systemName: "camera.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(Color.black.opacity(0.6), in: Circle())
                                    .offset(x: 2, y: 2)
                            }
                        }
                        .accessibilityLabel("Edit profile photo")
                        .contextMenu {
                            if store.user.avatarImageData != nil {
                                Button("Remove Photo", role: .destructive) {
                                    store.setUserAvatar(data: nil)
                                }
                            }
                        }
                        VStack(alignment: .leading) {
                            Text(store.user.fullName).font(.title2.bold())
                            Text(store.user.email).foregroundStyle(Color.hiveTextSecondary)
                        }
                    }
                }
                Section("Stats") {
                    Label("\(store.totalCredits) credits earned", systemImage: "star.circle")
                    Label("\(store.myGroups.count) groups", systemImage: "person.3")
                    Label("\(store.checkIns.count) check-ins", systemImage: "checkmark.seal")
                }
                Section("Credit History") {
                    ForEach(store.checkIns.sorted { $0.createdAt > $1.createdAt }) { checkIn in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(store.group(checkIn.groupID)?.name ?? "Group")
                                Text(checkIn.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("+\(checkIn.creditsEarned)").font(.headline).foregroundStyle(Color.hiveGoldDark)
                        }
                    }
                }
                Section("Notifications") {
                    ForEach(store.notifications.filter { $0.userEmail == store.user.email }) { note in
                        VStack(alignment: .leading) {
                            Text(note.title).font(.headline)
                            Text(note.content).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Profile")
            .onChange(of: selectedItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        store.setUserAvatar(data: data)
                    }
                }
            }
        }
    }
}

struct NotificationsView: View {
    @EnvironmentObject private var store: HiveStore
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                if notifications.authorizationStatus != .authorized {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Notifications are off").font(.headline)
                            Text("Turn on notifications to get event reminders, check-in prompts, and group updates.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            HStack {
                                if notifications.authorizationStatus == .notDetermined {
                                    Button("Enable Notifications") { notifications.requestAuthorization() }
                                        .buttonStyle(.borderedProminent)
                                } else {
                                    Button("Open Settings") { notifications.openSystemSettings() }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                ForEach(store.notifications.filter { $0.userEmail == store.user.email }) { note in
                    Button { store.markNotificationRead(note.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if !note.read { Circle().fill(Color.hiveGold).frame(width: 8, height: 8) }
                                Text(note.title).font(.headline)
                            }
                            Text(note.content).foregroundStyle(.secondary)
                            Text(note.createdAt.relativeText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Notifications")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Settings") { showSettings = true } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showSettings) { NotificationSettingsView() }
        }
    }
}

struct NotificationSettingsView: View {
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.dismiss) private var dismiss

    private var allowBadges: Binding<Bool> {
        Binding(get: { notifications.preferences.allowBadges }, set: { notifications.preferences.allowBadges = $0 })
    }
    private var eventReminders: Binding<Bool> {
        Binding(get: { notifications.preferences.eventRemindersEnabled }, set: { notifications.preferences.eventRemindersEnabled = $0 })
    }
    private var checkInReminders: Binding<Bool> {
        Binding(get: { notifications.preferences.checkInRemindersEnabled }, set: { notifications.preferences.checkInRemindersEnabled = $0 })
    }
    private var groupUpdates: Binding<Bool> {
        Binding(get: { notifications.preferences.groupUpdatesEnabled }, set: { notifications.preferences.groupUpdatesEnabled = $0 })
    }
    private var sounds: Binding<Bool> {
        Binding(get: { notifications.preferences.soundsEnabled }, set: { notifications.preferences.soundsEnabled = $0 })
    }
    private var leadTime: Binding<Int> {
        Binding(get: { notifications.preferences.leadTimeMinutes }, set: { notifications.preferences.leadTimeMinutes = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Permissions") {
                    HStack {
                        Label(statusLabel, systemImage: statusIcon)
                        Spacer()
                        if notifications.authorizationStatus == .notDetermined {
                            Button("Enable") { notifications.requestAuthorization() }
                        } else if notifications.authorizationStatus == .denied {
                            Button("Open Settings") { notifications.openSystemSettings() }
                        }
                    }
                }
                Section("Notifications") {
                    Toggle("Event reminders", isOn: eventReminders)
                    Toggle("Check-in reminders", isOn: checkInReminders)
                    Toggle("Group updates", isOn: groupUpdates)
                    Toggle("Sounds", isOn: sounds)
                    Toggle("Badges", isOn: allowBadges)
                    Stepper("Reminder lead time: \(leadTime.wrappedValue) min", value: leadTime, in: 0...240, step: 5)
                }
                Section(footer: Text("Reminders are scheduled for upcoming events in your groups.")) { EmptyView() }
            }
            .navigationTitle("Notifications")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private var statusLabel: String {
        switch notifications.authorizationStatus {
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .notDetermined: return "Not determined"
        case .provisional: return "Provisional"
        case .ephemeral: return "Ephemeral"
        @unknown default: return "Unknown"
        }
    }
    private var statusIcon: String {
        notifications.authorizationStatus == .authorized ? "bell.badge.fill" : "bell.slash"
    }
}

struct AnnouncementRow: View {
    @EnvironmentObject private var store: HiveStore
    var announcement: Announcement

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if announcement.pinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Color.hiveAccentDeep)
                        Text("Pinned").font(.caption.weight(.semibold)).foregroundStyle(Color.hiveAccentDeep)
                    }
                    Spacer()
                    Text(store.group(announcement.groupID)?.name ?? "")
                        .font(.caption)
                        .foregroundStyle(Color.hiveTextSecondary)
                }
                HStack(alignment: .top, spacing: 10) {
                    AvatarView(name: announcement.authorName, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(announcement.authorName).font(.subheadline.weight(.semibold))
                        Text(announcement.title).font(.headline)
                        Text(announcement.content).font(.subheadline).foregroundStyle(Color.hiveTextSecondary)
                        Text(announcement.createdAt.relativeText).font(.caption).foregroundStyle(Color.hiveTextSecondary)
                    }
                }
            }
            .padding(12)
            .background(Color.hiveGlassBackgroundAlt, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.hiveGlassBorder, lineWidth: 1))
        }
    }
}

struct SpaceRow: View {
    var space: HiveSpace
    var body: some View {
        GlassCard {
            HStack {
                Image(systemName: space.isPrivate ? "lock.fill" : "person.2.fill").foregroundStyle(Color.hiveGoldDark)
                VStack(alignment: .leading) {
                    Text(space.name).font(.headline)
                    Text(space.description).font(.caption).foregroundStyle(Color.hiveTextSecondary)
                }
                Spacer()
            }
        }
    }
}

struct MemberRow: View {
    @EnvironmentObject private var store: HiveStore
    var member: Membership
    var body: some View {
        GlassCard {
            HStack {
                AvatarView(name: member.userName, imageData: member.userEmail == store.user.email ? store.user.avatarImageData : nil)
                VStack(alignment: .leading) {
                    Text(member.userName).font(.headline)
                    Text(member.role.label).font(.caption).foregroundStyle(Color.hiveTextSecondary)
                }
                Spacer()
            }
        }
    }
}

// MARK: - Sheets

struct CheckInSheet: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var status: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "qrcode.viewfinder").font(.system(size: 64)).foregroundStyle(Color.hiveGoldDark)
                Text("Enter Event Code").font(.title2.bold())
                TextField("Example: HIVE1", text: $code)
                    .textInputAutocapitalization(.characters)
                    .multilineTextAlignment(.center)
                    .font(.title2.monospaced())
                    .padding()
                    .background(Color.hiveSurface, in: RoundedRectangle(cornerRadius: 18))
                Button("Check In") {
                    status = store.checkIn(with: code) ? "You’re checked in!" : "No event found for that code."
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.hiveGoldDark)
                .controlSize(.large)
                if let status {
                    Text(status).font(.headline).foregroundStyle(status.contains("checked") ? .green : .red)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Quick Check-In")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct CreateGroupSheet: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Group name", text: $name)
                TextField("Description", text: $description, axis: .vertical)
            }
            .navigationTitle("Create Group")
            .toolbar {
                Button("Cancel") { dismiss() }
                Button("Create") {
                    store.createGroup(name: name, description: description)
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

struct JoinGroupSheet: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Join code", text: $code).textInputAutocapitalization(.characters)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Join Group")
            .toolbar {
                Button("Cancel") { dismiss() }
                Button("Join") {
                    if store.joinGroup(code: code) { dismiss() } else { error = "No group found for that code." }
                }
            }
        }
    }
}

struct CreateEventSheet: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dismiss) private var dismiss
    let groupID: String
    @State private var title = ""
    @State private var details = ""
    @State private var start = Date().addingTimeInterval(3600)
    @State private var location = ""
    @State private var credits = 1

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                TextField("Details", text: $details, axis: .vertical)
                DatePicker("Start", selection: $start)
                TextField("Location", text: $location)
                Stepper("Credits: \(credits)", value: $credits, in: 1...10)
            }
            .navigationTitle("Create Event")
            .toolbar {
                Button("Cancel") { dismiss() }
                Button("Create") {
                    store.createEvent(groupID: groupID, title: title, details: details, start: start, location: location, credits: credits)
                    dismiss()
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

#Preview {
    RootView().environmentObject(HiveStore()).environmentObject(NotificationManager())
}

