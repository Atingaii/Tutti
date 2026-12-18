import KettuKit
import Observation
import SwiftUI

/// A harness's update on offer, as the Updates page names it.
struct HarnessOffer: Hashable {
  let agentId: String
  let name: String
  /// The version that runs now; nil when unknown.
  let from: String?
  let to: String
  /// The command that updates the user's own program; nil when Kettu updates its package.
  let command: String?
  /// Kettu's package, when the versions are its own because the update brings no newer agent.
  let package: String?

  /// The update the harness offers through its default agent; nil when it is up to date.
  init?(_ status: AgentStatus) {
    agentId = status.id
    name = status.harnessName ?? status.name
    if let update = status.cli?.update {
      from = status.cli?.installed?.version
      to = update.version
      command = update.command
      package = nil
      return
    }
    guard let update = status.update, let installed = status.package else { return nil }
    let current = status.programVersion
    let agent = update.cliVersion != nil && update.cliVersion != current
    from = agent ? current : installed.version
    to = agent ? update.cliVersion ?? update.adapterVersion : update.adapterVersion
    command = nil
    package = agent ? nil : installed.name
  }

  /// The user's own program updates by its command; Kettu's package by Kettu.
  var updatesProgram: Bool { command != nil }
}

/// The harness updates asked for on one computer, as the desktop runs them: one after another,
/// and never while one of the harness's sessions runs, unless the user stopped those for it. It
/// lives as long as the app, so an update asked for keeps waiting after its page closes.
@Observable
final class HarnessUpdates {
  private static var byHost: [String: HarnessUpdates] = [:]

  static func of(_ host: HostModel) -> HarnessUpdates {
    if let updates = byHost[host.id], updates.host === host { return updates }
    let updates = HarnessUpdates(host: host)
    byHost[host.id] = updates
    return updates
  }

  /// Asked for, waiting for the harness's running sessions to end.
  private(set) var waiting: [String] = []
  /// Asked for, waiting their turn behind the update installing.
  private(set) var queued: [String] = []
  /// Why a request failed before the computer ran anything, by agent.
  private(set) var errors: [String: String] = [:]

  @ObservationIgnored private weak var host: HostModel?
  @ObservationIgnored private var installing: String?
  /// Asked for with Now, after its sessions were stopped, so a late status cannot hold it.
  @ObservationIgnored private var forced: Set<String> = []
  /// The route a retry takes, which a failed update names.
  @ObservationIgnored private var retries: [String: Bool] = [:]
  @ObservationIgnored private var watching = false

  private init(host: HostModel) {
    self.host = host
  }

  /// The harness's sessions with a turn running now, which its update waits for.
  func running(_ agentId: String) -> [SessionSummary] {
    guard let host else { return [] }
    let harness = AgentMark.harness(agentId)
    return host.summaries.values.filter { AgentMark.harness($0.agentId) == harness && $0.status.isRunning }
  }

  /// Installs each now, after the one installing, or once its running sessions end.
  func request(_ agentIds: [String], now: Bool = false) {
    for id in agentIds where id != installing {
      waiting.removeAll { $0 == id }
      errors[id] = nil
      if now { forced.insert(id) }
      if !now && !running(id).isEmpty {
        waiting.append(id)
      } else if !queued.contains(id) {
        queued.append(id)
      }
    }
    watch()
    Task { await drain() }
  }

  /// Stops the harness's running turns, then updates it at once.
  func updateNow(_ agentId: String) async {
    guard let host else { return }
    for session in running(agentId) { try? await host.client.cancel(session.id) }
    request([agentId], now: true)
  }

  /// Retries a failed update the way it ran.
  func retry(_ agentId: String, program: Bool) {
    retries[agentId] = program
    request([agentId])
  }

  /// Stops waiting for one, which is on offer again.
  func forget(_ agentId: String) {
    waiting.removeAll { $0 == agentId }
    queued.removeAll { $0 == agentId }
    forced.remove(agentId)
    errors[agentId] = nil
  }

  /// Stops the update installing and drops those queued behind it.
  func stop(_ agentId: String) async throws {
    queued = []
    forced = []
    try await host?.client.cancelAgentTask(agentId)
  }

  /// Hides the harness's update until a newer one.
  func skip(_ agentId: String) async throws {
    forget(agentId)
    try await host?.client.skipAgentUpdate(agentId)
  }

  /// Queues the waiting ones whose sessions ended.
  private func check() {
    let free = waiting.filter { running($0).isEmpty }
    guard !free.isEmpty else { return }
    waiting.removeAll { free.contains($0) }
    queued.append(contentsOf: free.filter { !queued.contains($0) })
    Task { await drain() }
  }

  /// Follows the sessions while an update waits for them.
  private func watch() {
    guard !watching, !waiting.isEmpty, let host else { return }
    watching = true
    withObservationTracking {
      _ = host.summaries
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self else { return }
        self.watching = false
        self.check()
        self.watch()
      }
    }
  }

  private func drain() async {
    guard installing == nil else { return }
    while !queued.isEmpty {
      let next = queued.removeFirst()
      // A session that started while it queued holds it again.
      if !forced.contains(next) && !running(next).isEmpty {
        waiting.append(next)
        watch()
        continue
      }
      forced.remove(next)
      installing = next
      do {
        try await run(next)
      } catch {
        errors[next] = error.localizedDescription
      }
      installing = nil
    }
  }

  private func run(_ agentId: String) async throws {
    guard let host, let status = host.agents.first(where: { $0.id == agentId }) else { return }
    // Gone by its turn, as when it was updated another way meanwhile.
    guard let program = retries.removeValue(forKey: agentId) ?? HarnessOffer(status)?.updatesProgram else { return }
    if program {
      try await host.client.updateProgram(agentId)
    } else {
      try await host.client.updateAgent(agentId)
    }
  }
}
