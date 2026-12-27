import KettuKit
import SwiftUI

/// A notice at the end of a session's thread when its agent's plan window is used up: a full red
/// ring, the window, the account and when it resets, then Switch agent and View usage. Nothing is asked, so it is not a waiting card.
struct LimitReachedNotice: View {
  let model: SessionModel
  let session: SessionView
  let limit: PlanLimit
  @Environment(AppModel.self) private var app

  /// The used-up window that holds back the session's model, if one is.
  static func limit(_ model: SessionModel, _ session: SessionView) -> PlanLimit? {
    let now = Date.now.timeIntervalSince1970 * 1000
    let option =
      model.config.first { $0.category == .model }
      ?? session.config.first { $0.category == .model }
      ?? ConfigOption.modelOption(nil, value: model.summary?.model)
    let agent = model.host.agents.first { $0.id == session.agentId }
    let reached =
      agent.map(model.host.planLimits)?.holding(option).filter {
        $0.isReached(now: now) || ($0.state == .reached && $0.resetsAt == nil)
      } ?? []
    return reached.max { ($0.resetsAt ?? .infinity) < ($1.resetsAt ?? .infinity) }
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      NoticeFrame {
        ring
      } content: {
        Text("\(windowName) limit reached")
          .threadFont(15.5, .medium, relativeTo: .callout)
          .foregroundStyle(Palette.threadInk)
          .fixedSize(horizontal: false, vertical: true)
        Text(verbatim: detail(now: now))
          .threadFont(13.5, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 1)
        Text("Another agent can carry on in this session.")
          .threadFont(14, relativeTo: .subheadline)
          .foregroundStyle(Palette.threadText)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 7)
        HStack(spacing: 8) {
          Button {
            model.choosingAgent = true
          } label: {
            Label("Switch agent", image: .swap)
          }
          Button {
            app.open(.usage(hostId: model.host.id, agent: session.agentId))
          } label: {
            Label("View usage", image: .usage)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        .padding(.top, 11)
      }
      .accessibilityElement(children: .contain)
    }
  }

  private var agent: AgentStatus? { model.host.agents.first { $0.id == session.agentId } }

  private var windowName: String {
    switch limit.window {
    case "five_hour": String(localized: "5-hour")
    case "seven_day", "weekly": String(localized: "weekly")
    case "monthly": String(localized: "monthly")
    default: limit.label
    }
  }

  /// A full ring in red: the window is used up.
  private var ring: some View {
    Circle()
      .strokeBorder(Palette.limitBad, lineWidth: 4)
      .frame(width: 30, height: 30)
      .accessibilityHidden(true)
  }

  /// "Claude Max · resets 11:20": the account, else the agent, and when the window resets.
  private func detail(now: Double) -> String {
    var parts = [agent?.account?.label ?? model.host.agentName(session.agentId)]
    if let resetsAt = limit.resetsAt, resetsAt > now {
      parts.append(String(localized: "resets \(UsageFormat.reset(resetsAt))"))
    }
    return parts.joined(separator: " · ")
  }
}

/// A notice in the thread: a card with a hairline edge, its mark on the left; a failure's card is
/// tinted red.
struct NoticeFrame<Mark: View, Content: View>: View {
  var failure = false
  @ViewBuilder let mark: () -> Mark
  @ViewBuilder let content: () -> Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    HStack(alignment: .top, spacing: 12) {
      mark()
      VStack(alignment: .leading, spacing: 0) { content() }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(14)
    .background(failure ? Palette.dangerTint : .clear, in: shape)
    .overlay(shape.strokeBorder(failure ? Palette.dangerBorder : Palette.line, lineWidth: 0.5))
  }
}
