import KettuKit
import SwiftUI

/// A request about the host's own computer while it waits: a first use of an app or a new site,
/// answered here as on the computer, or computer use's setup, which only that computer can do.
struct HostRequestCard: View {
  let entry: HostRequestEntry
  let model: SessionModel

  var body: some View {
    switch entry.subject {
    case .app(let name): AccessRequestCard(entry: entry, model: model, kind: .app(name))
    case .site(let origin): AccessRequestCard(entry: entry, model: model, kind: .site(origin))
    case .computerSetup: ComputerSetupCard(entry: entry, model: model)
    }
  }
}

/// A first use of a desktop app, or a new site in the session's browser on the computer: what it
/// is and where, why, how long it waits when the host says, and Deny, Always allow and Allow.
private struct AccessRequestCard: View {
  enum Kind {
    case app(String)
    case site(String)
  }

  let entry: HostRequestEntry
  let model: SessionModel
  let kind: Kind
  @State private var answered = 0
  @Environment(\.answersInDock) private var answersInDock

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        RequestHeading(agentId: model.agentId ?? "", text: heading)
        switch kind {
        case .app(let name):
          RequestSubject(icon: .browser, text: name, on: model.host.displayName)
          RequestReason(Text("Reads its windows and clicks and types in them, in the background"))
        case .site(let origin):
          RequestSubject(icon: .globe, text: origin, mono: true)
          RequestReason(
            Text(
              "In this session's browser on \(model.host.displayName) · with your sign-ins. Always allow keeps it for this project."
            ))
        }
        if let expiresAt = entry.expiresAt, !answersInDock {
          AutoDenyNote(expiresAt: expiresAt, clock: model.host.clock)
        }
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        AnswerButtons(answers: answers) { item in
          answered += 1
          switch kind {
          case .app:
            if let choice = HostRequestEntry.AppChoice(rawValue: item.id) { model.answerComputerApp(entry.id, choice) }
          case .site:
            if let choice = HostRequestEntry.SiteChoice(rawValue: item.id) {
              model.answerBrowserOrigin(entry.id, choice)
            }
          }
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
    .accessibilityLabel(label)
  }

  private var heading: Text {
    let agent = Text(verbatim: model.agentName).fontWeight(.semibold)
    switch kind {
    case .app: return Text("\(agent) wants to \(Text("use an app").fontWeight(.semibold))")
    case .site: return Text("\(agent) wants to \(Text("open a site").fontWeight(.semibold))")
    }
  }

  private var label: Text {
    switch kind {
    case .app: Text("App request")
    case .site: Text("Site request")
    }
  }

  private var answers: [AnswerButtons.Answer] {
    let wider =
      switch kind {
      case .app: HostRequestEntry.AppChoice.always.rawValue
      case .site: HostRequestEntry.SiteChoice.project.rawValue
      }
    return [
      .init(id: "deny", title: String(localized: "Deny"), look: .deny),
      .init(id: wider, title: String(localized: "Always allow"), look: .always),
      .init(id: "session", title: String(localized: "Allow"), look: .allow),
    ]
  }
}

/// Computer use is off or a macOS permission is missing, and only Kettu on that computer can set
/// it up: what is left, one step at a time, and Not now. The agent goes on by itself once it is
/// done there.
private struct ComputerSetupCard: View {
  let entry: HostRequestEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        AskHeading(
          icon: .computer, title: Text("Finish setting up on \(model.host.displayName)"),
          note: Text(
            "The switch and the permissions can only be set in Tutti on that computer. \(model.agentName) goes on by itself once they are."
          ))
        if !entry.steps.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entry.steps.enumerated()), id: \.offset) { index, step in
              row(step, index: index)
            }
          }
          .padding(.leading, 29)
        }
      }
      .padding(12)
      if !answersInDock {
        CardRule()
        HStack {
          Button {
            model.declineComputerSetup(entry.id)
          } label: {
            AnswerLabel(title: Text("Not now"), icon: .close, color: .secondary)
          }
          .buttonStyle(RequestButtonStyle(fill: true))
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(answersInDock)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Computer use setup")
  }

  /// The first step not done yet is the one to do now.
  private var current: HostRequestEntry.SetupStep? { entry.steps.first { !entry.done.contains($0) } }

  private func row(_ step: HostRequestEntry.SetupStep, index: Int) -> some View {
    let done = entry.done.contains(step)
    let now = step == current
    return HStack(spacing: 9) {
      Group {
        if done {
          Image(icon: .checkCircle).foregroundStyle(Palette.ok)
        } else if now {
          Circle().strokeBorder(Palette.ink, lineWidth: 1.5).overlay { Circle().fill(Palette.ink).padding(4.5) }
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.2)
        }
      }
      .font(Typography.icon(15))
      .frame(width: Typography.iconSpace(16), height: Typography.iconSpace(16))
      .accessibilityHidden(true)
      Text(step.title)
        .threadFont(14, now ? .medium : .regular, relativeTo: .subheadline)
        .foregroundStyle(done || now ? AnyShapeStyle(Palette.ink) : AnyShapeStyle(.secondary))
        .strikethrough(done, color: .secondary)
      Spacer(minLength: 4)
      if now {
        Text("Step \(index + 1) of \(entry.steps.count)").threadFont(12, relativeTo: .caption).foregroundStyle(
          .tertiary)
      }
    }
    .frame(minHeight: 28)
  }
}

/// A request about the host's computer once answered, as one line.
struct HostRequestLine: View {
  let entry: HostRequestEntry
  let model: SessionModel

  var body: some View {
    AnsweredRequestLine(mark, title, subject: subject, device: model.otherDevice(entry.device))
  }

  private var mark: AnsweredMark {
    switch entry.answer {
    case .session, .project, .always, .ready: .ok
    case .declined: .quiet(.minusCircle)
    default: .no
    }
  }

  private var title: String {
    guard let answer = entry.answer else { return "" }
    if case .computerSetup = entry.subject {
      return switch answer {
      case .ready: String(localized: "Computer use set up")
      case .timeout: String(localized: "Computer use not set up in time")
      default: String(localized: "Computer use not set up")
      }
    }
    return answer.title
  }

  private var subject: String? {
    switch entry.subject {
    case .site(let origin): URL(string: origin)?.host() ?? origin
    case .app(let name): name
    case .computerSetup: entry.answer == .declined ? String(localized: "Not now") : nil
    }
  }
}

extension HostRequestEntry.Answer {
  var title: String {
    switch self {
    case .session: String(localized: "Allowed for this session")
    case .project: String(localized: "Always allowed for this project")
    case .always: String(localized: "Always allowed")
    case .deny: String(localized: "Denied")
    case .timeout: String(localized: "Not answered in time")
    case .ready: String(localized: "Set up")
    case .declined: String(localized: "Not now")
    }
  }
}

extension HostRequestEntry.SetupStep {
  var title: String {
    switch self {
    case .enable: String(localized: "Turn on computer use")
    case .accessibility: String(localized: "Allow Accessibility")
    case .screenRecording: String(localized: "Allow Screen Recording")
    }
  }
}
