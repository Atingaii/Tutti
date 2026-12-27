import KettuKit
import SwiftUI

/// Where a task stands, as the lists group them.
enum TaskStand: CaseIterable {
  case needsYou, running, stopped, finished
}

/// A task as a line of a list: where it stands, and what its second line says.
@MainActor
struct TaskLine: Identifiable {
  let host: HostModel
  let task: TaskSummary
  /// The whole task, once read, which names its step in the interface's language and what stopped it.
  let view: TaskView?

  var id: String { "\(host.id)/\(task.id)" }

  /// The step a task cannot go on with by itself, and why.
  private var stop: (stepId: String, words: String, canRetry: Bool)? {
    for need in view?.needs ?? [] {
      switch need {
      case .blocked(let stepId, let reason):
        guard case .limit(let agentId, let resetsAt) = reason else {
          return (stepId, TaskWords.blocked(reason, host: host), false)
        }
        let over = resetsAt.map { $0 <= Date.now.timeIntervalSince1970 * 1000 } ?? false
        return (stepId, String(localized: "\(host.agentName(agentId)) hit its limit in step \(number(stepId))"), over)
      case .stuck(let stepId, _, let reason, _):
        return (stepId, TaskWords.stuckTitle(reason, step: name(stepId)), true)
      case .endMerge(let stepId, _, _):
        return (stepId, String(localized: "Its branches didn't merge"), true)
      default: continue
      }
    }
    if task.error, let step = task.steps.first(where: { $0.state == .error }) {
      return (step.id, String(localized: "\(name(step.id)) is stuck"), false)
    }
    return nil
  }

  var stand: TaskStand {
    guard task.status == .running else { return .finished }
    if stop != nil { return .stopped }
    return task.needsYou ? .needsYou : .running
  }

  /// "Ship a feature · step 4 of 6, Build", what stopped it, or how it ended.
  var note: String {
    if let stop { return stop.words }
    let workflow = TaskWords.workflow(view, task)
    switch task.status {
    case .cancelled: return String(localized: "You cancelled it")
    case .dropped: return String(localized: "\(workflow) · not worth doing")
    case .done:
      guard let pr = pullRequest else { return workflow }
      return pr.state == "merged"
        ? String(localized: "\(workflow) · #\(String(pr.number)) merged") : "\(workflow) · #\(pr.number)"
    case .running, .unknown:
      guard let at = task.at else { return workflow }
      let what = task.needsYou ? String(localized: "your look") : current ?? ""
      return what.isEmpty
        ? String(localized: "\(workflow) · step \(at) of \(task.steps.count)")
        : String(localized: "\(workflow) · step \(at) of \(task.steps.count), \(what)")
    }
  }

  private var current: String? {
    let step =
      task.steps.first { $0.state == .running || $0.state == .needsYou } ?? task.steps.first { $0.state == .waiting }
    return step.map { name($0.id) }
  }

  private func name(_ stepId: String) -> String {
    view.map { TaskWords.step($0, stepId) } ?? task.steps.first { $0.id == stepId }?.name ?? stepId
  }

  private func number(_ stepId: String) -> Int {
    (task.steps.firstIndex { $0.id == stepId } ?? 0) + 1
  }

  /// The pull request its steps' sessions opened, the latest step's first.
  private var pullRequest: PullRequestRef? {
    task.startedSteps.reversed().lazy.compactMap { $0.sessionId.flatMap { host.summaries[$0]?.pr } }.first
  }

  /// Running, waiting, or how and when it ended: "Done, Dec 18".
  var ended: Text {
    let day = Date(timeIntervalSince1970: task.updatedAt / 1000).formatted(.dateTime.month(.abbreviated).day())
    return switch task.status {
    case .done: Text("Done, \(day)")
    case .cancelled: Text("Cancelled, \(day)")
    case .dropped: Text("Dropped, \(day)")
    case .running, .unknown:
      switch stand {
      case .needsYou: Text("Needs you").foregroundStyle(Palette.att)
      case .stopped: Text("Stopped").foregroundStyle(Palette.danger)
      default: Text("Running")
      }
    }
  }

  /// How long it has run, "12 min".
  func ran(_ now: Date) -> Text {
    let minutes = max(0, Int(now.timeIntervalSince1970 - task.createdAt / 1000)) / 60
    if minutes < 60 { return Text("\(minutes) min") }
    return minutes < 1440 ? Text("\(minutes / 60) h") : Text("\(minutes / 1440) d")
  }

  /// Goes on with the step that stopped: tried again where that is all it takes, else its task
  /// opens on what to choose.
  func carryOn(_ app: AppModel) {
    guard let stop, stop.canRetry, host.state.isConnected else {
      app.open(TaskRef(hostId: host.id, taskId: task.id))
      return
    }
    let (host, taskId) = (host, task.id)
    Task {
      do {
        _ = try await host.client.retryStep(taskId: taskId, stepId: stop.stepId, note: nil)
      } catch {
        app.open(TaskRef(hostId: host.id, taskId: taskId))
      }
    }
  }

  /// Every computer's tasks that are not archived, newest first within where they stand.
  static func all(_ app: AppModel, on hosts: [HostModel], project: String? = nil) -> [TaskLine] {
    var lines: [TaskLine] = []
    for host in hosts {
      for task in host.tasks.values where task.archivedAt == nil {
        if let project, task.projectPath != project { continue }
        lines.append(TaskLine(host: host, task: task, view: app.requests.views.view(host, task.id)))
      }
    }
    return lines.sorted { a, b in
      if a.task.updatedAt != b.task.updatedAt { return a.task.updatedAt > b.task.updatedAt }
      return a.id < b.id
    }
  }
}

/// A workflow task's row on Library and Workflow tasks: a tap opens it, a long press holds what
/// else can be done.
struct TaskListRow: View {
  let line: TaskLine
  /// Names the computer, where the list holds several.
  var naming = false
  @Environment(AppModel.self) private var app

  var body: some View {
    let stand = line.stand
    HomeTaskRow(host: line.host, task: line.task, swipes: false, holdsButtons: stand == .stopped) {
      DeskRow(Text(verbatim: line.task.title), icon: icon(stand), note: note, noteLines: 2) { trail(stand) }
    }
    .buttonStyle(DeskPressStyle())
    .opacity(line.host.isOffline ? 0.5 : 1)
  }

  private var note: Text {
    naming ? Text(verbatim: "\(line.note) · \(line.host.displayName)") : Text(verbatim: line.note)
  }

  private func icon(_ stand: TaskStand) -> ImageResource {
    guard stand == .finished else { return .flow }
    return line.task.status == .done ? .checkCircle : .xCircle
  }

  @ViewBuilder private func trail(_ stand: TaskStand) -> some View {
    switch stand {
    case .needsYou:
      HStack(spacing: 8) {
        Pill("Look", tone: .fox)
        DeskChevron()
      }
    case .running:
      TimelineView(.periodic(from: .now, by: 30)) { context in
        DeskChevron(value: line.ran(line.host.clock.hostTime(context.date)))
      }
    case .stopped:
      Button("Continue") { line.carryOn(app) }.buttonStyle(.secondary(.small)).fixedSize()
    case .finished:
      DeskChevron(value: Text(verbatim: TaskWords.day(line.task.endedAt ?? line.task.updatedAt)))
    }
  }
}
