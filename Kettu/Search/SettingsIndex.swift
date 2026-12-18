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
  let target: Target

  enum Target {
    case route(AppRoute)
    case view(() -> AnyView)
  }

  @ViewBuilder func page() -> some View {
    switch target {
    case .route(let route): RouteView(route: route)
    case .view(let make): make()
    }
  }

  @MainActor static func index(_ app: AppModel) -> [SettingsEntry] {
    let device = UIDevice.current.model
    var out: [SettingsEntry] = [
      .init(
        id: "settings", title: String(localized: "You"),
        detail: String(localized: "Account, computers, this \(device) and the connection"), icon: .user,
        target: .route(.settings)),
      .init(
        id: "name", title: String(localized: "Name"),
        detail: String(localized: "What your computers call this \(device)"), icon: .phone,
        target: .route(.you(.name))),
      .init(
        id: "notifications", title: String(localized: "Notifications"),
        detail: String(localized: "What Tutti tells you about, and how"), icon: .bell,
        target: .route(.you(.notifications))),
      .init(
        id: "lock", title: AppLock.biometryTitleString,
        detail: AppLock.settingsSearchDetail, icon: AppLock.biometryIcon,
        target: .route(.you(.lock))),
      .init(
        id: "input", title: String(localized: "Input"),
        detail: String(localized: "Return key and sending while a turn runs"), icon: .keyboard,
        target: .route(.you(.input))),
      .init(
        id: "appearance", title: String(localized: "Appearance"),
        detail: String(localized: "Theme, color mode and text size"), icon: .appearance,
        target: .route(.you(.appearance))),
      .init(
        id: "app-icon", title: String(localized: "App icon"),
        detail: String(localized: "Tutti's icon on the Home Screen"), icon: .apps, target: .route(.you(.appIcon))),
      .init(
        id: "language", title: String(localized: "Language"),
        detail: String(localized: "The language Tutti speaks"), icon: .language, target: .route(.language)),
      .init(
        id: "storage", title: String(localized: "Storage"),
        detail: String(localized: "What this \(device) keeps, and clearing it"), icon: .database,
        target: .route(.you(.storage))),
      .init(
        id: "computers", title: String(localized: "Computers"),
        detail: String(localized: "Add, manage and remove your computers"), icon: .computer, target: .route(.hosts)),
      .init(
        id: "routines", title: String(localized: "Routines"),
        detail: String(localized: "Prompts your computers run on a schedule"), icon: .routines,
        target: .route(.routines(hostId: nil))),
      .init(
        id: "relay", title: String(localized: "Relay"),
        detail: String(localized: "Reach your computers from any network, or keep to your own"), icon: .relay,
        target: .route(.you(.connection))),
      .init(
        id: "help", title: String(localized: "Help"), detail: String(localized: "Docs, reporting a problem and GitHub"),
        icon: .help, target: .route(.you(.help))),
      .init(
        id: "whats-new", title: String(localized: "What's new"),
        detail: String(localized: "What each version of the app brought"), icon: .sparkles,
        target: .route(.you(.whatsNew))),
      .init(
        id: "about", title: String(localized: "About Tutti"),
        detail: String(localized: "The version, the source and privacy"), icon: .info, target: .route(.you(.about))),
      .init(
        id: "acknowledgements", title: String(localized: "Acknowledgements"),
        detail: String(localized: "The open source Tutti uses"), icon: .doc, target: .route(.you(.acknowledgements))),
    ]
    if app.account.account != nil {
      out.insert(
        .init(
          id: "account", title: String(localized: "Account"),
          detail: String(localized: "Your Tutti account, its plan and where it is signed in"), icon: .user,
          target: .route(.you(.account))), at: 1)
    }
    for host in app.hosts {
      let name = host.displayName
      let settings = AppRoute.hostSettings(host.id)
      let entries: [(String, String, ImageResource, AppRoute)] = [
        ("settings", String(localized: "Computer settings"), .settings, settings),
        ("agents", String(localized: "Agents"), .robot, .manage(host.id, .agents)),
        ("remote", String(localized: "Remote access"), .relay, .manage(host.id, .remote)),
        ("notify", String(localized: "Notifications from this computer"), .bell, .hostNotifications(host.id)),
        ("updates", String(localized: "Updates"), .download, .manage(host.id, .updates)),
        ("report", String(localized: "Report a problem"), .flag, .manage(host.id, .report)),
        ("memory", String(localized: "Memory"), .memory, settings),
        ("usage", String(localized: "Usage"), .usage, settings),
        ("git", String(localized: "Git"), .branch, settings),
        ("archived", String(localized: "Archived sessions"), .archive, .archivedSessions(host.id)),
        ("artifacts", String(localized: "Artifacts"), .artifacts, settings),
        ("sharing", String(localized: "Sharing"), .share, settings),
        ("terminal", String(localized: "Terminal"), .terminal, settings),
        ("computer-use", String(localized: "Computer use"), .cursor, settings),
        ("devices", String(localized: "Mobile devices"), .phone, settings),
        ("advanced", String(localized: "Advanced"), .wrench, settings),
      ]
      for (key, title, icon, route) in entries {
        out.append(.init(id: "\(host.id)/\(key)", title: title, detail: name, icon: icon, target: .route(route)))
      }
    }
    return out
  }
}
