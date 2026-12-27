import KettuKit
import SwiftUI

/// A request's head: who asks, where, and how long it has waited; folded, what it asks on one line
/// in place of where. A Bot's work goes by the Bot.
struct NeedHead: View {
  let item: NeedItem
  /// Open, the second line says where; folded, what it asks.
  let open: Bool
  let asks: PendingAsks
  let view: TaskView?
  @Environment(AppModel.self) private var app

  var body: some View {
    let bot = item.bot(in: app)
    HStack(spacing: 10) {
      NeedMark(item: item, bot: bot, size: 20, bare: true)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: bot?.name ?? item.title)
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        if open {
          Text(verbatim: place(bot)).font(Typography.facts).foregroundStyle(Palette.ink3).truncationMode(.middle)
        } else {
          item.line(asks, view: view).font(Typography.facts).foregroundStyle(Palette.ink2)
        }
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      TimelineView(.periodic(from: .now, by: 30)) { context in
        Text(
          verbatim: item.host.state.isConnected
            ? RelativeTime.short(item.host.clock.local(item.askedAt), now: context.date)
            : RelativeTime.clock(item.askedAt)
        )
        .font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
      }
      .fixedSize()
      if !open { Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.faint) }
    }
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  /// The project, or what it belongs to, and the computer.
  private func place(_ bot: NeedBot?) -> String {
    let host = item.host
    let what: String? =
      switch item.kind {
      case .session where bot != nil: nil
      case .session(let summary):
        item.parentTitle ?? (summary.scratch ? String(localized: "No project") : host.projectName(summary.projectPath))
      case .task(let task): host.projectName(task.projectPath)
      case .run: String(localized: "Routine")
      }
    return [what, host.displayName].compactMap(\.self).joined(separator: " · ")
  }
}

/// A request's mark: its agent on a disc, a task's ring, or the Bot whose work asks.
struct NeedMark: View {
  let item: NeedItem
  let bot: NeedBot?
  var size: CGFloat = 30
  /// The agent's mark alone, without its disc.
  var bare = false

  var body: some View {
    if let bot, let shown = bot.bot {
      BotAvatarView(avatar: shown.avatar, size: size, host: item.host, botId: shown.id, fallbackName: bot.name)
    } else {
      switch item.kind {
      case .session(let summary) where bare: AgentMark(summary.agentId, size: size)
      case .run(let need) where bare: AgentMark(need.routine.agentId, size: size)
      case .session(let summary): Bubble(size: size) { summary.mark.scaleEffect(size / 30) }
      case .task(let task): TaskMark(task: task, size: size * 28 / 30)
      case .run(let need): Bubble(size: size) { AgentMark(need.routine.agentId, size: 17 * size / 30) }
      }
    }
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
        openBelow: openBelow, open: open
      )
      .environment(\.askingProvider, host.summary(sessionId).flatMap { ExternalProvider(agentId: $0.agentId) })
      .id(ask.id)
    } else {
      VStack(spacing: 14) {
        AskCard(icon: .clock, title: item.line(asks, view: view))
        if !openBelow { OpenCapsule(title: openWords, action: open) }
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
    VStack(spacing: 14) {
      AskCard(
        icon: .workflow,
        title: Text("Run \(Text(verbatim: suggestion.title ?? suggestion.task)) as a workflow")
      ) {
        if suggestion.title != nil, !suggestion.task.isEmpty {
          AskFact(icon: .message, text: Text(verbatim: suggestion.task), lines: 3, quiet: true)
        }
      }
      if let open { OpenCapsule(title: Text("Look at it"), action: open) }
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
    case .paused(let id, _): Text("\(name(id)) is paused at the workflow's limit")
    case .asking(let id, _, _, .some): Text("Waiting for you · \(name(id))")
    case .asking(let id, _, _, nil): Text("\(name(id)) is asking you")
    default: host.state.isConnected ? Text("Reading what it waits for…") : Text("Waiting for you")
    }
  }
}

/// A task's turn: a step to review with Send back and Approve, a person's step with its outcomes,
/// or, for what is only settled on the task's own page, a way there.
struct TaskNeedBody: View {
  let need: TaskNeed?
  let view: TaskView?
  let task: TaskSummary
  let host: HostModel
  @Environment(AppModel.self) private var app
  /// Send back asks what should change first.
  @State private var writing = false
  @State private var outcome: String?
  @State private var failure: String?
  @State private var answered = 0
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 0) {
      AskCard(icon: icon, title: title) {
        facts
        if let next { AskFact(icon: .arrowRight, text: Text("Next is \(next), once you approve")) }
      }
      Group {
        if writing { sendBack } else { answers }
      }
      .padding(.top, 14)
      if let failure {
        Banner(tone: .bad, icon: .alert) { Text(verbatim: failure).fixedSize(horizontal: false, vertical: true) }
          .padding(.top, 10)
      }
    }
    .disabled(key.map(host.taskSends.contains) == true)
    .sensoryFeedback(.success, trigger: answered)
  }

  private var key: String? { need.map { host.stepKey(task.id, $0) } }
  private var note: String { key.flatMap { host.taskDrafts[$0] } ?? "" }
  private var draft: Binding<String> { host.stepDraft(key ?? task.id) }

  /// What is asked and what was handed in, enough to answer from here.
  @ViewBuilder private var facts: some View {
    switch need {
    case .review(_, let roundId):
      if let round = view?.rounds.first(where: { $0.id == roundId }) { handed(round) }
    case .person(let stepId, _):
      if let view, let step = view.workflow.steps.first(where: { $0.id == stepId }) {
        if let question = TaskWords.question(view, step) {
          AskFact(icon: .help, text: Text(TaskText.inline(question)), lines: 12)
        }
        ForEach(view.rounds(leadingTo: stepId)) { handed($0) }
      }
    case .asking(_, _, _, let question?):
      AskFact(icon: .message, text: Text(TaskText.inline(question)), lines: 12)
    case .paused(_, let limit):
      // Continuing is on the task's page, which also says when this computer can't.
      AskFact(
        icon: .clock,
        text: Text(limit.map(TaskWords.paused) ?? String(localized: "Continue it on your computer.")), lines: 4)
    default: EmptyView()
    }
  }

  @ViewBuilder private func handed(_ round: RoundView) -> some View {
    if let said = round.note?.noteValue { AskFact(icon: .message, text: Text(TaskText.inline(said)), lines: 6) }
    if let document = round.document { AskFact(icon: .doc, text: Text(verbatim: document.title), lines: 2) }
    ForEach(Array(round.handedFiles.prefix(4).enumerated()), id: \.offset) { _, item in
      switch item {
      case .file(let title, _, _): AskFact(icon: .file, text: Text(verbatim: title), lines: 1)
      case .link(let title, _, _): AskFact(icon: .link, text: Text(verbatim: title), lines: 1)
      default: EmptyView()
      }
    }
  }

  private var icon: ImageResource {
    switch need {
    case .review: .review
    case .person: .user
    case .stuck, .blocked, .endMerge: .alertCircle
    case .paused: .clock
    case .asking: .help
    default: .workflow
    }
  }

  private var title: Text {
    if case .review(let id, _) = need {
      return Text("\(TaskNeedWords.step(id, view: view, task: task)) is ready for your review")
    }
    return TaskNeedWords.line(need, view: view, task: task, host: host)
  }

  /// The step an approval goes on to.
  private var next: String? {
    guard case .review(_, let roundId) = need, let view, let round = view.rounds.first(where: { $0.id == roundId })
    else { return nil }
    return TaskWords.nextAfter(view, round)
  }

  @ViewBuilder private var answers: some View {
    switch need {
    case .review(_, let roundId):
      AnswerRow {
        Button("Send back…") {
          withAnimation(.easeOut(duration: 0.2)) { writing = true }
        }
        .buttonStyle(AnswerCapsule(tone: .plain))
        Button {
          send(allows: true) { try await $0.reviewRound(taskId: task.id, roundId: roundId, approve: true, note: nil) }
        } label: {
          AnswerTitle(title: Text("Approve"), icon: .check)
        }
        .buttonStyle(AnswerCapsule(tone: .allow))
      }
      AnswerLine(title: Text("Read it first"), icon: .doc) {
        app.openDocument(of: TaskRef(hostId: host.id, taskId: task.id), roundId: roundId, toReview: true)
      }
      .padding(.top, 2)
      AnswerLine(title: Text("Open task"), icon: .external, action: open)
    case .person(let stepId, let roundId):
      let outcomes = view?.workflow.steps.first { $0.id == stepId }?.outcomes ?? []
      if outcomes.isEmpty {
        openTask
      } else {
        VStack(spacing: 6) {
          ForEach(outcomes, id: \.name) { choice in
            let on = outcome == choice.name
            Button {
              outcome = choice.name
            } label: {
              HStack(spacing: 10) {
                ChoiceMark(on: on)
                Text(verbatim: choice.name).font(Typography.scaled(15, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
              }
            }
            .buttonStyle(OptionStyle(selected: on, compact: true))
            .accessibilityAddTraits(on ? .isSelected : [])
          }
          TaskDockField(placeholder: String(localized: "A note with your answer (optional)"), text: draft)
            .padding(.top, 4)
          Button("Answer") {
            guard let outcome else { return }
            let words = note.noteValue
            send(allows: true) {
              try await $0.answerStep(taskId: task.id, roundId: roundId, outcome: outcome, note: words)
            }
          }
          .buttonStyle(AnswerCapsule(tone: .blue))
          .disabled(outcome == nil)
          .padding(.top, 8)
          if let document = view?.rounds(leadingTo: stepId).last(where: { $0.document != nil }) {
            AnswerLine(title: Text("Read it first"), icon: .doc) {
              app.openDocument(of: TaskRef(hostId: host.id, taskId: task.id), roundId: document.id)
            }
          }
          AnswerLine(title: Text("Open task"), icon: .external, action: open)
        }
      }
    case .asking(_, _, let sessionId, let question):
      OpenCapsule(title: question == nil ? Text("Open session") : Text("Open session to reply")) {
        app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: app.usesSplitSelection)
      }
    default: openTask
    }
  }

  private var sendBack: some View {
    VStack(spacing: 10) {
      TextField("What should change?", text: draft, axis: .vertical)
        .lineLimit(2...6)
        .font(Typography.scaled(16, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .focused($focused)
        .padding(12)
        .background(Palette.askFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { focused = true }
      AnswerRow {
        Button("Cancel") {
          focused = false
          withAnimation(.easeOut(duration: 0.2)) { writing = false }
        }
        .buttonStyle(AnswerCapsule(tone: .plain))
        Button("Send back") {
          guard case .review(_, let roundId) = need else { return }
          let words = note.noteValue
          send(allows: false) {
            try await $0.reviewRound(taskId: task.id, roundId: roundId, approve: false, note: words)
          }
        }
        .buttonStyle(AnswerCapsule(tone: .deny))
      }
    }
  }

  private var openTask: some View { OpenCapsule(title: Text("Open task"), action: open) }

  private func open() { app.open(TaskRef(hostId: host.id, taskId: task.id)) }

  private func send(allows: Bool, _ call: @escaping (HostClient) async throws -> TaskView) {
    guard let key else { return }
    focused = false
    Task {
      if allows, !(await AppLock.mayAllow()) { return }
      failure = nil
      // So that the task leaving the list is not said to have been answered elsewhere.
      app.requests.asks.answeredTask(task.id)
      // A second tap while the first is on its way, or through Face ID, is dropped there.
      switch await host.send(task.id, key, call) {
      case .sent:
        answered += 1
        writing = false
      // Said on the card: a toast would lie under the drawer that shows it.
      case .handled: failure = HostModel.stepHandled
      case .failed(let words): failure = words
      case .ignored: break
      }
    }
  }
}
