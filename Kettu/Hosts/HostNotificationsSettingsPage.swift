import KettuKit
import SwiftUI

/// One computer's notifications to this device: all 8 notification kinds with toggles,
/// "Only while I'm away" where supported, and muted sessions with a visible Unmute button
/// (replacing swipe-to-unmute for discoverability).
struct HostNotificationsSettingsPage: View {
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
                "\(host.displayName) isn't signed in to a Kettu account, so it can't send notifications. Sign in on \(host.displayName) in Settings › Account."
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
              mutedSessionRow(sessionId: sessionId, editable: editable)
            }
          } header: {
            CountedHeader(title: Text("Muted sessions"), count: state.choices.muted.count)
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
    .failureAlert($failure, title: "Couldn't change notifications")
  }

  private func mutedSessionRow(sessionId: String, editable: Bool) -> some View {
    let summary = host.summaries[sessionId]
    return HStack(spacing: 10) {
      Label {
        VStack(alignment: .leading, spacing: 1) {
          Text(summary?.title ?? String(localized: "New session")).lineLimit(1)
          if let summary {
            Text(verbatim: host.projectName(summary.projectPath))
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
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
      Button("Unmute") {
        change { try await NotificationsModel.shared.setMuted(false, session: sessionId, on: host) }
      }
      .buttonStyle(.secondary(.small))
      .disabled(!editable)
    }
  }

  private var unavailable: String {
    if host.state == .connected && !host.features.contains(Push.feature) {
      return String(localized: "Update Kettu on \(host.info.name) to get notifications from it.")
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
