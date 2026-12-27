import KettuKit
import SwiftUI

/// A settings page Search can find: this device's own pages, and the sections of each computer's
/// settings the app shows. No host lists its settings to a device, so the app keeps this index of
/// what it draws.
struct SettingsEntry: Identifiable {
  let id: String
  let title: String
  /// What it is about, or the computer it belongs to.
  let detail: String
  let icon: ImageResource
  let route: AppRoute
  /// The computer it belongs to; none for this device's own.
  var host: HostModel?

  @MainActor static func index(_ app: AppModel) -> [SettingsEntry] {
    let device = UIDevice.current.model
    var out: [SettingsEntry] = [
      .init(
        id: "settings", title: String(localized: "You"),
        detail: String(localized: "Account, computers, this \(device) and the connection"), icon: .user,
        route: .settings),
      .init(
        id: "name", title: String(localized: "Name"),
        detail: String(localized: "What your computers call this \(device)"), icon: .phone,
        route: .you(.name)),
      .init(
        id: "notifications", title: String(localized: "Notifications"),
        detail: String(localized: "What Tutti tells you about, and how"), icon: .bell,
        route: .you(.notifications)),
      .init(
        id: "notification-sounds", title: String(localized: "Notification sounds"),
        detail: String(localized: "Alert tones by status and Dynamic Island sound alerts"), icon: .volume,
        route: .you(.notificationSounds)),
      .init(
        id: "lock", title: AppLock.biometryTitleString,
        detail: AppLock.settingsSearchDetail, icon: AppLock.biometryIcon,
        route: .you(.lock)),
      .init(
        id: "input", title: String(localized: "Input"),
        detail: String(localized: "Return key and sending while a turn runs"), icon: .keyboard,
        route: .you(.input)),
      .init(
        id: "appearance", title: String(localized: "Appearance"),
        detail: String(localized: "Theme, color mode and text size"), icon: .appearance,
        route: .you(.appearance)),
      .init(
        id: "app-icon", title: String(localized: "App icon"),
        detail: String(localized: "Tutti's icon on the Home Screen"), icon: .apps, route: .you(.appIcon)),
      .init(
        id: "language", title: String(localized: "Language"),
        detail: String(localized: "The language Tutti speaks"), icon: .language, route: .language),
      .init(
        id: "storage", title: String(localized: "Storage"),
        detail: String(localized: "What this \(device) keeps, and clearing it"), icon: .database,
        route: .you(.storage)),
      .init(
        id: "computers", title: String(localized: "Computers"),
        detail: String(localized: "Add, manage and remove your computers"), icon: .computer, route: .hosts),
      .init(
        id: "routines", title: String(localized: "Routines"),
        detail: String(localized: "Prompts your computers run on a schedule"), icon: .routines,
        route: .routines(hostId: nil)),
      .init(
        id: "relay", title: String(localized: "Relay"),
        detail: String(localized: "Reach your computers from any network, or keep to your own"), icon: .relay,
        route: .you(.connection)),
      .init(
        id: "help", title: String(localized: "Help"), detail: String(localized: "Docs, reporting a problem and GitHub"),
        icon: .help, route: .you(.help)),
      .init(
        id: "whats-new", title: String(localized: "What's new"),
        detail: String(localized: "What each version of the app brought"), icon: .sparkles,
        route: .you(.whatsNew)),
      .init(
        id: "about", title: String(localized: "About Tutti"),
        detail: String(localized: "The version, the source and privacy"), icon: .info, route: .you(.about)),
      .init(
        id: "acknowledgements", title: String(localized: "Acknowledgements"),
        detail: String(localized: "The open source Tutti uses"), icon: .doc, route: .you(.acknowledgements)),
    ]
    if app.account.account != nil {
      out.insert(
        .init(
          id: "account", title: String(localized: "Account"),
          detail: String(localized: "Your Tutti account, its plan and where it is signed in"), icon: .user,
          route: .you(.account)), at: 1)
    }
    for host in app.hosts {
      let name = host.displayName
      let entries: [(String, String, ImageResource, AppRoute)] = [
        ("settings", String(localized: "Computer settings"), .settings, .host(host.id)),
        ("agents", String(localized: "Agents"), .robot, .manage(host.id, .agents)),
        ("providers", String(localized: "Model providers"), .plug, .manage(host.id, .providers)),
        ("new-sessions", String(localized: "New sessions"), .newSession, .hostSettings(host.id)),
        ("remote", String(localized: "Remote control"), .devices, .manage(host.id, .remote)),
        ("relay", String(localized: "Relay"), .relay, .manage(host.id, .relay)),
        ("notify", String(localized: "Notifications from this computer"), .bell, .hostNotifications(host.id)),
        ("updates", String(localized: "Updates"), .download, .manage(host.id, .updates)),
        ("report", String(localized: "Report a problem"), .flag, .manage(host.id, .report)),
        ("memory", String(localized: "Memory"), .memory, .manage(host.id, .memory)),
        ("ssh", String(localized: "SSH servers"), .server, .manage(host.id, .sshServers)),
        ("storage", String(localized: "Storage"), .database, .manage(host.id, .storage)),
        ("cloud-sync", String(localized: "Cloud sync"), .cloud, .manage(host.id, .cloudSync)),
        ("git", String(localized: "Git"), .branch, .manage(host.id, .developerTools)),
        ("archived", String(localized: "Archived sessions"), .archive, .archivedSessions(host.id)),
        ("permissions", String(localized: "Permissions"), .shield, .manage(host.id, .permissions)),
        ("sharing", String(localized: "Sharing"), .share, .manage(host.id, .advanced)),
        ("terminal", String(localized: "Terminal"), .terminal, .hostTerminal(host.id)),
        ("files", String(localized: "Files"), .folder, .hostFiles(host.id, path: nil)),
        ("mobile-devices", String(localized: "Mobile devices"), .phone, .hostDevices(host.id)),
        ("advanced", String(localized: "Advanced"), .wrench, .manage(host.id, .advanced)),
      ]
      for (key, title, icon, route) in entries {
        out.append(.init(id: "\(host.id)/\(key)", title: title, detail: name, icon: icon, route: route, host: host))
      }
    }
    return out
  }
}
