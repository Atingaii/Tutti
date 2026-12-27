import KettuHighlight
import KettuKit
import SwiftUI

// An agent's workflow card in its session, as the host keeps it: in the thread what it plans,
// what it needs and Start's progress, answered in the dock at the bottom; once answered, one line.

/// The words a card's parts share.
enum SuggestionText {
  static func name(_ card: KettuKit.WorkflowSuggestion) -> String {
    card.workflow.text(locale: WorkflowLocale.code).name
  }

  static func steps(_ card: KettuKit.WorkflowSuggestion) -> String {
    Inflected.text("^[\(card.workflow.steps.count) step](inflect: true)")
  }

  /// "6 steps, you see Design and Plan, another agent does Code review".
  static func summary(_ card: KettuKit.WorkflowSuggestion) -> String {
    let steps = card.workflow.steps
    let named = { (list: [WorkflowStep]) in TaskWords.list(list.map { card.workflow.shownName($0.id) }) }
    if card.purpose == .save {
      return Inflected.text("^[\(steps.count) step](inflect: true), kept with yours for agents to suggest when it fits")
    }
    let seen = steps.filter { $0.by == .agent && $0.youReview }
    let yours = steps.filter { $0.by == .you }
    let reviews = steps.filter { !$0.reviewOf.isEmpty }
    let parts = [
      Self.steps(card),
      seen.isEmpty ? nil : String(localized: "you see \(named(seen))"),
      yours.isEmpty ? nil : String(localized: "you do \(named(yours))"),
      reviews.isEmpty ? nil : String(localized: "another agent does \(named(reviews))"),
    ]
    return parts.compactMap(\.self).joined(separator: String(localized: ", ", comment: "Joins a card's facts"))
  }

  /// Where the workflow comes from, in full.
  static func source(_ card: KettuKit.WorkflowSuggestion, agent: String) -> String {
    let name = name(card)
    if card.purpose == .save { return String(localized: "Saved as your workflow “\(name)”") }
    switch card.source {
    case .library: return String(localized: "Your “\(name)” workflow")
    case .marketplace(_, _, let handle, _, _, _):
      return card.approves
        ? String(localized: "The “\(name)” workflow from the Marketplace (@\(handle)), added when it starts")
        : String(localized: "The “\(name)” workflow from the Marketplace (@\(handle))")
    case .draft, .unknown: return String(localized: "Written by \(agent) for this task alone")
    }
  }

  /// Where it comes from, short enough for the card's Details row.
  static func shortSource(_ card: KettuKit.WorkflowSuggestion, agent: String) -> String {
    if card.purpose == .save { return String(localized: "Written by \(agent)") }
    switch card.source {
    case .library: return String(localized: "From your workflows")
    case .marketplace(_, _, let handle, _, _, _): return String(localized: "From the Marketplace · @\(handle)")
    case .draft, .unknown: return String(localized: "Written by \(agent) for this task alone")
    }
  }

  /// What the agents may do, where and with which tools.
  static func may(_ card: KettuKit.WorkflowSuggestion) -> String {
    let where_ =
      card.facts.worktree == false
      ? String(localized: "Change files and run commands in the project folder")
      : String(localized: "Change files and run commands in a new worktree")
    let tools = card.tools.map(\.title)
    return tools.isEmpty ? where_ : String(localized: "\(where_), and use \(TaskWords.list(tools))")
  }

  /// "About 40 min": five minutes under an hour, a quarter of one above.
  static func about(_ ms: Double) -> String {
    let minutes = ms / 60_000
    let step = minutes < 60 ? 5.0 : 15.0
    let rounded = max(step, (minutes / step).rounded() * step)
    let time = Duration.seconds(rounded * 60).formatted(
      .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    return String(localized: "About \(time)")
  }

  static func progress(_ item: KettuKit.WorkflowSuggestion.Progress.Item) -> String? {
    switch item {
    case .connected(_, let title): String(localized: "\(title) connected")
    case .add(let name, _): String(localized: "Add the “\(name)” workflow")
    case .install(_, let tool, let title):
      tool == "skill" ? String(localized: "Install skill \(title)") : String(localized: "Install MCP server \(title)")
    case .start(let step): String(localized: "Start the first step, “\(step)”")
    case .unknown: nil
    }
  }
}

extension KettuKit.WorkflowSuggestion.Answer {
  var isStarting: Bool { if case .starting = self { true } else { false } }
  var isFailed: Bool { if case .failed = self { true } else { false } }
  var isWaiting: Bool { self == .waiting }
}

// MARK: In the thread

/// The card in the thread: who suggested it, what it plans, the chart, what it costs and needs, and
/// Details; Start's progress while it starts. Its answers are in the dock; where the session has
/// none, under the card.
struct SuggestionCard: View {
  let tool: ToolEntry
  let card: KettuKit.WorkflowSuggestion
  let model: SessionModel
  let cards: SuggestionCards
  @Environment(\.answersInDock) private var inDock
  @Environment(AppModel.self) private var app
  @State private var details = false

  private var host: HostModel { model.host }
  private var agent: String { host.harnessName(card.agentId) }
  private var save: Bool { card.purpose == .save }

  var body: some View {
    Group {
      switch card.answer {
      case .started(let taskId, _): started(taskId)
      case .declined: declined
      case .saved(let workflowId):
        answered(
          icon: .checkCircle, tint: Palette.success, Text("Saved as your workflow “\(SuggestionText.name(card))”"),
          action: Text("Open")
        ) {
          app.open(.workflow(hostId: host.id, workflowId: workflowId))
        }
      case .notSaved:
        answered(icon: .flow, Text("Did not save “\(SuggestionText.name(card))”"))
      case .waiting, .starting, .failed:
        if card.purpose != .unknown { pending }
      case .unknown:
        EmptyView()
      }
    }
    .drawer(isPresented: $details) {
      SuggestionDetails(card: card, model: model, cards: cards)
    }
  }

  // MARK: Waiting, starting or stopped

  private var pending: some View {
    let starting = card.answer.isStarting
    return VStack(alignment: .leading, spacing: 7) {
      label(waits: !starting)
      VStack(alignment: .leading, spacing: 0) {
        Text(save ? "Save a new workflow “\(SuggestionText.name(card))”" : "I plan to do it like this")
          .threadFont(16, .semibold, relativeTo: .callout)
          .foregroundStyle(Palette.threadInk)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 14)
          .padding(.top, 13)
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: SuggestionText.summary(card))
            .threadFont(14.5, relativeTo: .subheadline)
            .foregroundStyle(Palette.threadText)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
          WorkflowTiles(workflow: card.workflow, agentId: card.agentId, tools: card.tools)
            .padding(.top, 8)
            .padding(.leading, -2)
            .padding(.trailing, -14)
          if save {
            saveFacts
          } else if card.answer.isWaiting {
            facts
          }
          switch card.answer {
          case .starting(let items), .failed(let items): SuggestionProgress(items: items)
          default: EmptyView()
          }
          if card.answer.isWaiting && !save { tools }
          if card.answer.isWaiting { detailsRow }
          if !inDock {
            SuggestionAnswers(card: card, model: model, cards: cards, replyInstead: nil, inCard: true)
              .padding(.top, 12)
          }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 14)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .requestCard()
      .waitingCard(!starting)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Workflow suggestion"))
  }

  /// "Suggested by Claude Code · Waiting for you".
  private func label(waits: Bool) -> some View {
    HStack(spacing: 6) {
      AgentMark(card.agentId, size: 14)
      Text(save ? "Written by \(agent)" : "Suggested by \(agent)").lineLimit(1)
      if waits {
        Text(verbatim: "·").opacity(0.5)
        Text(String(localized: "Suggestion waiting for you", defaultValue: "Waiting for you"))
          .foregroundStyle(Palette.fox).fixedSize()
      }
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(Palette.threadMuted)
    .padding(.leading, 3)
  }

  /// How long it took before, how much more it uses, and where it works.
  private var facts: some View {
    let steps = card.workflow.steps
    let agents = steps.count { $0.by == .agent }
    let branches = steps.contains { $0.outcomes.contains { $0.to.count > 1 } }
    return WrapLayout(spacing: 12, lineSpacing: 4) {
      fact(
        .clock,
        card.facts.pastMs.map(SuggestionText.about) ?? String(localized: "First run, no time estimate yet"))
      fact(
        .speed,
        agents > 6 || branches
          ? String(localized: "Uses a lot more than doing it here")
          : String(localized: "Uses some more than doing it here"))
      if let worktree = card.facts.worktree {
        fact(
          worktree ? .branch : .folder,
          worktree ? String(localized: "New worktree") : String(localized: "In the project folder"))
      }
    }
    .padding(.top, 8)
  }

  private var saveFacts: some View {
    let steps = card.workflow.steps
    let waits = steps.count { $0.by == .you || $0.youReview }
    let agents = steps.count { $0.by == .agent }
    return WrapLayout(spacing: 12, lineSpacing: 4) {
      fact(.sparkles, Inflected.text("^[\(agents) step](inflect: true) by agents"))
      if waits > 0 { fact(.user, Inflected.text("Waits for you ^[\(waits) time](inflect: true)")) }
      if !card.tools.isEmpty { fact(.plug, String(localized: "Uses \(TaskWords.list(card.tools.map(\.title)))")) }
    }
    .padding(.top, 8)
  }

  private func fact(_ icon: ImageResource, _ text: String) -> some View {
    HStack(spacing: 5) {
      Image(icon: icon).font(Typography.icon(13))
      Text(verbatim: text).lineLimit(1)
    }
    .threadFont(13, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
  }

  /// The tools it needs that are not yet kept and on, with what each still needs.
  @ViewBuilder private var tools: some View {
    ForEach(card.tools, id: \.ref) { tool in
      let state = cards.state(of: tool)
      if state != .ready { toolRow(tool, state: state) }
    }
  }

  private func toolRow(_ tool: KettuKit.WorkflowSuggestion.Tool, state: SuggestedToolState) -> some View {
    HStack(spacing: 9) {
      toolMark(tool)
      Text(verbatim: tool.title).fontWeight(.medium).foregroundStyle(Palette.threadInk).lineLimit(1)
        .layoutPriority(1)
      KindTag(tool.kind == "skill" ? Text("Skill") : Text(verbatim: "MCP"))
      Spacer(minLength: 6)
      Group {
        switch state {
        case .connected:
          HStack(spacing: 4) {
            Image(icon: .check).font(Typography.icon(13))
            Text("Connected")
          }
          .foregroundStyle(Palette.success)
        case .signIn:
          Button("Sign in first") { app.open(.marketplace(hostId: host.id, tab: .installed)) }
            .buttonStyle(.plain).foregroundStyle(Palette.warning)
        case .keys:
          Button("Needs keys") { app.open(.marketplace(hostId: host.id, tab: .installed)) }
            .buttonStyle(.plain).foregroundStyle(Palette.warning)
        case .atStart:
          Text("Installed at start").foregroundStyle(Palette.ink3)
        case .ready:
          EmptyView()
        }
      }
      .threadFont(13, relativeTo: .footnote)
      .fixedSize()
    }
    .threadFont(14.5, relativeTo: .subheadline)
    .padding(.top, 11)
    .frame(minHeight: 28 + 11)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 11)
  }

  @ViewBuilder private func toolMark(_ tool: KettuKit.WorkflowSuggestion.Tool) -> some View {
    if let server = tool.server {
      MarketTile(art: .of(.server(server))).scaleEffect(28 / 32).frame(width: 28, height: 28)
    } else {
      Tile(icon: tool.kind == "skill" ? .sparkles : .mcp, size: .small, white: true)
    }
  }

  private var detailsRow: some View {
    Button {
      details = true
    } label: {
      HStack(spacing: 9) {
        Text("Details").fontWeight(.medium).foregroundStyle(Palette.threadInk).fixedSize()
        Text(verbatim: SuggestionText.shortSource(card, agent: agent)).lineLimit(1)
        Spacer(minLength: 4)
        Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.threadFaint).padding(.leading, -3)
      }
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .padding(.top, 11)
      .frame(minHeight: 32 + 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 11)
  }

  // MARK: Answered

  /// Once its task started: the title, which workflow, and Open task.
  private func started(_ taskId: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.success).padding(.top, 2)
      VStack(alignment: .leading, spacing: 1) {
        Text("I plan to do it like this").fontWeight(.medium).foregroundStyle(Palette.threadInk)
        Group {
          if case .draft = card.source {
            Text("Started · a workflow \(agent) wrote")
          } else {
            Text("Started · \(SuggestionText.name(card))")
          }
        }
        .foregroundStyle(Palette.threadText)
      }
      .lineLimit(1)
      Spacer(minLength: 6)
      Button {
        app.open(TaskRef(hostId: host.id, taskId: taskId))
      } label: {
        HStack(spacing: 2) {
          Text("Open task")
          Image(icon: .chevronRight).font(Typography.icon(14))
        }
        .threadFont(14, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.control)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .frame(maxHeight: .infinity)
    }
    .threadFont(14.5, relativeTo: .subheadline)
    .lineSpacing(1)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var declined: some View {
    answered(icon: .flow, Text("Doing it here, without a workflow"), action: Text("Use it instead")) {
      Task {
        do {
          try await cards.answer(card, .reconsider, session: model.session)
        } catch {
          host.actionError = host.words(for: error)
        }
      }
    }
  }

  private func answered(
    icon: ImageResource, tint: Color? = nil, _ text: Text, action: Text? = nil, run: @escaping () -> Void = {}
  ) -> some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(tint ?? Palette.ink3).frame(
        width: Typography.iconSpace(20))
      text.foregroundStyle(Palette.threadMuted).lineLimit(1)
      Spacer(minLength: 6)
      if let action {
        Button(action: run) {
          action.foregroundStyle(Palette.control).frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!host.state.isConnected)
      }
    }
    .threadFont(14, relativeTo: .subheadline)
    .padding(.leading, 3)
  }
}

/// Start's items in order, ticked off as they finish; one that failed says why, and what comes
/// after it stays gray.
private struct SuggestionProgress: View {
  let items: [KettuKit.WorkflowSuggestion.Progress]

  var body: some View {
    let stopped = items.firstIndex { $0.state == .failed }
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.offset) { index, progress in
        if let text = SuggestionText.progress(progress.item) {
          HStack(alignment: .firstTextBaseline, spacing: 9) {
            mark(progress.state)
            VStack(alignment: .leading, spacing: 2) {
              Group {
                if case .add(_, let version) = progress.item {
                  let note = Text("· version \(version)")
                    .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.threadMuted)
                  Text("\(Text(verbatim: text)) \(note)")
                } else {
                  Text(verbatim: text)
                }
              }
              if progress.state == .failed, let error = progress.error {
                Text(verbatim: error).threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.dangerStrong)
              }
            }
            .foregroundStyle(
              stopped.map { index > $0 } == true
                ? Palette.ink3 : progress.state == .running ? Palette.threadText : Palette.threadInk
            )
            .fixedSize(horizontal: false, vertical: true)
          }
          .threadFont(14.5, relativeTo: .subheadline)
          .padding(.vertical, 5)
        }
      }
    }
    .padding(.top, 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 10)
  }

  @ViewBuilder private func mark(_ state: KettuKit.WorkflowSuggestion.Progress.State) -> some View {
    Group {
      switch state {
      case .done: Image(icon: .check).foregroundStyle(Palette.ok)
      case .failed: Image(icon: .xCircle).foregroundStyle(Palette.dangerStrong)
      case .running: ProgressView().controlSize(.small).tint(Palette.control)
      case .waiting, .unknown: Image(icon: .circle).foregroundStyle(Palette.lineStrong)
      }
    }
    .font(Typography.icon(16))
    .frame(width: Typography.iconSpace(16), height: Typography.iconSpace(16))
    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
  }
}

// MARK: The answers

/// A card's answers: Start (Retry, Add and start) or Save on top, Edit and Do it here or Not now
/// under it, and a line on what Start does. In the dock, or under a card where the session has
/// none.
struct SuggestionAnswers: View {
  let card: KettuKit.WorkflowSuggestion
  let model: SessionModel
  let cards: SuggestionCards
  /// Swaps the dock for the composer, to tell the agent what to change.
  let replyInstead: (() -> Void)?
  var inCard = false
  @State private var busy: KettuKit.WorkflowSuggestion.Reply?
  @State private var error: String?

  private var save: Bool { card.purpose == .save }
  private var starting: Bool { card.answer.isStarting }

  /// The tools Start can't put in place itself.
  private var blocked: [String] {
    guard card.answer.isWaiting, !save else { return [] }
    return card.tools.filter { cards.state(of: $0).blocks }.map(\.title)
  }

  var body: some View {
    VStack(spacing: 0) {
      if let error {
        Text(verbatim: error).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.dangerStrong)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.bottom, 8)
      }
      DockActions {
        Button {
          answer(save ? .save : .start)
        } label: {
          Label {
            primaryTitle
          } icon: {
            if starting || busy == .start || busy == .save {
              ProgressView().controlSize(.small).tint(Palette.primaryInk)
            } else {
              Image(icon: save ? .save : card.answer.isFailed ? .refresh : .play)
            }
          }
        }
        .buttonStyle(inCard ? .card(.primary) : .dock(.primary))
        .tint(Palette.primaryInk)
        .disabled(!blocked.isEmpty)
      } others: {
        if !save, let replyInstead {
          Button("Edit") {
            // The card keeps waiting while the user tells the agent what to change.
            model.focusComposer = true
            replyInstead()
          }
          .buttonStyle(inCard ? .card(.ghost) : .dock(.ghost))
          .tint(Palette.ink)
        }
        Button {
          answer(save ? .notSave : .decline)
        } label: {
          save ? Text("Not now") : Text("Do it here")
        }
        .buttonStyle(inCard ? .card(.secondary) : .dock(.secondary))
        .tint(Palette.ink)
      }
      .disabled(starting || busy != nil || !model.host.state.isConnected)
      if let note {
        note
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(blocked.isEmpty ? Palette.ink3 : Palette.warning)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 20)
          .padding(.top, 8)
      }
    }
  }

  private var primaryTitle: Text {
    if save { return Text("Save") }
    if card.answer.isFailed { return Text("Retry") }
    if case .marketplace = card.source, card.approves { return Text("Add and start") }
    return Text("Start")
  }

  private var note: Text? {
    if starting { return Text("Starting…") }
    if card.answer.isFailed { return Text("What already worked is not done again") }
    if !blocked.isEmpty { return Text("Connect \(TaskWords.list(blocked)) to start") }
    if save { return Text("Saving approves this version") }
    guard card.approves else { return nil }
    if case .draft = card.source { return Text("Starting approves this workflow") }
    return Text("Starting approves this version")
  }

  private func answer(_ reply: KettuKit.WorkflowSuggestion.Reply) {
    busy = reply
    error = nil
    Task {
      defer { busy = nil }
      do {
        try await cards.answer(card, reply, session: model.session)
      } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

/// The card's dock: the workflow and its steps on the head with Reply instead, then the answers.
/// Calm while it starts, when nothing waits for the user.
struct SuggestionDock: View {
  let card: KettuKit.WorkflowSuggestion
  let model: SessionModel
  let cards: SuggestionCards
  let replyInstead: () -> Void

  var body: some View {
    let starting = card.answer.isStarting
    AnswerDock(waiting: !starting) {
      DockHead(icon: .flow) {
        // A long name gives way before its step count.
        HStack(spacing: 0) {
          Text(verbatim: SuggestionText.name(card)).fontWeight(.medium).foregroundStyle(Palette.ink)
          Text(verbatim: " · \(SuggestionText.steps(card))").fixedSize()
        }
      } trail: {
        if !starting {
          Button(action: replyInstead) {
            HStack(spacing: 6) {
              Image(icon: .keyboard).font(Typography.icon(16))
              Text("Reply instead")
            }
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    } content: {
      EmptyView()
    } actions: {
      SuggestionAnswers(card: card, model: model, cards: cards, replyInstead: replyInstead)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Workflow suggestion"))
  }
}

// MARK: Details

/// The card's details: where the workflow comes from, its publisher, what it lets agents do, the
/// pace when the host sends one, who does each step, and its file. The pace and the steps' agents
/// are the agent's choice, which the user changes by telling it.
private struct SuggestionDetails: View {
  let card: KettuKit.WorkflowSuggestion
  let model: SessionModel
  let cards: SuggestionCards
  @State private var file = false
  @Environment(\.putAway) private var putAway

  private var agent: String { model.host.harnessName(card.agentId) }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Details"))
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: "\(SuggestionText.name(card)) · \(SuggestionText.steps(card))")
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
          .padding(.bottom, 4)
        Text(verbatim: SuggestionText.source(card, agent: agent))
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
          .padding(.bottom, 12)
        if case .marketplace(_, let version, let handle, _, let official, let installs) = card.source {
          row(Text("Publisher")) {
            HStack(spacing: 5) {
              if official {
                Image(icon: .badgeCheck).font(Typography.icon(16)).foregroundStyle(Palette.control)
                Text("Tutti official")
              } else {
                Text(verbatim: "@\(handle)")
              }
            }
            Text(
              verbatim: [
                installs.map {
                  $0 == 1 ? String(localized: "1 add") : String(localized: "\(UsageFormat.count($0)) adds")
                },
                String(localized: "version \(version)"),
              ].compactMap(\.self).joined(separator: " · ")
            )
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
          }
        }
        row(Text("Lets agents")) { Text(verbatim: SuggestionText.may(card)) }
        if card.purpose != .save {
          if let pace = card.pace {
            row(Text("Pace")) {
              PaceControl(pace: .constant(pace)).allowsHitTesting(false)
                .accessibilityValue(Text(verbatim: pace.name))
              if let reason = card.paceReason {
                Text(verbatim: reason)
                  .font(Typography.scaled(13.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
                  .padding(.top, 7)
              }
            }
          }
          steps
        }
        link(icon: .sourceCode, Text("View workflow file")) { file = true }
        if card.purpose == .start && card.answer.isWaiting {
          link(icon: .flow, Text("Another way")) {
            putAway()
            Task {
              do {
                try await cards.answer(card, .another, session: model.session)
              } catch {
                model.host.actionError = model.host.words(for: error)
              }
            }
          }
          .disabled(!model.host.state.isConnected)
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    .drawerHeight(.fit, fill: Palette.card)
    .sheet(isPresented: $file) { SuggestionFileSheet(host: model.host, card: card) }
  }

  private func row<Content: View>(_ label: Text, @ViewBuilder content: () -> Content) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      label.foregroundStyle(Palette.ink3).frame(width: 84, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) { content() }
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 10)
    .padding(.horizontal, 4)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  /// Who does each step: the first goes on with this session's agent and model, the user's own
  /// steps are theirs, and the rest are picked when they start.
  private var steps: some View {
    let workflow = card.workflow
    let model = self.model.session.flatMap {
      self.model.host.modelTitle($0.config, provider: $0.provider, agentId: $0.agentId)?.words
    }
    return VStack(alignment: .leading, spacing: 0) {
      Text("Who does each step")
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        HStack(spacing: 10) {
          Text(index + 1, format: .number)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .monospacedDigit()
            .foregroundStyle(Palette.faint)
            .frame(width: 12, alignment: .leading)
          HStack(spacing: 8) {
            Text(verbatim: workflow.shownName(step.id)).foregroundStyle(Palette.ink).lineLimit(1)
            if step.by == .agent && step.youReview {
              Text("You review").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.warning)
            } else if !step.reviewOf.isEmpty {
              Text("Reviews \(TaskWords.list(step.reviewOf.map(workflow.shownName)))")
                .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
          }
          Spacer(minLength: 6)
          HStack(spacing: 6) {
            if step.by == .you {
              Image(icon: .user).font(Typography.icon(14)).foregroundStyle(Palette.warning)
              Text("You")
            } else if index == 0 {
              AgentMark(card.agentId, size: 15)
              Text(verbatim: model ?? agent).lineLimit(1)
              Text("First step").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            } else {
              AutoSpark(size: 14)
              Text("Auto")
            }
          }
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .fixedSize()
        }
        .font(Typography.scaled(15, relativeTo: .callout))
        .padding(.horizontal, 4)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func link(icon: ImageResource, _ title: Text, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.iconInk)
        title.font(Typography.body).foregroundStyle(Palette.ink)
        Spacer(minLength: 4)
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 4)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 6)
  }
}

/// The workflow's file as the card drew it, read from the host when opened.
private struct SuggestionFileSheet: View {
  let host: HostModel
  let card: KettuKit.WorkflowSuggestion
  @State private var text: String?
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Group {
        if let text {
          CodeView(code: CodeLines(text, language: CodeLanguage(path: "workflow.yaml")))
        } else if let failure {
          ContentUnavailableView("Couldn't read the file", image: .alert, description: Text(verbatim: failure))
        } else {
          ProgressView()
        }
      }
      .kettuNavigationTitle(Text(verbatim: SuggestionText.name(card)), ground: Color(.systemBackground))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { SheetCloseButton() }
      }
    }
    .task(id: card.hash) {
      do {
        text = try await host.client.workflowSuggestionFile(card.id)
        failure = nil
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
