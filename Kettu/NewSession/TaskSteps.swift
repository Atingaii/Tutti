import KettuKit
import SwiftUI

/// A step whose person is being chosen, for the picker sheet.
struct StepChoice: Identifiable {
  let step: WorkflowStep
  let index: Int

  var id: String { step.id }
}

/// New session's "Who does each step" once a workflow is chosen, in the greeting's place: where
/// the task works, Pace, a row per step and the way to the workflow's page, where steps are pinned
/// for every task. Picks made here count for this task only.
struct TaskSteps: View {
  let entry: WorkflowEntry
  let workflow: Workflow
  let host: HostModel
  /// What the task's worktree is cut from; nil outside Git.
  let base: String?
  @Binding var pace: Pace
  let taskPins: [String: StepPick]
  /// Who does the first step: the agent and options the page shows.
  let first: StepPick?
  /// What keeps the task from starting, under the steps.
  let notes: [String]
  /// Whether to show the top worktree sentence (already shown in New session's Project card).
  var showIntro = true
  let choose: (StepChoice) -> Void
  let pinEvery: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if showIntro {
        Group {
          if let base {
            Text(
              "Each step runs in its own session, on a new branch cut from \(Text(verbatim: base).foregroundStyle(Palette.ink))."
            )
          } else {
            Text("Each step runs in its own session.")
          }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 24)
        .padding(.top, 6)
      }
      VStack(alignment: .leading, spacing: 10) {
        Text("Who does each step").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
        Text("Auto is picked by the agent that hands off to the step.")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.top, -6)
        HStack(spacing: 10) {
          Text("Pace").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
          PaceControl(pace: $pace)
        }
        .padding(.top, 2)
        StepRows(
          workflow: workflow, workflowPins: entry.pins, taskPins: taskPins, host: host, first: first
        ) { step, index in
          choose(StepChoice(step: step, index: index))
        }
        .hairlineCard()
        .padding(.top, 2)
        HStack(alignment: .firstTextBaseline) {
          Text("Picks here count for this task only.").foregroundStyle(.secondary)
          Spacer(minLength: 6)
          Button("Pin for every task", action: pinEvery)
            .foregroundStyle(Palette.control)
            .buttonStyle(.plain)
        }
        .font(.footnote)
        .padding(.horizontal, 4)
        ForEach(notes, id: \.self) { note in
          Text(verbatim: note).font(.footnote).foregroundStyle(Palette.att).padding(.horizontal, 4)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
    }
  }
}

/// The Workflow chip in the composer, in the mode's place: the workflow's mark and name, which
/// opens the Workflow menu.
struct WorkflowChipLabel: View {
  let name: String

  var body: some View {
    HStack(spacing: 5) {
      Image(icon: .flowchart).font(Typography.icon(15.5))
      Text(verbatim: name).fontWeight(.medium).lineLimit(1)
      Image(icon: .upDown).font(Typography.icon(13))
        .foregroundStyle(.tertiary)
    }
    .foregroundStyle(Palette.ink)
  }
}

/// The workflow chosen for each project, kept on this device as the desktop keeps it, so New
/// session in a project starts as it was left; a project not listed starts as Chat.
struct WorkflowChoice {
  private static let key = "workflowChoice"
  private var chosen: [String: String] = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]

  private static func key(host: String, project: String) -> String { "\(host)\n\(project)" }

  func chosen(host: String, project: String) -> String? { chosen[Self.key(host: host, project: project)] }

  mutating func choose(_ workflowId: String?, host: String, project: String) {
    chosen[Self.key(host: host, project: project)] = workflowId
    UserDefaults.standard.set(chosen, forKey: Self.key)
  }
}

extension AppModel {
  /// Opens the task New session started, in place of New session itself.
  func openStarted(_ task: TaskRef) {
    if regular {
      newSession = nil
      open(task)
    } else {
      var path = paths[.sessions] ?? []
      if !path.isEmpty { path.removeLast() }
      path.append(.task(task))
      paths[.sessions] = path
    }
  }
}
