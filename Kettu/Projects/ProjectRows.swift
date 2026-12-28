import KettuKit
import SwiftUI

// What a project's page lists: its sessions and workflow tasks, each saying what it is doing or
// waits for in place of the facts its page already gives.

/// Where a row stands on the page.
enum ProjectPart: Hashable {
  case needsYou, running, rest
}

/// A session on its project's page: what it waits for in orange, what its turn is at while it runs,
/// else its pull request and branch.
struct ProjectSessionRow: View, Equatable {
  let host: HostModel
  let summary: SessionSummary
  let part: ProjectPart
  let line: RunLine?
  /// What waits here or in a sub-agent of it, once read.
  let request: OpenRequest?
  /// Under its Bot's row, which says whose it is.
  var underBot = false
  var childrenCount = 0
  var childrenOpen = false
  var rolledUpUnread = false
  var toggleChildren: (() -> Void)? = nil
  @Environment(AppModel.self) private var app

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.summary == rhs.summary && lhs.part == rhs.part && lhs.line == rhs.line
      && lhs.request == rhs.request && lhs.underBot == rhs.underBot
      && lhs.childrenCount == rhs.childrenCount && lhs.childrenOpen == rhs.childrenOpen
      && lhs.rolledUpUnread == rhs.rolledUpUnread
  }

  private var ending: RowEnding? { part == .rest ? RowEnding(summary) : nil }

  var body: some View {
    HomeSessionRow(
      host: host,
      summary: summary,
      hasKids: childrenCount > 0,
      holdsButtons: childrenCount > 0 && toggleChildren != nil
    ) {
      Row(
        title: Text(verbatim: summary.shownTitle), clock: clock,
        unread: part != .needsYou && (summary.attention == .unread || rolledUpUnread) && ending == nil,
        pinned: part == .rest && summary.pinnedAt != nil
      ) {
        mark
          .overlay(alignment: .topTrailing) {
            if part == .needsYou { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
          }
          .accessibilityHidden(true)
      } trail: {
        if childrenCount > 0, let toggleChildren {
          SessionTreeToggle(count: childrenCount, open: childrenOpen, toggle: toggleChildren)
        }
      } extra: {
        VStack(alignment: .leading, spacing: 2) {
          switch part {
          case .needsYou: waiting
          case .running: doing
          case .rest: SessionFacts(host: host, summary: summary, ending: ending?.line, inProject: true)
          }
          if part != .rest, let bot = summary.bot { fromBot(bot) }
        }
      }
      .sessionTreeStub(childrenOpen && childrenCount > 0, metrics: .projectPage())
    }
    .opacity(host.isOffline ? 0.45 : 1)
    .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
  }

  /// The agent's, or how its last turn ended. A Bot's work among the rest has the Bot's; what waits
  /// or runs names it below.
  @ViewBuilder private var mark: some View {
    if part == .rest, ending == nil, !underBot, summary.isBotWork, let bot = summary.bot {
      BotWorkMark(ref: bot, host: host, size: 30).frame(width: 30, height: 30)
    } else {
      Bubble { if let ending { ending.mark } else { summary.mark } }
    }
  }

  /// How long the turn has run, how long it has waited, or when the session last moved.
  private var clock: RowClock {
    let started = line?.startedAt ?? summary.turnStartedAt
    switch part {
    case .running:
      guard host.state.isConnected, let started else { fallthrough }
      let since = host.clock.local(started) / 1000
      return RowClock(every: 1) { now in
        let seconds = max(0, Int(now.timeIntervalSince1970 - since))
        return seconds < 60 ? Text("\(seconds)s") : Text("\(seconds / 60) min")
      }
    case .needsYou:
      return RowClock(every: 30) { Text(verbatim: RelativeTime.short(host.clock.local(summary.updatedAt), now: $0)) }
    case .rest:
      return RowClock(every: 60) { ending?.time(now: $0) ?? Text(verbatim: RelativeTime.clock(summary.updatedAt)) }
    }
  }

  private var waiting: some View {
    HStack(spacing: 6) {
      Image(icon: .command).font(Typography.icon(14)).accessibilityHidden(true)
      Group {
        if let request {
          request.headline(computer: host.displayName, folder: summary.projectPath, mono: 13)
        } else {
          Text("Waiting for you")
        }
      }
      .lineLimit(1)
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.att)
  }

  private var doing: some View {
    HStack(spacing: 6) {
      DotMatrix(size: 11).accessibilityHidden(true)
      Group {
        if let plan = line?.plan {
          Text("\(summary.activity.doing) · \(Text("\(plan.number) of \(plan.total)"))")
        } else {
          summary.activity.doing
        }
      }
      .lineLimit(1)
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink2)
  }

  private func fromBot(_ ref: BotSessionRef) -> some View {
    let found = app.resolveBot(for: ref, fallbackHost: host)
    return HStack(spacing: 5) {
      if let found {
        BotAvatarView(
          avatar: found.bot.avatar, size: 15, host: found.host, botId: found.bot.id, fallbackName: found.bot.name,
          showStatusDot: false, quiet: true)
      } else {
        Image(icon: .bot).font(Typography.icon(13))
      }
      Text("From \(found?.bot.name ?? ref.botName ?? String(localized: "a Bot"))").lineLimit(1)
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
  }
}

/// A Bot's work sessions on their project's page, folded into a row of the Bot.
struct ProjectBotWorkRow: View {
  let host: HostModel
  let row: HomeRow
  let open: Bool
  let toggle: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    if let ref = row.botRef {
      let updated = row.nodes.first?.updatedAt ?? 0
      Button(action: toggle) {
        Row(
          title: row.botName(in: app), clock: RowClock(every: 60) { _ in Text(verbatim: RelativeTime.clock(updated)) },
          unread: !open && row.end == .unread
        ) {
          BotWorkMark(ref: ref, host: host, size: 30).frame(width: 30, height: 30)
        } trail: {
          Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
            .rotationEffect(.degrees(open ? 90 : 0))
        } extra: {
          HStack(spacing: 8) {
            Text("^[\(row.nodes.count) session](inflect: true)").foregroundStyle(Palette.ink3).monospacedDigit()
            if !open, case .failed = row.end { HomeRowEndView(row.end) }
          }
          .font(Typography.facts)
        }
      }
      .buttonStyle(RowPressStyle())
      .botWorkActions(row, on: host, open: open)
      .opacity(host.isOffline ? 0.45 : 1)
    }
  }
}

extension SessionActivity? {
  /// "Running pnpm test", with what it works on in the code's font.
  fileprivate var doing: Text {
    guard let self else { return Text("Working") }
    guard let detail = self.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty else {
      return self.title.isEmpty ? Text("Working") : Text(verbatim: self.title)
    }
    let mono = Text(verbatim: name(detail)).font(Typography.mono(12.5, relativeTo: .footnote))
    switch self.toolKind {
    case .execute: return Text("Running \(mono)")
    case .edit, .delete, .move: return Text("Editing \(mono)")
    case .read: return Text("Reading \(mono)")
    case .search: return Text("Searching \(mono)")
    default: return Text(verbatim: self.title.isEmpty ? detail : self.title)
    }
  }

  /// A file goes by its name, a command by its line.
  private func name(_ detail: String) -> String {
    switch self?.toolKind {
    case .edit, .delete, .move, .read: FilePath.name(detail)
    default: detail
    }
  }
}

/// A workflow task on its project's page: its ring, and the step it is at.
struct ProjectTaskRow: View {
  let host: HostModel
  let task: TaskSummary
  let part: ProjectPart
  var childrenCount = 0
  var childrenOpen = false
  var toggleChildren: (() -> Void)? = nil

  var body: some View {
    HomeTaskRow(host: host, task: task, holdsButtons: childrenCount > 0 && toggleChildren != nil) {
      Row(
        title: Text(verbatim: task.title),
        clock: RowClock(every: 30) { now in
          guard part != .rest, host.state.isConnected else { return Text(verbatim: RelativeTime.clock(task.updatedAt)) }
          let at = part == .needsYou ? task.updatedAt : task.createdAt
          return Text(verbatim: RelativeTime.short(host.clock.local(at), now: now))
        },
        unread: part != .needsYou && task.unread, pinned: part == .rest && task.pinnedAt != nil
      ) {
        TaskMark(task: task)
          .overlay(alignment: .topTrailing) {
            if part == .needsYou { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
          }
          .accessibilityHidden(true)
      } trail: {
        if childrenCount > 0, let toggleChildren {
          SessionTreeToggle(count: childrenCount, open: childrenOpen, isTask: true, toggle: toggleChildren)
        }
      } extra: {
        words.font(Typography.facts).foregroundStyle(part == .needsYou ? Palette.att : Palette.ink2).lineLimit(1)
      }
      .sessionTreeStub(childrenOpen && childrenCount > 0, metrics: .projectPage())
    }
    .opacity(host.isOffline ? 0.45 : 1)
    .dustAnchor(key: DustKey.task(hostId: host.id, taskId: task.id), background: Palette.app)
  }

  private var words: Text {
    guard task.status == .running else { return Text(verbatim: TaskWords.workflow(nil, task)) }
    let now =
      task.steps.first { $0.state == .needsYou || $0.state == .error }
      ?? task.steps.first { $0.state == .running || $0.state == .waiting }
    guard let now, let at = task.at else { return Text(verbatim: TaskWords.workflow(nil, task)) }
    return Text("Workflow · \(now.name), step \(at) of \(task.steps.count)")
  }
}

/// A shortcut at the top of a project's page.
struct ProjectToolTile: View {
  let icon: ImageResource
  let title: Text
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.ink)
        title.font(Typography.scaled(12.5, .medium, relativeTo: .caption)).foregroundStyle(Palette.ink2)
          .lineLimit(1).minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity, minHeight: 62)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressScale(scale: 0.97))
  }
}
