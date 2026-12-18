import Foundation
import KettuKit
import Observation

/// Coordinates one-click client updates across all paired computers from iOS.
/// Reuses each host's `HostAdminModel` and `HostUpdateTracker` while applying the selected
/// timing strategy, auto-answering safe confirmations (never with unsaved files), and isolating
/// per-host failures.
@MainActor
@Observable
final class FleetUpdateModel {
  var strategy: FleetUpdateStrategy = .whenIdle
  private(set) var checkingAll = false
  private(set) var batchActive = false
  private(set) var batchHostIds: Set<String> = []
  private(set) var skippedHostIds: Set<String> = []
  private(set) var localErrors: [String: String] = [:]

  @ObservationIgnored private var autoConfirmedRequestIds: Set<String> = []
  @ObservationIgnored private var autoRestartedVersions: [String: String] = [:]

  /// Attaches status listeners on all owner hosts so batch policy reacts immediately to events.
  func bind(hosts: [HostModel]) {
    for host in hosts where host.info.sharedBy == nil {
      host.admin.start()
      host.admin.onUpdateStatusChanged = { [weak self, weak host] status in
        guard let self, let host else { return }
        self.handleStatusUpdate(host: host, status: status)
      }
    }
  }

  /// Derives the current fleet-wide summary across all owner computers.
  func summary(for hosts: [HostModel], now: Date = .now) -> FleetUpdateSummary {
    let inputs =
      hosts
      .filter { $0.info.sharedBy == nil }
      .map { host -> FleetHostInput in
        let running = host.visibleSessions.count(where: { $0.status.isRunning })
        return FleetHostInput(
          id: host.id,
          name: host.displayName,
          currentVersion: host.admin.details?.version ?? host.info.version ?? "—",
          isConnected: host.state.isConnected,
          supportsUpdates: host.admin.details?.updates,
          tracker: host.admin.updateTracker,
          runningSessions: running,
          localError: localErrors[host.id],
          inBatch: batchActive && batchHostIds.contains(host.id),
          batchSkipped: skippedHostIds.contains(host.id))
      }
    return FleetUpdateCoordinator.summarize(inputs, checkingAll: checkingAll, now: now)
  }

  /// Checks every online computer for updates in parallel.
  func checkAll(hosts: [HostModel]) async {
    guard !checkingAll else { return }
    checkingAll = true
    defer { checkingAll = false }
    bind(hosts: hosts)

    let targets = hosts.filter { $0.info.sharedBy == nil && $0.state.isConnected }
    let tasks = targets.map { host in
      Task { [weak self] in
        guard let self else { return }
        if host.admin.details?.updates == false { return }
        do {
          self.localErrors[host.id] = nil
          _ = try await host.admin.checkForUpdate()
        } catch {
          self.localErrors[host.id] = error.localizedDescription
        }
      }
    }
    for task in tasks {
      await task.value
    }
  }

  /// Starts a coordinated batch update across every currently triggerable online computer.
  func startUpdateAll(hosts: [HostModel]) async {
    bind(hosts: hosts)
    let snap = summary(for: hosts)
    let targetIds = Set(snap.primaryHosts.filter(\.canTrigger).map(\.id))
    guard !targetIds.isEmpty else { return }

    batchActive = true
    batchHostIds.formUnion(targetIds)
    skippedHostIds.subtract(targetIds)
    autoConfirmedRequestIds.removeAll()
    autoRestartedVersions.removeAll()

    let targets = hosts.filter { targetIds.contains($0.id) }
    let tasks = targets.map { host in
      Task { [weak self] in
        await self?.updateOne(host: host, joinBatch: true)
      }
    }
    for task in tasks {
      await task.value
    }
  }

  /// Triggers download or restart on a single computer.
  func updateOne(host: HostModel, joinBatch: Bool = false) async {
    if joinBatch {
      batchActive = true
      batchHostIds.insert(host.id)
      skippedHostIds.remove(host.id)
    }
    localErrors[host.id] = nil

    do {
      if case .ready = host.admin.updates?.state {
        if strategy == .downloadOnly && joinBatch { return }
        try await host.admin.restartToUpdate()
      } else {
        try await host.admin.downloadUpdate()
      }
      if let latest = host.admin.updates {
        handleStatusUpdate(host: host, status: latest)
      }
    } catch {
      localErrors[host.id] = error.localizedDescription
    }
  }

  /// Answers a host's pending timing confirmation in place.
  func confirm(host: HostModel, requestId: String, action: UpdateConfirmationAction) async {
    localErrors[host.id] = nil
    do {
      try await host.admin.confirmUpdate(requestId: requestId, action: action)
    } catch {
      localErrors[host.id] = error.localizedDescription
    }
  }

  /// Forces an immediate restart on a host that is waiting for idle or ready.
  func restartNow(host: HostModel) async {
    localErrors[host.id] = nil
    do {
      try await host.admin.restartToUpdate()
    } catch {
      localErrors[host.id] = error.localizedDescription
    }
  }

  /// Skips a single computer (for example, when unsaved files block automatic restart).
  func skip(host: HostModel) async {
    if let conf = host.admin.updates?.confirmation {
      _ = try? await host.admin.confirmUpdate(requestId: conf.requestId, action: .cancel)
    }
    skippedHostIds.insert(host.id)
  }

  /// Cancels every non-restarting computer in the current batch.
  func cancelRemaining(hosts: [HostModel]) async {
    let snap = summary(for: hosts)
    let cancellableIds = Set(
      snap.primaryHosts.compactMap { item -> String? in
        switch item.phase {
        case .downloading, .waitingForIdle, .awaitingConfirmation: item.id
        default: nil
        }
      })
    for host in hosts where cancellableIds.contains(host.id) {
      _ = try? await host.admin.cancelUpdate()
    }
    batchActive = false
  }

  /// Retries all failed computers without touching those that already succeeded.
  func retryFailed(hosts: [HostModel]) async {
    let snap = summary(for: hosts)
    let failedIds = Set(snap.primaryHosts.filter { $0.phase == .failed }.map(\.id))
    let targets = hosts.filter { failedIds.contains($0.id) }
    let tasks = targets.map { host in
      Task { [weak self] in
        await self?.updateOne(host: host, joinBatch: true)
      }
    }
    for task in tasks {
      await task.value
    }
  }

  /// Clears completed banners and resets batch tracking.
  func dismissCompleted(hosts: [HostModel]) {
    for host in hosts {
      host.admin.dismissCompletedUpdate()
    }
    batchActive = false
    batchHostIds.removeAll()
    skippedHostIds.removeAll()
    localErrors.removeAll()
    autoConfirmedRequestIds.removeAll()
    autoRestartedVersions.removeAll()
  }

  private func handleStatusUpdate(host: HostModel, status: HostUpdateStatus) {
    let inBatch = batchActive && batchHostIds.contains(host.id)
    guard inBatch else { return }

    if status.effectivePhase == .awaitingConfirmation, let conf = status.confirmation {
      if let action = FleetUpdateCoordinator.autoConfirmAction(
        for: conf, strategy: strategy, inBatch: true),
        !autoConfirmedRequestIds.contains(conf.requestId)
      {
        autoConfirmedRequestIds.insert(conf.requestId)
        Task { await self.confirm(host: host, requestId: conf.requestId, action: action) }
      }
      return
    }

    if strategy != .downloadOnly,
      case .ready(let version, _) = status.state,
      status.effectivePhase == .ready,
      status.restartWhenIdle == nil,
      status.confirmation == nil,
      status.hostConfirmation == nil,
      autoRestartedVersions[host.id] != version
    {
      autoRestartedVersions[host.id] = version
      Task { await self.restartNow(host: host) }
    }
  }
}
