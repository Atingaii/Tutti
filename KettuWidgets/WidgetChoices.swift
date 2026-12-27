import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

// What a widget's settings offer, read from what the app last wrote.

/// Where the Sessions and Overview widgets look: one computer, one Bot or one project; everything
/// when nothing is picked. A computer keeps its plain id, as widgets placed before the others were
/// offered saved it.
struct SessionHostFilter: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
  static let defaultQuery = SessionHostQuery()

  private static let botPrefix = "bot|"
  private static let projectPrefix = "project|"

  let id: String
  let name: String
  var detail: String?

  var displayRepresentation: DisplayRepresentation {
    let image = id.hasPrefix(Self.botPrefix) ? Glance.faceImage(String(id.dropFirst(Self.botPrefix.count))) : nil
    if let detail { return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: image) }
    return DisplayRepresentation(title: "\(name)", subtitle: nil, image: image)
  }

  static func bot(_ bot: BotCard) -> SessionHostFilter {
    SessionHostFilter(id: botPrefix + bot.id, name: bot.name)
  }

  static func project(_ project: ProjectCard) -> SessionHostFilter {
    SessionHostFilter(id: projectPrefix + project.id, name: project.name, detail: project.hostName)
  }

  /// The computer picked, when it is one.
  var hostId: String? { id.hasPrefix(Self.botPrefix) || id.hasPrefix(Self.projectPrefix) ? nil : id }

  func narrow(_ snapshot: SessionsSnapshot) -> SessionsSnapshot {
    if id.hasPrefix(Self.botPrefix) { return snapshot.filtered(bot: String(id.dropFirst(Self.botPrefix.count))) }
    if id.hasPrefix(Self.projectPrefix) {
      return snapshot.filtered(project: String(id.dropFirst(Self.projectPrefix.count)))
    }
    return snapshot.filtered(hostId: id)
  }
}

struct SessionHostQuery: EntityQuery {
  func entities(for identifiers: [SessionHostFilter.ID]) async throws -> [SessionHostFilter] {
    all().filter { identifiers.contains($0.id) }
  }

  func suggestedEntities() async throws -> [SessionHostFilter] { all() }

  private func all() -> [SessionHostFilter] {
    guard let snapshot = Glance.sessions() else { return [] }
    return snapshot.availableHosts.map { SessionHostFilter(id: $0.id, name: $0.name) }
      + (snapshot.bots ?? []).map(SessionHostFilter.bot)
      + (snapshot.projects ?? []).map(SessionHostFilter.project)
  }
}

/// Whether a limit counts up to full or down to empty.
nonisolated enum LimitMetricMode: String, AppEnum, Sendable {
  case used
  case remaining

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
  static let caseDisplayRepresentations: [LimitMetricMode: DisplayRepresentation] = [
    .used: "Used",
    .remaining: "Left",
  ]
}

/// One window, or one model pool's window, of an account.
struct LimitWindowChoice: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Window"
  static let defaultQuery = LimitWindowQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

  init(_ selection: WidgetWindowSelection) {
    id = selection.id
    name = Self.displayName(for: selection)
  }

  static func displayName(for selection: WidgetWindowSelection) -> String {
    let window: String =
      switch selection.kind {
      case .dual: String(localized: "7 days and 5 hours")
      case .fiveHour: String(localized: "5 hours")
      case .weekly: String(localized: "7 days")
      case .other:
        switch selection.windowId {
        case "monthly": String(localized: "This month")
        case "annual": String(localized: "This year")
        default: selection.windowId ?? String(localized: "Plan limits")
        }
      }
    if let scope = selection.scope, !scope.isEmpty {
      return "\(WidgetWindowSelection.shortScope(scope)) · \(window)"
    }
    return window
  }
}

/// Rebuilds a saved window from its id.
struct LimitWindowQuery: EntityQuery {
  func entities(for identifiers: [LimitWindowChoice.ID]) async throws -> [LimitWindowChoice] {
    identifiers.compactMap { WidgetWindowSelection(id: $0).map(LimitWindowChoice.init) }
  }

  func suggestedEntities() async throws -> [LimitWindowChoice] {
    [WidgetWindowSelection.dual, .fiveHour, .weekly].map(LimitWindowChoice.init)
  }
}

/// The windows the picked account has.
struct LimitWindowOptionsProvider: DynamicOptionsProvider {
  @IntentParameterDependency<PlanLimitsIntent>(\.$account)
  var intent

  func results() async throws -> [LimitWindowChoice] {
    let now = Date.now.timeIntervalSince1970 * 1000
    return (Glance.usage() ?? UsageSnapshot()).widgetWindowOptions(accountKey: intent?.account.id, now: now)
      .map(LimitWindowChoice.init)
  }

  func defaultResult() async -> LimitWindowChoice? {
    let now = Date.now.timeIntervalSince1970 * 1000
    return LimitWindowChoice(
      (Glance.usage() ?? UsageSnapshot()).defaultWidgetWindow(accountKey: intent?.account.id, now: now))
  }
}

struct LimitAccount: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
  static let defaultQuery = LimitAccountQuery()

  let id: String
  let name: String
  let detail: String?

  var displayRepresentation: DisplayRepresentation {
    detail.map { DisplayRepresentation(title: "\(name)", subtitle: "\($0)") } ?? DisplayRepresentation(title: "\(name)")
  }

  init(_ account: UsageSnapshot.Account) {
    self.init(account, id: account.key)
  }

  /// `id` is the one a widget saved, which may be from before its account had its own.
  init(_ account: UsageSnapshot.Account, id: String) {
    self.id = id
    name = account.agentName
    detail = [account.badge, account.account].compactMap(\.self).filter { $0 != account.agentName }.first
  }
}

struct LimitAccountQuery: EntityQuery {
  func entities(for identifiers: [LimitAccount.ID]) async throws -> [LimitAccount] {
    let usage = Glance.usage() ?? UsageSnapshot()
    return identifiers.compactMap { id in usage.account(id).map { LimitAccount($0, id: id) } }
  }

  func suggestedEntities() async throws -> [LimitAccount] {
    (Glance.usage()?.accounts ?? []).map(LimitAccount.init)
  }
}
