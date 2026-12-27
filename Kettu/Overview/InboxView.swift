import KettuKit
import SwiftUI

/// Formatting helpers for timestamps in the Inbox list and message detail page.
enum InboxTimeFormat {
  /// Compact row timestamp: clock time today (`9:29`), weekday within 6 days (`Fri`), else date (`Dec 20`).
  static func listTime(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) {
      return date.formatted(.dateTime.hour().minute())
    }
    let days =
      calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if days > 0 && days <= 6 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// Header timestamp on a message page: clock time today (`9:29`), weekday + clock within 6 days
  /// (`Fri 18:04`), else date + clock (`Dec 20, 9:29`).
  static func messageTime(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) {
      return date.formatted(.dateTime.hour().minute())
    }
    let days =
      calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if days > 0 && days <= 6 {
      return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(date.formatted(.dateTime.hour().minute()))"
    }
    return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(date.formatted(.dateTime.hour().minute()))"
  }

  /// Earlier message row timestamp (`Fri 18:04`, `Wed 8:00`, or clock time today).
  static func earlierTime(_ ms: Double, now: Date = .now) -> String {
    messageTime(ms, now: now)
  }

  /// Compact turn duration: `4 s`, `2 min`, `38 min`, `1 h 12 min`.
  static func duration(_ ms: Double) -> String {
    let seconds = max(1, Int((ms / 1000).rounded()))
    if seconds < 60 {
      return String(localized: "\(seconds) s")
    }
    let minutes = Int((ms / 60_000).rounded())
    if minutes < 60 {
      return String(localized: "\(minutes) min")
    }
    let hours = minutes / 60
    let rem = minutes % 60
    if rem == 0 {
      return String(localized: "\(hours) h")
    }
    return String(localized: "\(hours) h \(rem) min")
  }
}

/// Resolved presentation metadata for one Inbox sender row or message header.
struct InboxSenderInfo {
  let name: String
  let subtitle: String
  let agentId: String?
  let bot: BotView?
  let host: HostModel?
  let summary: SessionSummary?
  let routine: Routine?
  let task: TaskSummary?

  @MainActor
  static func resolve(thread: InboxSenderThread, in app: AppModel) -> InboxSenderInfo {
    let host = app.host(thread.hostId)
    let latest = thread.latest
    let summary = host?.summary(latest.sessionId)
    let routine =
      thread.sender.kind == .routine
      ? app.requests.routines.routine(thread.hostId, thread.sender.id)
      : latest.routineId.flatMap { app.requests.routines.routine(thread.hostId, $0) }
    let task =
      thread.sender.kind == .task
      ? host?.tasks[thread.sender.id]
      : latest.taskId.flatMap { host?.tasks[$0] }
    let bot =
      thread.sender.kind == .bot
      ? host?.bot(thread.sender.id)
      : latest.botId.flatMap { host?.bot($0) }

    let name: String = {
      switch thread.sender.kind {
      case .bot:
        return bot?.name ?? latest.agentName ?? (latest.taskTitle.isEmpty ? latest.title : latest.taskTitle)
      case .routine:
        if let r = routine, !r.name.isEmpty { return r.name }
        return latest.taskTitle.isEmpty ? latest.title : latest.taskTitle
      case .task:
        if let t = task, !t.title.isEmpty { return t.title }
        return latest.taskTitle.isEmpty ? latest.title : latest.taskTitle
      case .session:
        if !latest.taskTitle.isEmpty { return latest.taskTitle }
        if let s = summary, !s.shownTitle.isEmpty { return s.shownTitle }
        return latest.title
      }
    }()

    let subtitle: String = {
      let hostName = host?.displayName
      switch thread.sender.kind {
      case .bot:
        return hostName ?? ""
      case .routine:
        return [String(localized: "Routine"), hostName].compactMap { $0 }.joined(separator: ", ")
      case .task, .session:
        let projectPath = latest.projectPath ?? task?.projectPath ?? summary?.projectPath
        let projectName = projectPath.flatMap { path -> String? in
          guard !path.isEmpty else { return nil }
          return host?.projectName(path) ?? URL(fileURLWithPath: path).lastPathComponent
        }
        return [projectName, hostName].compactMap { $0 }.joined(separator: ", ")
      }
    }()

    let agentId = latest.agentId ?? latest.harness ?? summary?.agentId ?? routine?.agentId
    return InboxSenderInfo(
      name: name,
      subtitle: subtitle,
      agentId: agentId,
      bot: bot,
      host: host,
      summary: summary,
      routine: routine,
      task: task
    )
  }
}

/// The Inbox tab: one row per sender across all paired computers, newest first.
/// Tapping a Bot opens its main chat; tapping any other sender pushes its message page.
/// Requests stay in the request bar and are not mixed into this list.
struct InboxView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitList) private var inSplitList
  @Environment(\.scenePhase) private var phase

  var body: some View {
    let threads = app.agentInbox.senderThreads()
    List {
      TabTitle(Text("Inbox"))
        .plainRow()
      ForEach(threads) { thread in
        InboxSenderRow(
          thread: thread,
          selected: isSelected(thread),
          onOpen: { open(thread) },
          onToggleMute: { toggleMute(thread) },
          onRemove: { remove(thread) },
          onToggleUnread: { toggleUnread(thread) }
        )
        .plainRow()
      }
    }
    .environment(\.defaultMinListHeaderHeight, 0)
    .plainList()
    .listSectionSpacing(0)
    .contentMargins(.top, 0, for: .scrollContent)
    .contentMargins(.bottom, 24, for: .scrollContent)
    .overlay {
      if threads.isEmpty {
        InboxEmptyState()
          .allowsHitTesting(false)
      }
    }
    .tabTopBar(search: .app, home: false, ground: Palette.app)
    .refreshable {
      await app.agentInbox.refresh(hosts: app.hosts)
    }
    .task(id: refreshKey) {
      guard phase == .active, app.tabRootShows else { return }
      await app.agentInbox.refresh(hosts: app.hosts)
    }
  }

  private var refreshKey: String {
    let connected = app.hosts.filter { $0.state.isConnected }.map(\.id).joined(separator: ",")
    return "\(phase == .active && app.tabRootShows)|\(connected)"
  }

  private func isSelected(_ thread: InboxSenderThread) -> Bool {
    guard inSplitList else { return false }
    guard let first = app.paths[.home]?.first else { return false }
    switch first {
    case .inboxDetail(.sender(let hostId, let sender)):
      return hostId == thread.hostId && sender == thread.sender
    case .inboxDetail(.message(let hostId, let itemId)):
      return hostId == thread.hostId && thread.allItems.contains { $0.id == itemId }
    case .bot(let ref):
      return thread.sender.kind == .bot && ref.hostId == thread.hostId && ref.botId == thread.sender.id
    case .botChat(let route):
      return thread.sender.kind == .bot && route.hostId == thread.hostId && route.botId == thread.sender.id
    default:
      return false
    }
  }

  private func open(_ thread: InboxSenderThread) {
    let route: AppRoute
    if thread.sender.kind == .bot {
      if let host = app.host(thread.hostId) {
        app.agentInbox.markSenderRead(host: host, sender: thread.sender, unread: false)
      }
      route = .bot(BotRef(hostId: thread.hostId, botId: thread.sender.id))
    } else {
      if inSplitList && isSelected(thread),
        thread.allItems.contains(where: \.unread),
        let host = app.host(thread.hostId)
      {
        app.agentInbox.markSenderRead(host: host, sender: thread.sender, unread: false)
      }
      route = .inboxDetail(.sender(hostId: thread.hostId, sender: thread.sender))
    }
    if inSplitList {
      app.openInPlace(route)
    } else {
      app.open(route)
    }
  }

  private func toggleUnread(_ thread: InboxSenderThread) {
    guard let host = app.host(thread.hostId) else { return }
    let markUnread = !thread.hasUnread
    app.agentInbox.markSenderRead(host: host, sender: thread.sender, unread: markUnread)
  }

  private func toggleMute(_ thread: InboxSenderThread) {
    guard let host = app.host(thread.hostId) else { return }
    Task {
      let ok = await app.agentInbox.setMuted(host: host, sender: thread.sender, muted: !thread.isMuted)
      if !ok, let err = app.agentInbox.error(for: thread.id) {
        app.toast = Toast(message: err, action: String(localized: "OK")) {}
      }
    }
  }

  private func remove(_ thread: InboxSenderThread) {
    guard let host = app.host(thread.hostId) else { return }
    let sender = thread.sender
    Task {
      guard let snapshot = await app.agentInbox.removeSender(host: host, sender: sender) else {
        if let err = app.agentInbox.error(for: thread.id) {
          app.toast = Toast(message: err, action: String(localized: "OK")) {}
        }
        return
      }
      app.toast = Toast(
        message: String(localized: "Removed from Inbox"),
        action: String(localized: "Undo")
      ) {
        Task {
          await app.agentInbox.restoreSender(host: host, sender: sender, fallbackItems: snapshot)
        }
      }
    }
  }
}

/// One 68pt sender row in the Inbox list matching `i-list.png`, `i-swipe.png`, and `i-dark.png`.
private struct InboxSenderRow: View {
  let thread: InboxSenderThread
  let selected: Bool
  let onOpen: () -> Void
  let onToggleMute: () -> Void
  let onRemove: () -> Void
  let onToggleUnread: () -> Void

  @Environment(AppModel.self) private var app
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let info = InboxSenderInfo.resolve(thread: thread, in: app)
    let reply = app.agentInbox.replies(for: thread).last
    let isFreshOrWaiting = thread.hasUnread || thread.hasWaitingHandOff
    let timestamp = info.host?.clock.local(thread.sortTimestamp) ?? thread.sortTimestamp

    Button(action: onOpen) {
      HStack(spacing: 12) {
        senderMark(info: info)
          .frame(width: 44, height: 44)

        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: info.name)
              .font(Typography.scaled(17, isFreshOrWaiting ? .semibold : .medium, relativeTo: .body))
              .tracking(-0.3)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)

            TimelineView(.periodic(from: .now, by: 30)) { context in
              Text(verbatim: InboxTimeFormat.listTime(timestamp, now: context.date))
                .font(Typography.scaled(14, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .fixedSize()
            }
          }

          HStack(alignment: .center, spacing: 8) {
            previewText(reply: reply)
              .font(Typography.scaled(15, relativeTo: .subheadline))
              .tracking(-0.15)
              .lineLimit(type.isAccessibilitySize ? 2 : 1)
              .frame(maxWidth: .infinity, alignment: .leading)

            trailingMark
          }
        }
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 68)
      .background(selected ? Palette.selected : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .opacity(info.host?.isOffline == true ? 0.55 : 1)
    .accessibilityElement(children: .combine)
    .accessibilityValue(accessibilityStatus)
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if thread.supportsSenderActions {
        SwipeButton(title: Text("Remove"), icon: .trash, color: Palette.dangerStrong, action: onRemove)
        SwipeButton(
          title: thread.isMuted ? Text("Unmute") : Text("Mute"),
          icon: thread.isMuted ? .bell : .bellOff,
          color: Palette.ink2,
          action: onToggleMute
        )
      }
    }
    .contextMenu {
      Button(action: onToggleUnread) {
        Label {
          thread.hasUnread ? Text("Mark as read") : Text("Mark as unread")
        } icon: {
          Image(icon: thread.hasUnread ? .circle : .mailOpen)
        }
      }
      if thread.supportsSenderActions {
        Button(action: onToggleMute) {
          Label {
            thread.isMuted ? Text("Unmute this sender") : Text("Mute this sender")
          } icon: {
            Image(icon: thread.isMuted ? .bell : .bellOff)
          }
        }
        Divider()
        Button(role: .destructive, action: onRemove) {
          Label("Remove from Inbox", image: .trash)
        }
        .destructiveMenuIcon()
      }
    }
  }

  @ViewBuilder
  private func senderMark(info: InboxSenderInfo) -> some View {
    if thread.sender.kind == .bot, let host = info.host, let bot = info.bot {
      BotAvatarView(
        avatar: bot.avatar,
        size: 44,
        host: host,
        botId: thread.sender.id,
        fallbackName: info.name,
        ground: Palette.app,
        showStatusDot: false,
        quiet: false
      )
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
    } else {
      AgentMark(info.agentId ?? "", size: 26)
    }
  }

  private func previewText(reply: String?) -> Text {
    if let reply, !reply.isEmpty {
      return Text("You: \(reply)").foregroundStyle(Palette.ink2)
    }
    let color = thread.isUnreadFailure ? Palette.danger : Palette.ink2
    return Text(verbatim: thread.latest.title).foregroundStyle(color)
  }

  @ViewBuilder
  private var trailingMark: some View {
    if thread.hasWaitingHandOff {
      WaitDot(size: 9, still: false)
        .padding(.trailing, -2)
    } else if thread.hasUnread {
      Circle()
        .fill(Palette.control)
        .frame(width: 8, height: 8)
        .padding(.trailing, 3)
    } else if thread.isMuted {
      Image(icon: .bellOff)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.faint)
    }
  }

  private var accessibilityStatus: Text {
    if thread.hasWaitingHandOff { return Text("Something waits for you") }
    if thread.hasUnread { return Text("Unread") }
    if thread.isMuted { return Text("Muted") }
    return Text(verbatim: "")
  }
}

/// Centered empty state matching `i-empty.png`.
private struct InboxEmptyState: View {
  var body: some View {
    VStack(spacing: 0) {
      Image(icon: .inbox)
        .font(Typography.icon(28))
        .foregroundStyle(Palette.ink3)
      Text("No messages yet")
        .font(Typography.scaled(19, .semibold, relativeTo: .title3))
        .tracking(-0.3)
        .foregroundStyle(Palette.ink)
        .padding(.top, 12)
      Text("When a session finishes while you are away, or an agent has something to tell you, it lands here.")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(3)
        .multilineTextAlignment(.center)
        .padding(.top, 5)
    }
    .padding(.horizontal, 48)
    .padding(.bottom, 70)
    .frame(maxWidth: 420)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
