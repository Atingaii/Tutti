import KettuKit
import Observation
import SwiftUI

/// A session as Home lists it, with the host it runs on.
typealias HomeSession = (host: HostModel, summary: SessionSummary)

/// What Home's running rows show: from the session's summary on a host that says it there, else
/// read from each running session's latest page.
@Observable
final class RunLines {
  private var lines: [SessionRef: RunLine] = [:]

  func line(_ host: HostModel, _ summary: SessionSummary) -> RunLine? {
    if host.reportsRunState { return RunLine(summary: summary) }
    return lines[SessionRef(hostId: host.id, sessionId: summary.id)]
  }

  /// Changes when the running sessions, their computers or their summaries change, so following
  /// starts over at once.
  func key(_ rows: [HomeSession]) -> String {
    pagesRead(rows)
      .map { "\($0.host.id)/\($0.summary.id)/\(Int($0.summary.updatedAt / 15000))/\($0.host.state.isConnected)" }
      .joined(separator: ",")
  }

  /// Reads the running sessions' lines now and every 15 seconds after: a turn's plan moves on
  /// without its summary changing.
  func follow(_ rows: [HomeSession]) async {
    let rows = pagesRead(rows)
    await read(rows)
    while !rows.isEmpty, !Task.isCancelled {
      try? await Task.sleep(for: .seconds(15))
      if Task.isCancelled { return }
      await read(rows)
    }
  }

  private func read(_ rows: [HomeSession]) async {
    var found: [SessionRef: RunLine] = [:]
    for (host, summary) in rows where host.state.isConnected {
      guard let snapshot = try? await host.client.snapshot(summary.id),
        let thread = try? await ThreadState.reading(snapshot)
      else { continue }
      let earlierPlan = snapshot.plan.flatMap { try? JSONValue.object($0).decode(as: PlanEntry.self) }
      found[SessionRef(hostId: host.id, sessionId: summary.id)] = RunLine(
        thread: thread, earlierPlan: earlierPlan)
    }
    lines = found
  }

  /// The sessions whose line is read from their pages: those on hosts whose summaries do not say it.
  private func pagesRead(_ rows: [HomeSession]) -> [HomeSession] {
    rows.filter { !$0.host.reportsRunState }
  }
}

/// What Home shows of a running turn beside its time: the plan, while it has steps left, and
/// since when the turn runs.
struct RunLine: Equatable {
  var plan: PlanStep?
  var startedAt: Double?

  init(thread: ThreadState, earlierPlan: PlanEntry?) {
    startedAt = thread.session.turnStartedAt
    var plan = earlierPlan
    for entry in thread.entries.reversed() {
      if case .plan(let latest) = entry {
        plan = latest
        break
      }
    }
    if let plan, plan.items.contains(where: { $0.status != .completed }) {
      self.plan = PlanStep(
        done: plan.items.count { $0.status == .completed }, total: plan.items.count, number: plan.stepNumber)
    }
  }

  /// From the session's summary, on a host whose summaries say how a running turn goes.
  init(summary: SessionSummary) {
    startedAt = summary.turnStartedAt
    if let plan = summary.plan, plan.done < plan.total {
      self.plan = PlanStep(done: plan.done, total: plan.total, number: (plan.current?.index ?? plan.total - 1) + 1)
    }
  }
}

/// A plan's ring and "3/5": the steps done, all of them and the step it is on, from 1.
struct PlanStep: Hashable {
  var done: Int
  var total: Int
  var number: Int
}
