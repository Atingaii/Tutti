import KettuKit
import Observation
import SwiftUI

extension EnvironmentValues {
  /// The task whose page is right under this screen, so going back to it pops instead of pushing.
  @Entry var taskBelow: String?
}

/// A workflow step's session: which task and step it works for and the task's view, read however
/// the session was opened. The host leaves step sessions out of its lists, so one opened from a
/// notification or a link is found through the tasks.
@Observable
final class StepSessionModel {
  let session: SessionModel
  private(set) var ref: SessionTaskRef?
  private(set) var task: TaskPageModel?

  init(session: SessionModel) {
    self.session = session
  }

  private var host: HostModel { session.host }

  var view: TaskView? { task?.view }

  var summary: TaskSummary? { ref.flatMap { host.tasks[$0.taskId] } ?? view?.summary }

  /// The round its session works on now: the latest that names it, as a resumed one does.
  var round: RoundView? {
    view?.rounds.last { $0.sessionId == session.id } ?? view?.rounds.first { $0.id == ref?.roundId }
  }

  /// Who sent its round back and with what, while the round works.
  var sentBack: SentBack? {
    guard let round, Self.working.contains(round.state) else { return nil }
    return round.sentBack
  }

  private static let working: Set<RoundState> = [.queued, .starting, .working, .picking, .stuck]

  var stepName: String? {
    guard let ref else { return nil }
    if let view { return TaskWords.step(view, ref.stepId) }
    return summary?.steps.first { $0.id == ref.stepId }?.name
  }

  /// Finds the task, then reads and follows it while the page shows.
  func start() async {
    if ref == nil { ref = await find() }
    guard let ref else { return }
    let task = TaskPageModel(host: host, taskId: ref.taskId)
    self.task = task
    await task.start()
  }

  private func find() async -> SessionTaskRef? {
    let id = session.id
    if let ref = host.summary(id)?.task { return ref }
    // The latest round of each step names its session; an earlier one is in its task's sessions.
    let tasks = host.tasks.values.sorted { $0.updatedAt > $1.updatedAt }
    if let task = tasks.first(where: { $0.steps.contains { $0.sessionId == id } }) {
      await host.loadTaskSessions(task.id)
      if let ref = host.summary(id)?.task { return ref }
    }
    let path = session.session?.projectPath
    for task in tasks where path == nil || task.projectPath == path {
      await host.loadTaskSessions(task.id)
      if let ref = host.summary(id)?.task { return ref }
    }
    return nil
  }
}

/// 工作流步骤会话导航栏双行标题：主行为步骤名，副行优先展示任务分支，无分支时兜底展示项目/宿主机。
struct StepTitleLabel: View {
  let title: String
  let branch: String?
  var projectName: String? = nil
  var projectIcon: ProjectIcon? = nil
  var hostName: String? = nil
  var hostInfo: HostInfo? = nil
  /// The plan is drawn over the line under the title, which only holds its room.
  var planBelow = false

  var body: some View {
    VStack(spacing: 1) {
      HStack(spacing: 6) {
        Text(title)
          .font(.headline)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Image(icon: .chevronDown)
          .font(Typography.icon(13))
          .foregroundStyle(.secondary)
          .frame(width: Typography.iconSpace(17), height: Typography.iconSpace(17))
          .background(Palette.selected, in: Circle())
      }
      if planBelow {
        PlanTitleLine.room
      } else if let branch {
        HStack(spacing: 4) {
          Image(icon: .branch).font(Typography.icon(12))
          Text(verbatim: branch).lineLimit(1).truncationMode(.middle)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      } else if projectName != nil || hostName != nil {
        HStack(spacing: 5) {
          if let projectName {
            HStack(spacing: 4) {
              ProjectIconMark(
                icon: projectIcon,
                size: 12,
                fallback: .folder(),
                defaultIconTint: Palette.ink3,
                dynamicType: false
              )
              Text(verbatim: projectName).lineLimit(1).truncationMode(.middle)
            }
          }
          if projectName != nil && hostName != nil {
            Text(verbatim: "·").opacity(0.5).fixedSize()
          }
          if let hostName {
            HStack(spacing: 4) {
              if projectName == nil, let hostInfo {
                HostIcon(hostInfo, size: 11, relativeTo: .caption)
              }
              Text(verbatim: hostName).lineLimit(1)
            }
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(title))
    .accessibilityValue(
      Text(verbatim: branch ?? [projectName, hostName].compactMap(\.self).joined(separator: ", "))
    )
  }
}

/// The crumb under a session's title that leads to its task (`.chip-float`): the task's ring and
/// name, then on a step's session that step's agent, name and round, and on the session the task
/// started from how far it got.
struct StepTaskCapsule: View {
  /// A step session's own step.
  struct Step {
    var agentId: String?
    var name: String
    var round: Int?
  }

  let task: TaskSummary
  var step: Step?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 7) {
        TaskRing(task: task, size: 16, line: 2.4)
        if let step {
          Text(task.title).lineLimit(1)
          Text(verbatim: "\u{203A}").foregroundStyle(Palette.faint)
          if let agentId = step.agentId { AgentMark(agentId, size: 14) }
          Group {
            if let round = step.round {
              Text("\(step.name) · Round \(round)")
            } else {
              Text(verbatim: step.name)
            }
          }
          .lineLimit(1)
          .layoutPriority(1)
        } else {
          Group {
            if let progress = TaskWords.progress(task) {
              Text(verbatim: "\(task.title) · \(progress)")
            } else {
              Text(verbatim: task.title)
            }
          }
          .lineLimit(1)
          Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint).padding(.leading, -2)
        }
      }
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink)
      .padding(.horizontal, 12)
      .frame(minHeight: 34)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .kettuGlass(in: Capsule(), interactive: true)
    .padding(.horizontal, 16)
    .accessibilityLabel(step == nil ? Text("Open \(task.title)") : Text("Back to \(task.title)"))
  }
}

/// On top of a step's thread while its round works: who sent it back, with what, and how often it
/// may still be.
struct StepSentBackNote: View {
  let step: StepSessionModel

  var body: some View {
    if let view = step.view, let sent = step.sentBack { note(view, sent) }
  }

  /// A string that agrees with its number, as a `Text` would make it.
  private static func inflected(_ resource: LocalizedStringResource) -> String {
    String(AttributedString(localized: resource).characters)
  }

  private func note(_ view: TaskView, _ sent: SentBack) -> some View {
    let left = sent.limit - sent.count
    var facts: [String] = []
    if !sent.comments.isEmpty {
      // A step that sends back lists problems; the person's are comments on what was handed in.
      facts.append(
        sent.by == "person"
          ? Self.inflected("^[\(sent.comments.count) comment](inflect: true)")
          : Self.inflected("^[\(sent.comments.count) problem](inflect: true)"))
    }
    facts.append(
      left > 0
        ? Self.inflected("^[Can be sent back \(left) more time](inflect: true)")
        : String(localized: "The last time it can be sent back"))
    return VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 7) {
        Image(icon: .reply).font(Typography.icon(16))
        Text(
          sent.by == "person"
            ? String(localized: "Sent back by you")
            : String(localized: "Sent back by \(TaskWords.step(view, sent.stepId))")
        )
        .fontWeight(.medium)
      }
      .foregroundStyle(Palette.threadInk)
      Text(facts.joined(separator: " · "))
        .threadFont(12.5, relativeTo: .caption)
        .foregroundStyle(Palette.threadMuted)
        .padding(.leading, 23)
      VStack(alignment: .leading, spacing: 2) {
        if let note = sent.note?.noteValue { Text(TaskText.inline(note)).padding(.leading, 23) }
        ForEach(Array(sent.comments.enumerated()), id: \.offset) { index, comment in
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "\(index + 1).").monospacedDigit()
            Text(TaskText.inline(comment))
          }
          .padding(.leading, 23)
        }
      }
      .foregroundStyle(Palette.threadText)
      .lineSpacing(2)
      .padding(.top, 6)
      .textSelection(.enabled)
    }
    .threadFont(14, relativeTo: .callout)
    .padding(.horizontal, 13)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}
