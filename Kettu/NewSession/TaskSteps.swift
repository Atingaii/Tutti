import KettuKit
import SwiftUI

/// A step whose person is being chosen, for the picker sheet.
struct StepChoice: Identifiable {
  let step: WorkflowStep
  let index: Int

  var id: String { step.id }
}

/// What the workflow chosen will do, step by step, in the greeting's place: each step's name, where
/// it waits for the user, and who does it. A tap on that changes it for this task only.
struct TaskSteps: View {
  let entry: WorkflowEntry
  let workflow: Workflow
  let host: HostModel
  let taskPins: [String: StepPick]
  /// Who does the first step: the agent and options the page shows.
  let first: StepPick?
  /// What keeps the task from starting, under the steps.
  let notes: [String]
  let choose: (StepChoice) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PlainHead(Text("\(entry.shownName) · ^[\(workflow.steps.count) step](inflect: true)"))
      ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
        row(step, index: index)
      }
      ForEach(notes, id: \.self) { note in
        Text(verbatim: note).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.att)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 16)
          .padding(.top, 8)
      }
    }
  }

  private func row(_ step: WorkflowStep, index: Int) -> some View {
    let name = workflow.shownName(step.id)
    return HStack(spacing: 10) {
      Text(index + 1, format: .number).font(Typography.scaled(13, relativeTo: .footnote)).monospacedDigit()
        .foregroundStyle(Palette.ink3)
        .frame(width: 18)
      Text(verbatim: name).font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
        .lineLimit(1)
        .layoutPriority(1)
      if step.by == .you {
        tag(Text("Waits for you"))
      } else if step.youReview {
        tag(Text("You approve"))
      }
      Spacer(minLength: 6)
      if step.by == .you {
        who(step, index: index)
      } else {
        Button {
          choose(StepChoice(step: step, index: index))
        } label: {
          who(step, index: index).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Who does \(name)"))
      }
    }
    .frame(minHeight: 44)
    .padding(.horizontal, 16)
  }

  private func tag(_ text: Text) -> some View {
    text.font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.att).lineLimit(1).fixedSize()
  }

  private func who(_ step: WorkflowStep, index: Int) -> some View {
    let pick: StepPick? =
      switch StepSource.of(step, index: index, workflowPins: entry.pins, taskPins: taskPins) {
      case .first: first
      case .task: taskPins[step.id]
      case .pinned: entry.pins[step.id]
      case .you, .auto: nil
      }
    return HStack(spacing: 5) {
      if step.by == .you {
        Image(icon: .user).font(Typography.icon(13))
        Text("You")
      } else if let pick {
        AgentMark(pick.agentId, size: 13)
        ModelName(model: host.pickNames(pick).model ?? ModelTitle(name: host.agentName(pick.agentId)))
      } else {
        Image(icon: .sparkles).font(Typography.icon(13))
        // A review goes to someone other than who did the work.
        if step.reviewOf.isEmpty { Text("Auto") } else { Text("Another agent") }
      }
      if step.by != .you { Image(icon: .upDown).font(Typography.icon(11)).foregroundStyle(Palette.faint) }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
    .lineLimit(1)
  }
}

extension AppModel {
  /// Opens the task New session started, in place of New session itself.
  func openStarted(_ task: TaskRef) {
    var path = paths[.home] ?? []
    if !path.isEmpty { path.removeLast() }
    path.append(.task(task))
    paths[.home] = path
  }
}
