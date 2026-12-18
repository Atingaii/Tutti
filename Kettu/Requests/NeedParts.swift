import KettuKit
import SwiftUI

/// A request's head: its mark with the orange dot, its title and how long it has waited, then
/// either its facts or, folded, what it asks on one line. A Bot's work goes by the Bot.
struct NeedHead: View {
  let item: NeedItem
  /// Open, the second line holds its facts; folded, what it asks and a chevron.
  let open: Bool
  let asks: PendingAsks
  let view: TaskView?
  @Environment(AppModel.self) private var app

  private var host: HostModel { item.host }

  var body: some View {
    let bot = item.bot(in: app)
    HStack(alignment: .top, spacing: 12) {
      mark(bot).padding(.top, 2)
      // Each line padded to the kit's 1.38 line height, as `Row` does.
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: bot?.name ?? item.title).font(Typography.rowTitle).foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 0)
          if item.node?.pinnedAt != nil {
            Image(icon: .pin).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          TimelineView(.periodic(from: .now, by: 30)) { context in
            meta(at: context.date).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
          }
          .fixedSize()
        }
        .padding(.vertical, 1.5)
        if open {
          facts(bot).padding(.vertical, 1.2)
        } else {
          HStack(spacing: 6) {
            Image(icon: item.icon(asks)).font(Typography.icon(14)).foregroundStyle(Palette.attDot)
            item.line(asks, view: view).lineLimit(1).foregroundStyle(Palette.ink2)
            Spacer(minLength: 0)
            Image(icon: .chevronDown).font(Typography.icon(13)).foregroundStyle(Palette.faint)
          }
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .padding(.top, 1)
          .padding(.vertical, 1.35)
        }
      }
    }
    .padding(.leading, 12)
    .padding(.trailing, 14)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func mark(_ bot: NeedBot?) -> some View {
    NeedMark(item: item, bot: bot)
      .overlay(alignment: .topTrailing) { AskDot().offset(x: 3, y: -3) }
  }

  /// How long it has waited; a task's step it is at before.
  private func meta(at now: Date) -> Text {
    let ago =
      host.state.isConnected
      ? RelativeTime.short(item.askedAt, now: now) : RelativeTime.clock(item.askedAt)
    if case .task(let task) = item.kind, let at = task.at {
      return Text(verbatim: "\(at)/\(task.steps.count) · \(ago)")
    }
    return Text(verbatim: ago)
  }

  /// A session's own facts, or the row it hangs under, and the computer.
  @ViewBuilder private func facts(_ bot: NeedBot?) -> some View {
    let gap: CGFloat = 8
    switch item.kind {
    case .session(let summary) where bot != nil:
      HStack(spacing: 0) {
        HomeFact(icon: .bot, text: Text(verbatim: summary.shownTitle))
          .layoutPriority(1)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        hostFact(gap)
      }
      .font(.footnote)
    case .session(let summary) where item.parentTitle == nil:
      if let botRef = summary.bot {
        HStack(spacing: 0) {
          BotOriginBadge(ref: botRef, bot: host.bot(botRef.botId), sourceLabel: host.botSourceLabel(for: summary))
            .layoutPriority(1)
          ProjectHomeFact(icon: host.projectIcon(summary.projectPath), name: host.projectName(summary.projectPath))
            .padding(.leading, gap)
            .layoutPriority(1)
          Spacer(minLength: 0)
            .layoutPriority(-2)
          hostFact(gap)
        }
        .font(.footnote)
      } else if elsewhere {
        HStack(spacing: 0) {
          SessionFacts(host: host, summary: summary)
          RequestHostFact(host: host).padding(.leading, gap).padding(.top, 1)
        }
      } else {
        SessionFacts(host: host, summary: summary)
      }
    case .task(let task):
      HStack(spacing: 0) {
        ProjectHomeFact(icon: host.projectIcon(task.projectPath), name: host.projectName(task.projectPath))
          .layoutPriority(1)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        hostFact(gap)
      }
      .font(.footnote)
    case .run(let need):
      HStack(spacing: 0) {
        if let path = need.routine.projectPath {
          ProjectHomeFact(icon: host.projectIcon(path), name: host.projectName(path))
            .layoutPriority(1)
        } else {
          HomeFact(icon: .chat, text: Text("No project"))
            .layoutPriority(1)
        }
        HomeFact(icon: .clock, text: RoutineFormat.runOf(need.run))
          .padding(.leading, gap)
          .layoutPriority(0)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        hostFact(gap)
      }
      .font(.footnote)
    default:
      HStack(spacing: 0) {
        HomeFact(icon: .subsession, text: Text(verbatim: item.parentTitle ?? ""))
          .layoutPriority(1)
        Spacer(minLength: 0)
          .layoutPriority(-2)
        hostFact(gap)
      }
      .font(.footnote)
    }
  }

  /// Only another computer than the one the tabs show is out of the scope's sight.
  private var elsewhere: Bool { app.hostFilter.map { $0 != host.id } ?? false }

  @ViewBuilder private func hostFact(_ gap: CGFloat) -> some View {
    if elsewhere {
      RequestHostFact(host: host).padding(.leading, gap)
    } else {
      HomeHostFact(host: host, leadingSpacing: gap).layoutPriority(0)
    }
  }
}

/// A request's mark: its agent on a disc, a task's ring, or the Bot whose work asks.
struct NeedMark: View {
  let item: NeedItem
  let bot: NeedBot?
  var size: CGFloat = 30

  var body: some View {
    if let bot, let shown = bot.bot {
      BotAvatarView(avatar: shown.avatar, size: size, host: item.host, botId: shown.id, fallbackName: bot.name)
    } else {
      switch item.kind {
      case .session(let summary): Bubble(size: size) { summary.mark.scaleEffect(size / 30) }
      case .task(let task): TaskMark(task: task, size: size * 28 / 30)
      case .run(let need): Bubble(size: size) { AgentMark(need.routine.agentId, size: 17 * size / 30) }
      }
    }
  }
}

/// The computer a request comes from when the tabs show another: its system mark and name.
struct RequestHostFact: View {
  let host: HostModel

  var body: some View {
    HStack(spacing: 3) {
      HostIcon(host.info, size: 10.5, relativeTo: .caption2).foregroundStyle(Palette.ink3).fixedSize()
      Text(verbatim: host.displayName).foregroundStyle(Palette.ink3).lineLimit(1)
    }
    .font(Typography.facts)
    .fixedSize()
  }
}

/// What a request asks with its answers, as the session's dock gives them: the request's own card,
/// a workflow suggestion, or what a task waits for.
struct NeedBody: View {
  let item: NeedItem
  let asks: PendingAsks
  let view: TaskView?
  /// The page has Open session of its own under the request, so one answered only in the session
  /// draws no button for it.
  var openBelow = false
  /// Every answer the dock gives, laid out as the dock does, in place of the card's two.
  var full = false
  /// Last agent message displayed above a permission card in the request sheet.
  var lastAgentMessage: String? = nil
  let open: () -> Void

  private var host: HostModel { item.host }

  var body: some View {
    switch item.kind {
    case .session(let summary):
      if let suggestion = item.suggestion(asks) {
        SuggestionBody(suggestion: suggestion, open: openBelow ? nil : open)
      } else {
        request(summary.id, folder: summary.projectPath, openWords: Text("Open session"))
      }
    case .task(let task):
      TaskNeedBody(need: item.taskNeed(view), view: view, task: task, host: host)
    case .run(let need):
      if let suggestion = item.suggestion(asks) {
        SuggestionBody(suggestion: suggestion, open: openBelow ? nil : open)
      } else {
        request(need.sessionId, folder: need.routine.projectPath, openWords: Text("Open run"))
      }
    }
  }

  @ViewBuilder private func request(_ sessionId: String, folder: String?, openWords: Text) -> some View {
    if let ask = asks.ask(host, sessionId, entryId: item.entryId) {
      RequestCard(
        request: ask, answerer: asks.answerer(host, sessionId, entryId: item.entryId ?? ask.id),
        computer: host.displayName, folder: folder, drafts: asks.drafts,
        connected: host.state.isConnected, failure: asks.failure(host, sessionId, entryId: item.entryId ?? ask.id),
        lastAgentMessage: lastAgentMessage, full: full,
        openBelow: openBelow, open: open
      )
      .id(ask.id)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        RequestLead(icon: .clock, text: item.line(asks, view: view))
        if !openBelow {
          CardAnswers {
            Button(action: open) {
              Label {
                openWords
              } icon: {
                Image(icon: .external)
              }
            }
            .buttonStyle(.card(.primary))
          }
          .padding(.top, 4)
        }
      }
    }
  }
}

/// A workflow suggestion that waits: answered on the session's page, where its card is drawn.
struct SuggestionBody: View {
  let suggestion: KettuKit.WorkflowSuggestion
  /// Opens the session; nil where the page offers it below.
  let open: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      RequestLead(
        icon: .workflow,
        text: Text(
          "Suggests running \(Text(verbatim: suggestion.title ?? suggestion.task).foregroundStyle(Palette.ink).fontWeight(.medium)) as a workflow"
        ))
      if let open {
        CardAnswers {
          Button(action: open) {
            Label("Open session", image: .external)
          }
          .buttonStyle(.card(.primary))
        }
        .padding(.top, 4)
      }
    }
  }
}

/// What a task waits for, in words.
enum TaskNeedWords {
  static func step(_ id: String, view: TaskView?, task: TaskSummary) -> String {
    view?.workflow.stepName(id, locale: TaskWords.locale) ?? task.steps.first { $0.id == id }?.name ?? id
  }

  /// What the task waits for; with `strong`, the step's name in ink.
  static func line(_ need: TaskNeed?, view: TaskView?, task: TaskSummary, host: HostModel, strong: Bool = false)
    -> Text
  {
    func name(_ id: String) -> Text {
      let text = Text(verbatim: step(id, view: view, task: task))
      return strong ? text.fontWeight(.medium).foregroundStyle(Palette.ink) : text
    }
    return switch need {
    case .review(let id, _): Text("\(name(id)) is waiting for your review")
    case .person(let id, _): Text("Your turn: \(name(id))")
    case .stuck(let id, _, _, _): Text("\(name(id)) is stuck")
    case .blocked(let id, _): Text("\(name(id)) can't start")
    case .endMerge: Text("The task's branch didn't merge at the end")
    default: host.state.isConnected ? Text("Reading what it waits for…") : Text("Waiting for you")
    }
  }
}

/// A task's turn, open: "Step 2 of 6 · Design is waiting for your review", the document it
/// handed in, and one button that goes straight to it.
struct TaskNeedBody: View {
  let need: TaskNeed?
  let view: TaskView?
  let task: TaskSummary
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      RequestLead(icon: .review, text: lead)
      if let document {
        HStack(spacing: 6) {
          Image(icon: .doc).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
          Text(verbatim: document.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
          Text("Document").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            .fixedSize()
        }
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .padding(.leading, 9)
        .padding(.trailing, 10)
        .frame(minHeight: 30)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      }
      CardAnswers {
        Button(action: go) {
          Label {
            button.title
          } icon: {
            Image(icon: button.icon)
          }
        }
        .buttonStyle(.card(.primary))
      }
      .padding(.top, 12)
    }
  }

  /// "Step 2 of 6 · Design is waiting for your review", the step in ink.
  private var lead: Text {
    let words = TaskNeedWords.line(need, view: view, task: task, host: host, strong: true)
    guard let at = task.at else { return words }
    return Text("Step \(at) of \(task.steps.count) · \(words)")
  }

  /// The document a step handed in for review.
  private var document: HandedDocument? {
    guard case .review(_, let roundId) = need else { return nil }
    return view?.rounds.first { $0.id == roundId }?.document
  }

  private var button: (title: Text, icon: ImageResource) {
    switch need {
    case .review(let id, _): (Text("Review \(TaskNeedWords.step(id, view: view, task: task))"), .review)
    case .person: (Text("Answer"), .message)
    default: (Text("Open task"), .external)
    }
  }

  private func go() {
    let ref = TaskRef(hostId: host.id, taskId: task.id)
    if case .review(_, let roundId) = need { app.openDocument(of: ref, roundId: roundId) } else { app.open(ref) }
  }
}
