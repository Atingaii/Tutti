import KettuKit
import SwiftUI

/// What a task's page says about it in words, as the desktop's task model says it: names in the
/// language shown, who picked whom, why a step is stuck or cannot start, and where an outcome leads.
enum TaskWords {
  /// When a task ended, at its row's end: the time today, else the date.
  static func day(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    return Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// The workflow's locale key for the language shown, as the desktop's i18n names it.
  static var locale: String? {
    let code = ShownLanguage.code ?? Bundle.main.preferredLocalizations.first
    return code?.hasPrefix("zh") == true ? "zh-CN" : code
  }

  static func step(_ view: TaskView, _ stepId: String) -> String {
    view.workflow.stepName(stepId, locale: locale)
  }

  static func workflow(_ view: TaskView?, _ task: TaskSummary) -> String {
    view.map { $0.workflow.text(locale: locale).name } ?? task.workflowName
  }

  /// "2/6" while it runs, else how it ended.
  static func progress(_ task: TaskSummary) -> String? {
    guard task.status == .running else { return ended(task.status) }
    return task.at.map { "\($0)/\(task.steps.count)" }
  }

  static func ended(_ status: TaskStatus) -> String {
    switch status {
    case .done: String(localized: "Done")
    case .dropped: String(localized: "Not worth doing")
    case .cancelled: String(localized: "Cancelled")
    case .running, .unknown: String(localized: "Running")
    }
  }

  /// Names as one phrase, "Design and Plan".
  static func list(_ names: [String]) -> String {
    names.formatted(.list(type: .and).locale(ShownLanguage.locale))
  }

  /// How a round's agent was chosen, in a few words.
  static func pickedBy(_ pickedBy: PickedBy, _ view: TaskView) -> String {
    switch pickedBy {
    case .first: return String(localized: "First step")
    case .taskPin: return String(localized: "Pinned for this task")
    case .workflowPin: return String(localized: "Pinned on this workflow")
    case .agent(let stepId, _, _): return String(localized: "Picked by \(step(view, stepId))")
    case .previous(let roundId):
      guard let round = view.rounds.first(where: { $0.id == roundId }) else {
        return String(localized: "Same as before")
      }
      return String(localized: "Same as round \(round.n)")
    case .person: return String(localized: "You")
    case .unknown: return ""
    }
  }

  /// The steps whose arrows forward lead to `stepId`.
  private static func before(_ view: TaskView, _ stepId: String) -> [WorkflowStep] {
    let workflow = view.workflow
    let at = workflow.stepIndex(stepId) ?? 0
    return workflow.steps.filter { step in
      (workflow.stepIndex(step.id) ?? 0) < at && step.outcomes.contains { $0.to.contains(stepId) }
    }
  }

  /// Who will pick a step's agent before it starts: the step whose arrow leads to it, past a
  /// person's step the agent's before that; at a join, the last branch to finish.
  static func whoPicks(_ view: TaskView, _ stepId: String) -> String {
    guard let target = view.workflow.steps.first(where: { $0.id == stepId }) else { return "" }
    if target.by == .you { return String(localized: "You") }
    if view.pins[stepId] != nil { return String(localized: "Pinned for this task") }
    var from = before(view, stepId)
    var seen: Set<String> = []
    while from.count == 1, from[0].by == .you, seen.insert(from[0].id).inserted {
      from = before(view, from[0].id)
    }
    if view.workflow.stepIndex(stepId) == 0 || from.isEmpty { return String(localized: "First step") }
    if from.count > 1 { return String(localized: "Picked at the join") }
    return String(localized: "\(step(view, from[0].id)) picks")
  }

  /// Under Auto in the picker: who picks, and when.
  static func autoNote(_ view: TaskView, _ stepId: String) -> String {
    var from = before(view, stepId)
    var seen: Set<String> = []
    while from.count == 1, from[0].by == .you, seen.insert(from[0].id).inserted {
      from = before(view, from[0].id)
    }
    let name = step(view, stepId)
    if from.count == 1 { return String(localized: "\(step(view, from[0].id)) picks when \(name) starts") }
    return String(localized: "The agent that hands off to it picks when \(name) starts")
  }

  /// A round's agent and model, "Claude Code · Opus 5.5".
  static func who(_ round: RoundView, host: HostModel) -> String {
    round.by.map { host.pickLine($0, withAgent: true) } ?? String(localized: "You")
  }

  /// How long a round took, "9 min", for a card.
  static func took(_ round: RoundView, now: Date = .now) -> String? {
    guard let started = round.startedAt else { return nil }
    let end = round.endedAt ?? now.timeIntervalSince1970 * 1000
    let seconds = max(0, (end - started) / 1000)
    if seconds < 60 { return Duration.seconds(seconds.rounded(.down)).formatted(.units(width: .abbreviated)) }
    return Duration.seconds(seconds).formatted(
      .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
  }

  /// How long, as short as a node of the chart needs: "6m", "2h".
  static func short(_ round: RoundView, now: Date = .now) -> String? {
    guard let started = round.startedAt else { return nil }
    let seconds = max(0, ((round.endedAt ?? now.timeIntervalSince1970 * 1000) - started) / 1000)
    if seconds < 60 { return Duration.seconds(seconds.rounded(.down)).formatted(.units(width: .narrow)) }
    return Duration.seconds(seconds).formatted(
      .units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 1))
  }

  /// Where an outcome of `stepId` leads: "Goes to Fix", "Back to Reproduce · 0 of 3", "Ends the
  /// task as Dropped".
  static func leads(_ view: TaskView, from stepId: String, _ outcome: WorkflowOutcome) -> String {
    if let end = outcome.end {
      return end == .dropped
        ? String(localized: "Ends the task as Not worth doing") : String(localized: "Ends the task as Done")
    }
    let names = list(outcome.to.map { step(view, $0) })
    guard view.workflow.isBack(from: stepId, outcome) else { return String(localized: "Goes to \(names)") }
    let taken = view.arrows.first { $0.from == stepId && $0.outcome == outcome.name }?.taken ?? 0
    let limit = outcome.limit ?? view.workflow.sendBackLimit
    return String(localized: "Back to \(names) · \(taken) of \(limit)")
  }

  /// The steps an approval goes on to, for its button; nil when it ends the task.
  static func nextAfter(_ view: TaskView, _ round: RoundView) -> String? {
    let step = view.workflow.steps.first { $0.id == round.stepId }
    guard let outcome = step?.outcomes.first(where: { $0.name == round.outcome }) ?? step?.outcomes.first,
      outcome.end == nil, !outcome.to.isEmpty
    else { return nil }
    return list(outcome.to.map { self.step(view, $0) })
  }

  /// What a stuck step ran into, as its card's title.
  static func stuckTitle(_ reason: StuckReason, step: String) -> String {
    switch reason {
    case .noReport: String(localized: "\(step) stopped without reporting")
    case .noPick: String(localized: "\(step) stopped without picking")
    case .sendBackLimit: String(localized: "\(step) was sent back too often")
    case .picksRefused: String(localized: "\(step)'s picks didn't hold")
    case .sessionGone: String(localized: "\(step)'s session is gone")
    case .startFailed: String(localized: "\(step) couldn't start")
    case .mergeFailed: String(localized: "\(step)'s branches didn't merge")
    case .pathsOutside, .unknown: String(localized: "\(step) is stuck")
    }
  }

  /// What happened, under the title.
  static func stuckDetail(_ reason: StuckReason, step: String, agent: String) -> String {
    switch reason {
    case .noReport:
      String(localized: "\(agent) ended its turn twice without calling report_step, once after Tutti reminded it.")
    case .noPick:
      String(
        localized:
          "\(agent) ended its turn twice without picking who does the next step, once after Tutti reminded it.")
    case .sendBackLimit: String(localized: "\(step) was sent back as often as the workflow allows.")
    case .picksRefused: String(localized: "Three picks in a row didn't hold.")
    case .sessionGone: String(localized: "Its session was deleted.")
    case .startFailed: String(localized: "Its session couldn't start.")
    case .mergeFailed: String(localized: "Merging the branches at the join failed.")
    case .pathsOutside: String(localized: "It changed files outside the paths it may change:")
    case .unknown: String(localized: "It waits for you to retry.")
    }
  }

  /// What a person's step asks, when its prompt says more than the step's name.
  static func question(_ view: TaskView, _ step: WorkflowStep) -> String? {
    let prompt = step.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !prompt.isEmpty, prompt != step.name, prompt != self.step(view, step.id) else { return nil }
    return prompt
  }

  /// Why a step that should start cannot.
  static func blocked(_ reason: BlockedReason, host: HostModel) -> String {
    switch reason {
    case .limit(let agentId, _): String(localized: "\(host.agentName(agentId)) has reached its plan limit.")
    case .unusable(let agentId, let why):
      switch why {
      case "disabled": String(localized: "\(host.agentName(agentId)) is turned off.")
      case "removed": String(localized: "\(host.agentName(agentId)) was removed.")
      case "harness": String(localized: "\(host.agentName(agentId)) can't do steps; only Claude Code and Codex can.")
      case "model": String(localized: "\(host.agentName(agentId)) no longer lists the model it was pinned with.")
      case "effort": String(localized: "\(host.agentName(agentId)) no longer offers the effort it was pinned with.")
      case "no_kettu":
        String(localized: "\(host.agentName(agentId)) doesn't have Tutti's tools, which a step reports with.")
      default: String(localized: "\(host.agentName(agentId)) isn't ready yet.")
      }
    case .noAgent:
      String(localized: "No agent is allowed for Auto. Turn one on in the computer's Agents settings, or choose one.")
    case .noPicker: String(localized: "No step handed off to it, so it needs someone chosen.")
    case .picking: String(localized: "It waits for the step before it to pick who does it.")
    case .tools(let missing):
      String(
        localized:
          "It needs \(missing.joined(separator: ", ")), which this computer doesn't have installed and on. Add it in the Marketplace, then retry."
      )
    case .hostOffline(let name):
      String(localized: "Host “\(name)” is offline. The step starts once it reconnects.")
    case .hostUnknown(let name):
      String(localized: "Host “\(name)” isn't paired with this computer. Pair it or pin another host.")
    case .projectUnknown(let name, let project):
      String(
        localized:
          "Project “\(project)” wasn't found on host “\(name)”. Check the step's remote project setting or add it on that host, then retry."
      )
    case .poolUnavailable(true, _):
      String(
        localized:
          "This task's Auto candidate pool is empty. Add at least one Agent + Model or clear the pool restriction to continue."
      )
    case .poolUnavailable(false, let issues):
      String(
        localized:
          "No candidate in this task's Auto pool is currently usable: \(issues.prefix(3).map { poolIssue($0, host: host) }.joined(separator: "; "))."
      )
    case .poolConflict(let conflict, let agentId, let model):
      poolConflict(
        conflict, agent: agentId.map { host.agentName($0) } ?? "",
        model: model ?? String(localized: "default model"))
    case .unknown: String(localized: "It can't start yet.")
    }
  }

  private static func poolIssue(_ issue: BlockedReason.PoolIssue, host: HostModel) -> String {
    let why =
      switch issue.why {
      case "disabled": String(localized: "agent disabled")
      case "removed": String(localized: "agent removed")
      case "harness": String(localized: "cannot run steps")
      case "not_allowed": String(localized: "Auto off")
      case "model": String(localized: "model unavailable")
      case "tools": String(localized: "missing required tools")
      case "limit": String(localized: "plan limit reached")
      default: issue.why
      }
    return "\(host.agentName(issue.agentId)) · \(issue.model) (\(why))"
  }

  private static func poolConflict(_ conflict: String, agent: String, model: String) -> String {
    switch conflict {
    case "pin":
      String(
        localized:
          "This step is pinned to \(agent) (\(model)), which is outside this task's locked Auto candidate pool. Adjust the pool, pin an in-pool model, or switch this step back to Auto."
      )
    case "review":
      String(
        localized:
          "This review step cannot reuse \(agent) (\(model)) from the reviewed step, and no other usable candidate exists in this task's Auto candidate pool."
      )
    default: String(localized: "It can't start yet.")
    }
  }

  /// What can be done about it only on the computer.
  static func blockedElsewhere(_ reason: BlockedReason) -> String? {
    switch reason {
    case .limit: String(localized: "To ignore the limit and continue, use your computer.")
    case .hostOffline, .hostUnknown: String(localized: "To run it locally instead, use your computer.")
    case .poolUnavailable(_, let issues) where issues.contains { $0.why == "limit" }:
      String(localized: "To change the Auto pool or ignore the limit, use your computer.")
    case .poolUnavailable, .poolConflict("pin", _, _): String(localized: "To change the Auto pool, use your computer.")
    case .poolConflict("review", _, _):
      String(localized: "To allow the same model or change the Auto pool, use your computer.")
    default: nil
    }
  }

  /// Why a task paused at its limit, as the computer's card says it.
  static func paused(_ limit: PauseLimit) -> String {
    switch limit.kind {
    case .rounds:
      String(
        localized:
          "Completed \(limit.rounds) of \(limit.limit) total rounds. Execution is paused safely so you can decide whether to continue."
      )
    case .duration:
      String(
        localized:
          "Active runtime reached \(max(0, Int(limit.elapsedMs / 60_000))) min (limit \(limit.limit) min). Execution is paused safely so you can decide whether to continue."
      )
    }
  }
}
