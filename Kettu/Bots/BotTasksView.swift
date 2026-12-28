import KettuKit
import SwiftUI
import UIKit

/// What a Bot works on, by what happens to it: what waits for the user, what runs, what is queued
/// or waits for a computer, and what ended today. Work that did not end well stands in a bar at the
/// bottom until it is put away.
struct BotTasksView: View {
  let host: HostModel
  let bot: BotView
  let onNavigate: (BotSidebarRoute) -> Void

  @Environment(AppModel.self) private var app
  @State private var asks = PendingAsks()
  @State private var moving: BotRequest?
  @State private var showNotDone = false
  @State private var busyArchive = false
  @State private var actionFailure: String?

  private var online: Bool { host.state.isConnected }

  /// The chats whose requests are answered here, read again when they change.
  private func sources(_ waiting: [BotRequest]) -> [AskSource] {
    let chats = waiting.compactMap { BotWorkApprovalTarget.resolve(bot: bot, request: $0).chatSessionId }
    return Set(chats + (bot.grantAsks ?? []).map(\.sessionId)).sorted().map {
      AskSource(host: host, sessionId: $0, changedAt: host.summary($0)?.updatedAt ?? 0)
    }
  }

  var body: some View {
    let current = BotTaskSections.build(from: host.requests(forBot: bot.id))
    let replies = bot.channelReplies ?? []
    let grantAsks = BotDisplay.looseAsks(bot, waiting: current.needsYou)
    let handoffs = (bot.handoffs ?? []).filter { $0.status == .running }
    let waiting = grantAsks.count + replies.count + current.needsYou.count
    let working = current.running.count + handoffs.count
    let live = waiting + working + current.queued.count + current.waitingHost.count + current.todayDone.count
    let sources = sources(current.needsYou)

    List {
      if waiting > 0 {
        BotListHeader(title: Text("Waiting for you"), count: waiting, warm: true)
        ForEach(grantAsks) { grantCard($0) }
        ForEach(replies) { replyCard($0) }
        ForEach(current.needsYou) { waitingCard($0) }
      }
      if working > 0 {
        BotListHeader(title: Text("Working"), count: working)
        ForEach(current.running) { workingRow($0) }
        ForEach(handoffs) { handoffRow($0) }
      }
      if !current.queued.isEmpty {
        BotListHeader(title: Text("Queued"), count: current.queued.count)
        ForEach(current.queued) { queuedRow($0, first: $0.id == current.queued.first?.id) }
      }
      if !current.waitingHost.isEmpty {
        BotListHeader(title: Text("Waiting for a computer"), count: current.waitingHost.count)
        ForEach(current.waitingHost) { offlineRow($0) }
      }
      if !current.todayDone.isEmpty {
        BotListHeader(title: Text("Today"), count: current.todayDone.count) { allDone(current.weekCount) }
        ForEach(current.todayDone) { doneRow($0) }
      }
      if live == 0 {
        BotDetailEmptyStage(
          icon: .taskDaily,
          title: Text("Nothing to do"),
          description: Text("Ask \(bot.name) in the chat, or let a routine start something.")
        )
        .botRow()
        if current.weekCount > 0 {
          BotListHeader(title: Text("Last 7 days"), count: 0) { allDone(current.weekCount) }
        }
      }
      BotListFooter(
        text: Text(
          "\(max(bot.todayCount, current.todayDone.count)) today · \(BotDisplay.workingCount(bot, on: host)) working")
      ) {
        Button {
          onNavigate(.workRecord)
        } label: {
          more(Text("Work record"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink2)
      }
    }
    .botList()
    .kettuAnchoredBottomBar {
      if !current.notDone.isEmpty { notDoneBar(current.notDone) }
    }
    .drawer(isPresented: $showNotDone) {
      BotNotDoneDrawer(
        requests: BotTaskSections.build(from: host.requests(forBot: bot.id)).notDone,
        online: online, busy: busyArchive
      ) {
        onNavigate(.task($0.id))
      } retry: { request in
        Task { await host.retryPendingBotRequest(request.id) }
      } archive: {
        archive($0, notDone: true)
      }
    }
    .drawer(item: $moving) { request in
      BotMoveRequestDrawer(host: host, bot: bot, request: request) { moved in
        app.toast = Toast(message: String(localized: "Moved to \(moved.targetHostName)")) {}
      }
    }
    .task(id: asks.key(sources)) { await asks.refresh(sources) }
    .failureAlert($actionFailure)
    .refreshable { await host.refreshBots() }
  }

  private func more(_ text: Text) -> some View {
    HStack(spacing: 3) {
      text
      Image(icon: .chevronRight).font(Typography.icon(11))
    }
    .contentShape(Rectangle().inset(by: -10))
  }

  @ViewBuilder private func allDone(_ count: Int) -> some View {
    if count > 0 {
      Button {
        onNavigate(.doneIssues)
      } label: {
        more(Text("All \(count)"))
      }
      .buttonStyle(.plain)
      .foregroundStyle(Palette.primaryInk)
    }
  }

  // MARK: Waiting for the user

  private func waitingCard(_ request: BotRequest) -> some View {
    let target = BotWorkApprovalTarget.resolve(bot: bot, request: request)
    let delivery = request.status == .delivered
    let ask = delivery ? nil : target.chatSessionId.flatMap { asks.ask(host, $0, entryId: target.entryId) }
    return BotWaitCard {
      BotRowTile(raised: true) { AgentMark(request.agentId, size: 17) }
    } content: {
      Button {
        onNavigate(.task(request.id))
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          waitTitle(request.shownTitle)
          Group {
            if let ask {
              ask.headline(computer: request.targetHostName, folder: request.projectPath, mono: 13)
            } else if delivery {
              request.delivery?.isUnfinished == true
                ? Text("The delivery stopped halfway. Continue or discard it.")
                : Text("Ready. Choose a pull request, a merge or to discard it.")
            } else if let asked = request.waitingTitle, !asked.isEmpty {
              Text(verbatim: asked)
            } else {
              Text(verbatim: request.place(bot: bot, home: host))
            }
          }
          .fixedSize(horizontal: false, vertical: true)
          if let left = minutesLeft(request) { Text("Expires in \(left) min").foregroundStyle(Palette.ink3) }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if let ask, let session = target.chatSessionId {
        let whole = ask.isWholeInHeadline(folder: request.projectPath)
        answers(ask, asks.answerer(host, session, entryId: target.entryId), allows: whole) {
          openChat(target.chatId)
        }
        if let failure = asks.failure(host, session, entryId: target.entryId) {
          Text(verbatim: failure).foregroundStyle(Palette.danger)
        }
      } else {
        Button(delivery ? "Choose" : "Review") {
          if delivery { onNavigate(.task(request.id)) } else { openChat(target.chatId) }
        }
        .buttonStyle(.secondary(.small))
        .padding(.top, 5)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
  }

  /// Deny, then what allows, then the rest; the answers of the chat's own request.
  /// Where the card does not show all it would allow, only Deny is here, with the way to the chat
  /// that does.
  @ViewBuilder private func answers(
    _ ask: OpenRequest, _ answerer: RequestAnswerer, allows: Bool = true, review: @escaping () -> Void = {}
  ) -> some View {
    let all = ask.answers(answerer).filter { allows || $0.role == .decline }
    let order =
      all.filter { $0.role == .decline } + all.filter { $0.role == .main }
      + all.filter { $0.role != .decline && $0.role != .main }
    BotChipFlow(spacing: 8) {
      ForEach(order) { answer in
        Button(action: answer.action) { answer.title }
          .buttonStyle(BotAnswerStyle(role: answer.role))
      }
      if !allows {
        Button("Review", action: review).buttonStyle(.secondary(.small))
      }
    }
    .disabled(!online)
    .padding(.top, 5)
  }

  private func waitTitle(_ text: String) -> some View {
    Text(verbatim: text)
      .font(Typography.scaled(15.5, .semibold, relativeTo: .body))
      .foregroundStyle(Palette.ink)
      .lineLimit(2)
  }

  private func grantCard(_ ask: BotGrantAsk) -> some View {
    let request = asks.asks(for: host, ask.sessionId).first {
      $0.id == ask.id || $0.id == ask.entryId
    }
    return BotWaitCard {
      BotRowTile(raised: true) {
        if let handoff = ask.handoff {
          BotHandoffMark(handoff: handoff, host: host, size: 22)
        } else {
          Image(icon: ask.ssh != nil ? .server : .folder).font(Typography.icon(17))
        }
      }
    } content: {
      waitTitle(ask.handoff?.name ?? ask.ssh?.alias ?? ask.projectName ?? ask.hostName)
      Group {
        if let handoff = ask.handoff {
          Text("Wants to hand it work: \(VisibleText.marked(handoff.text))").lineLimit(4)
        } else if let ssh = ask.ssh {
          Text("Wants SSH from \(ask.hostName): \(BotV2Labels.sshLevelTitle(ssh.level))")
        } else if ask.registerProjectOnly {
          Text("Wants to add this folder on \(ask.hostName) as a project")
        } else {
          Text("Wants access on \(ask.hostName): \(BotV2Labels.grantLevelTitle(ask.level))")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      if let request {
        answers(request, asks.answerer(host, ask.sessionId, entryId: request.id))
      } else {
        Button("Review") { openChat(bot.chat(forSessionId: ask.sessionId)?.id) }
          .buttonStyle(.secondary(.small))
          .padding(.top, 5)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
  }

  private func replyCard(_ wait: BotChannelReplyWait) -> some View {
    BotWaitCard {
      BotRowTile(raised: true) { Image(icon: .reply).font(Typography.icon(17)) }
    } content: {
      waitTitle(wait.chatTitle.isEmpty ? String(localized: "Group reply") : wait.chatTitle)
      Text("A reply waits for your OK · \(BotV2Labels.relativeTime(host.clock.local(wait.createdAt)))")
      Button("Review") { openChat(wait.chatId) }
        .buttonStyle(.secondary(.small))
        .padding(.top, 5)
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
  }

  private func openChat(_ chatId: String?) {
    let main = bot.defaultChat?.id
    guard let chatId, chatId != main else { return app.open(BotRef(hostId: host.id, botId: bot.id)) }
    app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chatId)))
  }

  /// A request lets go of its place after half an hour without an answer.
  private func minutesLeft(_ request: BotRequest) -> Int? {
    guard request.status == .waitingUser, let since = request.askedAt ?? request.waitingUserSince else { return nil }
    let left = 30 - (host.clock.hostMs() - since) / 1000 / 60
    return left > 0 ? Int(left.rounded(.up)) : nil
  }

  // MARK: Under way

  private func opens(_ request: BotRequest, @ViewBuilder _ label: () -> some View) -> some View {
    Button {
      onNavigate(.task(request.id))
    } label: {
      label()
    }
    .buttonStyle(.plain)
  }

  private func workingRow(_ request: BotRequest) -> some View {
    let computer = request.targetHostId.flatMap { app.host($0) } ?? host
    let summary = request.sessionId.flatMap { computer.summary($0) }
    return opens(request) {
      BotListRow(title: request.shownTitle) {
        BotRowTile(raised: true) { AgentMark(request.agentId, size: 17) }
      } lines: {
        if let plan = summary?.plan {
          Text(
            verbatim: [
              String(localized: "Step \((plan.current?.index ?? plan.done) + 1) of \(plan.total)"), plan.current?.text,
            ]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
          )
          .lineLimit(1)
        } else if let doing = summary?.activity?.title, !doing.isEmpty {
          Text(verbatim: doing).lineLimit(1)
        }
        HStack(spacing: 6) {
          DotMatrix(phase: .chase, size: 11, tint: Palette.fox)
          Text(verbatim: workingLine(request)).lineLimit(1)
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        if let branch = request.branch, !branch.isEmpty {
          HStack(spacing: 5) {
            Image(icon: .branch).font(Typography.icon(11))
            Text(verbatim: branch).font(Typography.mono(12, relativeTo: .caption)).lineLimit(1)
          }
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .padding(.top, 2)
        }
      }
    }
    .botRow()
    .contextMenu {
      Button("Stop", image: .stop, role: .destructive) { Task { await host.cancelBotRequest(request.id) } }
        .disabled(!online)
    }
  }

  private func workingLine(_ request: BotRequest) -> String {
    var parts = [String(localized: "Working")]
    if let since = request.startedAt {
      let minutes = Int((host.clock.hostMs() - since) / 1000 / 60)
      if minutes > 0 { parts = [String(localized: "Working · \(BotV2Labels.durationText(Double(minutes) * 60_000))")] }
    }
    parts.append(request.place(bot: bot, home: host))
    return parts.joined(separator: " · ")
  }

  private func handoffRow(_ handoff: BotHandoffView) -> some View {
    let other = host.bot(handoff.toBotId)
    return BotListRow(title: handoff.title.isEmpty ? String(localized: "Handed-off task") : handoff.title) {
      BotRowTile(raised: true) {
        if let other {
          BotAvatarView(
            avatar: other.avatar, size: 22, host: host, botId: other.id, fallbackName: other.name, ground: Palette.card,
            showStatusDot: false, quiet: true)
        } else {
          Image(icon: .bot).font(Typography.icon(17))
        }
      }
    } lines: {
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 11, tint: Palette.fox)
        Text(
          "With \(other?.name ?? handoff.toBotId) · \(BotV2Labels.relativeTime(host.clock.local(handoff.createdAt)))"
        ).lineLimit(1)
      }
    }
    .botRow()
  }

  private func queuedRow(_ request: BotRequest, first: Bool) -> some View {
    HStack(spacing: 8) {
      opens(request) {
        BotListRow(title: request.shownTitle) {
          BotRowTile { Image(icon: .clock).font(Typography.icon(17)) }
        } lines: {
          Text(verbatim: queuedLine(request)).lineLimit(2)
        }
      }
      PopButton {
        var items: [PopItem] = []
        if !first {
          items.append(
            .row(String(localized: "Move to front"), icon: .arrowUp) {
              Task {
                do { _ = try await host.moveBotRequestToFront(requestId: request.id) } catch {
                  actionFailure = host.words(for: error)
                }
              }
            })
        }
        items.append(
          .row(String(localized: "Cancel"), icon: .close, danger: true) {
            Task { await host.cancelBotRequest(request.id) }
          })
        return items
      } label: {
        Image(icon: .more).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.vertical, -6)
      .padding(.trailing, -12)
      .disabled(!online)
      .accessibilityLabel("More")
    }
    .botRow()
  }

  private func queuedLine(_ request: BotRequest) -> String {
    let source = resolveDoneChatOrigin(for: request, bot: bot, host: host).title
    let why =
      request.waitsForWriter == true
      ? String(localized: "After the job that writes here")
      : request.waitsFor?.isEmpty == false
        ? String(localized: "After the previous job") : request.place(bot: bot, home: host)
    return "\(source) · \(why)"
  }

  private func offlineRow(_ request: BotRequest) -> some View {
    BotListRow(title: request.shownTitle) {
      BotRowTile { BotPlatformMark(platform: request.targetPlatform) }
    } lines: {
      Text(verbatim: offlineLine(request)).lineLimit(2)
      BotChipFlow(spacing: 8) {
        Button {
          moving = request
        } label: {
          Label("Move to another computer", image: .swap)
        }
        .buttonStyle(.secondary(.small))
        Button("Cancel") { Task { await host.cancelBotRequest(request.id) } }
          .buttonStyle(.ghost(.small))
      }
      .disabled(!online)
      .padding(.top, 5)
    }
    .contentShape(Rectangle())
    .onTapGesture { onNavigate(.task(request.id)) }
    .botRow()
    .contextMenu {
      Button("Try again", image: .refresh) { Task { await host.retryPendingBotRequest(request.id) } }
        .disabled(!online)
    }
  }

  private func offlineLine(_ request: BotRequest) -> String {
    let away = String(localized: "\(request.targetHostName) is offline")
    guard let since = request.waitingSince else { return away }
    // Waiting work is let go of after a day.
    let hours = 24 - (host.clock.hostMs() - since) / 1000 / 3600
    return hours > 0 ? "\(away) · \(String(localized: "\(Int(hours.rounded(.up))) h left"))" : away
  }

  // MARK: Done

  private func doneRow(_ request: BotRequest) -> some View {
    opens(request) {
      BotListRow(title: request.shownTitle, time: BotV2Labels.shortRowTime(request.endTimestampMs)) {
        BotRowTile { Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.success) }
      } lines: {
        Text(verbatim: request.endLine(bot: bot, home: host)).lineLimit(1)
      }
    }
    .botRow()
    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
      if online && request.canArchive {
        Button("Put away", image: .archiveBox) { archive([request], notDone: false) }.tint(Palette.ink3)
      }
    }
  }

  // MARK: Not done

  private func notDoneBar(_ items: [BotRequest]) -> some View {
    let one = items.count == 1 ? items.first : nil
    let retries = one.map { $0.status == .failed || $0.status == .approvalTimeout } ?? false
    return HStack(spacing: 8) {
      Button {
        if let one { onNavigate(.task(one.id)) } else { showNotDone = true }
      } label: {
        HStack(spacing: 10) {
          BotNotDoneStatusDot(status: BotNotDoneStatusDot.worst(items))
          VStack(alignment: .leading, spacing: 1) {
            (one.map { Text(verbatim: $0.shownTitle) } ?? Text("\(items.count) not done"))
              .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text(verbatim: one.map(BotV2Labels.notDoneSingleSubtitle) ?? BotV2Labels.notDoneDockSummary(items) ?? "")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if let one, retries {
        Button("Try again") { Task { await host.retryPendingBotRequest(one.id) } }
          .buttonStyle(.primary(.small, pill: true))
          .disabled(!online)
      } else if one == nil {
        Button("View") { showNotDone = true }.buttonStyle(.quiet(.small, pill: true))
      }
      if items.contains(where: \.canArchive) {
        Button {
          archive(items, notDone: true)
        } label: {
          Image(icon: .close).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!online || busyArchive)
        .accessibilityLabel("Put away")
      }
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .padding(.vertical, 6)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true, fallback: .tray)
    .padding(.horizontal, 12)
    .padding(.bottom, 6)
  }

  private func archive(_ items: [BotRequest], notDone: Bool) {
    let ids = items.filter(\.canArchive).map(\.id)
    guard !ids.isEmpty else { return }
    busyArchive = true
    Task {
      defer { busyArchive = false }
      do {
        let archived = try await host.archiveBotRequests(ids).map(\.id)
        guard !archived.isEmpty else { return }
        app.toast = Toast(message: String(localized: "Put away. It stays in the work record.")) {
          Task { try? await host.unarchiveBotRequests(archived) }
        }
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }
}

@MainActor extension BotRequest {
  /// How finished work ended, in a line of a list.
  func endLine(bot: BotView, home: HostModel) -> String {
    if let delivery, delivery.empty != true {
      if delivery.choice == .discard { return String(localized: "Changes discarded") }
      let pull = delivery.steps.compactMap(\.pr).first
      if delivery.steps.contains(where: { $0.kind == .merge && $0.state == .done }) {
        return pull.map { String(localized: "PR #\($0) merged") } ?? String(localized: "Merged")
      }
      if let pull { return String(localized: "PR #\(pull)") }
    }
    if source.repliedAt != nil, let channel = source.channelTitle, !channel.isEmpty {
      return String(localized: "Sent back to \(channel)")
    }
    if let summary, !summary.isEmpty { return summary }
    return place(bot: bot, home: home)
  }

  /// Where it works: the project, and the computer when it is not the Bot's own.
  func place(bot: BotView, home: HostModel) -> String {
    if workspace == true { return String(localized: "\(bot.name)’s workspace") }
    let project = projectName.isEmpty ? SessionLocationInfo.lastPathComponent(projectPath) : projectName
    let elsewhere = targetHostId != nil && targetHostId != home.id
    guard !project.isEmpty else { return targetHostName.isEmpty ? home.displayName : targetHostName }
    return elsewhere && !targetHostName.isEmpty ? "\(project) · \(targetHostName)" : project
  }

  /// What it is called in a list: its title, else where it works.
  var shownTitle: String {
    if !title.isEmpty { return title }
    return projectName.isEmpty ? SessionLocationInfo.lastPathComponent(projectPath) : projectName
  }
}

/// The system of a computer that is not paired here, by its name.
struct BotPlatformMark: View {
  let platform: String

  var body: some View {
    Image(icon: DevicePlatform.family(platform) == .linux ? .server : .computer).font(Typography.icon(17))
  }
}

/// An answer in a list's card: green allows, red denies, the rest are words.
struct BotAnswerStyle: ButtonStyle {
  let role: RequestAnswer.Role
  /// Half the width of a card in the chat instead of a chip in a list.
  var large = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: large ? 22 : 9, style: .continuous)
    configuration.label
      .labelStyle(.titleAndIcon)
      .multilineTextAlignment(large ? .center : .leading)
      .font(Typography.scaled(large ? 16 : 14, large ? .semibold : .medium, relativeTo: large ? .callout : .footnote))
      .foregroundStyle(role == .main ? Palette.success : role == .decline ? Palette.danger : Palette.ink2)
      // The quiet ones have no ground, so their words start where the text above does.
      .padding(.horizontal, role == .main || role == .decline ? 12 : 4)
      .frame(maxWidth: large ? .infinity : nil, minHeight: large ? 44 : 32)
      .background {
        if role == .main { shape.fill(Palette.ok.opacity(0.2)) }
        if role == .decline { shape.fill(Palette.dangerStrong.opacity(0.14)) }
      }
      .contentShape(shape.inset(by: -6))
      .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
  }
}

// MARK: - Shared Status Dot & Chat Title Helpers

private struct BotNotDoneStatusDot: View {
  let status: BotRequestStatus

  static func worst(_ requests: [BotRequest]) -> BotRequestStatus {
    if requests.contains(where: { $0.status == .failed }) { return .failed }
    return requests.contains { $0.status == .approvalTimeout } ? .approvalTimeout : .expired
  }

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
func resolveDoneChatOrigin(for req: BotRequest, bot: BotView, host: HostModel) -> (id: String, title: String) {
  let source = req.source
  if source.kind == .channel {
    if let chat = bot.allChats.first(where: {
      $0.channel?.channelKey == source.channelKey && $0.channel?.chatId == source.chatId
    }) {
      return (chat.id, BotDisplay.chatTitle(chat, bot: bot, on: host))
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
    return (chat.id, BotDisplay.chatTitle(chat, bot: bot, on: host))
  }
  if let def = bot.defaultChat {
    return (def.id, BotDisplay.chatTitle(def, bot: bot, on: host))
  }
  return ("main", String(localized: "Main chat"))
}

// MARK: - Not done

/// Everything that did not end well, each to open, to try again or to put away.
private struct BotNotDoneDrawer: View {
  let requests: [BotRequest]
  let online: Bool
  let busy: Bool
  let open: (BotRequest) -> Void
  let retry: (BotRequest) -> Void
  let archive: ([BotRequest]) -> Void

  @Environment(\.putAway) private var putAway

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Not done")) {
        if online, requests.contains(where: \.canArchive) {
          Button("Put all away") {
            archive(requests)
            putAway()
          }
          .disabled(busy)
        }
      }
      List {
        ForEach(requests) { request in
          BotNotDoneListRow(request: request, online: online) {
            putAway()
            open(request)
          } onRetry: {
            retry(request)
          }
          .botRow()
          .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if online && request.canArchive {
              Button("Put away", image: .archiveBox) { archive([request]) }.tint(Palette.ink3)
            }
          }
        }
      }
      .botList()
    }
    .drawerHeight(.half(420, tall: 700), fill: Palette.app)
    .onChange(of: requests.isEmpty) { _, empty in if empty { putAway() } }
  }
}

/// Work that did not end well, in two lines, in the drawer and in the work record.
struct BotNotDoneListRow: View {
  let request: BotRequest
  let online: Bool
  let onSelect: () -> Void
  let onRetry: () -> Void

  var body: some View {
    let away = request.archivedAt != nil
    let timeText = BotV2Labels.shortRowTime(request.releasedAt ?? request.endTimestampMs)
    HStack(alignment: .center, spacing: 10) {
      Button(action: onSelect) {
        HStack(alignment: .top, spacing: 10) {
          Group {
            BotNotDoneStatusDot(status: away ? .cancelled : request.status)
          }
          .frame(width: 14, height: 20)
          VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 6) {
              Text(verbatim: request.shownTitle)
                .font(Typography.scaled(15, .medium, relativeTo: .body))
                .foregroundStyle(away ? Palette.ink2 : Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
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
    .opacity(away ? 0.68 : 1)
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
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @State private var busyAction = false
  @State private var moveOpen = false
  @State private var failure: String?
  @State private var answer = BotDeliveryAnswer()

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
                busy: busyAction || answer.busy,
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
            BotTaskProgressTimeline(request: req, clock: host.clock)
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
        .kettuNavigationTitle(Text("Task details"), subtitle: bot.name, ground: Palette.desk)
        .navigationBarTitleDisplayMode(.inline)
        .drawer(isPresented: $moveOpen) {
          BotMoveRequestDrawer(host: host, bot: bot, request: req) { _ in }
        }
      } else {
        ContentUnavailableView("Task not found", image: .taskDaily)
      }
    }
    .failureAlert($failure)
    .deliveryAnswer(answer, delivery: request?.delivery)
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
            app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: splitCanDockColumns)
          } label: {
            Label("Open session", image: .external)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(openSessionStyle)

          if online {
            Button {
              copyAsMySession(targetHost: targetHost, sessionId: sid)
            } label: {
              Label("Copy as mine", image: .copy).labelStyle(.iconOnly)
            }
            .buttonStyle(.card(.secondary))
            .frame(width: 56)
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
    let summary = req.delivery?.summary ?? ""
    answer.send(
      action,
      on: .init(
        requestId: req.id, sessionId: req.sessionId, branch: req.branch,
        summary: summary.isEmpty ? req.shownTitle : summary),
      host: host, target: req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil))
  }

  private func copyAsMySession(targetHost: HostModel, sessionId: String) {
    busyAction = true
    Task {
      defer { busyAction = false }
      do {
        let copied = try await targetHost.copyBotWorkAsMySession(sessionId)
        app.open(
          SessionRef(hostId: copied.hostId ?? targetHost.id, sessionId: copied.session.id),
          regular: splitCanDockColumns)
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
  let clock: HostClock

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
        if d.isPassed {
          .done
        } else if d.triaging == true {
          .active
        } else if d.steps.contains(where: { $0.state == .failed }) {
          .failed
        } else if d.steps.contains(where: { $0.state == .running }) || d.waits {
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
        detail: request.createdAt > 0 ? BotV2Labels.relativeTime(clock.local(request.createdAt)) : nil,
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
      } else if delivery.choice == .discard {
        Text(delivery.cleanedAt == nil ? "Discarded · worktree kept" : "Discarded · worktree cleaned up")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      } else if delivery.cleanedAt != nil {
        Text("Worktree cleaned up.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      } else if delivery.isPassed {
        Text("Continued in chat")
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
          if !delivery.hasPr {
            Button("Push & PR") { onAction(.pushPr) }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(busy || disabled)
          }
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
      } else if delivery.isHeld {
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
            : String(localized: "Pushed branch for pull request")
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

// MARK: - Moving to another computer

/// Hands work that waits for a computer that is offline to one that is there.
struct BotMoveRequestDrawer: View {
  let host: HostModel
  let bot: BotView
  let request: BotRequest
  let onMoved: (BotRequest) -> Void

  @Environment(\.putAway) private var putAway
  /// The computer it is moving to.
  @State private var busy: String?
  @State private var failure: String?

  private var targets: [BotHostTarget] {
    host.botTargets.filter { $0.online && $0.hostId != request.targetHostId }
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Move to another computer")) {}
      Form {
        Section {
          if targets.isEmpty {
            Text("No other computer is online. The work starts when \(request.targetHostName) is back.")
              .foregroundStyle(Palette.ink3)
          }
          ForEach(targets) { target in
            Button {
              move(to: target)
            } label: {
              HStack(spacing: 12) {
                BotPlatformMark(platform: target.platform).foregroundStyle(Palette.iconInk).frame(width: 24)
                BotRowText(Text(verbatim: target.name), note: target.isSelf ? Text("Home computer") : nil)
                  .frame(maxWidth: .infinity, alignment: .leading)
                if busy == target.id { DotMatrix(phase: .chase, size: 13, tint: Palette.ink3) }
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy != nil)
          }
        } footer: {
          if let failure { FormFootnoteMark { Text(verbatim: failure).foregroundStyle(Palette.danger) } }
        }
      }
      .deskForm()
    }
    .drawerHeight(.half(360, tall: 640))
    .task { if host.botTargets.isEmpty { await host.refreshBotTargets() } }
  }

  private func move(to target: BotHostTarget) {
    busy = target.id
    Task {
      defer { busy = nil }
      do {
        onMoved(try await host.moveBotRequest(requestId: request.id, hostId: target.hostId))
        putAway()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
