import AppIntents
import Foundation
import KettuKit
import SwiftUI

/// What Siri, Spotlight, the Shortcuts app and the side button can do with Kettu.
///
/// Approvals are intentionally excluded: allowing a permission stays inside Kettu, its Lock Screen
/// notifications, and its Live Activity where context and Face ID safeguards apply.
struct KettuAppShortcuts: AppShortcutsProvider {
  static let shortcutTileColor: ShortcutTileColor = .orange

  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: MessageBotIntent(),
      phrases: [
        "Message \(\.$bot) in \(.applicationName)",
        "Ask \(\.$bot) in \(.applicationName)",
        "Message a Bot in \(.applicationName)",
      ],
      shortTitle: "Message a Bot",
      systemImageName: "bubble.left"
    )
    AppShortcut(
      intent: NewSessionIntent(),
      phrases: [
        "New session in \(.applicationName)",
        "Start a new session in \(.applicationName)",
        "New \(.applicationName) session in \(\.$project)",
      ],
      shortTitle: "New session",
      systemImageName: "square.and.pencil"
    )
    AppShortcut(
      intent: WhatNeedsMeIntent(),
      phrases: [
        "What needs me in \(.applicationName)",
        "Check requests in \(.applicationName)",
        "Show waiting requests in \(.applicationName)",
      ],
      shortTitle: "What needs me",
      systemImageName: "hand.raised"
    )
    AppShortcut(
      intent: ProjectSessionsIntent(),
      phrases: [
        "How is \(\.$project) going in \(.applicationName)",
        "How is my project going in \(.applicationName)",
      ],
      shortTitle: "How a project is going",
      systemImageName: "folder"
    )
    AppShortcut(
      intent: CheckPlanLimitsIntent(),
      phrases: [
        "Plan limits in \(.applicationName)",
        "Check plan limits in \(.applicationName)",
        "Show plan limits in \(.applicationName)",
      ],
      shortTitle: "Plan limits",
      systemImageName: "chart.pie"
    )
    AppShortcut(
      intent: ScanPairingCodeIntent(),
      phrases: [
        "Pair a computer in \(.applicationName)",
        "Scan a pairing code in \(.applicationName)",
      ],
      shortTitle: "Pair a computer",
      systemImageName: "qrcode.viewfinder"
    )
  }
}

/// Reads the App Group sessions snapshot and renders a Siri/Spotlight snippet of up to 3 waiting
/// requests without launching the app.
struct WhatNeedsMeIntent: AppIntent {
  static let title: LocalizedStringResource = "Get what needs me"
  static let description = IntentDescription(
    "See the agent requests currently waiting for your answer in Tutti."
  )
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog & ShowsSnippetView {
    try await AppLock.authorizeBackgroundIntent(reason: String(localized: "Check what needs you in Tutti"))
    let snapshot = Glance.sessions() ?? SessionsSnapshot()
    let dialog: IntentDialog =
      switch snapshot.needs {
      case 0:
        if snapshot.running > 0 {
          IntentDialog("All clear in Tutti. Nothing needs you right now, and \(snapshot.running) running.")
        } else {
          IntentDialog("All clear in Tutti. Nothing needs you right now.")
        }
      case 1:
        IntentDialog("1 request needs you in Tutti.")
      default:
        IntentDialog("\(snapshot.needs) requests need you in Tutti.")
      }
    let waiting = snapshot.rows.filter(\.waits)
    return .result(
      value: waiting.map { "\($0.title): \($0.heading)" }, dialog: dialog, view: NeedsSnippetView(snapshot: snapshot))
  }
}

/// Opens New session, in a project when one is picked.
struct NewSessionIntent: AppIntent {
  static let title: LocalizedStringResource = "New session"
  static let description = IntentDescription("Open Tutti to start a new agent session.")
  static let openAppWhenRun = true

  @Parameter(title: "Project") var project: ProjectChoice?

  static var parameterSummary: some ParameterSummary { Summary("New session in \(\.$project)") }

  @MainActor
  func perform() async throws -> some IntentResult {
    let app = await NotificationsModel.shared.attachedApp()
    let place = project?.id.split(separator: "\n", maxSplits: 1).map(String.init) ?? []
    app.section = .home
    app.startNewSession(
      NewSessionTarget(
        hostId: place.first.flatMap { app.host($0)?.id }, projectPath: place.count == 2 ? place[1] : nil))
    return .result()
  }
}

/// Reads the App Group usage snapshot and renders a Siri/Spotlight snippet of current plan limits.
struct CheckPlanLimitsIntent: AppIntent {
  static let title: LocalizedStringResource = "Get plan limits"
  static let description = IntentDescription(
    "See current agent subscription limits and when they reset."
  )
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog & ShowsSnippetView {
    try await AppLock.authorizeBackgroundIntent(reason: String(localized: "Check plan limits in Tutti"))
    let now = Date.now
    let snapshot = Glance.usage() ?? UsageSnapshot()
    let leading = snapshot.leading(nil, now: now)
    let dialog: IntentDialog
    if let first = leading.first, let tight = first.allLimits.tightest(now: now.timeIntervalSince1970 * 1000) {
      let name = SiriSnippetFormat.spokenTitle(first)
      let window = SiriSnippetFormat.windowLabel(tight.limit)
      if tight.reached {
        dialog = IntentDialog("\(name) has reached its \(window) limit.")
      } else {
        dialog = IntentDialog("\(name) is at \(tight.percent)% on its \(window) limit.")
      }
    } else {
      dialog = IntentDialog("No plan limits reported yet.")
    }
    let lines = leading.compactMap { account in
      account.allLimits.tightest(now: now.timeIntervalSince1970 * 1000).map {
        "\(SiriSnippetFormat.spokenTitle(account)): \($0.reached ? 100 : $0.percent)%"
      }
    }
    return .result(value: lines, dialog: dialog, view: PlanLimitsSnippetView(snapshot: snapshot, now: now))
  }
}

/// Opens Kettu directly to the QR pairing scanner (respecting Face ID lock when enabled).
struct ScanPairingCodeIntent: AppIntent {
  static let title: LocalizedStringResource = "Pair a computer"
  static let description = IntentDescription("Open Tutti's pairing scanner to add a computer.")
  static let openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    let app = await NotificationsModel.shared.attachedApp()
    app.openedPairing = PairingStart()
    return .result()
  }
}

/// Non-discoverable intent invoked from Siri snippet buttons to open Kettu at a specific session,
/// task, Usage tab, or Home with full backstack synthesis.
struct OpenKettuFromSnippetIntent: AppIntent {
  static let title: LocalizedStringResource = "Open in Tutti"
  static let isDiscoverable = false
  static let openAppWhenRun = true

  @Parameter(title: "Destination", default: "home") var destination: String
  @Parameter(title: "Computer", default: "") var hostId: String
  @Parameter(title: "Item", default: "") var itemId: String

  init() {}

  init(destination: String = "home", hostId: String = "", itemId: String = "") {
    self.destination = destination
    self.hostId = hostId
    self.itemId = itemId
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    let app = await NotificationsModel.shared.attachedApp()
    switch destination {
    case "session" where !hostId.isEmpty && !itemId.isEmpty:
      app.openExternalSession(hostId: hostId, sessionId: itemId, regular: app.usesSplitSelection)
    case "task" where !hostId.isEmpty && !itemId.isEmpty:
      app.openExternalTask(hostId: hostId, taskId: itemId, regular: app.usesSplitSelection)
    case "bot" where !hostId.isEmpty && !itemId.isEmpty:
      app.openExternalBot(BotRef(hostId: hostId, botId: itemId), writes: true)
    case "project" where !hostId.isEmpty && !itemId.isEmpty:
      app.section = .home
      app.selection = nil
      app.paths[.home] = [.project(hostId: hostId, path: itemId)]
    case "usage":
      app.openExternalUsage(hostId: hostId.isEmpty ? nil : hostId)
    default:
      app.section = .home
      app.popToRoot()
    }
    return .result()
  }
}
