import KettuKit
import SwiftUI

// What New session, the thread's workflow cards and the Marketplace share to show a workflow:
// its tile, small tags, Auto's spark, a step's pick, Pace, the steps with who does each, and the
// menu that chooses one.

enum WorkflowInk {
  /// What waits for the person: You review, Needs approval.
  static let amber = TaskInk.amberText
  static let tile = Palette.violet
}

/// A workflow's mark: the flowchart on its kind's tile.
struct WorkflowTile: View {
  var size: CGFloat = 32

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
    Image(icon: .flowchart)
      .font(.system(size: size * 0.5))
      .foregroundStyle(WorkflowInk.tile)
      .frame(width: size, height: size)
      .background(Palette.violetTint, in: shape)
      .accessibilityHidden(true)
  }
}

/// A step's pick as option values, and back.
enum StepPicks {
  /// The option values that start the agent with the pick's model and effort.
  @MainActor static func values(_ pick: StepPick, on host: HostModel) -> [String: ConfigValue] {
    let options = host.agentOptions.first { $0.agentId == pick.agentId }
    var values: [String: ConfigValue] = [:]
    if let model = options?.modelOption, let value = pick.model { values[model.id] = .string(value) }
    if let level = options?.effortOption(for: pick.model), let value = pick.effort { values[level.id] = .string(value) }
    return values
  }

  /// The pick that options stand for: the agent with their model and effort.
  static func of(agentId: String, options: [ConfigOption]) -> StepPick {
    let model = options.first { $0.category == .model && !$0.isBoolean }?.stringValue
    let effort = options.first { $0.category == .thoughtLevel && !$0.isBoolean }?.stringValue
    return StepPick(agentId: agentId, model: model, effort: effort)
  }
}

/// Who does a step, on the capsule at its row's end: Auto's spark, the person, or the agent's
/// mark with its model and effort.
struct StepPickLabel: View {
  enum Who: Equatable {
    case auto
    case you
    case agent(StepPick)
  }

  let who: Who
  let host: HostModel
  var chevron = true

  var body: some View {
    HStack(spacing: 5) {
      switch who {
      case .auto:
        AutoSpark(size: 12)
        Text("Auto").fontWeight(.medium).foregroundStyle(Palette.ink)
      case .you:
        Image(icon: .user).font(Typography.icon(14.5))
        Text("You").fontWeight(.medium).foregroundStyle(Palette.ink)
      case .agent(let pick):
        let names = host.pickNames(pick)
        AgentMark(pick.agentId, size: 14)
        let model = Text(verbatim: names.model ?? host.agentName(pick.agentId)).fontWeight(.medium).foregroundStyle(
          Palette.ink)
        if let effort = names.effort {
          Text("\(model) \(Text(verbatim: effort))").lineLimit(1)
        } else {
          model.lineLimit(1)
        }
      }
      if chevron {
        Image(icon: .upDown).font(Typography.icon(11)).foregroundStyle(
          .tertiary)
      }
    }
    .font(.system(size: 13.5))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 10)
    .frame(height: 30)
    .raised(.control, in: Capsule())
  }
}

/// Quick, Balanced or Thorough: told to every agent that picks who does a step.
struct PaceControl: View {
  @Binding var pace: Pace

  var body: some View {
    Segmented(selection: $pace, options: Array(Pace.allCases), small: true) { Text(verbatim: $0.name) }
      .accessibilityLabel("Pace")
  }
}

extension Pace {
  var name: String {
    switch self {
    case .quick: String(localized: "Quick")
    case .balanced: String(localized: "Balanced")
    case .thorough: String(localized: "Thorough")
    }
  }
}

// MARK: Who does each step

/// How a step's person is chosen, as its row says it.
enum StepSource {
  case first, you, task, pinned, auto

  static func of(_ step: WorkflowStep, index: Int, workflowPins: [String: StepPick], taskPins: [String: StepPick])
    -> StepSource
  {
    if step.by == .you { return .you }
    if index == 0 { return .first }
    if taskPins[step.id] != nil { return .task }
    if workflowPins[step.id] != nil { return .pinned }
    return .auto
  }
}

/// A row per step: its number and name with You review, then how its person is chosen, what it
/// reviews and the hint for whoever picks, and at its end who does it. `first` is who does the
/// first step; the person's steps are not chosen here.
struct StepRows: View {
  let workflow: Workflow
  let workflowPins: [String: StepPick]
  let taskPins: [String: StepPick]
  let host: HostModel
  let first: StepPick?
  /// The first step's person is not chosen here.
  var firstFixed = false
  let choose: (WorkflowStep, Int) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 40) }
        row(step, index: index)
      }
    }
  }

  private func row(_ step: WorkflowStep, index: Int) -> some View {
    let source = StepSource.of(step, index: index, workflowPins: workflowPins, taskPins: taskPins)
    let name = workflow.shownName(step.id)
    // The pick sits beside the name only, so the gray line under it gets the row's whole width.
    return VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 10) {
        Text(index + 1, format: .number).font(.system(size: 13.5)).monospacedDigit().foregroundStyle(.tertiary)
          .frame(width: 16)
        HStack(spacing: 6) {
          Text(verbatim: name).fontWeight(.medium).lineLimit(1)
          if step.youReview && step.by == .agent { TaskChip(text: Text("You review"), tone: .amber) }
        }
        .layoutPriority(1)
        Spacer(minLength: 6)
        if source == .you {
          StepPickLabel(who: .you, host: host, chevron: false)
        } else if source == .first && firstFixed {
          StepPickLabel(who: who(step, source: source), host: host, chevron: false)
        } else {
          Button {
            choose(step, index)
          } label: {
            StepPickLabel(who: who(step, source: source), host: host)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("Who does \(name)"))
        }
      }
      if let note = note(step, source: source) {
        Text(verbatim: note).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
          .padding(.leading, 26).padding(.trailing, 4)
      }
    }
    .font(.system(size: 15))
    .foregroundStyle(Palette.ink)
    .padding(.leading, 14)
    .padding(.trailing, 10)
    .padding(.vertical, 7)
  }

  private func who(_ step: WorkflowStep, source: StepSource) -> StepPickLabel.Who {
    switch source {
    case .first: first.map { .agent($0) } ?? .auto
    case .task: taskPins[step.id].map { .agent($0) } ?? .auto
    case .pinned: workflowPins[step.id].map { .agent($0) } ?? .auto
    case .you: .you
    case .auto: .auto
    }
  }

  /// "First step", "This task · Reviews Build", "Pinned · “Mechanical, the fastest model is enough”".
  private func note(_ step: WorkflowStep, source: StepSource) -> String? {
    var parts: [String] = []
    switch source {
    case .first: parts.append(String(localized: "First step"))
    case .task: parts.append(String(localized: "This task"))
    case .pinned: parts.append(String(localized: "Pinned step", defaultValue: "Pinned"))
    case .you: return String(localized: "Tutti asks you and waits for your answer")
    case .auto: break
    }
    if !step.reviewOf.isEmpty {
      let names = step.reviewOf.map(workflow.shownName).formatted(.list(type: .and))
      parts.append(String(localized: "Reviews \(names)"))
    }
    if let hint = step.hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
      parts.append("\u{201C}\(hint)\u{201D}")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
  }
}

/// The steps in order on one line, wrapping, each with who does it: an agent's mark, Auto's
/// spark, or the person.
struct WhoChain: View {
  let workflow: Workflow
  let workflowPins: [String: StepPick]
  let taskPins: [String: StepPick]
  let firstAgentId: String?

  var body: some View {
    WrapLayout(spacing: 5, lineSpacing: 7) {
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        HStack(spacing: 5) {
          if index > 0 {
            Image(icon: .arrowRight).font(Typography.icon(11.5)).foregroundStyle(.tertiary)
          }
          HStack(spacing: 4) {
            mark(step, index: index)
            Text(verbatim: workflow.shownName(step.id)).foregroundStyle(Palette.ink)
          }
        }
      }
    }
    .font(.system(size: 14))
  }

  @ViewBuilder private func mark(_ step: WorkflowStep, index: Int) -> some View {
    switch StepSource.of(step, index: index, workflowPins: workflowPins, taskPins: taskPins) {
    case .you: Image(icon: .user).font(Typography.icon(13.5)).foregroundStyle(.secondary)
    case .first:
      if let firstAgentId { AgentMark(firstAgentId, size: 13) } else { AutoSpark(size: 11) }
    case .task: AgentMark(taskPins[step.id]?.agentId ?? "", size: 13)
    case .pinned: AgentMark(workflowPins[step.id]?.agentId ?? "", size: 13)
    case .auto: AutoSpark(size: 11)
    }
  }
}

/// Lays its children out in rows, wrapping to the next line when one is full.
struct WrapLayout: Layout {
  var spacing: CGFloat = 6
  var lineSpacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let limit = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    let rowGap = GeometrySafety.nonNegativeFinite(lineSpacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    var widest: CGFloat = 0
    for view in subviews {
      let size = measuredSize(of: view, maxWidth: limit)
      if x > 0 && x + size.width > limit {
        y += line + rowGap
        x = 0
        line = 0
      }
      x += size.width + gap
      widest = max(widest, x - gap)
      line = max(line, size.height)
    }
    let resolvedWidth = proposedWidth.map { min(widest, $0) } ?? widest
    return CGSize(width: resolvedWidth, height: y + line)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let limit = GeometrySafety.nonNegativeFinite(bounds.width)
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    let rowGap = GeometrySafety.nonNegativeFinite(lineSpacing)
    var x = bounds.minX
    var y = bounds.minY
    var line: CGFloat = 0
    for view in subviews {
      let size = measuredSize(of: view, maxWidth: limit)
      if x > bounds.minX && x + size.width > bounds.maxX {
        y += line + rowGap
        x = bounds.minX
        line = 0
      }
      view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + gap
      line = max(line, size.height)
    }
  }

  /// 测量子视图尺寸；当单个子视图的自然宽度超出容器上限时，按可用上限重新约束，避免溢出右边界。
  private func measuredSize(of view: LayoutSubview, maxWidth limit: CGFloat) -> CGSize {
    let raw = view.sizeThatFits(.unspecified)
    let rawWidth = GeometrySafety.nonNegativeFinite(raw.width)
    if limit.isFinite, rawWidth > limit {
      let constrained = view.sizeThatFits(ProposedViewSize(width: limit, height: nil))
      return CGSize(
        width: GeometrySafety.cappedDimension(constrained.width, max: limit),
        height: GeometrySafety.nonNegativeFinite(constrained.height)
      )
    }
    return CGSize(width: rawWidth, height: GeometrySafety.nonNegativeFinite(raw.height))
  }
}
