import Foundation

/// Strategy applied when a computer has running sessions during a multi-host update batch.
public enum FleetUpdateStrategy: String, CaseIterable, Hashable, Sendable {
  case whenIdle
  case now
  case downloadOnly
}

/// Normalized per-computer phase displayed in the fleet update sheet and summary banner.
public enum FleetHostPhase: Hashable, Sendable {
  case unknown
  case checking
  case upToDate
  case available
  case downloading(percent: Int)
  case ready
  case awaitingConfirmation
  case waitingForIdle
  case awaitingHostConfirmation
  case restarting
  case updated
  case failed
  case skipped
}

/// Reason why a computer is excluded from "Update all".
public enum FleetHostSkipReason: Hashable, Sendable {
  case offline
  case upToDate
  case development
  case packageManager
  case linkOnly
  case manualDaemon
}

/// Fleet-wide summary phase driving the banner and sheet chrome.
public enum FleetOverallPhase: Hashable, Sendable {
  case idle
  case checking
  case available
  case running
  case attention
  case done
}

/// Input snapshot describing one paired computer for pure fleet aggregation.
public struct FleetHostInput: Hashable, Sendable {
  public var id: String
  public var name: String
  public var currentVersion: String
  public var isConnected: Bool
  public var supportsUpdates: Bool?
  public var tracker: HostUpdateTracker
  public var runningSessions: Int
  public var localError: String?
  public var inBatch: Bool
  public var batchSkipped: Bool

  public init(
    id: String,
    name: String,
    currentVersion: String,
    isConnected: Bool,
    supportsUpdates: Bool?,
    tracker: HostUpdateTracker,
    runningSessions: Int = 0,
    localError: String? = nil,
    inBatch: Bool = false,
    batchSkipped: Bool = false
  ) {
    self.id = id
    self.name = name
    self.currentVersion = currentVersion
    self.isConnected = isConnected
    self.supportsUpdates = supportsUpdates
    self.tracker = tracker
    self.runningSessions = runningSessions
    self.localError = localError
    self.inBatch = inBatch
    self.batchSkipped = batchSkipped
  }
}

/// Derived per-computer row snapshot inside a fleet update summary.
public struct FleetHostSnapshot: Identifiable, Hashable, Sendable {
  public var id: String
  public var name: String
  public var currentVersion: String
  public var targetVersion: String?
  public var phase: FleetHostPhase
  public var skipReason: FleetHostSkipReason?
  public var manualCommand: String?
  public var busySessions: Int
  public var busyTerminals: Int
  public var unsavedFiles: Int
  public var confirmation: HostUpdateStatus.ConfirmationRequest?
  public var hostConfirmation: HostUpdateStatus.HostConfirmation?
  public var restartTimedOut: Bool
  public var error: String?
  public var updatedFrom: String?
  public var canTrigger: Bool
  public var inPrimaryList: Bool
}

/// Derived fleet-wide aggregation across all paired computers.
public struct FleetUpdateSummary: Hashable, Sendable {
  public var hosts: [FleetHostSnapshot]
  public var primaryHosts: [FleetHostSnapshot]
  public var skippedHosts: [FleetHostSnapshot]
  public var highestTargetVersion: String?
  public var overallPhase: FleetOverallPhase
  public var progress: Double
  public var triggerableCount: Int
  public var activeCount: Int
  public var updatedCount: Int
  public var waitingIdleCount: Int
  public var attentionCount: Int
  public var failedCount: Int
}

/// Pure coordinator rules shared by iOS app views and unit tests.
public enum FleetUpdateCoordinator {
  /// Threshold after which a restarting computer shows a gentle reconnect hint (90 seconds).
  public static let restartTimeout: TimeInterval = 90

  /// Compares two `major.minor.patch` semver strings; returns >0 when `lhs > rhs`.
  public static func compareVersions(_ lhs: String?, _ rhs: String?) -> Int {
    guard let a = parseTriplet(lhs), let b = parseTriplet(rhs) else { return 0 }
    if a.0 != b.0 { return a.0 - b.0 }
    if a.1 != b.1 { return a.1 - b.1 }
    return a.2 - b.2
  }

  private static func parseTriplet(_ raw: String?) -> (Int, Int, Int)? {
    guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
      return nil
    }
    if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
    let core = text.split(separator: "-", maxSplits: 1).first.map(String.init) ?? text
    let parts = core.split(separator: ".").compactMap { Int($0) }
    guard parts.count >= 3 else { return nil }
    return (parts[0], parts[1], parts[2])
  }

  /// Decides whether the coordinator may auto-answer a host's confirmation prompt for a batch.
  /// Unsaved files are never auto-confirmed regardless of strategy.
  public static func autoConfirmAction(
    for confirmation: HostUpdateStatus.ConfirmationRequest?,
    strategy: FleetUpdateStrategy,
    inBatch: Bool
  ) -> UpdateConfirmationAction? {
    guard inBatch, let confirmation else { return nil }
    guard confirmation.busy.unsavedFiles == 0 else { return nil }
    switch strategy {
    case .downloadOnly:
      return nil
    case .whenIdle:
      return confirmation.allowsWhenIdle ? .whenIdle : nil
    case .now:
      return confirmation.allowsNow ? .now : nil
    }
  }

  /// Evaluates a single computer against the latest known version across the fleet.
  public static func deriveHost(
    _ input: FleetHostInput,
    fleetLatestVersion: String?,
    now: Date = .now
  ) -> FleetHostSnapshot {
    let status = input.tracker.status
    let current = status?.current.isEmpty == false ? status!.current : input.currentVersion
    let target = status?.targetVersion ?? input.tracker.restartSession?.targetVersion

    // 1. Active cross-disconnect restart tracking wins over transient offline state.
    if input.tracker.isRestarting {
      let timedOut = input.tracker.isRestartTimedOut(now: now, threshold: Self.restartTimeout)
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current,
        targetVersion: target ?? fleetLatestVersion, phase: .restarting, skipReason: nil,
        manualCommand: nil, busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0,
        confirmation: nil, hostConfirmation: nil, restartTimedOut: timedOut, error: input.localError,
        updatedFrom: nil, canTrigger: false, inPrimaryList: true)
    }

    // 2. Recently completed restart upgrade verified on reconnect.
    if let completed = input.tracker.completedUpdate {
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: completed.toVersion,
        targetVersion: completed.toVersion, phase: .updated, skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: completed.fromVersion,
        canTrigger: false, inPrimaryList: true)
    }

    // 3. Disconnected computers are transparently skipped.
    if !input.isConnected {
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: nil,
        phase: .skipped, skipReason: .offline, manualCommand: nil, busySessions: 0,
        busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
        restartTimedOut: false, error: nil, updatedFrom: nil, canTrigger: false, inPrimaryList: false)
    }

    // 4. Legacy daemon without remote update RPC support.
    if input.supportsUpdates == false {
      let trails = fleetLatestVersion != nil && compareVersions(fleetLatestVersion, current) > 0
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current,
        targetVersion: trails ? fleetLatestVersion : nil,
        phase: trails ? .skipped : .upToDate,
        skipReason: trails ? .manualDaemon : .upToDate,
        manualCommand: trails ? "kettu update" : nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
        canTrigger: false, inPrimaryList: false)
    }

    guard let status else {
      if let localError = input.localError {
        return FleetHostSnapshot(
          id: input.id, name: input.name, currentVersion: current, targetVersion: target,
          phase: .failed, skipReason: nil, manualCommand: nil, busySessions: input.runningSessions,
          busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
          restartTimedOut: false, error: localError, updatedFrom: nil, canTrigger: true,
          inPrimaryList: true)
      }
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: nil,
        phase: .unknown, skipReason: nil, manualCommand: nil, busySessions: input.runningSessions,
        busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
        restartTimedOut: false, error: nil, updatedFrom: nil, canTrigger: false, inPrimaryList: false)
    }

    // 5. Non-installable builds (dev, package manager, link-only DMG).
    if case .off(let reason) = status.state {
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: nil,
        phase: .skipped, skipReason: reason == "development" ? .development : .packageManager,
        manualCommand: nil, busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0,
        confirmation: nil, hostConfirmation: nil, restartTimedOut: false, error: nil,
        updatedFrom: nil, canTrigger: false, inPrimaryList: false)
    }
    if status.mode == "link" {
      let trails = target != nil && compareVersions(target, current) > 0
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: trails ? .skipped : .upToDate, skipReason: trails ? .linkOnly : .upToDate,
        manualCommand: nil, busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0,
        confirmation: nil, hostConfirmation: nil, restartTimedOut: false, error: nil,
        updatedFrom: nil, canTrigger: false, inPrimaryList: false)
    }

    // 6. Rich remote update lifecycle phases.
    switch status.effectivePhase {
    case .awaitingHostConfirmation:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .awaitingHostConfirmation, skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: status.hostConfirmation, restartTimedOut: false, error: nil,
        updatedFrom: nil, canTrigger: false, inPrimaryList: true)
    case .awaitingConfirmation:
      let conf = status.confirmation
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .awaitingConfirmation, skipReason: nil, manualCommand: nil,
        busySessions: conf?.busy.sessions ?? input.runningSessions,
        busyTerminals: conf?.busy.terminals ?? 0,
        unsavedFiles: conf?.busy.unsavedFiles ?? 0,
        confirmation: conf, hostConfirmation: nil, restartTimedOut: false, error: nil,
        updatedFrom: nil, canTrigger: false, inPrimaryList: true)
    case .waitingForIdle:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .waitingForIdle, skipReason: nil, manualCommand: nil,
        busySessions: status.restartWhenIdle?.sessions ?? input.runningSessions,
        busyTerminals: status.restartWhenIdle?.terminals ?? 0,
        unsavedFiles: 0, confirmation: nil, hostConfirmation: nil, restartTimedOut: false,
        error: nil, updatedFrom: nil, canTrigger: false, inPrimaryList: true)
    case .accepted:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .downloading(percent: 0), skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
        canTrigger: false, inPrimaryList: true)
    default:
      break
    }

    // 7. Base updater state fallback.
    switch status.state {
    case .checking:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .checking, skipReason: nil, manualCommand: nil, busySessions: input.runningSessions,
        busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
        restartTimedOut: false, error: nil, updatedFrom: nil, canTrigger: false,
        inPrimaryList: input.inBatch)
    case .moving:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .downloading(percent: 15), skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
        canTrigger: false, inPrimaryList: true)
    case .downloading(_, let percent):
      let shown = Int((status.downloadPercent ?? percent).clamped(to: 0...100).rounded())
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .downloading(percent: shown), skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
        canTrigger: false, inPrimaryList: true)
    case .ready:
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: input.batchSkipped ? .skipped : .ready, skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: input.localError, updatedFrom: nil,
        canTrigger: !input.batchSkipped, inPrimaryList: !input.batchSkipped)
    case .available(_, let mode, _):
      if mode != "install" {
        return FleetHostSnapshot(
          id: input.id, name: input.name, currentVersion: current, targetVersion: target,
          phase: .skipped, skipReason: .linkOnly, manualCommand: nil,
          busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
          hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
          canTrigger: false, inPrimaryList: false)
      }
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: input.batchSkipped ? .skipped : .available, skipReason: nil, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: input.localError, updatedFrom: nil,
        canTrigger: !input.batchSkipped, inPrimaryList: !input.batchSkipped)
    case .error(let message):
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: target,
        phase: .failed, skipReason: nil, manualCommand: nil, busySessions: input.runningSessions,
        busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
        restartTimedOut: false, error: message.isEmpty ? input.localError : message,
        updatedFrom: nil, canTrigger: true, inPrimaryList: true)
    case .idle, .off:
      if let localError = input.localError {
        return FleetHostSnapshot(
          id: input.id, name: input.name, currentVersion: current, targetVersion: target,
          phase: .failed, skipReason: nil, manualCommand: nil, busySessions: input.runningSessions,
          busyTerminals: 0, unsavedFiles: 0, confirmation: nil, hostConfirmation: nil,
          restartTimedOut: false, error: localError, updatedFrom: nil, canTrigger: true,
          inPrimaryList: true)
      }
      return FleetHostSnapshot(
        id: input.id, name: input.name, currentVersion: current, targetVersion: nil,
        phase: .upToDate, skipReason: .upToDate, manualCommand: nil,
        busySessions: input.runningSessions, busyTerminals: 0, unsavedFiles: 0, confirmation: nil,
        hostConfirmation: nil, restartTimedOut: false, error: nil, updatedFrom: nil,
        canTrigger: false, inPrimaryList: false)
    }
  }

  /// Builds the full fleet summary across all paired computers.
  public static func summarize(
    _ inputs: [FleetHostInput],
    checkingAll: Bool,
    now: Date = .now
  ) -> FleetUpdateSummary {
    var latest: String?
    for item in inputs {
      let candidate = item.tracker.status?.targetVersion ?? item.tracker.status?.current ?? item.currentVersion
      if latest == nil || compareVersions(candidate, latest) > 0 {
        latest = candidate
      }
    }

    let hosts = inputs.map { deriveHost($0, fleetLatestVersion: latest, now: now) }
    let primary = hosts.filter(\.inPrimaryList)
    let skipped = hosts.filter { !$0.inPrimaryList }

    var highestTarget: String?
    for host in hosts {
      if let v = host.targetVersion, highestTarget == nil || compareVersions(v, highestTarget) > 0 {
        highestTarget = v
      }
    }

    let triggerable = primary.count(where: \.canTrigger)
    let active = primary.count(where: {
      switch $0.phase {
      case .downloading, .restarting, .checking: true
      default: false
      }
    })
    let updated = primary.count(where: { $0.phase == .updated })
    let waitingIdle = primary.count(where: { $0.phase == .waitingForIdle })
    let attention = primary.count(where: {
      $0.phase == .awaitingConfirmation || $0.phase == .awaitingHostConfirmation || $0.restartTimedOut
    })
    let failed = primary.count(where: { $0.phase == .failed })

    let progress: Double
    if primary.isEmpty {
      progress = 0
    } else {
      let totalWeight = primary.reduce(0.0) { acc, host in
        switch host.phase {
        case .updated: return acc + 1.0
        case .restarting: return acc + 0.92
        case .ready, .waitingForIdle, .awaitingConfirmation, .awaitingHostConfirmation: return acc + 0.85
        case .downloading(let pct): return acc + (Double(pct) / 100.0) * 0.8
        default: return acc
        }
      }
      progress = totalWeight / Double(primary.count)
    }

    let overall: FleetOverallPhase
    if checkingAll {
      overall = .checking
    } else if attention > 0 || failed > 0 {
      overall = .attention
    } else if active > 0 || waitingIdle > 0 {
      overall = .running
    } else if !primary.isEmpty && updated == primary.count {
      overall = .done
    } else if triggerable > 0 {
      overall = .available
    } else {
      overall = .idle
    }

    return FleetUpdateSummary(
      hosts: hosts, primaryHosts: primary, skippedHosts: skipped,
      highestTargetVersion: highestTarget, overallPhase: overall, progress: progress,
      triggerableCount: triggerable, activeCount: active, updatedCount: updated,
      waitingIdleCount: waitingIdle, attentionCount: attention, failedCount: failed)
  }
}

private extension Double {
  func clamped(to range: ClosedRange<Double>) -> Double {
    min(max(self, range.lowerBound), range.upperBound)
  }
}
