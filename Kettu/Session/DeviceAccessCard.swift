import KettuKit
import SwiftUI

/// An agent asks to use a mobile device for the first time in its session: a card like a
/// permission request in the thread, its three answers on the card and how long it waits. Every
/// client that shows the session can answer, and the first answer counts.
struct DeviceAccessCard: View {
  let entry: DeviceAccessEntry
  let agentName: String
  let model: SessionModel
  @State private var answered = 0
  @Environment(\.answersInDock) private var answersInDock

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text(
            "\(Text(verbatim: agentName).fontWeight(.semibold)) wants to \(Text("use a mobile device").fontWeight(.semibold))"
          )
        )
        RequestSubject(icon: .phone, text: entry.deviceName, on: model.host.displayName)
        RequestReason(
          Text("It can tap, type and take screenshots, and the screenshots go to the agent's model provider."))
        if let expiresAt = entry.expiresAt, !answersInDock {
          AutoDenyNote(expiresAt: expiresAt, clock: model.host.clock)
        }
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        AnswerButtons(answers: answers) { item in
          guard let choice = DeviceAccessEntry.Choice(rawValue: item.id) else { return }
          answered += 1
          model.answerDeviceAccess(entry.id, choice)
        }
        // A saved copy shown offline can't answer; the request may be gone by now.
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Mobile device request")
  }

  private var answers: [AnswerButtons.Answer] {
    [
      .init(id: DeviceAccessEntry.Choice.deny.rawValue, title: String(localized: "Deny"), look: .deny),
      .init(id: DeviceAccessEntry.Choice.always.rawValue, title: String(localized: "Always allow"), look: .always),
      .init(id: DeviceAccessEntry.Choice.session.rawValue, title: String(localized: "Allow"), look: .allow),
    ]
  }
}

/// An answered request to use a mobile device, as one line. While the turn that was allowed the
/// device still runs, Revoke at its end takes the allow back, so the agent's next use asks again.
struct DeviceAccessLine: View {
  let entry: DeviceAccessEntry
  let model: SessionModel
  @State private var revoking = false

  var body: some View {
    AnsweredRequestLine(
      mark: mark, answer: title, subject: entry.deviceName, device: model.otherDevice(entry.device)
    ) {
      if canRevoke {
        LineButton(title: Text("Revoke"), busy: revoking) {
          revoking = true
          Task {
            await model.revokeDeviceAccess(entry.deviceId)
            revoking = false
          }
        }
        .disabled(!model.host.state.isConnected)
      }
    }
  }

  private var canRevoke: Bool {
    entry.decision == .session && entry.revoked != true && model.status?.isRunning == true
  }

  private var mark: AnsweredMark {
    if entry.revoked == true { return .quiet(.minusCircle) }
    return entry.decision == .session || entry.decision == .always ? .ok : .no
  }

  private var title: String {
    if entry.revoked == true { return String(localized: "Allowed for this session, then taken back") }
    return entry.decision?.title ?? ""
  }
}

extension DeviceAccessEntry.Choice {
  var title: String {
    switch self {
    case .session: String(localized: "Allow for this session")
    case .always: String(localized: "Always allow this device")
    case .deny: String(localized: "Don't allow")
    }
  }
}

extension DeviceAccessEntry.Answer {
  var title: String {
    switch self {
    case .session: String(localized: "Allowed for this session")
    case .always: String(localized: "Always allowed")
    case .deny: String(localized: "Denied")
    case .timeout: String(localized: "Not answered in time")
    }
  }
}
