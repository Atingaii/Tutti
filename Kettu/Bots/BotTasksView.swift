import KettuKit
import SwiftUI
import UIKit

/// Bot panel Tasks tab:
/// - Chat filter chips and slot/daily usage bar at the top;
/// - Forward-flow groups only: Needs you / Running (with handoffs) / Queued / Waiting for computer / Done today;
/// - Bottom iOS 26 Liquid Glass dock for not-done tasks (1 item direct, 2+ collapsed bar -> native sheet),
///   with swipe-to-dismiss and native Toast undo backed by `bots.archiveRequests` / `bots.unarchiveRequests`.
struct BotTasksView: View {
  let host: HostModel
  let bot: BotView
  let onNavigate: (BotSidebarRoute) -> Void

  @Environment(AppModel.self) private var app

  @State private var moveTargetRequest: BotRequest?
  @State private var showNotDoneSheet = false
  @State private var busyArchive = false
  @State private var actionFailure: String?

  private var online: Bool { host.state.isConnected }

  private var sections: BotTaskSections {
    BotTaskSections.build(from: host.requests(forBot: bot.id))
  }

  private var runningHandoffs: [BotHandoffView] {
    (bot.handoffs ?? []).filter { $0.status == .running }
  }

  private var activeSlots: Int {
    BotRequest.groupedAttempts(host.requests(forBot: bot.id)).rows.count {
      $0.archivedAt == nil && $0.status.holdsSlot
    }
  }

  var body: some View {
    let current = sections
    let replyWaits = bot.channelReplies ?? []
    let grantAsks = bot.grantAsks ?? []
    let hasActiveOrToday =
      !current.needsYou.isEmpty || !replyWaits.isEmpty || !grantAsks.isEmpty
      || !current.running.isEmpty || !runningHandoffs.isEmpty
      || !current.queued.isEmpty || !current.waitingHost.isEmpty
      || !current.todayDone.isEmpty

    Form {
      // 1. Waiting for you (approvals, channel replies, grant requests, pending deliveries).
      if !current.needsYou.isEmpty || !replyWaits.isEmpty || !grantAsks.isEmpty {
        Section {
          ForEach(grantAsks) { ask in
            grantAskRow(ask)
          }
          ForEach(replyWaits) { wait in
            channelReplyWaitRow(wait)
          }
          ForEach(current.needsYou) { req in
            requestRow(req)
          }
        } header: {
          HStack(spacing: 6) {
            Circle().fill(Palette.attDot).frame(width: 6.5, height: 6.5)
            CountedHeader(
              title: Text("Waiting for you"),
              count: grantAsks.count + replyWaits.count + current.needsYou.count
            )
            .foregroundStyle(Palette.att)
          }
        }
      }

      // 2. Working
      if !current.running.isEmpty || !runningHandoffs.isEmpty {
        Section {
          ForEach(current.running) { req in
            requestRow(req)
          }
          ForEach(runningHandoffs) { handoff in
            handoffRow(handoff)
          }
        } header: {
          CountedHeader(title: Text("Working"), count: current.running.count + runningHandoffs.count)
        }
      }

      // 3. Queued
      if !current.queued.isEmpty {
        Section {
          ForEach(Array(current.queued.enumerated()), id: \.element.id) { index, req in
            queuedRow(req, isFirst: index == 0)
          }
        } header: {
          CountedHeader(title: Text("Queued"), count: current.queued.count)
        }
      }

      // 4. Waiting for a computer
      if !current.waitingHost.isEmpty {
        Section {
          ForEach(current.waitingHost) { req in
            waitingHostRow(req)
          }
        } header: {
          CountedHeader(title: Text("Waiting for a computer"), count: current.waitingHost.count)
        }
      }

      // 5. Today (supports native trailing swipe to dismiss with Toast undo).
      if !current.todayDone.isEmpty {
        Section {
          ForEach(current.todayDone) { req in
            doneTodayRow(req)
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if online && req.canArchive {
                  Button {
                    dismissRequests([req], isNotDone: false)
                  } label: {
                    Label("Dismiss", image: .close)
                  }
                  .tint(Palette.ink3)
                }
              }
          }
        } header: {
          HStack {
            CountedHeader(title: Text("Today"), count: current.todayDone.count)
            Spacer()
            if current.weekCount > 0 {
              Button {
                onNavigate(.doneIssues)
              } label: {
                HStack(spacing: 2) {
                  Text("All \(current.weekCount)")
                  Image(icon: .chevronRight).font(Typography.icon(11))
                }
                .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.ink2)
                .textCase(nil)
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      // Clean inline empty stage when no active or today-done tasks exist.
      if !hasActiveOrToday {
        Section {
          if current.notDone.isEmpty {
            BotDetailEmptyStage(
              icon: .taskDaily,
              title: Text("Nothing waiting or running"),
              description: Text("Give \(bot.name) a job in the chat, or let a Routine start one.")
            )
            .formBareRow()
          } else {
            BotDetailEmptyStage(
              icon: .taskDaily,
              title: Text("No active work"),
              description: Text("\(current.notDone.count) not done below")
            )
            .formBareRow()
          }
        }
      }

      // 6. Compact desktop footer (`N today · M working` + `Work record ›`).
      Section {
        HStack {
          Text("\(max(bot.todayCount, current.todayDone.count)) today · \(activeSlots) working")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          Spacer()
          Button {
            onNavigate(.workRecord)
          } label: {
            HStack(spacing: 2) {
              Text("Work record")
              Image(icon: .chevronRight).font(Typography.icon(11, .semibold))
            }
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
        }
        .formBareRow()
      }
    }
    .deskForm()
    .kettuAnchoredBottomBar {
      if !current.notDone.isEmpty {
        notDoneBottomDock(current.notDone)
      }
    }
    .sheet(isPresented: $showNotDoneSheet) {
      BotNotDoneSheet(
        requests: sections.notDone,
        online: online,
        busyArchive: busyArchive,
        onSelect: { req in
          showNotDoneSheet = false
          onNavigate(.task(req.id))
        },
        onRetry: { req in
          Task { await host.retryPendingBotRequest(req.id) }
        },
        onDismiss: { items in
          dismissRequests(items, isNotDone: true)
        }
      )
    }
    .sheet(item: $moveTargetRequest) { req in
      BotMoveRequestSheet(host: host, bot: bot, request: req) { moved in
        moveTargetRequest = nil
        app.toast = Toast(message: String(localized: "Moved to \(moved.targetHostName)")) {}
      }
    }
    .failureAlert($actionFailure)
    .refreshable {
      await host.refreshBots()
    }
  }

  // MARK: - Bottom F2 Not-Done Liquid Glass Dock

  @ViewBuilder
  private func notDoneBottomDock(_ items: [BotRequest]) -> some View {
    if items.count == 1, let single = items.first {
      HStack(spacing: 9) {
        Button {
          onNavigate(.task(single.id))
        } label: {
          HStack(spacing: 9) {
            BotNotDoneStatusDot(status: single.status)
            VStack(alignment: .leading, spacing: 1.5) {
              Text(verbatim: single.title.isEmpty ? single.projectName : single.title)
                .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Text(verbatim: BotV2Labels.notDoneSingleSubtitle(single))
                .font(Typography.scaled(11.5, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if online && (single.status == .failed || single.status == .approvalTimeout) {
          Button {
            Task { await host.retryPendingBotRequest(single.id) }
          } label: {
            Text(single.status == .approvalTimeout ? "Restart" : "Retry")
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
              .padding(.horizontal, 11)
              .frame(height: 30)
              .background(Palette.primaryBg, in: Capsule())
          }
          .buttonStyle(.plain)
        }

        if online && single.canArchive {
          Button {
            dismissRequests([single], isNotDone: true)
          } label: {
            Image(icon: .close)
              .font(Typography.icon(13, .medium))
              .foregroundStyle(Palette.ink3)
              .frame(width: 30, height: 30)
          }
          .buttonStyle(.plain)
          .disabled(busyArchive)
          .accessibilityLabel("Dismiss")
        }
      }
      .padding(.leading, 14)
      .padding(.trailing, 10)
      .padding(.vertical, 9)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true, fallback: .tray)
      .padding(.horizontal, 12)
      .padding(.bottom, 6)
    } else {
      let leadStatus =
        items.contains { $0.status == .failed }
        ? BotRequestStatus.failed
        : (items.contains { $0.status == .approvalTimeout } ? .approvalTimeout : .expired)
      let summary = BotV2Labels.notDoneDockSummary(items)
      let archivable = items.filter(\.canArchive)

      HStack(spacing: 8) {
        Button {
          showNotDoneSheet = true
        } label: {
          HStack(spacing: 9) {
            BotNotDoneStatusDot(status: leadStatus)
            VStack(alignment: .leading, spacing: 1.5) {
              Text("\(items.count) not done")
                .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
              if let summary, !summary.isEmpty {
                Text(verbatim: summary)
                  .font(Typography.scaled(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
            }
            Spacer(minLength: 4)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Button {
          showNotDoneSheet = true
        } label: {
          HStack(spacing: 3) {
            Text("View")
            Image(icon: .chevronUp).font(Typography.icon(11, .semibold))
          }
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.ink)
          .padding(.horizontal, 10)
          .frame(height: 30)
          .background(Palette.subtle, in: Capsule())
        }
        .buttonStyle(.plain)

        if online && !archivable.isEmpty {
          Button {
            dismissRequests(archivable, isNotDone: true)
          } label: {
            Image(icon: .close)
              .font(Typography.icon(13, .medium))
              .foregroundStyle(Palette.ink3)
              .frame(width: 30, height: 30)
          }
          .buttonStyle(.plain)
          .disabled(busyArchive)
          .accessibilityLabel("Dismiss all")
        }
      }
      .padding(.leading, 14)
      .padding(.trailing, 10)
      .padding(.vertical, 9)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true, fallback: .tray)
      .padding(.horizontal, 12)
      .padding(.bottom, 6)
    }
  }

  private func dismissRequests(_ items: [BotRequest], isNotDone: Bool) {
    let ids = items.filter(\.canArchive).map(\.id)
    guard !ids.isEmpty else { return }
    busyArchive = true
    Task {
      defer { busyArchive = false }
      do {
        let archived = try await host.archiveBotRequests(ids)
        guard !archived.isEmpty else { return }
        let archivedIds = archived.map(\.id)
        let message: String =
          if isNotDone && archivedIds.count > 1 {
            String(localized: "Dismissed \(archivedIds.count) not-done · kept in Work record")
          } else {
            String(localized: "Dismissed 1 task · kept in Work record")
          }
        app.toast = Toast(message: message) {
          Task {
            try? await host.unarchiveBotRequests(archivedIds)
          }
        }
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  // MARK: - Task Rows

  private func doneTodayRow(_ req: BotRequest) -> some View {
    Button {
      onNavigate(.task(req.id))
    } label: {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .check)
          .font(Typography.icon(15, .medium))
          .foregroundStyle(Palette.success)
          .frame(width: 16, height: 20)
        VStack(alignment: .leading, spacing: 2.5) {
          HStack(spacing: 8) {
            Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
              .font(Typography.scaled(15, .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: BotV2Labels.shortRowTime(req.endTimestampMs))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
          Text(verbatim: doneSubtitle(req))
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func doneSubtitle(_ req: BotRequest) -> String {
    var parts: [String] = []
    if req.workspace == true {
      parts.append(String(localized: "Bot workspace"))
    } else if !req.projectName.isEmpty {
      parts.append(req.projectName)
    }
    if let delivery = req.delivery, delivery.empty != true {
      if delivery.choice == .discard {
        parts.append(String(localized: "Changes discarded"))
      } else if delivery.steps.contains(where: { $0.kind == .merge && $0.state == .done }) {
        if let pr = delivery.steps.compactMap(\.pr).first {
          parts.append(String(localized: "Merged #\(pr)"))
        } else {
          parts.append(String(localized: "Merged"))
        }
      } else if let pr = delivery.steps.compactMap(\.pr).first {
        parts.append(String(localized: "PR #\(pr)"))
      }
    } else if req.source.repliedAt != nil, let ch = req.source.channelTitle, !ch.isEmpty {
      parts.append(String(localized: "Sent back to \(ch)"))
    } else if let branch = req.branch, !branch.isEmpty {
      parts.append(branch)
    }
    return parts.isEmpty ? host.displayName : parts.joined(separator: " · ")
  }

  private func grantAskRow(_ ask: BotGrantAsk) -> some View {
    Button {
      let chatId = bot.chat(forSessionId: ask.sessionId)?.id ?? bot.defaultChat?.id ?? "main"
      app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chatId)))
    } label: {
      HStack(spacing: 10) {
        Image(icon: ask.ssh != nil ? .server : .shield)
          .font(Typography.icon(17))
          .foregroundStyle(Palette.att)
        VStack(alignment: .leading, spacing: 3) {
          if let ssh = ask.ssh {
            Text("SSH access · \(ssh.alias)")
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("\(ask.hostName) · \(BotV2Labels.sshLevelTitle(ssh.level))")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
          } else if ask.registerProjectOnly {
            Text(ask.projectName ?? ask.hostName)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Register folder as project · tap to review in chat")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
          } else {
            Text(ask.projectName ?? ask.hostName)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Requesting \(BotV2Labels.grantLevelTitle(ask.level)) on \(ask.hostName)")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
          }
        }
        Spacer(minLength: 6)
        Text("Review")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.att)
      }
      .padding(.vertical, 2)
    }
    .buttonStyle(.plain)
  }

  private func channelReplyWaitRow(_ wait: BotChannelReplyWait) -> some View {
    Button {
      app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: wait.chatId)))
    } label: {
      HStack(spacing: 10) {
        Image(icon: .reply)
          .font(Typography.icon(17))
          .foregroundStyle(Palette.att)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: wait.chatTitle.isEmpty ? String(localized: "Group reply") : wait.chatTitle)
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("Reply held for your review · \(BotV2Labels.relativeTime(wait.createdAt))")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
        }
        Spacer(minLength: 6)
        Text("Review")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.att)
      }
      .padding(.vertical, 2)
    }
    .buttonStyle(.plain)
  }

  private func requestRow(_ req: BotRequest) -> some View {
    let badge = BotV2Labels.requestStatusLabel(req.status)
    return Button {
      onNavigate(.task(req.id))
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 7) {
          if req.status == .running {
            DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
          } else if req.status == .waitingUser {
            Circle().fill(Palette.attDot).frame(width: 7.5, height: 7.5)
          }
          Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
            .font(Typography.scaled(15, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 4)
          Text(verbatim: badge.text)
            .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
            .foregroundStyle(badge.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(badge.tint, in: Capsule())
        }

        HStack(spacing: 6) {
          Text(verbatim: placeText(req))
            .lineLimit(1)
          if let branch = req.branch, !branch.isEmpty {
            Text(verbatim: "· \(branch)").lineLimit(1)
          }
          Spacer(minLength: 4)
          if let lvl = req.level {
            BotGrantLevelPill(level: lvl, compact: true)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)

        if let delivery = req.delivery {
          deliveryMiniLine(delivery)
        } else if let waitTitle = req.waitingTitle, !waitTitle.isEmpty {
          Text(verbatim: waitTitle)
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.att)
            .lineLimit(1)
        }
      }
      .padding(.vertical, 2)
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder
  private func deliveryMiniLine(_ delivery: BotDelivery) -> some View {
    if delivery.isUnfinished {
      Text("Delivery unfinished · Continue or discard")
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.att)
    } else if delivery.awaitsChoice {
      Text("Ready to deliver · Choose Push PR, Merge, or Discard")
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.att)
    } else if !delivery.steps.isEmpty {
      HStack(spacing: 5) {
        ForEach(Array(delivery.steps.enumerated()), id: \.offset) { _, step in
          HStack(spacing: 3) {
            Circle()
              .fill(stepColor(step.state))
              .frame(width: 5.5, height: 5.5)
            Text(verbatim: BotV2Labels.deliveryStepTitle(step))
              .font(Typography.scaled(11, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.ink2)
          }
        }
      }
    }
  }

  private func stepColor(_ state: BotDeliveryStepState) -> Color {
    switch state {
    case .done: Palette.online
    case .running: Palette.control
    case .failed: Palette.danger
    case .todo: Palette.disabled
    }
  }

  private func handoffRow(_ handoff: BotHandoffView) -> some View {
    let targetBot = host.bot(handoff.toBotId)
    return HStack(spacing: 10) {
      DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: handoff.title.isEmpty ? String(localized: "Handed-off task") : handoff.title)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text("Handed to \(targetBot?.name ?? handoff.toBotId) · \(BotV2Labels.relativeTime(handoff.createdAt))")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      }
      Spacer()
    }
    .padding(.vertical, 2)
  }

  private func queuedRow(_ req: BotRequest, isFirst: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      requestRow(req)
      HStack(spacing: 8) {
        if let waits = req.waitsFor, !waits.isEmpty {
          Text(
            req.waitsForWriter == true
              ? String(localized: "Waiting for folder writer")
              : String(localized: "Waiting for earlier task")
          )
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 4)
        if !isFirst {
          Button("Move to front") {
            Task {
              do { _ = try await host.moveBotRequestToFront(requestId: req.id) } catch {
                actionFailure = host.words(for: error)
              }
            }
          }
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
          .disabled(!online)
        }
        Button("Cancel") {
          Task { await host.cancelBotRequest(req.id) }
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.danger)
        .buttonStyle(.plain)
        .disabled(!online)
      }
    }
  }

  private func waitingHostRow(_ req: BotRequest) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      requestRow(req)
      HStack(spacing: 10) {
        Button("Move to another computer") {
          moveTargetRequest = req
        }
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
        .disabled(!online)

        Button("Retry") {
          Task { await host.retryPendingBotRequest(req.id) }
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .buttonStyle(.plain)
        .disabled(!online)

        Spacer()

        Button("Cancel") {
          Task { await host.cancelBotRequest(req.id) }
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.danger)
        .buttonStyle(.plain)
        .disabled(!online)
      }
    }
  }

  private func placeText(_ req: BotRequest) -> String {
    if req.workspace == true { return String(localized: "Bot workspace · \(host.displayName)") }
    let proj = req.projectName.isEmpty ? SessionLocationInfo.lastPathComponent(req.projectPath) : req.projectName
    let hostLabel = req.targetHostName.isEmpty ? host.displayName : req.targetHostName
    return proj.isEmpty ? hostLabel : "\(proj) · \(hostLabel)"
  }
}

// MARK: - Shared Status Dot & Chat Title Helpers

private struct BotNotDoneStatusDot: View {
  let status: BotRequestStatus

  private var color: Color {
    switch status {
    case .failed: Palette.dangerStrong
    case .approvalTimeout: Palette.warning
    default: Palette.ink3
    }
  }

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: 6.5, height: 6.5)
  }
}

@MainActor
private func botChatDisplayTitle(_ chat: BotChat, host: HostModel) -> String {
  if let chTitle = chat.channel?.chatTitle, !chTitle.isEmpty { return chTitle }
  if !chat.title.isEmpty { return chat.title }
  if let sid = chat.sessionId, let summaryTitle = host.summary(sid)?.title, !summaryTitle.isEmpty {
    return summaryTitle
  }
  return chat.kind == .main ? String(localized: "Main chat") : String(localized: "New chat")
}

@MainActor
private func resolveDoneChatOrigin(for req: BotRequest, bot: BotView, host: HostModel) -> (id: String, title: String) {
  let source = req.source
  if source.kind == .channel {
    if let chat = bot.allChats.first(where: {
      $0.channel?.channelKey == source.channelKey && $0.channel?.chatId == source.chatId
    }) {
      return (chat.id, botChatDisplayTitle(chat, host: host))
    }
    let title = source.channelTitle?.isEmpty == false ? source.channelTitle! : String(localized: "Channel")
    return ("channel:\(source.channelKey ?? title)", title)
  }
  if source.kind == .routine {
    return ("routine", String(localized: "Routine"))
  }
  if source.kind == .webhook {
    return ("webhook", String(localized: "Webhook"))
  }
  if source.kind == .handoff {
    return ("handoff", String(localized: "Handoff"))
  }
  if source.kind == .mention {
    return ("mention", String(localized: "Mentioned"))
  }
  if let sid = source.sessionId, let chat = bot.chat(forSessionId: sid) {
    return (chat.id, botChatDisplayTitle(chat, host: host))
  }
  if let def = bot.defaultChat {
    return (def.id, botChatDisplayTitle(def, host: host))
  }
  return ("main", String(localized: "Main chat"))
}

// MARK: - Native Not-Done Sheet (.medium / .large)

private struct BotNotDoneSheet: View {
  let requests: [BotRequest]
  let online: Bool
  let busyArchive: Bool
  let onSelect: (BotRequest) -> Void
  let onRetry: (BotRequest) -> Void
  let onDismiss: ([BotRequest]) -> Void

  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let archivable = requests.filter(\.canArchive)
    NavigationStack {
      Form {
        Section {
          ForEach(requests) { req in
            BotNotDoneListRow(
              request: req,
              online: online,
              onSelect: { onSelect(req) },
              onRetry: { onRetry(req) }
            )
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              if online && req.canArchive {
                Button {
                  onDismiss([req])
                } label: {
                  Label("Dismiss", image: .close)
                }
                .tint(Palette.ink3)
              }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
              if online && (req.status == .failed || req.status == .approvalTimeout) {
                Button {
                  onRetry(req)
                } label: {
                  Label(req.status == .approvalTimeout ? "Restart" : "Retry", image: .refresh)
                }
                .tint(Palette.control)
              }
            }
          }
        } header: {
          Text("Swipe left to dismiss · Work record stays intact")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
      }
      .deskForm()
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          HStack(spacing: 6) {
            BotNotDoneStatusDot(
              status: requests.contains { $0.status == .failed }
                ? .failed
                : (requests.contains { $0.status == .approvalTimeout } ? .approvalTimeout : .expired)
            )
            Text("Not done")
              .font(Typography.scaled(16, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text(verbatim: "\(requests.count)")
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
        }
        ToolbarItem(placement: .topBarLeading) {
          if online && !archivable.isEmpty {
            Button("Dismiss all") {
              onDismiss(archivable)
              dismiss()
            }
            .disabled(busyArchive)
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            dismiss()
          } label: {
            Image(icon: .close)
          }
          .accessibilityLabel("Close")
        }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .onChange(of: requests.count) { _, next in
      if next == 0 { dismiss() }
    }
  }
}

/// Compact two-line not-done row shared between the native sheet and the Last 7 days list.
private struct BotNotDoneListRow: View {
  let request: BotRequest
  let online: Bool
  var showDismissedState: Bool = false
  let onSelect: () -> Void
  let onRetry: () -> Void

  var body: some View {
    let dismissed = showDismissedState && request.archivedAt != nil
    let timeText = BotV2Labels.shortRowTime(request.releasedAt ?? request.endTimestampMs)
    HStack(alignment: .center, spacing: 10) {
      Button(action: onSelect) {
        HStack(alignment: .top, spacing: 10) {
          Group {
            if dismissed {
              Circle().fill(Palette.ink3).frame(width: 6.5, height: 6.5)
            } else {
              BotNotDoneStatusDot(status: request.status)
            }
          }
          .frame(width: 14, height: 20)
          VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 6) {
              Text(verbatim: request.title.isEmpty ? request.projectName : request.title)
                .font(Typography.scaled(15, .medium, relativeTo: .body))
                .foregroundStyle(dismissed ? Palette.ink2 : Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              if dismissed {
                BotMiniTag("Dismissed")
              }
              Text(verbatim: timeText)
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
            }
            Text(verbatim: BotV2Labels.notDoneMetaLine(request))
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if online && (request.status == .failed || request.status == .approvalTimeout) {
        Button(action: onRetry) {
          Image(icon: .refresh)
            .font(Typography.icon(13.5, .medium))
            .foregroundStyle(Palette.ink2)
            .frame(width: 28, height: 28)
            .background(Palette.subtle, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(request.status == .approvalTimeout ? "Restart" : "Retry")
      }
    }
    .opacity(dismissed ? 0.68 : 1)
    .padding(.vertical, 2)
  }
}

// MARK: - Task Detail View

struct BotTaskDetailView: View {
  let host: HostModel
  let bot: BotView
  let requestId: String

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var busyAction = false
  @State private var moveOpen = false
  @State private var failure: String?

  private var request: BotRequest? {
    host.botRequests.first { $0.id == requestId }
  }

  private var online: Bool { host.state.isConnected }

  var body: some View {
    Group {
      if let req = request {
        let badge = BotV2Labels.requestStatusLabel(req.status)
        Form {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(verbatim: badge.text)
                  .font(Typography.scaled(12, .semibold, relativeTo: .caption))
                  .foregroundStyle(badge.ink)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3)
                  .background(badge.tint, in: Capsule())
                Spacer()
                if let attempt = req.attempt, attempt > 1 {
                  BotMiniTag(verbatim: String(localized: "Attempt #\(attempt)"))
                } else if let lvl = req.level {
                  BotGrantLevelPill(level: lvl)
                }
              }
              Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
                .font(Typography.scaled(18, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
              if let summary = req.summary, !summary.isEmpty {
                Text(verbatim: summary)
                  .font(Typography.scaled(14, relativeTo: .subheadline))
                  .foregroundStyle(Palette.ink2)
              }
              if req.status == .failed || req.status == .expired || req.status == .approvalTimeout {
                BotTaskErrorCard(request: req)
              } else if let err = req.error, !err.isEmpty {
                BotTaskErrorCard(request: req)
              }
            }
            .padding(.vertical, 4)
          }

          if let delivery = req.delivery {
            Section("Code delivery") {
              BotDeliveryDetailBlock(
                delivery: delivery,
                branch: req.branch,
                busy: busyAction,
                disabled: !online,
                onAction: { action in performDeliveryAction(req, action: action) }
              )
            }
          }

          Section("Details") {
            LabeledContent("From", value: sourceDescription(req))
            LabeledContent("Where", value: whereDescription(req))
            LabeledContent("Worktree", value: worktreeDescription(req))
            LabeledContent("Who", value: whoDescription(req))
            LabeledContent("Level", value: levelDescription(req))
          }

          Section("Progress") {
            BotTaskProgressTimeline(request: req)
              .padding(.vertical, 4)
          }

          if !req.prompt.isEmpty {
            Section("Instruction") {
              Text(verbatim: req.prompt)
                .font(Typography.scaled(14, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .textSelection(.enabled)
            }
          }
        }
        .deskForm()
        .kettuAnchoredBottomBar {
          bottomActionBar(req)
        }
        .kettuNavigationTitle(Text("Task details"), subtitle: bot.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $moveOpen) {
          BotMoveRequestSheet(host: host, bot: bot, request: req) { _ in moveOpen = false }
        }
      } else {
        ContentUnavailableView("Task not found", image: .taskDaily)
      }
    }
    .failureAlert($failure)
  }

  @ViewBuilder
  private func bottomActionBar(_ req: BotRequest) -> some View {
    let showNotDoneRetry = req.status == .failed || req.status == .approvalTimeout
    let targetHost: HostModel? =
      req.sessionId != nil
      ? (req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil))
      : nil
    let hasSession = req.sessionId != nil && targetHost != nil
    let showWaitingHost = req.status == .waitingHost
    let showDismiss = online && req.canArchive
    let showCancel = !req.status.isTerminal && req.status != .approvalTimeout
    let hasAnyAction = showNotDoneRetry || hasSession || showWaitingHost || showDismiss || showCancel

    if hasAnyAction {
      let openSessionStyle: KettuButtonStyle = showNotDoneRetry ? .card(.secondary) : .card(.primary)
      let compactQuietStyle = KettuButtonStyle(kind: .quiet, size: .regular, fill: false, card: true)
      let fillQuietStyle = KettuButtonStyle(kind: .quiet, size: .regular, fill: true, card: true)

      HStack(spacing: 8) {
        if showNotDoneRetry {
          Button {
            Task { await host.retryPendingBotRequest(req.id) }
          } label: {
            Label(req.status == .approvalTimeout ? "Restart" : "Try again", image: .refresh)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.card(.primary))
          .disabled(!online || busyAction)
        }

        if let sid = req.sessionId, let targetHost {
          Button {
            app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
          } label: {
            Label("Open session", image: .external)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(openSessionStyle)

          if online {
            Button {
              copyAsMySession(targetHost: targetHost, sessionId: sid)
            } label: {
              Label("Copy as mine", image: .copy)
            }
            .buttonStyle(.card(.secondary))
            .disabled(busyAction)
          }
        }

        if showWaitingHost {
          Button {
            moveOpen = true
          } label: {
            Label("Move…", image: .swap)
          }
          .buttonStyle(.card(.secondary))
          .disabled(!online)

          Button {
            Task { await host.retryPendingBotRequest(req.id) }
          } label: {
            Label("Retry", image: .refresh)
          }
          .buttonStyle(.card(.secondary))
          .disabled(!online)
        }

        if showDismiss {
          Button("Dismiss") {
            dismissSingleRequest(req)
          }
          .buttonStyle(compactQuietStyle)
          .disabled(busyAction)
        }

        if showCancel {
          Button {
            Task { await host.cancelBotRequest(req.id) }
          } label: {
            Label(req.status == .running ? "Stop" : "Cancel", image: .stop)
          }
          .buttonStyle(fillQuietStyle)
          .disabled(!online)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: .tray)
      .padding(.horizontal, 12)
      .padding(.bottom, 6)
    }
  }

  private func dismissSingleRequest(_ req: BotRequest) {
    busyAction = true
    Task {
      defer { busyAction = false }
      do {
        let archived = try await host.archiveBotRequests([req.id])
        guard let first = archived.first else { return }
        app.toast = Toast(message: String(localized: "Dismissed 1 task · kept in Work record")) {
          Task {
            try? await host.unarchiveBotRequests([first.id])
          }
        }
        dismiss()
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func performDeliveryAction(_ req: BotRequest, action: BotDeliveryAction) {
    busyAction = true
    Task {
      defer { busyAction = false }
      do {
        _ = try await host.botDeliveryAction(requestId: req.id, action: action)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func copyAsMySession(targetHost: HostModel, sessionId: String) {
    busyAction = true
    Task {
      defer { busyAction = false }
      do {
        let copied = try await targetHost.copyBotWorkAsMySession(sessionId)
        app.open(
          SessionRef(hostId: copied.hostId ?? targetHost.id, sessionId: copied.session.id),
          regular: sizeClass == .regular)
      } catch {
        failure = targetHost.words(for: error)
      }
    }
  }

  private func sourceDescription(_ req: BotRequest) -> String {
    let origin = resolveDoneChatOrigin(for: req, bot: bot, host: host)
    return origin.title
  }

  private func whereDescription(_ req: BotRequest) -> String {
    let computer = req.targetHostName.isEmpty ? host.displayName : req.targetHostName
    if req.workspace == true {
      return "\(bot.name)’s workspace · \(computer)"
    }
    let project = req.projectName.isEmpty ? SessionLocationInfo.lastPathComponent(req.projectPath) : req.projectName
    return project.isEmpty ? computer : "\(project) · \(computer)"
  }

  private func worktreeDescription(_ req: BotRequest) -> String {
    if let branch = req.branch, !branch.isEmpty {
      return req.worktree ? branch : "\(branch) (in place)"
    }
    return req.worktree ? String(localized: "Isolated worktree") : String(localized: "In place")
  }

  private func whoDescription(_ req: BotRequest) -> String {
    let agent = req.model ?? host.agentName(req.agentId)
    if let worked = req.workedMs, worked > 0 {
      return "\(agent) · \(BotV2Labels.durationText(worked))"
    }
    return agent
  }

  private func levelDescription(_ req: BotRequest) -> String {
    if let lvl = req.level {
      return BotV2Labels.grantLevelTitle(lvl)
    }
    return BotDisplay.permissionCeilingLabel(req.scope.level)
  }
}

/// 5-step Desktop Progress timeline (`Received → Worktree → Work → Self-check → Deliver`).
private struct BotTaskProgressTimeline: View {
  let request: BotRequest

  private enum StepState {
    case done, active, failed, pending
  }

  private struct Step: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let detail: String?
    let state: StepState
  }

  private var steps: [Step] {
    let receivedState: StepState = .done
    let worktreeDone = request.startedAt != nil || request.status == .running || request.status.isTerminal
    let worktreeState: StepState =
      if request.status == .waitingHost || request.status == .queued || request.status == .received {
        .active
      } else if worktreeDone {
        .done
      } else {
        .pending
      }

    let workState: StepState =
      switch request.status {
      case .delivered: .done
      case .running, .waitingUser: .active
      case .failed, .approvalTimeout, .expired, .cancelled: .failed
      default: .pending
      }

    let checks = request.delivery?.checks ?? []
    let selfCheckState: StepState =
      if !checks.isEmpty {
        checks.allSatisfy(\.ok) ? .done : .failed
      } else if request.status == .delivered {
        .done
      } else if request.status == .running && request.delivery != nil {
        .active
      } else {
        .pending
      }

    let deliveryState: StepState =
      if let d = request.delivery {
        if d.steps.contains(where: { $0.state == .failed }) {
          .failed
        } else if d.steps.contains(where: { $0.state == .running }) || d.awaitsChoice || d.isUnfinished {
          .active
        } else if request.status == .delivered
          && (d.choice != nil || d.empty == true || d.steps.allSatisfy { $0.state == .done })
        {
          .done
        } else {
          .pending
        }
      } else if request.status == .delivered {
        .done
      } else {
        .pending
      }

    let checkDetail: String? =
      if !checks.isEmpty {
        checks.map { $0.ok ? "\($0.name) ✓" : "\($0.name) ✗" }.joined(separator: " · ")
      } else {
        nil
      }

    return [
      Step(
        id: "received", title: "Received",
        detail: request.createdAt > 0 ? BotV2Labels.relativeTime(request.createdAt) : nil,
        state: receivedState
      ),
      Step(
        id: "worktree", title: "Worktree",
        detail: request.branch
          ?? (request.worktree ? String(localized: "Isolated branch") : String(localized: "In place")),
        state: worktreeState
      ),
      Step(
        id: "work", title: "Work",
        detail: request.workedMs.map { $0 > 0 ? BotV2Labels.durationText($0) : nil } ?? nil,
        state: workState
      ),
      Step(id: "self-check", title: "Self-check", detail: checkDetail, state: selfCheckState),
      Step(id: "deliver", title: "Deliver", detail: request.delivery?.summary, state: deliveryState),
    ]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
        HStack(alignment: .top, spacing: 10) {
          VStack(spacing: 0) {
            stepGlyph(step.state)
              .frame(width: 18, height: 18)
            if index + 1 < steps.count {
              Rectangle()
                .fill(step.state == .done ? Palette.online.opacity(0.45) : Palette.line)
                .frame(width: 1.5, height: 18)
            }
          }
          VStack(alignment: .leading, spacing: 1.5) {
            Text(step.title)
              .font(Typography.scaled(13.5, step.state == .active ? .semibold : .medium, relativeTo: .footnote))
              .foregroundStyle(step.state == .pending ? Palette.ink3 : Palette.ink)
            if let detail = step.detail, !detail.isEmpty {
              Text(verbatim: detail)
                .font(Typography.scaled(11.5, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 0)
        }
      }
    }
  }

  @ViewBuilder
  private func stepGlyph(_ state: StepState) -> some View {
    switch state {
    case .done:
      Image(icon: .checkCircle).font(Typography.icon(15)).foregroundStyle(Palette.online)
    case .active:
      DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
    case .failed:
      Image(icon: .xCircle).font(Typography.icon(15)).foregroundStyle(Palette.danger)
    case .pending:
      Image(icon: .circle).font(Typography.icon(14)).foregroundStyle(Palette.disabled)
    }
  }
}

/// Full error card on Task details with selectable monospace text and one-tap copy.
private struct BotTaskErrorCard: View {
  let request: BotRequest

  @State private var copied = false
  @State private var copyResetTask: Task<Void, Never>?

  private var rawError: String {
    (request.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isTimeout: Bool {
    request.status == .approvalTimeout
  }

  private var bodyText: String {
    if !rawError.isEmpty { return rawError }
    if isTimeout { return String(localized: "No answer in 30 min, so its slot was freed") }
    return ""
  }

  private var headerLabel: String {
    let category = request.notDoneCategory
    if category == .failed {
      return String(localized: "Error details")
    }
    return BotV2Labels.notDoneCategoryTitle(category)
  }

  var body: some View {
    if !bodyText.isEmpty {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          BotNotDoneStatusDot(status: request.status)
          Text(verbatim: headerLabel)
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            .foregroundStyle(isTimeout ? Palette.warning : Palette.danger)
          Spacer(minLength: 6)
          if !rawError.isEmpty {
            Button {
              UIPasteboard.general.string = rawError
              copied = true
              copyResetTask?.cancel()
              copyResetTask = Task {
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                copied = false
              }
            } label: {
              HStack(spacing: 4) {
                Image(icon: copied ? .check : .copy)
                  .font(Typography.icon(12, .medium))
                Text(copied ? "Copied" : "Copy error")
              }
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(copied ? Palette.success : Palette.ink2)
              .padding(.horizontal, 8)
              .frame(height: 26)
              .background(Palette.card, in: Capsule())
              .overlay {
                Capsule().strokeBorder(Palette.line, lineWidth: 0.5)
              }
            }
            .buttonStyle(.plain)
          }
        }

        Text(verbatim: bodyText)
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        isTimeout ? Palette.warningTint : Palette.dangerTint,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(
            isTimeout ? Palette.warning.opacity(0.24) : Palette.dangerBorder,
            lineWidth: 0.5
          )
      }
      .onDisappear {
        copyResetTask?.cancel()
      }
    }
  }
}

/// Reusable code delivery block shared by `BotTaskDetailView` and `bot_delivery` thread cards.
struct BotDeliveryDetailBlock: View {
  let delivery: BotDelivery
  var branch: String? = nil
  var busy: Bool = false
  var disabled: Bool = false
  let onAction: (BotDeliveryAction) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !delivery.summary.isEmpty {
        Text(verbatim: delivery.summary)
          .font(Typography.scaled(14, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
      }

      if let files = delivery.files, let added = delivery.added, let removed = delivery.removed {
        HStack(spacing: 8) {
          if let branch, !branch.isEmpty {
            HStack(spacing: 3) {
              Image(icon: .branch).font(Typography.icon(12))
              Text(verbatim: branch).lineLimit(1)
            }
            .foregroundStyle(Palette.ink2)
          }
          Text("\(files) files")
            .foregroundStyle(Palette.ink2)
          Text("+\(added)")
            .foregroundStyle(Palette.online)
          Text("-\(removed)")
            .foregroundStyle(Palette.danger)
        }
        .font(Typography.mono(12, relativeTo: .caption))
      }

      if !delivery.checks.isEmpty {
        FlowChecksRow(checks: delivery.checks)
      }

      if !delivery.steps.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          if let rule = delivery.rule, !rule.isEmpty {
            Text(verbatim: rule)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          ForEach(Array(delivery.steps.enumerated()), id: \.offset) { _, step in
            HStack(spacing: 8) {
              stepIcon(step.state)
              Text(verbatim: BotV2Labels.deliveryStepTitle(step))
                .font(Typography.scaled(13.5, step.state == .running ? .semibold : .regular, relativeTo: .footnote))
                .foregroundStyle(step.state == .failed ? Palette.danger : Palette.ink)
              Spacer()
            }
          }
        }
        .padding(10)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      if delivery.empty == true {
        Text("No file changes to deliver.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      } else if delivery.cleanedAt != nil {
        Text("Worktree cleaned up.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      } else if delivery.isUnfinished {
        VStack(alignment: .leading, spacing: 8) {
          Text("Turn ended with delivery steps left unfinished.")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.att)
          HStack(spacing: 8) {
            Button("Continue delivery") { onAction(.continue) }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(busy || disabled)
            Button("Discard") { onAction(.discard) }
              .buttonStyle(.quiet(.regular, fill: true))
              .disabled(busy || disabled)
          }
        }
      } else if delivery.awaitsChoice {
        HStack(spacing: 8) {
          Button("Push & PR") { onAction(.pushPr) }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(busy || disabled)
          Button("Merge") { onAction(.merge) }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(busy || disabled)
          Button("Discard") { onAction(.discard) }
            .buttonStyle(.quiet(.regular, fill: true))
            .disabled(busy || disabled)
        }
      } else if delivery.canHold {
        Button("Hold before merging") { onAction(.hold) }
          .buttonStyle(.secondary(.regular, fill: true))
          .disabled(busy || disabled)
      } else if delivery.held == true {
        HStack(spacing: 8) {
          Text("Held before merging")
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.att)
          Spacer()
          Button("Continue") { onAction(.continue) }
            .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
            .disabled(busy || disabled)
        }
      } else if let choice = delivery.choice {
        Text(
          choice == .merge
            ? String(localized: "Merged into \(delivery.base ?? "base branch")")
            : choice == .pushPr
              ? String(localized: "Pushed branch for pull request")
              : String(localized: "Changes discarded")
        )
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      }
    }
  }

  @ViewBuilder
  private func stepIcon(_ state: BotDeliveryStepState) -> some View {
    switch state {
    case .done:
      Image(icon: .checkCircle).font(Typography.icon(14)).foregroundStyle(Palette.online)
    case .running:
      DotMatrix(phase: .chase, size: 12, tint: Palette.control)
    case .failed:
      Image(icon: .xCircle).font(Typography.icon(14)).foregroundStyle(Palette.danger)
    case .todo:
      Image(icon: .circle).font(Typography.icon(13)).foregroundStyle(Palette.disabled)
    }
  }
}

private struct FlowChecksRow: View {
  let checks: [BotDeliveryCheck]

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
          HStack(spacing: 4) {
            Image(icon: check.ok ? .check : .close)
              .font(Typography.icon(11, .bold))
              .foregroundStyle(check.ok ? Palette.online : Palette.danger)
            Text(verbatim: check.count.map { "\(check.name) (\($0))" } ?? check.name)
              .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.ink2)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(check.ok ? Palette.successTint : Palette.dangerTint, in: Capsule())
        }
      }
    }
  }
}

// MARK: - Move Offline Request Sheet

struct BotMoveRequestSheet: View {
  let host: HostModel
  let bot: BotView
  let request: BotRequest
  let onMoved: (BotRequest) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var busy = false
  @State private var failure: String?

  private var candidateTargets: [BotHostTarget] {
    host.botTargets.filter { target in
      target.online && target.hostId != request.targetHostId
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section("Current computer") {
          HStack(spacing: 10) {
            Image(icon: .computer).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: request.targetHostName.isEmpty ? host.displayName : request.targetHostName)
                .font(Typography.scaled(15, .medium, relativeTo: .body))
                .foregroundStyle(Palette.ink3)
              Text("Offline")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
            Spacer()
            BotMiniTag("Now")
          }
          .opacity(0.65)
        }

        if candidateTargets.isEmpty {
          ContentUnavailableView(
            "No online computers available",
            image: .computer,
            description: Text("Another paired computer needs to be online to take over this task.")
          )
        } else {
          Section("Move to an online computer") {
            ForEach(candidateTargets) { target in
              Button {
                move(to: target.hostId)
              } label: {
                HStack(spacing: 10) {
                  Image(icon: .computer).font(Typography.icon(18)).foregroundStyle(Palette.iconInk)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: target.name)
                      .font(Typography.scaled(15, .medium, relativeTo: .body))
                      .foregroundStyle(Palette.ink)
                    Text(target.isSelf ? String(localized: "Home computer") : target.platform)
                      .font(Typography.scaled(12, relativeTo: .caption))
                      .foregroundStyle(Palette.ink3)
                  }
                  Spacer()
                  if busy {
                    DotMatrix(phase: .chase, size: 14, tint: Palette.control)
                  }
                }
              }
              .disabled(busy)
            }
          }
        }
      }
      .navigationTitle("Move task")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .task {
        if host.botTargets.isEmpty { await host.refreshBotTargets() }
      }
      .failureAlert($failure)
    }
    .presentationDetents([.medium, .large])
  }

  private func move(to hostId: String?) {
    busy = true
    Task {
      defer { busy = false }
      do {
        let updated = try await host.moveBotRequest(requestId: request.id, hostId: hostId)
        onMoved(updated)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - Last 7 Days (Grouped by Day or Chat, Unified Not-Done Rows & Swipe Dismiss)

struct BotDoneIssuesView: View {
  enum Grouping: String, CaseIterable {
    case byDay
    case byChat
  }

  let host: HostModel
  let bot: BotView
  var onSelectTask: ((String) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @State private var onlyIssues = false
  @State private var grouping: Grouping = .byDay
  @State private var selectedRequestId: String?
  @State private var busyArchive = false
  @State private var actionFailure: String?

  private var online: Bool { host.state.isConnected }

  private var recentGrouped: [BotRequest] {
    let cutoff = Date().timeIntervalSince1970 * 1000 - 7 * 24 * 60 * 60 * 1000
    let all = host.requests(forBot: bot.id).filter { req in
      (req.status.isTerminal || req.status == .approvalTimeout) && req.endTimestampMs >= cutoff
    }
    .sorted { $0.endTimestampMs > $1.endTimestampMs }
    return BotRequest.groupedAttempts(all).rows
  }

  private var notDoneItems: [BotRequest] {
    recentGrouped.filter { $0.status != .delivered }
  }

  private var deliveredItems: [BotRequest] {
    recentGrouped.filter { $0.status == .delivered }
  }

  var body: some View {
    let issues = notDoneItems
    let done = deliveredItems
    let archivableIssues = issues.filter(\.canArchive)
    let isEmpty = onlyIssues ? issues.isEmpty : recentGrouped.isEmpty

    Form {
      Section {
        HStack(spacing: 6) {
          Button {
            onlyIssues = false
          } label: {
            Text("All")
              .font(Typography.scaled(12.5, !onlyIssues ? .semibold : .medium, relativeTo: .caption))
              .foregroundStyle(!onlyIssues ? Palette.primaryInk : Palette.ink2)
              .padding(.horizontal, 11)
              .padding(.vertical, 6)
              .background(!onlyIssues ? Palette.primaryBg : Palette.card, in: Capsule())
              .overlay {
                Capsule().strokeBorder(!onlyIssues ? Palette.control.opacity(0.35) : Palette.line, lineWidth: 0.5)
              }
          }
          .buttonStyle(.plain)

          Button {
            onlyIssues = true
          } label: {
            Text(issues.isEmpty ? "Not done" : "Not done \(issues.count)")
              .font(Typography.scaled(12.5, onlyIssues ? .semibold : .medium, relativeTo: .caption))
              .foregroundStyle(onlyIssues ? Palette.primaryInk : Palette.ink2)
              .padding(.horizontal, 11)
              .padding(.vertical, 6)
              .background(onlyIssues ? Palette.primaryBg : Palette.card, in: Capsule())
              .overlay {
                Capsule().strokeBorder(onlyIssues ? Palette.control.opacity(0.35) : Palette.line, lineWidth: 0.5)
              }
          }
          .buttonStyle(.plain)

          Spacer(minLength: 4)

          HStack(spacing: 2) {
            Button {
              grouping = .byDay
            } label: {
              Text("By day")
                .font(Typography.scaled(11.5, grouping == .byDay ? .semibold : .medium, relativeTo: .caption2))
                .foregroundStyle(grouping == .byDay ? Palette.ink : Palette.ink3)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(grouping == .byDay ? Palette.card : Color.clear, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
              grouping = .byChat
            } label: {
              Text("By chat")
                .font(Typography.scaled(11.5, grouping == .byChat ? .semibold : .medium, relativeTo: .caption2))
                .foregroundStyle(grouping == .byChat ? Palette.ink : Palette.ink3)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(grouping == .byChat ? Palette.card : Color.clear, in: Capsule())
            }
            .buttonStyle(.plain)
          }
          .padding(2)
          .background(Palette.subtle, in: Capsule())
        }
        .formBareRow()
      }

      if isEmpty {
        Section {
          BotDetailEmptyStage(
            icon: .checkCircle,
            title: Text(onlyIssues ? "No unfinished issues" : "Nothing in the last 7 days")
          )
          .formBareRow()
        }
      } else {
        if !issues.isEmpty {
          Section {
            ForEach(issues) { req in
              BotNotDoneListRow(
                request: req,
                online: online,
                showDismissedState: true,
                onSelect: { openTask(req.id) },
                onRetry: { Task { await host.retryPendingBotRequest(req.id) } }
              )
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if online && req.canArchive {
                  Button {
                    dismissIssues([req])
                  } label: {
                    Label("Dismiss", image: .close)
                  }
                  .tint(Palette.ink3)
                }
              }
              .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if online && (req.status == .failed || req.status == .approvalTimeout) {
                  Button {
                    Task { await host.retryPendingBotRequest(req.id) }
                  } label: {
                    Label(req.status == .approvalTimeout ? "Restart" : "Retry", image: .refresh)
                  }
                  .tint(Palette.control)
                }
              }
            }
          } header: {
            HStack(spacing: 6) {
              BotNotDoneStatusDot(
                status: issues.contains { $0.status == .failed }
                  ? .failed
                  : (issues.contains { $0.status == .approvalTimeout } ? .approvalTimeout : .expired)
              )
              CountedHeader(title: Text("Not done"), count: issues.count)
            }
          }
        }

        if !onlyIssues && !done.isEmpty {
          if grouping == .byDay {
            let daySections = BotRequest.groupDoneByDay(done)
            ForEach(daySections) { section in
              Section {
                ForEach(section.requests) { req in
                  deliveredRow(req)
                }
              } header: {
                CountedHeader(
                  title: Text(verbatim: BotV2Labels.doneDayTitle(section.dayStartMs)),
                  count: section.requests.count
                )
              }
            }
          } else {
            let chatSections = BotRequest.groupDoneByChat(done) { req in
              resolveDoneChatOrigin(for: req, bot: bot, host: host)
            }
            ForEach(chatSections) { section in
              Section {
                ForEach(section.requests) { req in
                  deliveredRow(req)
                }
              } header: {
                CountedHeader(title: Text(verbatim: section.title), count: section.requests.count)
              }
            }
          }
        }
      }
    }
    .deskForm()
    .kettuNavigationTitle(
      Text("Done"),
      subtitle: String(localized: "Last 7 days · \(recentGrouped.count)")
    )
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            grouping = .byDay
          } label: {
            grouping == .byDay ? Label("By day", image: .check) : Label("By day", image: .calendar)
          }
          Button {
            grouping = .byChat
          } label: {
            grouping == .byChat ? Label("By chat", image: .check) : Label("By chat", image: .chat)
          }
          if online && !archivableIssues.isEmpty {
            Divider()
            Button {
              dismissIssues(archivableIssues)
            } label: {
              Label("Dismiss all issues", image: .close)
            }
            .disabled(busyArchive)
          }
        } label: {
          Image(icon: .sort)
        }
        .accessibilityLabel("Sort and actions")
      }
    }
    .modifier(
      OptionalTaskDetailDestination(
        enabled: onSelectTask == nil,
        requestId: $selectedRequestId,
        host: host,
        bot: bot
      )
    )
    .failureAlert($actionFailure)
  }

  private func openTask(_ requestId: String) {
    if let onSelectTask {
      onSelectTask(requestId)
    } else {
      selectedRequestId = requestId
    }
  }

  private func deliveredRow(_ req: BotRequest) -> some View {
    Button {
      openTask(req.id)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .check)
          .font(Typography.icon(15, .medium))
          .foregroundStyle(Palette.success)
          .frame(width: 16, height: 20)
        VStack(alignment: .leading, spacing: 2.5) {
          HStack(spacing: 8) {
            Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
              .font(Typography.scaled(15, .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: BotV2Labels.shortRowTime(req.endTimestampMs))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
          Text(
            verbatim:
              "\(req.projectName.isEmpty ? host.displayName : req.projectName) · \(BotV2Labels.relativeTime(req.endTimestampMs))"
          )
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func dismissIssues(_ items: [BotRequest]) {
    let ids = items.filter(\.canArchive).map(\.id)
    guard !ids.isEmpty else { return }
    busyArchive = true
    Task {
      defer { busyArchive = false }
      do {
        let archived = try await host.archiveBotRequests(ids)
        guard !archived.isEmpty else { return }
        let archivedIds = archived.map(\.id)
        let message: String =
          if archivedIds.count > 1 {
            String(localized: "Dismissed \(archivedIds.count) not-done · kept in Work record")
          } else {
            String(localized: "Dismissed 1 task · kept in Work record")
          }
        app.toast = Toast(message: message) {
          Task {
            try? await host.unarchiveBotRequests(archivedIds)
          }
        }
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }
}
