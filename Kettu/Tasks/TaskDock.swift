import KettuKit
import SwiftUI

/// What waits for the person on a task, answered in the dock at the bottom of its page as the
/// session page answers its requests: a review, a person's step, a step's session asking, a step
/// that cannot start, a stuck step, or a branch that did not merge at the end. Several wait one
/// after another, with a pager at the head.
struct TaskDock: View {
  let view: TaskView
  let model: TaskPageModel
  let actions: TaskActions
  /// Folds the dock into the wait pill, on the Flowchart.
  var fold: (() -> Void)?
  @State private var index = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static func needs(_ view: TaskView) -> [TaskNeed] {
    guard view.status == .running else { return [] }
    return view.needs.filter { if case .unknown = $0 { false } else { true } }
  }

  var body: some View {
    let needs = Self.needs(view)
    if !needs.isEmpty {
      let at = min(index, needs.count - 1)
      TaskNeedDock(
        need: needs[at], view: view, model: model, actions: actions, fold: fold, index: at, count: needs.count
      ) { step in
        withAnimation(.easeOut(duration: 0.2)) { index = (at + step + needs.count) % needs.count }
      }
      .id(TaskDockWords.key(needs[at]))
      .transition(.blurRise(reduceMotion: reduceMotion))
    }
  }
}

/// A need's words, shared by the dock's head and the Flowchart's wait pill.
enum TaskDockWords {
  static func key(_ need: TaskNeed) -> String {
    switch need {
    case .review(let step, let round): "review/\(step)/\(round)"
    case .person(let step, let round): "person/\(step)/\(round)"
    case .asking(let step, let round, _): "asking/\(step)/\(round)"
    case .blocked(let step, _): "blocked/\(step)"
    case .stuck(let step, let round, _, _): "stuck/\(step)/\(round)"
    case .endMerge(let step, _, _): "merge/\(step)"
    case .unknown: "unknown"
    }
  }

  static func agent(_ round: RoundView?, host: HostModel) -> String {
    round?.by.map { host.agentName($0.agentId) } ?? String(localized: "the agent")
  }

  /// "Design is waiting for your review", "Your turn: Decide", "Build is stuck".
  static func title(_ need: TaskNeed, view: TaskView, host: HostModel) -> String {
    switch need {
    case .review(let step, _): String(localized: "\(TaskWords.step(view, step)) is waiting for your review")
    case .person(let step, _): String(localized: "Your turn: \(TaskWords.step(view, step))")
    case .asking(let step, let round, _):
      String(
        localized:
          "\(agent(view.rounds.first { $0.id == round }, host: host)) in \(TaskWords.step(view, step)) is asking you")
    case .blocked(let step, _): String(localized: "\(TaskWords.step(view, step)) can't start")
    case .stuck(let step, _, _, _): String(localized: "\(TaskWords.step(view, step)) is stuck")
    case .endMerge: String(localized: "The task's branch didn't merge at the end")
    case .unknown: ""
    }
  }
}

/// The Flowchart's pill for what waits, at the bottom right: it opens the dock.
struct TaskWaitPill: View {
  let title: String
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 7) {
        WaitDot(size: 7)
        Text(title).font(.system(size: 15)).tracking(-0.2).foregroundStyle(Palette.ink).lineLimit(1)
          .minimumScaleFactor(0.8)
        Image(icon: .chevronUp).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
      }
      .padding(.leading, 13)
      .padding(.trailing, 10)
      .frame(height: 38)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .kettuGlass(in: Capsule(), interactive: true)
    .accessibilityHint(Text("Opens the answer"))
  }
}

/// A note field in the dock, on the sunk gray.
struct TaskDockField: View {
  let placeholder: String
  @Binding var text: String

  var body: some View {
    TextField(placeholder, text: $text, axis: .vertical)
      .font(Typography.scaled(16, relativeTo: .callout))
      .foregroundStyle(Palette.ink)
      .lineLimit(1...5)
      .padding(.horizontal, 13)
      .padding(.vertical, 11)
      .frame(minHeight: 44)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

/// A note field inside a card, as the document's review bar keeps it.
struct TaskNoteField: View {
  let placeholder: String
  @Binding var text: String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    TextField(placeholder, text: $text, axis: .vertical)
      .font(.system(size: 14.5))
      .lineLimit(1...5)
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .frame(minHeight: 38)
      .background(Palette.card, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

/// One need in the dock: its head, enough to decide, a note where one goes with the answer, and
/// the answers, the primary one full width on top.
private struct TaskNeedDock: View {
  let need: TaskNeed
  let view: TaskView
  let model: TaskPageModel
  let actions: TaskActions
  let fold: (() -> Void)?
  let index: Int
  let count: Int
  let turn: (Int) -> Void
  @State private var note = ""
  @State private var chosen: String?
  @State private var comments: Int?

  private var host: HostModel { model.host }
  private func round(_ id: String) -> RoundView? { view.rounds.first { $0.id == id } }

  var body: some View {
    AnswerDock {
      DockHead {
        headLead
      } trail: {
        HStack(spacing: 10) {
          headTrail
          if count > 1 { DockPager(index: index, count: count) { turn($0) } }
        }
      }
    } content: {
      VStack(alignment: .leading, spacing: 10) { content }
    } actions: {
      answers
    }
    .disabled(model.busy)
  }

  // MARK: Head

  @ViewBuilder private var headLead: some View {
    let title = Text(TaskDockWords.title(need, view: view, host: host)).fontWeight(.medium).foregroundStyle(
      Palette.ink)
    let lead = HStack(spacing: 9) {
      icon
      title
    }
    if let fold {
      Button(action: fold) {
        lead.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Folds the answer to see the flowchart"))
    } else {
      lead
    }
  }

  @ViewBuilder private var icon: some View {
    switch need {
    case .review: WaitDot(size: 7).padding(.horizontal, 3)
    case .person: Image(icon: .user).font(Typography.icon(17)).foregroundStyle(Palette.limitWarn)
    case .asking: Image(icon: .help).font(Typography.icon(17)).foregroundStyle(Palette.limitWarn)
    case .blocked: Image(icon: .clock).font(Typography.icon(17)).foregroundStyle(Palette.limitWarn)
    case .stuck: Image(icon: .alertCircle).font(Typography.icon(17)).foregroundStyle(Palette.dangerStrong)
    case .endMerge: Image(icon: .merge).font(Typography.icon(17)).foregroundStyle(Palette.dangerStrong)
    case .unknown: EmptyView()
    }
  }

  /// A used-up limit names its window by a red ring at the head's end.
  @ViewBuilder private var headTrail: some View {
    if case .blocked(_, .limit(let agentId, _)) = need, let window = usedUp(agentId) {
      HStack(spacing: 6) {
        Circle().strokeBorder(Palette.dangerStrong, lineWidth: 2.5).frame(width: 13, height: 13)
        Text("\(window) limit").foregroundStyle(Palette.ink3)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
    }
  }

  private func usedUp(_ agentId: String) -> String? {
    guard let agent = host.agents.first(where: { $0.id == agentId }) else { return nil }
    let now = Date.now.timeIntervalSince1970 * 1000
    return host.planLimits(of: agent).cardWindows(now: now).first { $0.reached }?.limit.barName
  }

  // MARK: Content

  @ViewBuilder private var content: some View {
    switch need {
    case .review(_, let roundId):
      if let round = round(roundId) { review(round) }
    case .person(let stepId, _):
      if let step = view.workflow.steps.first(where: { $0.id == stepId }) { person(step) }
    case .asking:
      paragraph(Text("Its session waits for a permission or an answer."))
    case .blocked(let stepId, let reason):
      paragraph(Text(blockedDetail(stepId, reason)))
      if retries(reason) {
        TaskDockField(placeholder: String(localized: "A note for the step's agent (optional)"), text: $note)
      }
    case .stuck(let stepId, let roundId, let reason, let detail):
      let step = TaskWords.step(view, stepId)
      paragraph(
        Text(TaskWords.stuckDetail(reason, step: step, agent: TaskDockWords.agent(round(roundId), host: host))))
      code(detail.map { [$0] } ?? [])
      TaskDockField(placeholder: String(localized: "A note for the step's agent (optional)"), text: $note)
    case .endMerge(_, let conflicts, let error):
      paragraph(
        Text(
          error
            ?? String(
              localized:
                "^[\(conflicts.count) file](inflect: true) conflict. Resolve them in the task's worktree, then retry.")
        ))
      code(conflicts)
      TaskDockField(placeholder: String(localized: "A note for the step's agent (optional)"), text: $note)
    case .unknown:
      EmptyView()
    }
  }

  private func paragraph(_ text: Text) -> some View {
    text
      .font(.system(size: 14))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 2)
  }

  @ViewBuilder private func code(_ lines: [String]) -> some View {
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(lines.prefix(6).enumerated()), id: \.offset) { _, line in
          Text(verbatim: line).lineLimit(2)
        }
      }
      .font(Typography.code)
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 2)
      .textSelection(.enabled)
    }
  }

  @ViewBuilder private func review(_ round: RoundView) -> some View {
    let agent = round.by.map { host.agentName($0.agentId) } ?? String(localized: "You")
    let outcome = Text(round.outcome ?? String(localized: "Done")).fontWeight(.medium).foregroundStyle(Palette.ink)
    if let said = round.note?.noteValue {
      paragraph(Text("\(agent) reported \(outcome): \(TaskText.inline(said))"))
    } else {
      paragraph(Text("\(agent) reported \(outcome)."))
    }
    if let document = round.document {
      Button {
        actions.openDocument(round.id)
      } label: {
        HStack(spacing: 10) {
          Image(icon: .doc).font(Typography.icon(17)).foregroundStyle(Palette.iconInk)
          VStack(alignment: .leading, spacing: 2) {
            Text(document.title)
              .font(.system(size: 14.5, weight: .medium))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            HStack(spacing: 0) {
              Text("Version \(document.version)")
                .foregroundStyle(Palette.ink3)
              if document.version > 1 {
                Text(verbatim: " · ")
                  .foregroundStyle(Palette.ink3)
                Text("Compare with version \(document.version - 1)")
                  .fontWeight(.medium)
                  .foregroundStyle(Palette.primaryInk)
              }
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
          }
          Spacer(minLength: 6)
          Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
        }
        .padding(.leading, 11)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .frame(minHeight: 50)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .buttonStyle(.plain)
      .task(id: document.artifactId) {
        guard let threads = try? await host.client.artifactComments(document.artifactId) else { return }
        comments = threads.count { !$0.isResolved }
      }
    }
    if let comments, comments > 0 {
      HStack(spacing: 6) {
        Image(icon: .message).font(Typography.icon(14))
        Text("^[Your \(comments) comment](inflect: true) on the document goes back with a send back")
      }
      .font(.footnote)
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 2)
    }
    TaskDockField(
      placeholder: String(localized: "What \(agent) should change, if you send it back"), text: $note)
  }

  /// The prompt's first line as the question, when it says more than the step's name.
  private func question(_ step: WorkflowStep) -> String? {
    let line = step.prompt.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map {
      String($0).trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
    }
    guard let line, !line.isEmpty, line != TaskWords.step(view, step.id) else { return nil }
    return line
  }

  @ViewBuilder private func person(_ step: WorkflowStep) -> some View {
    if let question = question(step) { paragraph(Text(TaskText.inline(question))) }
    VStack(spacing: 6) {
      ForEach(step.outcomes, id: \.name) { outcome in
        let on = chosen == outcome.name
        Button {
          chosen = outcome.name
        } label: {
          HStack(spacing: 11) {
            ChoiceMark(on: on)
            Text(outcome.name).font(Typography.scaled(15, relativeTo: .callout)).foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 6)
            leads(step, outcome).font(.system(size: 13)).foregroundStyle(Palette.ink3).lineLimit(1)
          }
          .frame(minHeight: 28)
        }
        .buttonStyle(OptionStyle(selected: on))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
    TaskDockField(placeholder: String(localized: "A note with your answer (optional)"), text: $note)
  }

  /// "→ Fix", "→ ends as Done".
  private func leads(_ step: WorkflowStep, _ outcome: WorkflowOutcome) -> Text {
    let arrow = Text(Image(icon: .arrowRight))
    if let end = outcome.end {
      return end == .dropped
        ? Text("\(arrow) ends as Not worth doing") : Text("\(arrow) ends as Done")
    }
    return Text("\(arrow) \(TaskWords.list(outcome.to.map { TaskWords.step(view, $0) }))")
  }

  // MARK: Answers

  @ViewBuilder private var answers: some View {
    switch need {
    case .review(_, let roundId):
      if let round = round(roundId) {
        DockActions {
          Button {
            Task { await model.review(round.id, approve: true, note: nil) }
          } label: {
            if let next = TaskWords.nextAfter(view, round) {
              Label {
                Text("Approve, go to \(next)")
              } icon: {
                Image(icon: .check)
              }
            } else {
              Label {
                Text("Approve")
              } icon: {
                Image(icon: .check)
              }
            }
          }
          .buttonStyle(.dock(.primary))
        } others: {
          Button {
            Task { if await model.review(round.id, approve: false, note: note.noteValue) { note = "" } }
          } label: {
            Label {
              Text("Send back")
            } icon: {
              Image(icon: .reply)
            }
          }
          .buttonStyle(.dock(.secondary))
        }
      }
    case .person(_, let roundId):
      DockActions {
        Button {
          guard let chosen else { return }
          Task { await model.answer(roundId, outcome: chosen, note: note.noteValue) }
        } label: {
          if let chosen {
            Label {
              Text(chosen)
            } icon: {
              Image(icon: .check)
            }
          } else {
            Text("Choose an outcome")
          }
        }
        .buttonStyle(.dock(.primary))
        .disabled(chosen == nil)
      } others: {
        EmptyView()
      }
    case .asking(_, _, let sessionId):
      DockActions {
        Button {
          actions.openSession(sessionId)
        } label: {
          Label {
            Text("Open session")
          } icon: {
            Image(icon: .external)
          }
        }
        .buttonStyle(.dock(.primary))
      } others: {
        EmptyView()
      }
    case .blocked(let stepId, let reason):
      blockedAnswers(stepId, reason)
    case .stuck(let stepId, let roundId, _, _):
      DockActions {
        retry(stepId)
      } others: {
        if let sessionId = round(roundId)?.sessionId {
          Button {
            actions.openSession(sessionId)
          } label: {
            Label {
              Text("Open session")
            } icon: {
              Image(icon: .external)
            }
          }
          .buttonStyle(.dock(.secondary))
        }
      }
    case .endMerge(let stepId, _, _):
      DockActions {
        retry(stepId)
      } others: {
        EmptyView()
      }
    case .unknown:
      EmptyView()
    }
  }

  private func retry(_ stepId: String) -> some View {
    Button {
      Task { if await model.retry(stepId, note: note.noteValue) { note = "" } }
    } label: {
      Label {
        Text("Retry")
      } icon: {
        Image(icon: .refresh)
      }
    }
    .buttonStyle(.dock(.primary))
  }

  @ViewBuilder private func blockedAnswers(_ stepId: String, _ reason: BlockedReason) -> some View {
    let byAgent = view.workflow.steps.first { $0.id == stepId }?.by == .agent
    let pinnable: Bool = {
      if case .picking = reason { return false }
      return byAgent
    }()
    let pin = Button {
      actions.pick(stepId)
    } label: {
      if case .limit = reason {
        Label {
          Text("Pin someone else…")
        } icon: {
          Image(icon: .pin)
        }
      } else {
        Label {
          Text("Choose who does it")
        } icon: {
          Image(icon: .pin)
        }
      }
    }
    if retries(reason) {
      DockActions {
        retry(stepId)
      } others: {
        if pinnable { pin.buttonStyle(.dock(.secondary)) }
      }
    } else if pinnable {
      DockActions {
        pin.buttonStyle(.dock(.secondary))
      } others: {
        EmptyView()
      }
    }
  }

  /// A turned-off agent or none to pick can be fixed elsewhere and tried again.
  private func retries(_ reason: BlockedReason) -> Bool {
    switch reason {
    case .unusable, .noAgent: true
    default: false
    }
  }

  private func blockedDetail(_ stepId: String, _ reason: BlockedReason) -> String {
    guard case .limit(let agentId, let resetsAt?) = reason else { return TaskWords.blocked(reason, host: host) }
    let pinnable = view.workflow.steps.first { $0.id == stepId }?.by == .agent
    let at = UsageFormat.reset(resetsAt)
    let name = host.agentName(agentId)
    return pinnable
      ? String(localized: "\(name) has reached its plan limit. The step starts at \(at) unless you pin someone else.")
      : String(localized: "\(name) has reached its plan limit. The step starts at \(at).")
  }
}
