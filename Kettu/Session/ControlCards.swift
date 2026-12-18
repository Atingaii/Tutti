import KettuKit
import SwiftUI

/// A step the agent asked the user to do on a surface it uses, such as signing in on its page.
/// The phone can't do the step itself, so the card says where it is done; Done lets the agent's
/// call go on, Skip tells it the step was not done.
struct ControlAskCard: View {
  let entry: ControlAskEntry
  let model: SessionModel
  @State private var answered = 0
  @Environment(\.answersInDock) private var answersInDock

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        RequestHeading(
          agentId: model.agentId ?? "",
          text: Text("\(Text(verbatim: model.agentName).fontWeight(.semibold)) needs you to \(what)"))
        if let target = entry.target, !target.isEmpty {
          RequestSubject(icon: .key, text: target)
        }
        if !entry.reason.isEmpty { RequestReason(Text(verbatim: entry.reason)) }
        RequestNote(icon: .laptop, text: entry.surface.where(model.host.displayName)).padding(.top, 1)
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        AnswerButtons(
          answers: [
            .init(id: ControlAskEntry.Answer.skipped.rawValue, title: String(localized: "Skip"), look: .deny),
            .init(id: ControlAskEntry.Answer.done.rawValue, title: String(localized: "Done"), look: .allow),
          ]
        ) { item in
          guard let outcome = ControlAskEntry.Answer(rawValue: item.id) else { return }
          answered += 1
          model.answerControlAsk(entry.id, outcome)
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .sensoryFeedback(.success, trigger: answered)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Step to do")
  }

  private var what: Text {
    let words: LocalizedStringKey =
      switch entry.step {
      case .signIn: "sign in"
      case .code: "enter a code"
      case .check: "pass a check"
      case .other: "do a step"
      }
    return Text(words).fontWeight(.semibold)
  }
}

/// A step the agent asked for, once answered or ended with the turn, as one line.
struct ControlAskLine: View {
  let entry: ControlAskEntry
  let model: SessionModel

  var body: some View {
    AnsweredRequestLine(
      entry.outcome == .done ? .ok : .no, title, subject: entry.target, device: model.otherDevice(entry.device))
  }

  private var title: String {
    switch entry.outcome {
    case .done:
      switch entry.step {
      case .signIn: String(localized: "Signed in")
      case .code: String(localized: "Entered the code")
      case .check: String(localized: "Passed the check")
      case .other: String(localized: "Did the step")
      }
    case .skipped: String(localized: "Skipped")
    case .ended, nil: String(localized: "The turn ended first")
    }
  }
}

/// Where the user took a surface over during the turn, as a muted event line: handed back after a
/// while, or paused by their own click in the app the agent used.
struct ControlNoteDivider: View {
  let entry: ControlNoteEntry
  let agentName: String

  var body: some View {
    QuietLine(icon: icon, text: text)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var icon: ImageResource {
    switch entry.event {
    case .handedBack: .hand
    case .paused: .cursor
    case .used:
      switch entry.surface {
      case .terminal: .terminal
      case .browser: .browser
      case .device: .phone
      case .computer: .laptop
      }
    case .other: .cursor
    }
  }

  private var text: Text {
    let agent = Text(verbatim: agentName).fontWeight(.medium).foregroundStyle(Palette.threadText)
    switch entry.event {
    case .handedBack(let ms):
      let time = Text(verbatim: Elapsed.text(ms / 1000)).fontWeight(.medium).foregroundStyle(Palette.threadText)
      return switch entry.surface {
      case .browser: Text("You used the browser for \(time) and handed it back")
      case .device: Text("You used the device for \(time) and handed it back")
      case .terminal: Text("You used the terminal for \(time) and handed it back")
      case .computer: Text("You used the computer for \(time) and handed it back")
      }
    case .paused(let app):
      return Text(
        "You clicked in \(Text(verbatim: app).fontWeight(.medium).foregroundStyle(Palette.threadText)), so \(agentName) paused"
      )
    case .used(let name):
      let subject = Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.threadText)
      return switch entry.surface {
      case .terminal: Text("\(agent) started using your terminal \(subject)")
      case .browser: Text("\(agent) started using your tab \(subject)")
      case .device, .computer: Text("\(agent) started using \(subject)")
      }
    case .other(let event):
      return Text("\(agent) · \(Text(verbatim: event))")
    }
  }
}

extension ControlSurface {
  /// Where on the computer a step the agent asked for is done.
  func `where`(_ computer: String) -> Text {
    switch self {
    case .browser: Text("In the browser beside the session on \(computer)")
    case .device: Text("On the device beside the session on \(computer)")
    case .terminal: Text("In the terminal beside the session on \(computer)")
    case .computer: Text("On \(computer)")
    }
  }

  /// What the session's status line says while the step waits.
  static func waiting(_ step: ControlAskEntry.Step) -> String {
    switch step {
    case .signIn: String(localized: "Waiting for you to sign in")
    case .code: String(localized: "Waiting for you to enter the code")
    case .check: String(localized: "Waiting for you to pass the check")
    case .other: String(localized: "Waiting for you to do the step")
    }
  }
}
