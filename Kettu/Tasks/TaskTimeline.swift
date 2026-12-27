import KettuKit
import SwiftUI

/// The task as it went while it runs: where it came from, a card per round of a step and the
/// notes added, in the order they came, and a line while the next step's agent is picked. Once it
/// ended, what it delivered and how each step went.
struct TaskTimeline: View {
  let view: TaskView
  let model: TaskPageModel
  let actions: TaskActions
  /// 外部宿主页面的键盘观察器，用于在主动拖拽时间线时立即收起底部输入键盘。
  var keyboard: KeyboardInsetObserver? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Rounds the timeline shows: those at work and those that ended, not those queued or waiting
  /// for the person, which the dock answers.
  private static let shown: Set<RoundState> = [.starting, .working, .picking, .done, .stopped, .stuck]

  private enum Item: Identifiable {
    case round(RoundView)
    case note(TaskNote)

    var id: String {
      switch self {
      case .round(let round): round.id
      case .note(let note): "note:\(note.at)"
      }
    }

    var at: Double {
      switch self {
      case .round(let round): round.startedAt ?? round.queuedAt
      case .note(let note): note.at
      }
    }
  }

  private var items: [Item] {
    (view.rounds.filter { Self.shown.contains($0.state) }.map(Item.round) + view.notes.map(Item.note))
      .sorted { $0.at < $1.at }
  }

  var body: some View {
    ScrollView {
      if view.status == .running {
        VStack(alignment: .leading, spacing: 10) {
          TaskOrigin(view: view, host: model.host, openSession: actions.openSession)
          if view.from == nil {
            TaskRequirement(view: view)
          }
          ForEach(items) { item in
            switch item {
            case .round(let round):
              TaskRoundCard(view: view, round: round, host: model.host, actions: actions)
                .transition(.blurRise(reduceMotion: reduceMotion))
              if round.state == .picking {
                TaskPickingLine().transition(.blurRise(reduceMotion: reduceMotion))
              }
            case .note(let note):
              TaskNoteBubble(note: note).transition(.blurRise(reduceMotion: reduceMotion))
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: items.map(\.id))
      } else {
        TaskEndedSummary(view: view, model: model, actions: actions)
          .padding(.bottom, 12)
      }
    }
    .contentMargins(.top, 2, for: .scrollContent)
    .defaultScrollAnchor(view.status == .running ? .bottom : .top, for: .initialOffset)
    .defaultScrollAnchor(.top, for: .alignment)
    // 与会话正文保持一致：底部采用自管键盘垫高底栏，需滚动即收起键盘并在拖拽开始时释放焦点。
    .scrollDismissesKeyboard(.immediately)
    .onScrollPhaseChange { oldPhase, phase in
      if oldPhase != .interacting && phase == .interacting {
        keyboard?.dismissKeyboard()
      }
      if phase == .idle {
        keyboard?.reconcileIfNeeded()
      }
    }
  }
}

/// "Started from “Export shortcut”" over the workflow's name, with the time it started; the
/// session it came from opens with a tap.
private struct TaskOrigin: View {
  let view: TaskView
  let host: HostModel
  let openSession: (String) -> Void

  var body: some View {
    let from = view.from.flatMap { from in
      host.summaries[from.sessionId].map { (from.sessionId, $0.title ?? String(localized: "New session")) }
    }
    let line = HStack(alignment: .center, spacing: 10) {
      Image(icon: .message).font(Typography.icon(17)).foregroundStyle(Palette.iconInk)
      VStack(alignment: .leading, spacing: 1) {
        if let from {
          Text("Started from \u{201C}\(from.1)\u{201D}").foregroundStyle(Palette.ink2).lineLimit(1)
          Text(TaskWords.workflow(view, view.summary)).lineLimit(1)
        } else {
          Text("Started with \(TaskWords.workflow(view, view.summary))").foregroundStyle(Palette.ink2).lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      Text(TaskTime.clock(view.createdAt))
        .font(.system(size: 12.5))
        .monospacedDigit()
        .lineLimit(1)
        .frame(maxHeight: .infinity, alignment: .top)
    }
    .font(.system(size: 13.5))
    .foregroundStyle(Palette.ink3)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 4)
    .padding(.bottom, 2)
    if let from {
      Button {
        openSession(from.0)
      } label: {
        line.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Opens the conversation it started from"))
    } else {
      line
    }
  }
}

/// What was asked, for a task that did not come from a conversation, on a gray ground with its
/// pace.
private struct TaskRequirement: View {
  let view: TaskView
  @State private var expanded = false
  @State private var whole: CGFloat = 0

  private let folded: CGFloat = 220

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      MarkdownText(
        markdown: view.text, font: .system(size: 15), projectPath: view.worktreePath ?? view.projectPath,
        selectsText: false
      )
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        whole = $0
      }
      .frame(maxHeight: expanded ? nil : folded, alignment: .top)
      .clipped()
      if !expanded && whole > folded + 2 {
        Button("Show more") { withAnimation(.snappy) { expanded = true } }
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Palette.control)
          .buttonStyle(.plain)
      }
      if let paceName { TaskChip(text: paceName, icon: .speed).padding(.top, 2) }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private var paceName: Text? {
    switch view.pace {
    case .quick: Text("Quick")
    case .balanced: Text("Balanced")
    case .thorough: Text("Thorough")
    case nil: nil
    }
  }
}

/// Times as the task's page writes them.
enum TaskTime {
  /// "16:02" today, else with its date.
  static func clock(_ at: Double) -> String {
    let date = Date(timeIntervalSince1970: at / 1000)
    return Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
  }
}

/// Who does a step, as a 24-point tile: the agent's mark, Auto's violet sparkle, or the person.
struct TaskWhoTile: View {
  let agentId: String?
  var you = false

  var body: some View {
    let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
    Group {
      if you {
        Image(icon: .user).font(Typography.icon(14)).foregroundStyle(Palette.warning)
          .frame(width: 24, height: 24).background(Palette.warningTint, in: tile)
      } else if let agentId {
        AgentMark(agentId, size: 15).frame(width: 24, height: 24).background(Palette.subtle, in: tile)
      } else {
        Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
          .frame(width: 24, height: 24).background(Palette.violetTint, in: tile)
      }
    }
    .accessibilityHidden(true)
  }
}

/// A round of a step as a card: who did it, with which model and who picked them, its time, why
/// the picking agent chose it, its outcome and the document it handed in, and what the person sent
/// it back with. The card opens the round's session.
struct TaskRoundCard: View {
  let view: TaskView
  let round: RoundView
  let host: HostModel
  let actions: TaskActions

  private var name: String { TaskWords.step(view, round.stepId) }

  /// What the person sent this round back with in its review.
  private var reviewedBack: SentBack? {
    view.rounds.first { $0.sentBack?.by == "person" && $0.sentBack?.roundId == round.id }?.sentBack
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        if let id = round.sessionId { actions.openSession(id) }
      } label: {
        head.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(round.sessionId == nil)
      Group {
        if let reason = round.reason?.noteValue {
          Text("Why: \u{201C}\(reason)\u{201D}")
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(2)
            .lineLimit(4)
            .padding(.top, 6)
        }
        if reviewedBack == nil, let note = round.note?.noteValue {
          Text(TaskText.inline(note))
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(2)
            .lineLimit(3)
            .padding(.top, 6)
        }
        WrapLayout(spacing: 6, lineSpacing: 6) {
          state
          if let document = round.document {
            Button {
              actions.openDocument(round.id)
            } label: {
              HStack(spacing: 5) {
                Image(icon: .doc).font(Typography.icon(16)).foregroundStyle(Palette.iconInk)
                Text("\(document.title) · Version \(document.version)").lineLimit(1)
              }
              .font(.system(size: 13))
              .foregroundStyle(Palette.ink2)
              .frame(height: 22)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.top, 8)
        if let back = reviewedBack {
          Text("You: \u{201C}\(back.note ?? String(localized: "Sent back without a note"))\u{201D}")
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.ink2)
            .lineSpacing(2)
            .lineLimit(4)
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
            .padding(.top, 8)
        }
      }
      .padding(.leading, 32)
    }
    .padding(.horizontal, 12)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hairlineCard(radius: 16)
  }

  private var head: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 8) {
        TaskWhoTile(agentId: round.by?.agentId, you: round.by == nil)
        Text("\(name) · Round \(round.n)").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 4)
        TimelineView(.periodic(from: .now, by: round.endedAt == nil ? 15 : 3600)) { context in
          if let took = TaskWords.short(round, now: host.clock.hostTime(context.date)) {
            Text(took).font(.system(size: 12.5)).foregroundStyle(Palette.ink3).monospacedDigit().fixedSize()
          }
        }
      }
      Text(
        [TaskWords.who(round, host: host), TaskWords.pickedBy(round.pickedBy, view)].filter { !$0.isEmpty }
          .joined(separator: " · ")
      )
      .font(.system(size: 12.5))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .padding(.leading, 32)
    }
  }

  /// Its outcome, amber when it sends work back; sent back by the person, stopped, stuck, or at work.
  @ViewBuilder private var state: some View {
    let step = view.workflow.steps.first { $0.id == round.stepId }
    let outcome = step?.outcomes.first { $0.name == round.outcome }
    if let outcome, round.state == .done, view.workflow.isBack(from: round.stepId, outcome) {
      Pill(Text(outcome.name), tone: .warn)
    } else if reviewedBack != nil {
      Pill(Text("Sent back"), tone: .warn)
    } else {
      switch round.state {
      case .done, .picking: Pill(Text(round.outcome ?? String(localized: "Done")), tone: .ok)
      case .stopped: Pill(Text("Stopped"))
      case .stuck: Pill(Text("Stuck"), tone: .bad)
      default: Pill(Text("Running"), tone: .blue)
      }
    }
  }
}

/// While the step that ended picks who does the next one.
private struct TaskPickingLine: View {
  var body: some View {
    HStack(spacing: 9) {
      DotMatrix(phase: .think, size: 14)
      Text("Picking who's next")
    }
    .font(.system(size: 13.5))
    .foregroundStyle(Palette.ink3)
    .padding(.leading, 9)
    .padding(.trailing, 4)
    .padding(.top, 2)
  }
}

/// An ended task: the worktrees it left on disk, what it delivered, its pull requests, documents,
/// files and links and its branch, then each step with how often it was sent back, its rounds and their time.
private struct TaskEndedSummary: View {
  let view: TaskView
  let model: TaskPageModel
  let actions: TaskActions

  private var host: HostModel { model.host }

  private var delivered: [TaskDeliveryEntry.Deliverable] { view.deliverables ?? [] }

  private var kept: [TaskKeptWorktree] { view.keptWorktrees ?? [] }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !kept.isEmpty {
        SectionTitle(text: TaskWords.kept(kept.count), count: nil) {}.padding(.top, -16)
        TaskKeptWorktrees(kept: kept, connected: host.state.isConnected, remove: actions.removeWorktree)
      }
      if !delivered.isEmpty || view.branch != nil {
        SectionTitle("Delivered").padding(.top, kept.isEmpty ? -16 : 0)
        TaskDeliverableRows(deliverables: delivered, branch: view.branch, host: host) { artifactId, _ in
          if let round = view.rounds.last(where: { $0.document?.artifactId == artifactId }) {
            actions.openDocument(round.id)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .hairlineCard(radius: 18)
        .padding(.horizontal, 16)
      }
      SectionTitle(text: Text("Steps"), count: view.workflow.steps.count) {
        if let total { Text(total).fontWeight(.regular).lineLimit(1) }
      }
      .padding(.top, kept.isEmpty && delivered.isEmpty && view.branch == nil ? -16 : 0)
      ForEach(view.workflow.steps) { step in
        stepRow(step)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// From its start to its end, "48 min".
  private var total: String? {
    guard let ended = view.summary.endedAt ?? view.rounds.compactMap(\.endedAt).max() else { return nil }
    return Duration.seconds(max(0, ended - view.createdAt) / 1000).formatted(
      .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
  }

  private func stepRow(_ step: WorkflowStep) -> some View {
    let rounds = view.rounds.filter { $0.stepId == step.id && $0.startedAt != nil }
    let backs = rounds.count { $0.sentBack != nil }
    let took = rounds.reduce(0.0) { sum, round in
      sum + max(0, ((round.endedAt ?? round.startedAt ?? 0) - (round.startedAt ?? 0)) / 1000)
    }
    let time =
      took < 60
      ? Duration.seconds(took.rounded(.down)).formatted(.units(width: .narrow))
      : Duration.seconds(took).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 1))
    let session = rounds.last?.sessionId
    return Button {
      if let session { actions.openSession(session) }
    } label: {
      HStack(spacing: 10) {
        TaskWhoTile(agentId: rounds.last?.by?.agentId ?? view.pins[step.id]?.agentId, you: step.by == .you)
        Text(TaskWords.step(view, step.id)).font(.system(size: 15)).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 8)
        Group {
          if rounds.isEmpty {
            Text("Not started")
          } else if backs > 0 {
            Text(
              "\(Text("Sent back ^[\(backs) time](inflect: true)").foregroundStyle(Palette.warning)) · ^[\(rounds.count) round](inflect: true) · \(time)"
            )
          } else {
            Text("^[\(rounds.count) round](inflect: true) · \(time)")
          }
        }
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink3)
        .monospacedDigit()
        .lineLimit(1)
        .truncationMode(.tail)
      }
      .padding(.horizontal, 20)
      .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(session == nil)
  }
}

/// Inline Markdown as a short summary shows it.
enum TaskText {
  static func inline(_ markdown: String) -> AttributedString {
    let stripped = MarkdownHtmlComments.strip(markdown)
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
    return (try? AttributedString(markdown: stripped, options: options)) ?? AttributedString(stripped)
  }
}

/// A note the person added for the steps, as a message they sent.
private struct TaskNoteBubble: View {
  let note: TaskNote

  var body: some View {
    VStack(alignment: .trailing, spacing: 4) {
      Text(TaskText.inline(note.text))
        .font(.callout)
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .textSelection(.enabled)
      Text("Added for the steps · \(TaskTime.clock(note.at))").font(.caption).foregroundStyle(.tertiary)
    }
    .padding(.leading, 52)
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
}
