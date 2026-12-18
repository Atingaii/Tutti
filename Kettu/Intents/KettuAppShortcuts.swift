import AppIntents
import Foundation
import KettuKit
import SwiftUI

/// Registers Kettu's four system App Shortcuts for Siri, Spotlight, Shortcuts, and the Action button.
///
/// Approvals are intentionally excluded: allowing a permission stays inside Kettu, its Lock Screen
/// notifications, and its Live Activity where context and Face ID safeguards apply.
struct KettuAppShortcuts: AppShortcutsProvider {
  static let shortcutTileColor: ShortcutTileColor = .orange

  static var appShortcuts: [AppShortcut] {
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
      intent: NewSessionIntent(),
      phrases: [
        "New session in \(.applicationName)",
        "Start a new session in \(.applicationName)",
      ],
      shortTitle: "New session",
      systemImageName: "plus"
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
        "Scan a pairing code in \(.applicationName)",
        "Pair a computer in \(.applicationName)",
      ],
      shortTitle: "Scan a pairing code",
      systemImageName: "qrcode.viewfinder"
    )
  }
}

/// Reads the App Group sessions snapshot and renders a Siri/Spotlight snippet of up to 3 waiting
/// requests without launching the app.
struct WhatNeedsMeIntent: AppIntent {
  static let title: LocalizedStringResource = "What needs me"
  static let description = IntentDescription(
    "See the agent requests currently waiting for your answer in Tutti."
  )
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let now = Date.now
    let snapshot = AppGroup.container.flatMap { AppGroupFile.sessions(in: $0).read() } ?? SessionsSnapshot()
    let dialog: IntentDialog =
      switch snapshot.needs {
      case 0:
        if snapshot.running > 0 {
          IntentDialog("All clear in Kettu. Nothing needs you right now, and \(snapshot.running) running.")
        } else {
          IntentDialog("All clear in Tutti. Nothing needs you right now.")
        }
      case 1:
        IntentDialog("1 request needs you in Tutti.")
      default:
        IntentDialog("\(snapshot.needs) requests need you in Kettu.")
      }
    return .result(dialog: dialog, view: WhatNeedsMeSnippetView(snapshot: snapshot, now: now))
  }
}

/// Opens Kettu directly to the New session screen.
struct NewSessionIntent: AppIntent {
  static let title: LocalizedStringResource = "New session"
  static let description = IntentDescription("Open Tutti to start a new agent session.")
  static let openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    let app = await NotificationsModel.shared.attachedApp()
    app.section = .sessions
    app.startNewSession()
    return .result()
  }
}

/// Reads the App Group usage snapshot and renders a Siri/Spotlight snippet of current plan limits.
struct CheckPlanLimitsIntent: AppIntent {
  static let title: LocalizedStringResource = "Plan limits"
  static let description = IntentDescription(
    "See current agent subscription limits and when they reset."
  )
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let now = Date.now
    let snapshot = AppGroup.container.flatMap { AppGroupFile.usage(in: $0).read() } ?? UsageSnapshot()
    let leading = snapshot.leading(nil, now: now)
    let dialog: IntentDialog
    if let first = leading.first, let tight = first.allLimits.tightest(now: now.timeIntervalSince1970 * 1000) {
      let name = SiriSnippetFormat.accountTitle(first)
      let window = SiriSnippetFormat.windowLabel(tight.limit)
      if tight.reached {
        dialog = IntentDialog("\(name) has reached its \(window) limit.")
      } else {
        dialog = IntentDialog("\(name) is at \(tight.percent)% on its \(window) limit.")
      }
    } else {
      dialog = IntentDialog("No plan limits reported yet.")
    }
    return .result(dialog: dialog, view: PlanLimitsSnippetView(snapshot: snapshot, now: now))
  }
}

/// Opens Kettu directly to the QR pairing scanner (respecting Face ID lock when enabled).
struct ScanPairingCodeIntent: AppIntent {
  static let title: LocalizedStringResource = "Scan a pairing code"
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
      app.openExternalSession(hostId: hostId, sessionId: itemId, regular: app.regular)
    case "task" where !hostId.isEmpty && !itemId.isEmpty:
      app.openExternalTask(hostId: hostId, taskId: itemId, regular: app.regular)
    case "usage":
      app.openExternalUsage(hostId: hostId.isEmpty ? nil : hostId)
    default:
      app.section = .sessions
      app.popToRoot()
    }
    return .result()
  }
}
