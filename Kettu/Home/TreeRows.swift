import KettuKit
import SwiftUI

// Home's tree: what hangs under a parent, on a line from the parent's mark, folded away or open.

/// Where the tree's parts sit across a row: the parent's mark and the children's.
private enum TreeMetrics {
  /// The parent's rail, under the middle of its mark.
  static let rail: CGFloat = 38
  /// A first-level child starts where the parent's title does.
  static let indent: CGFloat = 64
  /// How much further in the second level starts.
  static let step: CGFloat = 31
  static let mark: CGFloat = 22
  /// Where a child's arm meets its mark, from the child's top.
  static let armY: CGFloat = 5 + mark / 2
  /// The parent's mark ends this far below its row's top.
  static let parentMarkBottom: CGFloat = 9 + 1 + 28
}

private let treeLine = Palette.lineStrong

extension View {
  /// The chevron in a parent's left margin, before its mark: right while what hangs under it is
  /// folded away, down while it hangs open. The margin and the mark are its target; a tap
  /// anywhere else on the row opens the parent.
  func foldChevron(open: Bool?, toggle: @escaping () -> Void) -> some View {
    overlay(alignment: .topLeading) {
      if let open {
        Button(action: toggle) {
          Image(icon: .chevronRight)
            .font(Typography.icon(12))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: 22, height: 30)
            .padding(.leading, 1)
            .padding(.top, 9)
            .frame(width: 52, height: 48, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? Text("Collapse") : Text("Expand"))
        .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
      }
    }
  }

  /// The start of the tree line under an open parent's mark, down to its row's end.
  func treeStub(_ shown: Bool) -> some View {
    background(alignment: .topLeading) {
      if shown {
        GeometryReader { geo in
          Path { p in
            p.move(to: CGPoint(x: TreeMetrics.rail, y: TreeMetrics.parentMarkBottom + 2))
            p.addLine(to: CGPoint(x: TreeMetrics.rail, y: geo.size.height))
          }
          .stroke(treeLine, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        .accessibilityHidden(true)
      }
    }
  }
}

/// What hangs under an open parent, rendered directly as one list row without fold-height or
/// blur-rise animations.
struct TreeKidsRow: View {
  let node: HomeNode
  let views: TaskViews
  let runs: RunLines

  private var dustKey: String {
    switch node.kind {
    case .session(let summary): DustKey.session(hostId: node.host.id, sessionId: summary.id)
    case .task(let task): DustKey.task(hostId: node.host.id, taskId: task.id)
    }
  }

  var body: some View {
    let children = node.children
    let view = node.task.flatMap { views.view(node.host, $0.id) }
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
        TreeChildRow(
          node: node, child: child, place: TreePlace(children, index),
          view: view, runs: runs
        )
      }
    }
    .padding(.bottom, 6)
    .dustAnchor(key: dustKey, part: .children, background: Palette.app)
  }
}

/// Where a child sits on the tree line, for the parts of the line it draws.
struct TreePlace {
  let level: Int
  let first: Bool
  let last: Bool
  /// For a second-level child: whether the first-level child it hangs from is the last one.
  let outerLast: Bool

  init(_ children: [HomeChild], _ index: Int) {
    let child = children[index]
    level = child.level
    let after = children[(index + 1)...]
    if child.level == 1 {
      first = !children[..<index].contains { $0.level == 1 }
      last = !after.contains { $0.level == 1 }
      outerLast = true
    } else {
      first = index == 0 || children[index - 1].level == 1
      last = after.first?.level != 2
      outerLast = !after.contains { $0.level == 1 }
    }
  }
}

/// A child under its parent, a size smaller and on one line: its agent's mark, its title, and at
/// the end only its own state. Its requests are answered on Needs you's card.
struct TreeChildRow: View {
  let node: HomeNode
  let child: HomeChild
  let place: TreePlace
  let view: TaskView?
  let runs: RunLines
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout

  private var host: HostModel { node.host }
  private var lead: CGFloat { TreeMetrics.indent + CGFloat(place.level - 1) * TreeMetrics.step }
  private var live: Bool { child.running || child.waits }

  var body: some View {
    Button(action: open) { content }
      .buttonStyle(RowPressStyle())
      .background(alignment: .topLeading) { lines }
  }

  private var content: some View {
    HStack(alignment: .top, spacing: 9) {
      Bubble(size: TreeMetrics.mark) { mark }
        .overlay(alignment: .topTrailing) {
          // Its request is answered in Needs you's card; the row keeps the orange mark.
          if child.waits || needsYouStep { AskDot(size: 7).offset(x: 2, y: -2) }
        }
        .overlay(alignment: .bottomTrailing) {
          // The parent's typing badge, a size down with the mark.
          if isRunning { TypingBadge(live: host.state.isConnected).scaleEffect(0.85).offset(x: 7, y: 4) }
        }
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .center, spacing: 6) {
          title
            .font(.system(size: 15, weight: live ? .medium : .regular))
            .foregroundStyle(live ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.ink.opacity(0.86)))
            .lineLimit(1)
          if child.startedHere {
            Text("Started here")
              .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Palette.subtle, in: Capsule())
              .fixedSize()
          }
          if let round {
            Text(round)
              .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Palette.subtle, in: Capsule())
              .fixedSize()
          }
          if !child.subagents.isEmpty {
            SubagentBadge(host: host, subagents: child.subagents).fixedSize()
          }
          Spacer(minLength: 4)
          TimelineView(.periodic(from: .now, by: child.running ? 1 : 60)) { context in
            trailing(at: context.date)
          }
        }
        .frame(minHeight: TreeMetrics.mark)
      }
    }
    .padding(.leading, lead)
    .padding(.trailing, 24)
    .padding(.vertical, 5)
    .frame(maxWidth: .infinity, alignment: .leading)
    .opacity(host.isOffline ? 0.45 : 1)
  }

  @ViewBuilder private var mark: some View {
    if child.startedHere {
      Image(icon: .chat).font(Typography.icon(13)).foregroundStyle(.secondary)
    } else if let agentId = child.agentId {
      AgentMark(agentId, size: AgentMark.harness(agentId) == "codex" ? 13.5 : 12.5)
    } else {
      Image(icon: .user).font(Typography.icon(13.5)).foregroundStyle(.secondary)
    }
  }

  private var title: Text {
    switch child.kind {
    case .session(let summary):
      return child.startedHere && summary.title == nil ? Text("Started here") : Text(verbatim: summary.shownTitle)
    case .step(let step, _):
      return Text(verbatim: view?.workflow.stepName(step.id, locale: TaskWords.locale) ?? step.name)
    }
  }

  /// A step that waits for the user on the task itself keeps the orange mark the task's row gives
  /// up while open.
  private var needsYouStep: Bool {
    if case .needsYou = state { true } else { false }
  }

  private var round: LocalizedStringKey? {
    guard case .step(let step, _) = child.kind, step.rounds > 1 else { return nil }
    return "Round \(step.rounds)"
  }

  // MARK: State

  private enum State {
    case asks(since: Double)
    case running(since: Double?)
    case done(took: Double?)
    case failed
    case waiting
    /// A step that waits for the user on the task's own row: a review, their turn, a block.
    case needsYou(Text)
  }

  private var state: State {
    switch child.kind {
    case .session(let summary):
      if summary.waits { return .asks(since: summary.updatedAt) }
      if summary.attention == .error || summary.status == .failed { return .failed }
      if summary.status.isRunning || summary.status == .starting {
        let started = runs.line(host, summary)?.startedAt ?? (summary.origin == .subagent ? summary.createdAt : nil)
        return .running(since: started)
      }
      return .done(took: summary.updatedAt - summary.createdAt)
    case .step(let step, let session):
      let latest = view?.rounds.last { $0.stepId == step.id }
      if session?.waits == true || latest?.asking == true { return .asks(since: session?.updatedAt ?? node.updatedAt) }
      switch step.state {
      case .running: return .running(since: latest?.startedAt ?? step.startedAt)
      case .done: return .done(took: stepTime(step))
      case .error: return .failed
      case .needsYou: return .needsYou(need(step))
      default: return .waiting
      }
    }
  }

  /// How long a step's rounds worked, all of them when the task's view is read.
  private func stepTime(_ step: TaskStepSummary) -> Double? {
    if let rounds = view?.rounds.filter({ $0.stepId == step.id }), !rounds.isEmpty {
      return rounds.reduce(0) { sum, round in
        guard let start = round.startedAt, let end = round.endedAt else { return sum }
        return sum + (end - start)
      }
    }
    guard let start = step.startedAt, let end = step.endedAt else { return nil }
    return end - start
  }

  private func need(_ step: TaskStepSummary) -> Text {
    let need = view?.needs.last { $0.stepId == step.id }
    switch need {
    case .review: return Text("Your review")
    case .person: return Text("Your turn")
    case .blocked: return Text("Can't start")
    default: return Text("Needs you")
    }
  }

  @ViewBuilder private func trailing(at now: Date) -> some View {
    HStack(spacing: 5) {
      switch state {
      case .asks:
        Text("Waiting")
      case .running(let since):
        if let since { Text(verbatim: Elapsed.text(now.timeIntervalSince1970 - since / 1000)).monospacedDigit() }
      case .done(let took):
        if child.startedHere, let summary = child.session {
          // The conversation carries on beside the task, so its row says when it was last active.
          Text(verbatim: RelativeTime.clock(summary.updatedAt)).monospacedDigit()
        } else {
          Image(icon: .check).font(Typography.icon(12.5))
          if let took { Text(verbatim: Elapsed.text(took / 1000)).monospacedDigit() }
        }
      case .failed:
        Image(icon: .alertCircle).font(Typography.icon(13.5))
        Text("Failed")
      case .waiting:
        Image(icon: .timer).font(Typography.icon(13)).foregroundStyle(.tertiary)
        Text("Waiting")
      case .needsYou(let text):
        text
      }
    }
    .font(.system(size: 13))
    .foregroundStyle(stateColor)
    .fixedSize()
  }

  /// The state word's color, as the desktop's tree colors it.
  private var stateColor: Color {
    switch state {
    case .asks: Palette.att
    case .needsYou: Palette.warning
    case .done: child.startedHere ? Palette.ink3 : Palette.success
    case .failed: Palette.dangerStrong
    default: Palette.ink3
    }
  }

  private var isRunning: Bool {
    if case .running = state { true } else { false }
  }

  private func open() {
    if let sessionId = child.sessionId {
      app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: inSplitLayout || app.regular)
    } else if let task = node.task {
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    }
  }

  private func openSubagent(_ agent: SessionSummary) {
    app.open(SessionRef(hostId: host.id, sessionId: agent.id), regular: inSplitLayout || app.regular)
  }

  /// The tree line: the parent's rail down the left with a short arm to this child's mark, which
  /// stops at the arm on the last child; a second-level child hangs from its first-level one's mark.
  private var lines: some View {
    GeometryReader { geo in
      let armY = TreeMetrics.armY
      Path { p in
        let outer = TreeMetrics.rail
        if place.level == 1 {
          p.move(to: CGPoint(x: outer, y: 0))
          p.addLine(to: CGPoint(x: outer, y: place.last ? armY : geo.size.height))
          p.move(to: CGPoint(x: outer, y: armY))
          p.addLine(to: CGPoint(x: lead - 4, y: armY))
        } else {
          let inner = TreeMetrics.indent + TreeMetrics.mark / 2
          if !place.outerLast {
            p.move(to: CGPoint(x: outer, y: 0))
            p.addLine(to: CGPoint(x: outer, y: geo.size.height))
          }
          p.move(to: CGPoint(x: inner, y: place.first ? -5 : 0))
          p.addLine(to: CGPoint(x: inner, y: place.last ? armY : geo.size.height))
          p.move(to: CGPoint(x: inner, y: armY))
          p.addLine(to: CGPoint(x: lead - 4, y: armY))
        }
      }
      .stroke(treeLine, style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }
    .accessibilityHidden(true)
  }
}
