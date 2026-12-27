import KettuKit
import SwiftUI

/// One computer's notifications to this device: every kind it sends with its switch, Only while
/// I'm away where the computer can tell, and the sessions muted on it, each unmuted by a swipe.
/// The computer keeps them, so they change only while it is connected.
struct HostNotificationsPage: View {
  let host: HostModel
  @State private var failure: String?

  var body: some View {
    let notifications = NotificationsModel.shared
    let state = notifications.states[host.id]
    let screenless = notifications.screenless.contains(host.id)
    let editable = state != nil && host.state == .connected
    Form {
      if let state {
        Section {
          ForEach(NotificationKind.offered(state.choices)) { kind in
            Toggle(isOn: binding(kind, state)) {
              TwoLineLabel(title: Text(kind.title), note: kind.note(host), icon: kind.icon)
            }
            .disabled(!editable)
          }
        } footer: {
          FormFootnoteMark {
            if !state.signedIn {
              Text(
                "\(host.displayName) isn't signed in to a Tutti account, so it can't send notifications. Sign in on \(host.displayName) in Settings › Account."
              )
              .foregroundStyle(Palette.att)
            } else if !host.state.isConnected {
              Text("\(host.displayName) is offline. Its choices can change when it is back.")
            }
          }
        }
        Section {
          if !screenless {
            Toggle(isOn: binding(.onlyAway, state)) {
              Label(NotificationKind.onlyAway.title, image: NotificationKind.onlyAway.icon)
            }
            .disabled(!editable)
          }
        } footer: {
          FormFootnoteMark {
            if screenless {
              Text(
                "\(host.displayName) runs without a screen, so it can't tell when you're away from it. It sends what you pick as it happens."
              )
            } else {
              Text(
                "\(host.displayName) sends notifications and Live Activity updates to this \(UIDevice.current.model) only while you're away from it. Turn off to always push in real time."
              )
            }
          }
        }
        if !state.choices.muted.isEmpty {
          Section {
            ForEach(state.choices.muted, id: \.self) { sessionId in
              MutedRow(host: host, sessionId: sessionId)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                  if editable {
                    Button {
                      change { try await notifications.setMuted(false, session: sessionId, on: host) }
                    } label: {
                      Label("Unmute", image: .bell)
                    }
                    .tint(Palette.control)
                  }
                }
            }
          } header: {
            Text("Muted sessions")
          } footer: {
            FormFootnoteMark {
              Text("Swipe left to unmute.")
            }
          }
        }
      } else {
        Section {
          Text(unavailable).foregroundStyle(Palette.ink3)
        }
      }
    }
    .formPage(Text(verbatim: host.displayName)) {
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        Text("Notifications to this \(UIDevice.current.model)").lineLimit(1)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .alert(
      "Couldn't change notifications", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  private var unavailable: String {
    if host.state == .connected && !host.features.contains(Push.feature) {
      return String(localized: "Update Tutti on \(host.info.name) to get notifications from it.")
    }
    return String(localized: "Connect to \(host.info.name) to choose what it sends this \(UIDevice.current.model).")
  }

  private func binding(_ kind: NotificationKind, _ state: NotificationsState) -> Binding<Bool> {
    Binding {
      kind.isOn(in: state.choices)
    } set: { on in
      change { try await NotificationsModel.shared.setChoices(kind.update(on), on: host) }
    }
  }

  private func change(_ work: @escaping () async throws -> Void) {
    Task {
      do { try await work() } catch { failure = error.localizedDescription }
    }
  }
}

/// A muted session by its agent's mark, its title and its project, as the host lists it.
private struct MutedRow: View {
  let host: HostModel
  let sessionId: String

  var body: some View {
    let summary = host.summaries[sessionId]
    HStack(spacing: 0) {
      Label {
        VStack(alignment: .leading, spacing: 1) {
          Text(summary?.title ?? String(localized: "New session")).lineLimit(1)
          if let summary {
            Text(verbatim: host.projectName(summary.projectPath)).font(Typography.facts).foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
      } icon: {
        if let summary {
          AgentMark(summary.agentId, size: 19)
        } else {
          Image(icon: .chat)
        }
      }
      Spacer(minLength: 8)
      Image(icon: .bellOff).font(Typography.icon(17)).foregroundStyle(Palette.faint)
    }
    .accessibilityElement(children: .combine)
  }
}

/// What a host can notify about, as its choices name them, and Only while I'm away.
enum NotificationKind: CaseIterable, Identifiable {
  case permission, turnEnded, routines, errors, updates, planLimits, tasks, devices, onlyAway

  /// Every kind a host may send, without Only while I'm away.
  static var allCases: [NotificationKind] {
    [.permission, .turnEnded, .routines, .errors, .updates, .planLimits, .tasks, .devices]
  }

  /// The kinds this host sends: the newer ones only when its choices carry them.
  static func offered(_ choices: NotificationChoices) -> [NotificationKind] {
    allCases.filter { kind in
      switch kind {
      case .updates: choices.updates != nil
      case .planLimits: choices.planLimits != nil
      case .tasks: choices.tasks != nil
      case .devices: choices.device != nil
      default: true
      }
    }
  }

  /// "Needs approval, Turn finished, +3": the kinds turned on, two by name.
  static func summary(_ choices: NotificationChoices) -> String {
    let on = offered(choices).filter { $0.isOn(in: choices) }
    guard !on.isEmpty else { return String(localized: "Off") }
    let names = on.prefix(2).map(\.title).joined(separator: ", ")
    return on.count > 2 ? "\(names), +\(on.count - 2)" : names
  }

  var id: Self { self }

  var title: String { String(localized: name) }

  var name: LocalizedStringResource {
    switch self {
    case .permission: "Needs approval"
    case .turnEnded: "Turn finished"
    case .routines: "Routine runs"
    case .errors: "Errors"
    case .updates: "Tutti updates"
    case .planLimits: "Plan limits"
    case .tasks: "Workflow tasks"
    case .devices: "Devices"
    case .onlyAway: "Only while I'm away"
    }
  }

  func note(_ host: HostModel) -> Text {
    switch self {
    case .permission: Text("A request, a question or a plan to review")
    case .turnEnded: Text("A turn ends while you aren't watching it")
    case .routines: Text("A run finishes, or Routines pause near a plan limit")
    case .errors: Text("A turn, a session's start or a routine's run fails")
    case .updates: Text("A new version is ready on \(host.displayName)")
    case .planLimits: Text("A limit reaches 90%, is used up or resets")
    case .tasks: Text("A task waits for your step, or is done")
    case .devices: Text("A device asks to join \(host.displayName), or joined it")
    case .onlyAway: Text("Not while you use Tutti on \(host.displayName)")
    }
  }

  var icon: ImageResource {
    switch self {
    case .permission: .shieldCheck
    case .turnEnded: .checkCircle
    case .routines: .routines
    case .errors: .alert
    case .updates: .download
    case .planLimits: .usage
    case .tasks: .flow
    case .devices: .userAdd
    case .onlyAway: .computer
    }
  }

  func isOn(in choices: NotificationChoices) -> Bool {
    switch self {
    case .permission: choices.permission
    case .turnEnded: choices.turnEnded
    case .routines: choices.routines
    case .errors: choices.errors
    case .updates: choices.updates ?? false
    case .planLimits: choices.planLimits ?? false
    case .tasks: choices.tasks ?? false
    case .devices: choices.device ?? false
    case .onlyAway: choices.onlyAway
    }
  }

  func update(_ on: Bool) -> NotificationsUpdate {
    switch self {
    case .permission: NotificationsUpdate(permission: on)
    case .turnEnded: NotificationsUpdate(turnEnded: on)
    case .routines: NotificationsUpdate(routines: on)
    case .errors: NotificationsUpdate(errors: on)
    case .updates: NotificationsUpdate(updates: on)
    case .planLimits: NotificationsUpdate(planLimits: on)
    case .tasks: NotificationsUpdate(tasks: on)
    case .devices: NotificationsUpdate(device: on)
    case .onlyAway: NotificationsUpdate(onlyAway: on)
    }
  }
}
