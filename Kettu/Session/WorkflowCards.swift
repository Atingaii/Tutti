import KettuKit
import SwiftUI

/// A labelled part of a workflow card: a small gray label, a note after it, what may end the line,
/// and what it holds.
private struct CardField<Content: View, Trail: View>: View {
  let label: Text
  var note: Text?
  @ViewBuilder var trail: Trail
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        label.fontWeight(.medium).foregroundStyle(.secondary)
        if let note { Text("·  \(note)").foregroundStyle(.tertiary).lineLimit(1) }
        Spacer(minLength: 0)
        trail
      }
      .font(.system(size: 12.5))
      content
    }
  }
}

extension CardField where Trail == EmptyView {
  init(label: Text, note: Text? = nil, @ViewBuilder content: () -> Content) {
    self.init(label: label, note: note, trail: { EmptyView() }, content: content)
  }
}

/// A workflow card's heading: the flowchart, what it asks and a line under it.
private struct CardHeading: View {
  let title: Text
  let note: Text

  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Image(icon: .flowchart).font(Typography.icon(15)).foregroundStyle(Palette.ink)
        .frame(width: Typography.iconSpace(20)).padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        title.fontWeight(.semibold).foregroundStyle(Palette.ink)
        note.threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .threadFont(15, relativeTo: .callout)
  }
}

/// The line under a card that waits: the solid orange dot and what it waits for.
private struct WaitingLine: View {
  var body: some View {
    HStack(spacing: 8) {
      WaitDot()
      Text("Waiting for your answer")
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .padding(.leading, 2)
    .frame(minHeight: 22)
  }
}

// MARK: A suggestion

/// An agent's workflow card: the host's card, kept beside the thread, which a dock at the bottom
/// answers; a call that names no card came from a host before those cards and is read as it was,
/// answered on the card itself. A card the host named but its list lacks, as one that doesn't read,
/// leaves the call's own row.
struct WorkflowSuggestionCard: View {
  let tool: ToolEntry
  let model: SessionModel

  var body: some View {
    let cards = SuggestionCards.of(model.host, session: model.id)
    if let id = SuggestionCards.cardId(of: tool) {
      if let card = cards.card(id) {
        SuggestionCard(tool: tool, card: card, model: model, cards: cards)
      } else if cards.loaded {
        WorkLine(steps: [.tool(tool)], model: model)
      }
    } else if let suggestion = SuggestedWorkflowCall(tool) {
      LegacySuggestionCard(tool: tool, model: model, suggestion: suggestion)
    }
  }
}

/// A suggestion on a host that keeps no card: Start starts the task itself, and the answer is
/// kept on this device.
private struct LegacySuggestionCard: View {
  let tool: ToolEntry
  let model: SessionModel
  let suggestion: SuggestedWorkflowCall
  @Environment(AppModel.self) private var app
  private var answers: WorkflowCardAnswers { .shared }

  var body: some View {
    switch answers.answer(session: model.id, entry: tool.id) {
    case .started(let taskId):
      settled(Text("Started as a task"), icon: .checkCircle, suggestion, taskId: taskId)
    case .declined, .later:
      settled(Text("Doing it without a workflow"), icon: .xCircle, suggestion, taskId: nil)
    case nil:
      SuggestionPending(tool: tool, model: model, suggestion: suggestion)
    }
  }

  private func settled(_ text: Text, icon: ImageResource, _ suggestion: SuggestedWorkflowCall, taskId: String?)
    -> some View
  {
    let title = taskId.flatMap { model.host.tasks[$0]?.title } ?? suggestion.title ?? suggestion.workflowName
    return HStack(spacing: 0) {
      QuietRequestLine(icon: icon, text: text, answer: title)
      if let taskId {
        Button("Open") { app.open(TaskRef(hostId: model.host.id, taskId: taskId)) }
          .font(.subheadline.weight(.medium))
          .foregroundStyle(Palette.control)
          .buttonStyle(.plain)
          .frame(minHeight: 30)
      }
    }
  }
}

private struct SuggestionPending: View {
  let tool: ToolEntry
  let model: SessionModel
  let suggestion: SuggestedWorkflowCall
  @Environment(AppModel.self) private var app
  @State private var workflowId: String
  @State private var text: String
  @State private var pace: Pace
  @State private var pins: [String: StepPick] = [:]
  @State private var editing = false
  @State private var busy = false
  @State private var error: String?
  @State private var picking: StepChoice?

  init(tool: ToolEntry, model: SessionModel, suggestion: SuggestedWorkflowCall) {
    self.tool = tool
    self.model = model
    self.suggestion = suggestion
    _workflowId = State(initialValue: suggestion.workflowId)
    _text = State(initialValue: suggestion.task)
    _pace = State(initialValue: suggestion.pace)
  }

  private var host: HostModel { model.host }
  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }
  private var chosen: WorkflowEntry? { library.entry(workflowId) }
  private var workflow: Workflow? { chosen?.usable == true ? chosen?.workflow : nil }
  private var agentId: String? { model.agentId }
  private var connected: Bool { host.state.isConnected }

  /// The first step goes on as this session does: its agent, model and effort.
  private var firstPick: StepPick? {
    guard let agentId else { return nil }
    return StepPicks.of(agentId: agentId, options: model.session?.config ?? [])
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Suggested by \(model.agentName)  ·  Waiting for you")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, 2)
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 14) {
          CardHeading(title: Text("Start a task with a Workflow?"), note: description)
          workflowField
          CardField(label: Text("Task"), note: Text("Written by \(model.agentName), editable")) {
            TextField("Task", text: $text, axis: .vertical)
              .threadFont(14.5, relativeTo: .subheadline)
              .foregroundStyle(Palette.ink)
              .lineLimit(2...10)
              .padding(.horizontal, 11)
              .padding(.vertical, 9)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          }
          CardField(label: Text("Pace")) {
            PaceControl(pace: $pace)
            if let reason = suggestion.paceReason {
              Text(verbatim: reason).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          if let workflow, let chosen { who(workflow, entry: chosen) }
        }
        .padding(12)
        CardRule()
        HStack(spacing: 7) {
          Button(action: decline) {
            AnswerLabel(title: Text("No, just do it"), icon: .redo, color: .secondary)
          }
          .buttonStyle(RequestButtonStyle(fill: true))
          Button(action: start) {
            if busy {
              ProgressView().tint(Palette.onFill)
            } else {
              AnswerLabel(title: Text("Start"), icon: .play)
            }
          }
          .buttonStyle(RequestButtonStyle(primary: true, fill: true))
          .disabled(workflow == nil || agentId == nil)
        }
        .disabled(busy || !connected)
        .padding(10)
      }
      .requestCard()
      if let error {
        Text(verbatim: error).font(.footnote).foregroundStyle(Palette.dangerStrong).padding(.leading, 2)
      }
      if model.status?.isRunning != true { WaitingLine() }
    }
    .task { await library.follow() }
    .drawer(item: $picking) { choice in
      if let workflow { pickSheet(choice, workflow: workflow) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Workflow suggestion")
  }

  /// "One session per step in a new worktree; Design and Plan wait for your review."
  private var description: Text {
    let waits = workflow?.waitingSteps ?? []
    guard let workflow, !waits.isEmpty else { return Text("One session per step, in a worktree of its own.") }
    let names = waits.map { workflow.shownName($0.id) }.formatted(.list(type: .and))
    return waits.count == 1
      ? Text("One session per step, in a worktree of its own; \(names) waits for your review.")
      : Text("One session per step, in a worktree of its own; \(names) wait for your review.")
  }

  private var workflowField: some View {
    CardField(label: Text("Workflow")) {
      HStack(spacing: 8) {
        Menu {
          ForEach(WorkflowMenu.entries(from: library.entries)) { entry in
            Button {
              if entry.id != workflowId { pins = [:] }
              workflowId = entry.id
            } label: {
              Label {
                Text(verbatim: entry.shownName)
                if let block = entry.block {
                  Text(block.label)
                } else if let workflow = entry.workflow {
                  Text(verbatim: workflow.stepChain)
                }
              } icon: {
                Image(icon: .flowchart)
              }
              if entry.id == workflowId { Image(icon: .check) }
            }
            .disabled(!entry.usable)
          }
        } label: {
          HStack(spacing: 5) {
            Image(icon: .flowchart).font(Typography.icon(13))
            Text(verbatim: chosen?.shownName ?? suggestion.workflowName ?? suggestion.workflowId)
              .fontWeight(.medium).lineLimit(1)
            if let count = chosen?.workflow?.steps.count {
              Text("^[\(count) step](inflect: true)").foregroundStyle(.secondary).fixedSize()
            }
            Image(icon: .upDown).font(Typography.icon(13))
              .foregroundStyle(.tertiary)
          }
          .font(.system(size: 14))
          .foregroundStyle(Palette.ink)
          .padding(.horizontal, 11)
          .frame(height: 34)
          .background(Palette.card, in: Capsule())
          .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Choose the workflow")
        Spacer(minLength: 0)
      }
      if library.loaded && workflow == nil {
        Text(
          chosen == nil
            ? "This workflow is no longer in the library. Choose another or do it without one."
            : "\(chosen?.shownName ?? "") can't start a task now. Choose another workflow or do it without one."
        )
        .font(.footnote)
        .foregroundStyle(WorkflowInk.amber)
      } else {
        HStack(spacing: 4) {
          Image(icon: .branch).font(Typography.icon(13))
            .foregroundStyle(.tertiary)
          Text("A task works in a worktree and on a branch of its own.").foregroundStyle(.secondary)
        }
        .font(.footnote)
      }
    }
  }

  private func who(_ workflow: Workflow, entry: WorkflowEntry) -> some View {
    CardField(label: Text("Who does each step")) {
      Button(editing ? "Done" : "Edit") {
        withAnimation(.snappy(duration: 0.25)) { editing.toggle() }
      }
      .fontWeight(.medium)
      .foregroundStyle(Palette.control)
      .buttonStyle(.plain)
    } content: {
      if editing {
        StepRows(
          workflow: workflow, workflowPins: entry.pins, taskPins: pins, host: host, first: firstPick,
          firstFixed: true
        ) { step, index in
          picking = StepChoice(step: step, index: index)
        }
        .hairlineCard(radius: 12)
      } else {
        WhoChain(workflow: workflow, workflowPins: entry.pins, taskPins: pins, firstAgentId: agentId)
      }
    }
  }

  /// Who does a step, for this task only; a step the workflow's page pins has no Auto here.
  private func pickSheet(_ choice: StepChoice, workflow: Workflow) -> some View {
    let pinned = chosen?.pins[choice.step.id]
    return StepPickSheet(
      host: host, step: workflow.shownName(choice.step.id), current: pins[choice.step.id] ?? pinned,
      allowsAuto: pinned == nil,
      autoNote: String(localized: "Picked by the agent that hands off to it, when it starts"),
      reviews: choice.step.reviewOf.map(workflow.shownName)
    ) { pick in
      pins[choice.step.id] = pick
    }
  }

  private func start() {
    guard let session = model.session, let workflow = chosen, self.workflow != nil else { return }
    let task = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !task.isEmpty else {
      error = String(localized: "Write the task first.")
      return
    }
    // Every step works in the mode Kettu gives steps, so the session's mode stays behind.
    var options: [String: ConfigValue] = [:]
    for option in session.config where option.category != .mode { options[option.id] = option.value }
    let start = TaskStart(
      projectPath: session.projectPath, workflowId: workflow.id, text: task, title: suggestion.title, pace: pace,
      paceReason: pace == suggestion.pace ? suggestion.paceReason : nil, agentId: session.agentId, options: options,
      pins: pins.isEmpty ? nil : pins, fromSession: model.id)
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        let view = try await host.client.startTask(start)
        WorkflowCardAnswers.shared.set(.started(taskId: view.id), session: model.id, entry: tool.id)
        app.open(TaskRef(hostId: host.id, taskId: view.id))
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func decline() {
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        let text = String(localized: "No workflow for this one: just do it yourself.")
        let client = host.client
        _ = try await SendOnce.shared(
          from: "decline:\(tool.id)", on: host.id, to: model.id, sent: text, client: client,
          arrived: {
            self.error = nil
            WorkflowCardAnswers.shared.set(.declined, session: model.id, entry: tool.id)
          },
          send: { try await client.queue(model.id, content: [.text(text)], requestId: $0) })
        WorkflowCardAnswers.shared.set(.declined, session: model.id, entry: tool.id)
      } catch {
        self.error = host.words(forSend: error)
      }
    }
  }
}

// MARK: A workflow an agent wrote

/// A workflow an agent wrote with `create_workflow`: while it waits for approval, a card with each
/// step and its tools, the arrows back, where it works and waits for the person, what it needs and
/// its file, answered with Not now or Approve; once settled, a quiet line. A refusal lists what
/// Kettu found wrong.
struct WorkflowCreatedCard: View {
  let tool: ToolEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app
  @State private var approving = false
  @State private var notice: String?
  @State private var viewingFile = false

  private var host: HostModel { model.host }
  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    Group {
      switch SavedWorkflow(tool) {
      case .refused(let problems): refused(problems)
      case .saved(let id, let name): saved(id: id, name: name)
      case nil: EmptyView()
      }
    }
    .task { await library.follow() }
  }

  private func refused(_ problems: [String]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      CardHeading(
        title: Text("The workflow wasn't saved"), note: Text("\(model.agentName) can fix these and save it again."))
      ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Image(icon: .close).font(Typography.icon(13)).foregroundStyle(Palette.dangerStrong)
          Text(verbatim: problem).threadFont(13.5, relativeTo: .footnote).foregroundStyle(Palette.ink)
        }
        .padding(.leading, 29)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .requestCard()
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
        Palette.dangerStrong.opacity(0.5), lineWidth: 1))
  }

  @ViewBuilder private func saved(id: String, name: String) -> some View {
    let entry = library.entry(id)
    let shown = entry?.shownName ?? name
    if !library.loaded {
      QuietRequestLine(icon: .flowchart, text: Text("Saved “\(shown)”"))
    } else if let entry, entry.awaitsApproval, let workflow = entry.workflow,
      WorkflowCardAnswers.shared.answer(session: model.id, entry: tool.id) == nil
    {
      approval(entry, workflow)
    } else if let entry, entry.awaitsApproval {
      line(Text("Saved “\(shown)” for your approval"), icon: .clock, id: id)
    } else if entry != nil {
      line(Text("“\(shown)” is approved"), icon: .checkCircle, id: id)
    } else {
      QuietRequestLine(icon: .flowchart, text: Text("“\(shown)” is no longer in the library"))
    }
  }

  private func line(_ text: Text, icon: ImageResource, id: String) -> some View {
    HStack(spacing: 0) {
      QuietRequestLine(icon: icon, text: text)
      Button("Open in Marketplace") { app.open(.workflow(hostId: host.id, workflowId: id)) }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Palette.control)
        .buttonStyle(.plain)
        .frame(minHeight: 30)
    }
  }

  private func approval(_ entry: WorkflowEntry, _ workflow: Workflow) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Written by \(model.agentName)  ·  Waiting for you")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, 2)
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 12) {
          CardHeading(
            title: Text("Approve \(entry.shownName)?"),
            note: entry.approval == .changed
              ? Text("It changed since you approved it; approve it again to use it.")
              : Text("It can't start a task until you approve it."))
          if entry.approval == .changed, entry.approvedAt != nil || entry.changedAt != nil {
            WorkflowChangedTimes(approvedAt: entry.approvedAt, changedAt: entry.changedAt, clock: host.clock)
              .threadFont(12.5, relativeTo: .caption)
              .foregroundStyle(.secondary)
              .padding(.leading, 29)
              .padding(.top, -6)
          }
          steps(workflow)
          ForEach(Array(workflow.backArrows.enumerated()), id: \.offset) { _, arrow in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
              Image(icon: .undo).font(Typography.icon(13))
                .foregroundStyle(WorkflowInk.amber)
              Text(verbatim: workflow.backLine(arrow) + ".").foregroundStyle(.secondary)
            }
            .threadFont(13.5, relativeTo: .footnote)
          }
          CardRule()
          facts(workflow)
          if let file = entry.file {
            HStack(spacing: 6) {
              Image(icon: .doc).font(Typography.icon(13)).foregroundStyle(.tertiary)
              Text(verbatim: WorkflowFiles.shortPath(file)).font(Typography.mono(12.5)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.head)
              Spacer(minLength: 6)
              Button(entry.approval == .changed ? LocalizedStringKey("View changes") : LocalizedStringKey("View file"))
              {
                viewingFile = true
              }
              .threadFont(13.5, .medium, relativeTo: .footnote)
              .foregroundStyle(Palette.control)
              .buttonStyle(.plain)
            }
          }
        }
        .padding(12)
        CardRule()
        HStack(spacing: 7) {
          Button {
            WorkflowCardAnswers.shared.set(.later, session: model.id, entry: tool.id)
          } label: {
            AnswerLabel(title: Text("Not now"), icon: .clock, color: .secondary)
          }
          .buttonStyle(RequestButtonStyle(fill: true))
          Button {
            approve(entry)
          } label: {
            if approving {
              ProgressView().tint(Palette.allowInk)
            } else {
              AnswerLabel(title: Text("Approve"), icon: .check)
            }
          }
          .buttonStyle(RequestButtonStyle(kind: .allow, fill: true))
          .disabled(approving || !host.state.isConnected)
        }
        .padding(10)
      }
      .requestCard()
      if let notice {
        Text(verbatim: notice).font(.footnote).foregroundStyle(Palette.dangerStrong).padding(.leading, 2)
      }
      if model.status?.isRunning != true { WaitingLine() }
    }
    .sheet(isPresented: $viewingFile) { WorkflowFileSheet(host: host, entry: entry) }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Workflow to approve")
  }

  /// Each step in a row on a line down the left: its number, name, You review and tools, and the
  /// first line of what it does.
  private func steps(_ workflow: Workflow) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        let last = index == workflow.steps.count - 1
        HStack(alignment: .top, spacing: 10) {
          Text(index + 1, format: .number).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .background(Palette.card, in: Circle())
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
            .background(alignment: .top) {
              if !last { Rectangle().fill(Palette.line).frame(width: 1, height: 400).offset(y: 20) }
            }
          VStack(alignment: .leading, spacing: 2) {
            WrapLayout(spacing: 5, lineSpacing: 4) {
              Text(verbatim: workflow.shownName(step.id)).fontWeight(.medium).foregroundStyle(Palette.ink)
              if step.by == .you {
                TaskChip(text: Text("You"), icon: .user, tone: .amber)
              } else if step.youReview {
                TaskChip(text: Text("You review"), tone: .amber)
              }
              ForEach(step.tools.mcp, id: \.self) { TaskChip(text: Text(verbatim: $0), icon: .server) }
              ForEach(step.tools.skills, id: \.self) { TaskChip(text: Text(verbatim: $0), icon: .book) }
            }
            .threadFont(15, relativeTo: .callout)
            if let line = step.prompt.split(whereSeparator: \.isNewline).first {
              Text(verbatim: String(line)).threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          .padding(.bottom, last ? 0 : 9)
          Spacer(minLength: 0)
        }
        .clipped()
      }
    }
  }

  /// Where it works, where it waits for the person and what it needs.
  private func facts(_ workflow: Workflow) -> some View {
    let names = { (steps: [WorkflowStep]) in steps.map { workflow.shownName($0.id) }.formatted(.list(type: .and)) }
    let working = workflow.steps.filter { $0.by == .agent }
    let waiting = workflow.waitingSteps
    let mcp = Array(Set(workflow.steps.flatMap(\.tools.mcp))).sorted()
    let skills = Array(Set(workflow.steps.flatMap(\.tools.skills))).sorted()
    let needs =
      (mcp.map { String(localized: "\($0) (MCP)") } + skills.map { String(localized: "\($0) (Skill)") })
      .formatted(.list(type: .and))
    return VStack(alignment: .leading, spacing: 5) {
      if !working.isEmpty { fact(.terminal, Text("Edits files and runs commands in"), names(working)) }
      if !waiting.isEmpty { fact(.user, Text("Waits for you in"), names(waiting)) }
      if !mcp.isEmpty || !skills.isEmpty { fact(.package, Text("Needs"), needs) }
    }
  }

  private func fact(_ icon: ImageResource, _ lead: Text, _ what: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(.secondary).frame(width: Typography.iconSpace(18))
      Text("\(lead.foregroundStyle(.secondary)) \(Text(verbatim: what).foregroundStyle(Palette.ink))")
    }
    .threadFont(13.5, relativeTo: .footnote)
  }

  private func approve(_ entry: WorkflowEntry) {
    approving = true
    notice = nil
    Task {
      defer { approving = false }
      do {
        library.keep(try await host.client.approveWorkflow(entry.id, hash: entry.hash))
      } catch let error as HostRequestError where error.code == "conflict" {
        // The file changed since it was shown: read it again, so what is approved is what is seen.
        notice = String(
          localized:
            "The file changed while you were looking at it. This is the new version; look at it again before you approve."
        )
        await library.load()
      } catch {
        notice = error.localizedDescription
      }
    }
  }
}
