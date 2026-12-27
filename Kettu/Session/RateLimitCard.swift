import KettuKit
import SwiftUI

/// Unified rate-limit card shown above the composer when the session's active agent/model window
/// is exhausted (`g3-session/limit.html` and `limit-reset.html`): red ring, window & account reset
/// time, scheduled auto-continue line with `Don't continue` (`sessions.cancelContinue`), `Use a reset…`
/// with confirmation alert (`agents.spendReset`), `Switch agent`, and `View usage`.
struct RateLimitCard: View {
  struct Resolved: Equatable {
    let window: String
    let label: String
    let account: String
    let resetsAt: Double?
  }

  let model: SessionModel
  let session: SessionView
  let resolved: Resolved

  @Environment(AppModel.self) private var app
  @State private var continuesAt: Double?
  @State private var cancellingContinue = false
  @State private var confirmingReset = false
  @State private var spendingReset = false
  @State private var spendRequestId = UUID()
  @State private var spendError: String?

  /// Resolves the exhausted plan window holding back this session's current model, checking live
  /// `PlanLimit` readings first and falling back to `summary.lastTurn.limit`.
  @MainActor
  static func resolve(_ model: SessionModel, _ session: SessionView) -> Resolved? {
    guard model.switchingTo == nil, session.origin != .subagent, session.origin != .botWork else { return nil }
    let now = Date.now.timeIntervalSince1970 * 1000
    let agent = model.host.agents.first { $0.id == session.agentId }
    if let live = LimitReachedNotice.limit(model, session) {
      let account = agent?.account?.label ?? model.host.agentName(session.agentId)
      return Resolved(
        window: live.window,
        label: live.label,
        account: account,
        resetsAt: live.resetsAt.flatMap { $0 > now ? $0 : nil })
    }
    if let lastTurn = model.summary?.lastTurn, lastTurn.reason == .limit, let turnLimit = lastTurn.limit {
      if let resetsAt = turnLimit.resetsAt, resetsAt <= now { return nil }
      let account =
        agent?.account?.label
        ?? (turnLimit.account.isEmpty ? model.host.agentName(session.agentId) : turnLimit.account)
      return Resolved(
        window: turnLimit.window,
        label: turnLimit.label,
        account: account,
        resetsAt: turnLimit.resetsAt)
    }
    return nil
  }

  private var agent: AgentStatus? {
    model.host.agents.first { $0.id == session.agentId }
  }

  private var resets: AccountResets? {
    agent.flatMap { AccountResets($0, hostId: model.host.id) }
  }

  private var soonestCredit: PlanResets.Credit? {
    resets?.each?.first
  }

  private var windowTitle: String {
    switch resolved.window {
    case "five_hour", "5h": String(localized: "5-hour")
    case "seven_day", "7d", "weekly": String(localized: "Weekly")
    case "monthly": String(localized: "Monthly")
    default: resolved.label
    }
  }

  private var windowLower: String {
    switch resolved.window {
    case "five_hour", "5h": String(localized: "5-hour limit")
    case "seven_day", "7d", "weekly": String(localized: "Weekly limit")
    case "monthly": String(localized: "Monthly limit")
    default: String(localized: "\(resolved.label) limit")
    }
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      let activeContinue = continuesAt.flatMap { $0 > now ? $0 : nil }
      let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
      HStack(alignment: .top, spacing: 11) {
        Circle()
          .strokeBorder(Palette.limitBad, lineWidth: 3)
          .frame(width: 22, height: 22)
          .padding(.top, 2)
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 0) {
          Text("\(windowTitle) limit reached")
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)

          Text(verbatim: subtitle(now: now))
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .padding(.top, 1)

          if let activeContinue {
            HStack(spacing: 5) {
              Image(icon: .clock)
                .font(Typography.icon(13))
                .foregroundStyle(Palette.ink2)
              Text("Continues \(UsageFormat.reset(activeContinue)) · \(windowLower)")
                .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            }
            .padding(.top, 7)
          }

          guidanceText
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)

          actionRows(hasAutoContinue: activeContinue != nil)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(14)
      .background(Palette.raised, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 10)
      .padding(.bottom, 8)
    }
    .task(id: "\(model.id):\(model.summary?.lastTurn?.endedAt ?? 0)") {
      await loadContinueSchedule()
    }
    .alert("Use a rate-limit reset?", isPresented: $confirmingReset) {
      Button("Cancel", role: .cancel) {}
      Button("Use reset") { spendSoonestReset() }
    } message: {
      Text(verbatim: resetConfirmMessage)
    }
    .alert(
      "Couldn't use reset",
      isPresented: Binding(get: { spendError != nil }, set: { if !$0 { spendError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: spendError ?? "")
    }
  }

  private func subtitle(now: Double) -> String {
    var parts = [resolved.account]
    if let resetsAt = resolved.resetsAt, resetsAt > now {
      parts.append(String(localized: "resets \(UsageFormat.reset(resetsAt))"))
    }
    return parts.joined(separator: " · ")
  }

  private var guidanceText: Text {
    if let resets, resets.spendable {
      if resets.count == 1 {
        return Text("You hold 1 reset, or another agent can carry on in this session.")
      }
      return Text("You hold \(resets.count) resets, or another agent can carry on in this session.")
    }
    return Text("Another agent can carry on in this session.")
  }

  @ViewBuilder
  private func actionRows(hasAutoContinue: Bool) -> some View {
    let canReset = resets?.spendable == true && soonestCredit != nil
    let connected = model.host.state.isConnected
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if canReset {
          Button {
            spendRequestId = UUID()
            confirmingReset = true
          } label: {
            if spendingReset {
              ProgressView().controlSize(.mini)
            } else {
              Label {
                Text("Use a reset…")
              } icon: {
                Image(icon: .refresh)
              }
            }
          }
          .buttonStyle(KettuButtonStyle(kind: .primary, size: .small))
          .disabled(spendingReset || !connected)
        }

        Button {
          model.choosingAgent = true
        } label: {
          Label {
            Text("Switch agent")
          } icon: {
            Image(icon: .swap)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: canReset ? .secondary : .primary, size: .small))
        .disabled(!connected)

        if !canReset && !hasAutoContinue {
          Button {
            app.open(.usage(hostId: model.host.id, agent: session.agentId))
          } label: {
            Label {
              Text("View usage")
            } icon: {
              Image(icon: .usage)
            }
          }
          .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        }
      }

      if canReset || hasAutoContinue {
        HStack(spacing: 8) {
          if hasAutoContinue {
            Button {
              cancelAutoContinue()
            } label: {
              if cancellingContinue {
                ProgressView().controlSize(.mini)
              } else {
                Text("Don’t continue")
              }
            }
            .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
            .disabled(cancellingContinue || !connected)
          }

          Button {
            app.open(.usage(hostId: model.host.id, agent: session.agentId))
          } label: {
            Text("View usage")
          }
          .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
        }
      }
    }
  }

  private var resetConfirmMessage: String {
    let target = agent?.account?.email ?? resolved.account
    if let until = soonestCredit?.until {
      return String(
        localized:
          "This restarts the usage windows of \(target) now. It can’t be undone. It uses the reset that runs out \(UsageFormat.monthDayTime(until))."
      )
    }
    return String(
      localized: "This restarts the usage windows of \(target) now. It can’t be undone."
    )
  }

  private func loadContinueSchedule() async {
    guard model.host.state.isConnected else { return }
    if let at = try? await model.host.client.sessionContinuesAt(model.id) {
      continuesAt = at
    }
  }

  private func cancelAutoContinue() {
    cancellingContinue = true
    Task {
      defer { cancellingContinue = false }
      do {
        try await model.host.client.cancelContinue(model.id)
        continuesAt = nil
      } catch {
        model.fail(error)
      }
    }
  }

  private func spendSoonestReset() {
    guard let credit = soonestCredit else { return }
    spendingReset = true
    let requestId = spendRequestId
    Task {
      defer { spendingReset = false }
      do {
        let code = try await model.host.client.spendReset(session.agentId, creditId: credit.id, requestId: requestId)
        switch code {
        case .reset, .alreadyRedeemed:
          try? await model.host.client.refreshAccount(session.agentId)
        case .noCredit:
          spendError = String(localized: "No reset credits are left on this account.")
        case .nothingToReset:
          spendError = String(localized: "This plan window is no longer at its limit.")
        case .other:
          spendError = String(localized: "The reset couldn't be applied right now. Try again in a moment.")
        }
      } catch {
        spendError = model.host.words(for: error)
      }
    }
  }
}
