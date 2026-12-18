import KettuKit
import SwiftUI

/// Dispatch card inside a Bot's main conversation tracking a local or cross-computer work session.
/// Merges live updates from `host.botRequests`, surfaces offline-queued and failure details, and
/// exposes direct actions to open, retry, or move eligible sessions to regular project sessions.
struct BotDispatchCard: View {
  let entry: BotDispatchEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var busyAction: BusyAction?
  @State private var confirmingDetach = false
  @State private var detachedLocally = false
  @State private var actionError: String?

  private enum BusyAction {
    case detach
    case retry
    case cancel
  }

  private var liveRequest: BotRequest? {
    model.host.botRequests.first { $0.id == entry.requestId }
  }

  private var status: BotRequestStatus { liveRequest?.status ?? entry.status }
  private var sessionId: String? { liveRequest?.sessionId ?? entry.sessionId }
  private var summaryText: String? { liveRequest?.summary ?? entry.summary }
  private var errorText: String? {
    let live = liveRequest?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let live, !live.isEmpty { return live }
    let staticErr = entry.error?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let staticErr, !staticErr.isEmpty { return staticErr }
    return nil
  }
  private var sourceKind: BotRequestSourceKind? { liveRequest?.source.kind ?? entry.sourceKind }
  private var sourceBadgeLabel: String? { liveRequest?.source.badgeLabel ?? entry.sourceLabel }
  private var repliedAt: Double? { liveRequest?.source.repliedAt ?? entry.repliedAt }
  private var branchName: String? {
    let value = (liveRequest?.branch ?? entry.branch)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return value?.isEmpty == false ? value : nil
  }
  private var targetHostName: String {
    let live = liveRequest?.targetHostName ?? ""
    return !live.isEmpty ? live : (entry.targetHostName.isEmpty ? model.host.displayName : entry.targetHostName)
  }
  private var projectName: String {
    let live = liveRequest?.projectName ?? ""
    if !live.isEmpty { return live }
    if !entry.projectName.isEmpty { return entry.projectName }
    return SessionLocationInfo.lastPathComponent(entry.projectPath)
  }
  private var rawTargetHostId: String? {
    liveRequest?.targetHostId ?? entry.targetHostId
  }
  private var resolvedTargetHost: HostModel? {
    if let rawTargetHostId {
      if rawTargetHostId == model.host.id { return model.host }
      return app.host(rawTargetHostId)
    }
    return model.host
  }
  private var canOpenSession: Bool {
    sessionId != nil && resolvedTargetHost != nil
  }
  private var canDetachToRegularSession: Bool {
    guard !detachedLocally else { return false }
    let summary = sessionId.flatMap { model.host.summary($0) }
    return BotSessionDetachPolicy.isEligible(
      entry: entry,
      liveRequest: liveRequest,
      homeHostId: model.host.id,
      sessionSummary: summary
    )
  }
  private var canRetry: Bool {
    status == .waitingHost || status == .failed
  }
  private var showsActionBar: Bool {
    canOpenSession || canDetachToRegularSession || canRetry
  }
  private var isBusy: Bool { busyAction != nil }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    let needsApproval = status == .waitingUser
    let borderColor: Color =
      if needsApproval {
        Palette.attRing
      } else if status == .waitingHost {
        Palette.warning.opacity(0.45)
      } else if status == .failed {
        Palette.dangerBorder
      } else {
        Palette.line
      }
    let borderWidth: CGFloat = (needsApproval || status == .waitingHost || status == .failed) ? 1 : 0.5

    VStack(alignment: .leading, spacing: 8) {
      Button(action: openWorkSession) {
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .center, spacing: 6) {
            if let sourceKind, sourceKind.isExternal {
              BotSourceBadge(kind: sourceKind, label: sourceBadgeLabel, compact: true)
            }
            Text(verbatim: entry.title.isEmpty ? projectName : entry.title)
              .threadFont(14.5, .semibold, relativeTo: .subheadline)
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)
            BotRequestStatusPill(status: status)
          }

          Text(verbatim: metaLine)
            .threadFont(12.5, relativeTo: .footnote)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!canOpenSession)

      if status == .waitingHost {
        HStack(alignment: .top, spacing: 7) {
          Image(icon: .wifiOff)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.warning)
            .padding(.top, 1)
          Text(verbatim: offlineNote)
            .threadFont(12.5, relativeTo: .footnote)
            .foregroundStyle(Palette.warning)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      if let failure = actionError ?? errorText {
        HStack(alignment: .top, spacing: 7) {
          Image(icon: .alertCircle)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.dangerStrong)
            .padding(.top, 1)
          Text(verbatim: failure)
            .threadFont(12.5, relativeTo: .footnote)
            .foregroundStyle(Palette.danger)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      if let summary = summaryText?.trimmingCharacters(in: .whitespacesAndNewlines),
        !summary.isEmpty,
        status != .waitingHost,
        summary != errorText
      {
        Text(verbatim: summary)
          .threadFont(12.5, relativeTo: .footnote)
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
      }

      if detachedLocally {
        HStack(spacing: 5) {
          Image(icon: .checkCircle)
            .font(Typography.icon(12))
            .foregroundStyle(Palette.ok)
          Text("Moved to regular sessions")
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.success)
        }
      }

      if showsActionBar {
        BotChipFlow(spacing: 7) {
          if canOpenSession {
            if needsApproval {
              Button(action: openWorkSession) {
                Label("Open session", image: .external)
              }
              .buttonStyle(.primary(.small))
            } else {
              Button(action: openWorkSession) {
                Label("Open session", image: .external)
              }
              .buttonStyle(.secondary(.small))
            }
          }

          if canDetachToRegularSession {
            Button {
              confirmingDetach = true
            } label: {
              if busyAction == .detach {
                ProgressView().controlSize(.mini)
              } else {
                Label("Move to regular session", image: .unlink)
              }
            }
            .buttonStyle(.quiet(.small))
            .disabled(!model.host.state.isConnected || isBusy)
          }

          if canRetry {
            if status == .waitingHost {
              Button(action: retryRequest) {
                if busyAction == .retry {
                  ProgressView().controlSize(.mini)
                } else {
                  Label("Dispatch now", image: .play)
                }
              }
              .buttonStyle(.primary(.small))
              .disabled(!model.host.state.isConnected || isBusy)
            } else {
              Button(action: retryRequest) {
                if busyAction == .retry {
                  ProgressView().controlSize(.mini)
                } else {
                  Label("Retry", image: .refresh)
                }
              }
              .buttonStyle(.secondary(.small))
              .disabled(!model.host.state.isConnected || isBusy)
            }
          }
        }
        .padding(.top, 2)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.card, in: shape)
    .overlay {
      shape.strokeBorder(borderColor, lineWidth: borderWidth)
    }
    .shadow(color: needsApproval ? Palette.attDot.opacity(0.08) : .black.opacity(0.03), radius: 6, y: 2)
    .contextMenu { contextMenuItems }
    .confirmationDialog(
      "Move to regular session?",
      isPresented: $confirmingDetach,
      titleVisibility: .visible
    ) {
      Button("Move to regular session") {
        if let sid = sessionId { detach(sessionId: sid) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Removes Bot ownership and moves this session into your regular project list.")
    }
    .padding(.vertical, 2)
  }

  private var offlineNote: String {
    if let summary = summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
      return summary
    }
    return String(
      localized: "Saved locally on \(model.host.displayName). Dispatch once \(targetHostName) is back online."
    )
  }

  private var metaLine: String {
    var parts: [String] = []
    if !targetHostName.isEmpty { parts.append(targetHostName) }
    if !projectName.isEmpty { parts.append(projectName) }
    let agent = resolvedTargetHost?.agentName(entry.agentId) ?? model.host.agentName(entry.agentId)
    if !agent.isEmpty { parts.append(agent) }
    if let branchName { parts.append(branchName) }
    if repliedAt != nil { parts.append(String(localized: "Replied")) }
    return parts.joined(separator: " · ")
  }

  @ViewBuilder private var contextMenuItems: some View {
    if canOpenSession {
      Button(action: openWorkSession) {
        Label("Open session", image: .external)
      }
    }
    if canDetachToRegularSession {
      Button {
        confirmingDetach = true
      } label: {
        Label("Move to regular session", image: .unlink)
      }
      .disabled(!model.host.state.isConnected || isBusy)
    }
    if canRetry {
      Button(action: retryRequest) {
        Label(status == .waitingHost ? "Dispatch now" : "Retry", image: status == .waitingHost ? .play : .refresh)
      }
      .disabled(!model.host.state.isConnected || isBusy)
    }
    if status.isWorking || status == .waitingHost {
      Button(role: .destructive) {
        cancelRequest()
      } label: {
        Label("Cancel request", image: .stopCircle)
      }
      .destructiveMenuIcon()
      .disabled(!model.host.state.isConnected || isBusy)
    }
  }

  private func openWorkSession() {
    guard let sessionId, let targetHost = resolvedTargetHost else { return }
    app.open(SessionRef(hostId: targetHost.id, sessionId: sessionId), regular: sizeClass == .regular)
  }

  private func detach(sessionId: String) {
    busyAction = .detach
    actionError = nil
    Task {
      do {
        let ok = try await model.host.detachBotSessionThrowing(sessionId)
        if ok {
          detachedLocally = true
          app.toast = Toast(message: String(localized: "Moved to regular sessions")) {}
        } else {
          actionError = String(localized: "This session is no longer managed by the Bot.")
        }
      } catch {
        actionError = model.host.words(for: error)
      }
      busyAction = nil
    }
  }

  private func retryRequest() {
    busyAction = .retry
    actionError = nil
    Task {
      do {
        let updated = try await model.host.retryBotRequest(entry.requestId)
        if updated.status == .failed, let err = updated.error, !err.isEmpty {
          actionError = err
        }
      } catch {
        actionError = model.host.words(for: error)
      }
      busyAction = nil
    }
  }

  private func cancelRequest() {
    busyAction = .cancel
    actionError = nil
    Task {
      await model.host.cancelBotRequest(entry.requestId)
      busyAction = nil
    }
  }
}

/// Lightweight inline row inside a normal session showing an @Bot handoff and its summary.
struct BotHandoffRow: View {
  let entry: BotHandoffEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      app.open(BotRef(hostId: model.host.id, botId: entry.botId))
    } label: {
      HStack(spacing: 8) {
        if let bot = model.host.bot(entry.botId) {
          BotAvatarView(avatar: bot.avatar, size: 22, host: model.host, botId: bot.id, fallbackName: bot.name)
        } else {
          Image(icon: .bot)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.ink2)
            .frame(width: 22, height: 22)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 5) {
            Text(verbatim: entry.botName.isEmpty ? "@\(entry.botHandle)" : entry.botName)
              .fontWeight(.semibold)
              .foregroundStyle(Palette.threadInk)
            if !entry.botHandle.isEmpty {
              Text(verbatim: "@\(entry.botHandle)")
                .foregroundStyle(Palette.threadFaint)
            }
            if entry.fromBot == true {
              BotMiniTag("Handoff")
            }
            Text(statusWord)
              .foregroundStyle(statusColor)
          }
          .lineLimit(1)
          if let title = entry.title, !title.isEmpty {
            Text(verbatim: title)
              .fontWeight(.medium)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
          }
          if let text = preview, !text.isEmpty {
            Text(verbatim: text)
              .foregroundStyle(Palette.threadMuted)
              .lineLimit(2)
          }
          if let dispatches = entry.dispatches, !dispatches.isEmpty {
            Text("^[\(dispatches.count) task](inflect: true) dispatched")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(icon: .chevronRight)
          .font(Typography.icon(12))
          .foregroundStyle(Palette.threadFaint)
      }
      .threadFont(13.5, relativeTo: .footnote)
      .padding(.horizontal, 11)
      .padding(.vertical, 8)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.vertical, 2)
  }

  private var preview: String? {
    if let summary = entry.summary, !summary.isEmpty { return summary }
    return entry.prompt.isEmpty ? nil : entry.prompt
  }

  private var statusWord: LocalizedStringKey {
    switch entry.status {
    case .sent: "Sent"
    case .completed: "Completed"
    case .failed: "Failed"
    }
  }

  private var statusColor: Color {
    switch entry.status {
    case .sent: Palette.primaryInk
    case .completed: Palette.success
    case .failed: Palette.danger
    }
  }
}

/// Confirmation card proposed by an agent to create, update, delete, or edit ROLE.md on a Bot.
struct BotChangeCard: View {
  let entry: BotChangeEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 10) {
        BotAvatarView(avatar: entry.bot.avatar, size: 32, fallbackName: entry.bot.name)
        VStack(alignment: .leading, spacing: 2) {
          title
            .threadFont(15.5, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.ink)
          Text(verbatim: "\(entry.bot.name) · @\(entry.bot.handle)")
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.threadMuted)
            .lineLimit(1)
          if let proposerName = entry.proposer?.botName, !proposerName.isEmpty {
            Text("Proposed by \(proposerName)")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, answersInDock ? 14 : 10)

      if let grants = entry.bot.grants, !grants.isEmpty {
        let widerSet = Set(entry.proposer?.widerGrantIndices ?? [])
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(grants.enumerated()), id: \.offset) { idx, grant in
            HStack(spacing: 6) {
              Text(verbatim: grant.displayName)
                .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              if widerSet.contains(idx) {
                Text("Wider than proposer")
                  .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
                  .foregroundStyle(Palette.att)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(Palette.attTint, in: Capsule())
              }
              switch grant {
              case .ssh(_, _, let lvl):
                BotSshLevelPill(level: lvl)
              case .mcpTool:
                BotMiniTag("Always allow")
              case .project(_, _, _, _, let lvl), .folder(_, _, _, _, let lvl), .computer(_, _, let lvl):
                BotGrantLevelPill(level: lvl, compact: true)
              }
            }
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
      }

      if entry.action == .create {
        Button {
          app.open(
            .newBot(
              NewBotRoute(
                hostId: model.host.id,
                prefill: NewBotRoute.Prefill(
                  name: entry.bot.name,
                  handle: entry.bot.handle,
                  description: entry.bot.description,
                  avatar: entry.bot.avatar,
                  agentId: entry.bot.agentId,
                  model: entry.bot.model,
                  effort: entry.bot.effort,
                  grants: entry.bot.grants ?? [],
                  roleMarkdown: entry.bot.roleMarkdown ?? "",
                  limits: entry.bot.limits,
                  sourceSessionId: model.id,
                  sourceEntryId: entry.id
                )
              )))
        } label: {
          Label("Edit first", image: .edit)
            .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
      }

      if !answersInDock {
        BotChangeDock(entry: entry, host: model.host)
          .padding(.horizontal, 12)
          .padding(.bottom, 12)
        CardRule()
        AnswerButtons(answers: answers, busy: busy) { item in
          busy = item.id
          Task {
            await model.answerBotChange(
              entry.id,
              decision: item.id == "confirm" ? .confirm : .decline,
              keepSessions: entry.bot.keepSessions)
            busy = nil
          }
        }
        .disabled(!model.host.state.isConnected)
        .padding(10)
      }
    }
    .requestCard()
    .waitingCard(true)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Bot change request"))
  }

  private var title: Text {
    switch entry.action {
    case .create: Text("Create Bot")
    case .update: Text("Update Bot")
    case .delete: Text("Delete Bot")
    case .roleEdit: Text("Update Bot role")
    }
  }

  private var answers: [AnswerButtons.Answer] {
    let confirmTitle: String =
      switch entry.action {
      case .create: String(localized: "Create")
      case .update: String(localized: "Update")
      case .delete: String(localized: "Delete")
      case .roleEdit: String(localized: "Save role")
      }
    return [
      .init(id: "decline", title: String(localized: "Don’t"), look: .deny),
      .init(id: "confirm", title: confirmTitle, look: .allow),
    ]
  }
}

/// Structured fields shown inside the approval dock or card for a `bot_change` entry.
struct BotChangeDock: View {
  let entry: BotChangeEntry
  let host: HostModel

  var body: some View {
    DockFacts {
      DockFact(label: Text("Bot")) {
        Text(verbatim: "\(entry.bot.name) (@\(entry.bot.handle))").fontWeight(.medium)
      }
      DockFact(label: Text("Agent")) {
        HStack(spacing: 5) {
          AgentMark(entry.bot.agentId, size: 14)
          Text(verbatim: host.agentName(entry.bot.agentId))
        }
      }
      if !entry.bot.description.isEmpty {
        DockFact(label: Text("About"), compact: true) {
          Text(verbatim: entry.bot.description).lineLimit(3)
        }
      }
      DockFact(label: Text("Limits")) {
        Text(verbatim: Self.limitsSummary(entry.bot.limits))
      }
      if entry.action == .delete, let sessions = entry.sessions, sessions > 0 {
        DockFact(label: Text("Sessions")) {
          Text(
            entry.bot.keepSessions != false
              ? "Keeps \(sessions) historical sessions"
              : "Deletes \(sessions) historical sessions"
          )
        }
      }
    }
  }

  /// 将可选的 4 项限额拼成紧凑摘要；全为 `nil` 时显示“无限制”。
  private static func limitsSummary(_ limits: BotLimits) -> String {
    var parts: [String] = []
    if let maxConcurrent = limits.maxConcurrent {
      parts.append(String(localized: "\(maxConcurrent) at once"))
    }
    if let maxDaily = limits.maxDaily {
      parts.append(String(localized: "\(maxDaily)/day"))
    }
    if let timeLimitMinutes = limits.timeLimitMinutes {
      parts.append(String(localized: "\(timeLimitMinutes) min each"))
    }
    if let maxUnattendedRounds = limits.maxUnattendedRounds {
      parts.append(String(localized: "\(maxUnattendedRounds) unattended rounds"))
    }
    return parts.isEmpty ? String(localized: "Unlimited") : parts.joined(separator: " · ")
  }
}

/// Settled single-line summary for an answered `bot_change` card.
struct BotChangeLine: View {
  let entry: BotChangeEntry
  let model: SessionModel

  var body: some View {
    HStack(spacing: 7) {
      Image(icon: mark.icon)
        .font(Typography.icon(14))
        .foregroundStyle(mark.color)
        .frame(width: Typography.iconSpace(14))
      words.lineLimit(1)
      Spacer(minLength: 8)
      if let device = model.otherDevice(entry.device) {
        Text(verbatim: device).threadFont(13, relativeTo: .footnote).fixedSize()
      }
    }
    .threadFont(13.5, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
    .frame(minHeight: 24)
  }

  private var mark: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .done?: (.checkCircle, Palette.ok)
    case .failed?: (.xCircle, Palette.dangerStrong)
    default: (.xCircle, Palette.threadFaint)
    }
  }

  private var words: Text {
    let name = Text(verbatim: entry.bot.name).fontWeight(.medium).foregroundStyle(Palette.threadText)
    switch entry.outcome {
    case .done?:
      switch entry.action {
      case .create: return Text("Created Bot \(name)")
      case .update: return Text("Updated Bot \(name)")
      case .delete: return Text("Deleted Bot \(name)")
      case .roleEdit: return Text("Updated role for \(name)")
      }
    case .failed(let message)? where !message.isEmpty:
      return Text("Bot change failed: \(message)")
    case .expired?:
      return Text("Bot change expired")
    default:
      return Text("Declined Bot change for \(name)")
    }
  }
}
