import KettuKit
import SwiftUI

// The work sessions a Bot has in a project, folded into a row of the Bot.

extension HomeRow {
  var host: HostModel? { nodes.first?.host }

  /// What the Bot's work sessions say of it, which names it while its computer is not paired.
  var botRef: BotSessionRef? { nodes.first?.session?.bot }

  /// The Bot's name as it is now, else as the sessions were told it.
  @MainActor func botName(in app: AppModel) -> Text {
    guard let host, let ref = botRef else { return Text(verbatim: "") }
    let name = app.resolveBot(for: ref, fallbackHost: host)?.bot.name ?? ref.botName
    return name.map { Text(verbatim: $0) } ?? Text("Bot")
  }

  var unread: [SessionSummary] { nodes.compactMap(\.session).filter { $0.attention == .unread } }

  /// The one state that matters most of all its sessions, else when the last was active.
  @MainActor var end: HomeRowEnd {
    if nodes.contains(where: \.needsYou) { return .waits }
    // A failure the user has seen stays on its own row, unless nothing came after it.
    for (index, node) in nodes.enumerated() {
      guard let summary = node.session, index == 0 || summary.attention != .none else { continue }
      switch RowEnding(summary) {
      case .limit?: return .failed(true)
      case .failed?: return .failed(false)
      default: continue
      }
    }
    if let running = nodes.first(where: { HomeGroup($0) == .running }) {
      return .runs(live: running.host.state.isConnected, step: nil)
    }
    if !unread.isEmpty { return .unread }
    return nodes.first.map { .time(RelativeTime.brief($0.host.clock.local($0.updatedAt))) } ?? .none
  }

  /// Its sessions that are done, which can be archived together: none that runs, waits or left
  /// something running, and none whose Bot still holds the work open.
  @MainActor func finished(in app: AppModel) -> [SessionSummary] {
    nodes.compactMap { node in
      guard let summary = node.session, summary.parentId == nil, summary.pinnedAt == nil, !node.needsYou, !node.running
      else { return nil }
      let under = [summary] + node.subagents + node.children.compactMap(\.session) + node.children.flatMap(\.subagents)
      guard !under.contains(where: { $0.stillRunning?.isActive == true }) else { return nil }
      let home = summary.bot.flatMap { app.resolveBot(for: $0, fallbackHost: node.host)?.host } ?? node.host
      let request = home.botRequest(ofSession: summary.id) ?? node.host.botRequest(ofSession: summary.id)
      return request.map(\.status.isTerminal) ?? true ? summary : nil
    }
  }
}

/// A Bot's avatar where a session's agent has its mark, or the Bot symbol while its computer is
/// not paired.
struct BotWorkMark: View {
  let ref: BotSessionRef
  let host: HostModel
  var size: CGFloat = 20
  @Environment(AppModel.self) private var app

  var body: some View {
    if let found = app.resolveBot(for: ref, fallbackHost: host) {
      BotAvatarView(
        avatar: found.bot.avatar, size: size, host: found.host, botId: found.bot.id, fallbackName: found.bot.name,
        showStatusDot: false, quiet: true)
    } else {
      Image(icon: .bot).font(Typography.icon(size * 0.85)).foregroundStyle(Palette.ink3)
    }
  }
}

/// A Bot's work sessions in a project as one row of Home: the Bot, how many there are and, while
/// it is folded, the state that matters most. A tap shows them under it.
struct HomeBotWorkRow: View {
  let row: HomeRow
  let open: Bool
  /// It is folded and one of its sessions is open beside the list.
  var selected = false
  let toggle: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    if let host = row.host, let ref = row.botRef {
      Button(action: toggle) {
        HStack(spacing: 9) {
          BotWorkMark(ref: ref, host: host).frame(width: 18)
          HStack(spacing: 6) {
            row.botName(in: app).font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
            Text(row.nodes.count, format: .number)
              .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink3).monospacedDigit()
              .accessibilityLabel(Text("^[\(row.nodes.count) session](inflect: true)"))
          }
          .lineLimit(1)
          Spacer(minLength: 8)
          if !open { HomeRowEndView(row.end) }
          Image(icon: .chevronRight)
            .font(Typography.icon(13)).foregroundStyle(Palette.faint)
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: 18)
        }
        .homeRow(leading: HomeSize.session, dim: host.isOffline, selected: selected)
      }
      .buttonStyle(RowPressStyle())
      .botWorkActions(row, on: host, open: open)
    }
  }
}

extension View {
  /// The long press and the swipe of a Bot's folded row, on Home and on the project's page.
  func botWorkActions(_ row: HomeRow, on host: HostModel, open: Bool) -> some View {
    accessibilityElement(children: .combine)
      .accessibilityHint(open ? Text("Double-tap to collapse") : Text("Double-tap to expand"))
      .contextMenu { BotWorkMenu(row: row, host: host) }
      .swipeActions(edge: .leading) {
        if !row.unread.isEmpty {
          SwipeButton(title: Text("Mark as read"), icon: .checkDouble, color: Palette.control) {
            for summary in row.unread { host.markUnread(summary.id, false) }
          }
        }
      }
  }
}

/// The long press of a Bot's folded row: the Bot, then what is done to all its sessions here.
private struct BotWorkMenu: View {
  let row: HomeRow
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let live = host.state.isConnected
    if let ref = row.botRef, let found = app.resolveBot(for: ref, fallbackHost: host) {
      Section {
        Button {
          app.open(BotRef(hostId: found.host.id, botId: found.bot.id))
        } label: {
          Label("Open Bot chat", image: .bot)
        }
      }
    }
    Section {
      Button {
        for summary in row.unread { host.markUnread(summary.id, false) }
      } label: {
        Label("Mark all as read", image: .checkDouble)
      }
      .disabled(row.unread.isEmpty)
      let finished = row.finished(in: app)
      if !finished.isEmpty {
        Button {
          app.archive(host, finished)
        } label: {
          Label("Archive \(finished.count) finished", image: .archive)
        }
        .disabled(!live)
      }
    }
    // A computer that does not say where a session shows cannot move it either.
    let shown = row.nodes.compactMap(\.session).filter { $0.bot?.visibility == .project }.map(\.id)
    if !shown.isEmpty {
      Section {
        Button {
          app.keepWithBot(shown, on: host)
        } label: {
          Label("Move all back to Bot private", image: .lock)
        }
        .disabled(!live)
      }
    }
  }
}

extension AppModel {
  /// Archives several sessions of a computer at once, with one Undo for all (restoring any pins).
  func archive(_ host: HostModel, _ summaries: [SessionSummary]) {
    let items = summaries.map { ($0.id, $0.effectivePinScope) }
    for summary in summaries {
      host.archive(summary.id)
      if selection == SessionRef(hostId: host.id, sessionId: summary.id) { selection = nil }
    }
    toast = Toast(message: String(localized: "Archived \(summaries.count) sessions")) {
      for (id, pin) in items { host.unarchive(id, restorePin: pin) }
    }
  }

  /// Takes a Bot's work sessions out of their project, so they show with the Bot alone; Undo puts
  /// back those that moved.
  func keepWithBot(_ ids: [String], on host: HostModel) {
    Task {
      let moved = await host.showBotWork(ids, .botPrivate)
      guard !moved.isEmpty else { return }
      toast = Toast(message: String(localized: "Moved \(moved.count) sessions back to Bot private")) {
        Task { await host.showBotWork(moved, .project) }
      }
    }
  }
}

extension HostModel {
  /// Changes where Bot work sessions show and returns those that changed; a failure is said once.
  @discardableResult func showBotWork(_ ids: [String], _ visibility: BotWorkVisibility) async -> [String] {
    var moved: [String] = []
    var failure: (any Error)?
    for id in ids {
      do {
        try await client.setBotWorkVisibility(id, visibility)
        moved.append(id)
      } catch { failure = error }
    }
    if let failure { actionError = words(for: failure) }
    return moved
  }
}
