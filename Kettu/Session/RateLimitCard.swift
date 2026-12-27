import KettuKit
import SwiftUI

/// Card shown above the composer when a session's quota ran out: the agent that will carry on
/// (with a clock corner badge when waiting, or a pause badge when stopped), desktop `hold` copy,
/// optional rate-limit reset credit action, `Switch agent` with ready harness marks, and
/// `Don’t continue` / `Continue at reset` / `Continue now` acting on this session alone.
struct RateLimitCard: View {
  struct Resolved: Equatable {
    let window: String
    let label: String
    let account: String
    let resetsAt: Double?
    let continuesAt: Double?
    let continuesBy: String?
    let resetPassed: Bool
    let scheduleKnown: Bool
  }

  let model: SessionModel
  let session: SessionView
  let resolved: Resolved

  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var legacyContinuesAt: Double?
  @State private var overrideStopped = false
  @State private var togglingContinue = false
  @State private var confirmingReset = false
  @State private var spendingReset = false
  @State private var spendRequestId = UUID()
  @State private var spendError: String?

  /// Resolves the exhausted plan window or quota-limit turn holding back this session.
  @MainActor
  static func resolve(_ model: SessionModel, _ session: SessionView) -> Resolved? {
    guard model.switchingTo == nil,
      session.origin != .subagent,
      session.origin != .botWork,
      session.provider == nil,
      session.pendingProvider == nil
    else { return nil }

    let now = Date.now.timeIntervalSince1970 * 1000
    let agent = model.host.agents.first { $0.id == session.agentId }
    let lastTurn = model.summary?.lastTurn
    let quotaTurn = lastTurn?.isQuotaLimit == true ? lastTurn : nil
    let continuesAt = quotaTurn?.continuesAt.map(model.host.clock.local).flatMap { $0.isFinite && $0 > now ? $0 : nil }
    let continuesBy = quotaTurn?.continuesBy
    let scheduleKnown = quotaTurn?.continueSchedule != nil

    if let live = LimitReachedNotice.limit(model, session), live.extraUsage != true {
      let account = agent?.account?.label ?? model.host.agentName(session.agentId)
      return Resolved(
        window: live.window,
        label: live.label,
        account: account,
        resetsAt: live.resetsAt.flatMap { $0 > now ? $0 : nil },
        continuesAt: continuesAt,
        continuesBy: continuesBy,
        resetPassed: false,
        scheduleKnown: scheduleKnown)
    }

    guard let quotaTurn else { return nil }

    if let turnLimit = quotaTurn.limit {
      let account =
        agent?.account?.label
        ?? (turnLimit.account.isEmpty ? model.host.agentName(session.agentId) : turnLimit.account)
      let passed = turnLimit.resetsAt.map { $0.isFinite && $0 <= now } ?? false
      if passed {
        // Only stay visible after reset when explicitly stopped (`continuesAt: null`) so the user
        // can tap "Continue now"; otherwise a past reset means the quota recovered.
        guard continuesAt != nil || quotaTurn.continueSchedule == .stopped else { return nil }
        return Resolved(
          window: turnLimit.window,
          label: turnLimit.label,
          account: account,
          resetsAt: nil,
          continuesAt: continuesAt,
          continuesBy: continuesBy,
          resetPassed: continuesAt == nil,
          scheduleKnown: scheduleKnown)
      }

      // Check if live readings for this model are strictly newer and unreached, or covered by extra usage.
      let liveLimits = agent.map(model.host.planLimits) ?? []
      let coveredByExtraUsage = liveLimits.contains {
        $0.window == turnLimit.window && $0.extraUsage == true && ($0.resetsAt == nil || ($0.resetsAt ?? 0) > now)
      }
      if coveredByExtraUsage { return nil }

      let modelOpt =
        model.config.first { $0.category == .model }
        ?? session.config.first { $0.category == .model }
        ?? ConfigOption.modelOption(nil, value: model.summary?.model)
      let modelLiveLimits = liveLimits.holding(modelOpt)
      if let latestObserved = modelLiveLimits.map(\.observedAt).max(), latestObserved > quotaTurn.endedAt {
        return nil
      }

      return Resolved(
        window: turnLimit.window,
        label: turnLimit.label,
        account: account,
        resetsAt: turnLimit.resetsAt.flatMap { $0 > now ? $0 : nil },
        continuesAt: continuesAt,
        continuesBy: continuesBy,
        resetPassed: false,
        scheduleKnown: scheduleKnown)
    }

    if continuesAt != nil || quotaTurn.continueSchedule == .stopped {
      let account = agent?.account?.label ?? model.host.agentName(session.agentId)
      return Resolved(
        window: "quota",
        label: "",
        account: account,
        resetsAt: nil,
        continuesAt: continuesAt,
        continuesBy: continuesBy,
        resetPassed: false,
        scheduleKnown: scheduleKnown)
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

  private var supportsPlanContinue: Bool {
    model.host.admin.settings?.supportsAtLimit == true || resolved.scheduleKnown
  }

  /// Skipped steps from the latest takeover entry, if it was an automatic quota-limit takeover.
  private var latestTakeoverSkipped: [AtLimitSkippedStep] {
    for entry in model.entries.reversed() {
      if case .takeover(let takeover) = entry { return takeover.atLimit?.skipped ?? [] }
    }
    return []
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      let rawContinue = overrideStopped ? nil : (resolved.continuesAt ?? legacyContinuesAt)
      let activeContinue = rawContinue.flatMap { $0 > now ? $0 : nil }
      let planned = activeContinue != nil
      let canReset = resets?.spendable == true && soonestCredit != nil
      let leadAgentId = planned ? (resolved.continuesBy ?? session.agentId) : session.agentId
      let switchMarks = AtLimitUI.switchableMarks(
        host: model.host,
        currentAgentId: session.agentId,
        skipped: latestTakeoverSkipped,
        waitingFor: planned ? resolved.continuesBy : nil,
        now: now)
      let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 11) {
          leadMark(agentId: leadAgentId, waiting: planned)

          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: holdTitle(activeContinue: activeContinue))
              .font(Typography.scaled(16, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .monospacedDigit()
              .fixedSize(horizontal: false, vertical: true)

            Text(verbatim: holdBody(activeContinue: activeContinue, now: now))
              .font(Typography.scaled(14, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 3)

            if !canReset {
              actionButtons(canReset: false, planned: planned, switchMarks: switchMarks)
                .padding(.top, 12)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }

        if canReset {
          actionButtons(canReset: true, planned: planned, switchMarks: switchMarks)
            .padding(.top, 12)
        }
      }
      .padding(14)
      .background(Palette.raised, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 10)
      .padding(.bottom, 8)
    }
    .task(id: "\(model.id):\(model.summary?.lastTurn?.endedAt ?? 0)") {
      overrideStopped = false
      await loadLegacyContinueIfNeeded()
    }
    .onChange(of: resolved.continuesAt) { _, _ in
      overrideStopped = false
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

  private func leadMark(agentId: String, waiting: Bool) -> some View {
    AgentMark(agentId, size: 28)
      .frame(width: 28, height: 28)
      .overlay(alignment: .bottomTrailing) {
        ZStack {
          Circle().fill(Palette.raised)
          if waiting {
            Image(icon: .clock)
              .font(Typography.icon(12, .semibold))
              .foregroundStyle(Palette.ink2)
          } else {
            ZStack {
              Circle().strokeBorder(Palette.ink2, lineWidth: 1.35).frame(width: 12.5, height: 12.5)
              HStack(spacing: 2) {
                Capsule().fill(Palette.ink2).frame(width: 1.5, height: 5)
                Capsule().fill(Palette.ink2).frame(width: 1.5, height: 5)
              }
            }
          }
        }
        .frame(width: 17, height: 17)
        .offset(x: 6, y: 5)
      }
      .padding(.top, 1)
      .padding(.trailing, 3)
      .accessibilityHidden(true)
  }

  private func holdTitle(activeContinue: Double?) -> String {
    if let activeContinue {
      return String(localized: "Continues at \(UsageFormat.reset(activeContinue))")
    }
    return String(localized: "Quota reached, stopped")
  }

  private func holdBody(activeContinue: Double?, now: Double) -> String {
    let agentName = model.host.agentName(session.agentId)
    let spacedAgent = AtLimitUI.spaceAfterLatin(agentName)

    if activeContinue != nil {
      if let continuesBy = resolved.continuesBy, continuesBy != session.agentId {
        let nextName = AtLimitUI.spaceAfterLatin(model.host.agentName(continuesBy))
        return String(
          localized: "All fallback agents are used up. \(nextName) resets first and will take over then.")
      }
      let base: String =
        if resolved.resetsAt != nil {
          String(localized: "\(spacedAgent)’s quota resets then.")
        } else {
          String(localized: "Will retry \(agentName) automatically then.")
        }
      if let resets, resets.spendable, soonestCredit != nil {
        let note = String(
          localized: LocalizedStringResource(
            "atLimit.hold.resetsLeft",
            defaultValue: "You hold \(resets.count) resets; use one to continue now."))
        return AtLimitUI.isChinese ? "\(base)\(note)" : "\(base) \(note)"
      }
      return base
    }

    if let resetsAt = resolved.resetsAt, resetsAt > now {
      let reset = AtLimitUI.spaceBeforeDigit(UsageFormat.reset(resetsAt))
      return String(
        localized: "\(spacedAgent)’s quota resets at \(reset). Won’t continue automatically.")
    }
    if resolved.resetPassed {
      return String(localized: "\(spacedAgent)’s quota has reset. Won’t continue automatically.")
    }
    return String(localized: "\(spacedAgent)’s quota is used up. Won’t continue automatically.")
  }

  @ViewBuilder
  private func actionButtons(canReset: Bool, planned: Bool, switchMarks: [String]) -> some View {
    let connected = model.host.state.isConnected
    let verticalPad: CGFloat = typeSize.isAccessibilitySize ? 5 : 0

    BotChipFlow(spacing: 8) {
      if canReset {
        Button {
          spendRequestId = UUID()
          confirmingReset = true
        } label: {
          Group {
            if spendingReset {
              ProgressView().controlSize(.mini)
            } else {
              Text("Use a reset…")
            }
          }
          .padding(.vertical, verticalPad)
        }
        .buttonStyle(KettuButtonStyle(kind: .primary, size: .small))
        .disabled(spendingReset || !connected)
      }

      if planned {
        switchButton(marks: switchMarks, connected: connected)

        Button {
          cancelAutoContinue()
        } label: {
          Group {
            if togglingContinue {
              ProgressView().controlSize(.mini)
            } else {
              Text(LocalizedStringResource("atLimit.hold.dontContinue", defaultValue: "Don’t continue"))
            }
          }
          .padding(.vertical, verticalPad)
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        .disabled(togglingContinue || !connected)
      } else {
        if resolved.resetPassed {
          Button {
            continueNow()
          } label: {
            Group {
              if togglingContinue {
                ProgressView().controlSize(.mini)
              } else {
                Text("Continue now")
              }
            }
            .padding(.vertical, verticalPad)
          }
          .buttonStyle(KettuButtonStyle(kind: canReset ? .secondary : .primary, size: .small))
          .disabled(togglingContinue || !connected)
        } else if supportsPlanContinue {
          Button {
            planAutoContinue()
          } label: {
            Group {
              if togglingContinue {
                ProgressView().controlSize(.mini)
              } else {
                Text("Continue at reset")
              }
            }
            .padding(.vertical, verticalPad)
          }
          .buttonStyle(KettuButtonStyle(kind: canReset ? .secondary : .primary, size: .small))
          .disabled(togglingContinue || !connected)
        }

        switchButton(marks: switchMarks, connected: connected)
      }
    }
  }

  private func switchButton(marks: [String], connected: Bool) -> some View {
    Button {
      model.choosingAgent = true
    } label: {
      HStack(spacing: 6) {
        SwitchAgentMarks(agentIds: marks)
        Text("Switch agent")
      }
      .padding(.vertical, typeSize.isAccessibilitySize ? 5 : 0)
    }
    .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
    .disabled(!connected)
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

  private func loadLegacyContinueIfNeeded() async {
    guard !resolved.scheduleKnown, model.host.state.isConnected else {
      legacyContinuesAt = nil
      return
    }
    if let at = try? await model.host.client.sessionContinuesAt(model.id) {
      legacyContinuesAt = model.host.clock.local(at)
    }
  }

  private func cancelAutoContinue() {
    togglingContinue = true
    Task {
      defer { togglingContinue = false }
      do {
        try await model.host.client.cancelContinue(model.id)
        legacyContinuesAt = nil
        overrideStopped = true
      } catch {
        model.fail(error)
      }
    }
  }

  private func planAutoContinue() {
    togglingContinue = true
    Task {
      defer { togglingContinue = false }
      do {
        try await model.host.client.planContinue(model.id)
        overrideStopped = false
      } catch {
        model.fail(error)
      }
    }
  }

  private func continueNow() {
    model.retry()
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
