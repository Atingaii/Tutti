import Foundation

/// Minimal snapshot of an active Live Activity needed for reconciliation without ActivityKit types.
public struct LiveActivityDescriptor: Equatable, Sendable {
  public var id: String
  public var owner: LiveActivityOwner
  public var stateSealed: String
  public var staleDate: Date?

  public init(id: String, owner: LiveActivityOwner, stateSealed: String, staleDate: Date? = nil) {
    self.id = id
    self.owner = owner
    self.stateSealed = stateSealed
    self.staleDate = staleDate
  }
}

/// Reconciliation actions computed from current ActivityKit instances and desired host drafts.
public struct LiveActivitySyncPlan: Equatable, Sendable {
  /// Activity ids that should be ended immediately.
  public var idsToEnd: Set<String>
  /// Existing primary activity to update in place for each host that has a desired draft.
  public var primaryByHost: [String: LiveActivityDescriptor]
  /// Host ids whose local snapshot entries should be removed only AFTER `idsToEnd` finish ending.
  public var snapshotHostIdsToPrune: Set<String>

  public init(
    idsToEnd: Set<String> = [],
    primaryByHost: [String: LiveActivityDescriptor] = [:],
    snapshotHostIdsToPrune: Set<String> = []
  ) {
    self.idsToEnd = idsToEnd
    self.primaryByHost = primaryByHost
    self.snapshotHostIdsToPrune = snapshotHostIdsToPrune
  }
}

/// Global single-authoritative reconciliation plan ensuring at most one Kettu Live Activity exists
/// on the device at any time.
public struct LiveActivityGlobalSyncPlan: Equatable, Sendable {
  /// Activity ids that should be ended immediately (duplicates, losing hosts, expired, empty, unowned).
  public var idsToEnd: Set<String>
  /// The single surviving activity to update in place for the winning host, if one already exists.
  public var primary: LiveActivityDescriptor?
  /// Host ids whose local snapshot entries should be removed only AFTER `idsToEnd` finish ending.
  public var snapshotHostIdsToPrune: Set<String>

  public init(
    idsToEnd: Set<String> = [],
    primary: LiveActivityDescriptor? = nil,
    snapshotHostIdsToPrune: Set<String> = []
  ) {
    self.idsToEnd = idsToEnd
    self.primary = primary
    self.snapshotHostIdsToPrune = snapshotHostIdsToPrune
  }
}

/// Pure reconciliation planner for local and remote-started Live Activities across multiple hosts.
public enum LiveActivityReconciler {
  /// Whether an activity's current state still has valid displayable content.
  /// Returns `nil` when a remote envelope cannot be inspected yet (e.g. keychain locked before
  /// first unlock) so reconciliation never prematurely ends a valid locked-device activity.
  public static func hasValidContent(
    stateSealed: String,
    staleDate: Date?,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?,
    now: Date
  ) -> Bool? {
    if let staleDate, staleDate <= now {
      return false
    }
    if let marker = LocalActivitySnapshot.parseStateMarker(stateSealed) {
      guard let entry = snapshot.entry(hostId: marker.hostId, token: marker.token),
        let content = PushContent(localJSON: entry.payload)
      else {
        return false
      }
      return LiveActivityShown(content).hasContent
    }
    guard let opener else { return nil }
    let content = opener.open(stateSealed)
    return LiveActivityShown(content).hasContent
  }

  /// Determines whether an active Live Activity should be ended upon receiving a silent `withdraw`
  /// background push while the host is offline.
  ///
  /// When `sessionId` is nil (a host-level activity withdrawal issued when all requests cleared
  /// before an update token arrived), ends any `.requests` activity owned by `hostId`. When
  /// `sessionId` is present, ends only when `count <= 1` and the session matches.
  public static func shouldEndOnWithdraw(
    descriptor: LiveActivityDescriptor,
    hostId: String,
    sessionId: String?,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?
  ) -> Bool {
    guard descriptor.owner == .host(hostId) else { return false }
    let content: PushContent?
    if let marker = LocalActivitySnapshot.parseStateMarker(descriptor.stateSealed) {
      guard let entry = snapshot.entry(hostId: marker.hostId, token: marker.token) else { return false }
      content = PushContent(localJSON: entry.payload)
    } else {
      guard let opener else { return false }
      content = opener.open(descriptor.stateSealed)
    }
    let shown = LiveActivityShown(content)
    guard shown.kind == .requests else { return false }
    if sessionId == nil {
      return true
    }
    guard (shown.count ?? 0) <= 1 else { return false }
    if let sessionId, let shownSession = shown.sessionId, shownSession != sessionId {
      return false
    }
    return true
  }

  /// Computes a global single-authoritative reconciliation plan: at most ONE Live Activity may
  /// remain active across all paired hosts on this iPhone.
  public static func planGlobal(
    activities: [LiveActivityDescriptor],
    winningHostId: String?,
    liveHostIds: Set<String>,
    activeHostIds: Set<String>,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?,
    enabled: Bool,
    now: Date = .now
  ) -> LiveActivityGlobalSyncPlan {
    let allSnapshotHosts = Set(snapshot.entries.keys).union(snapshot.previous.keys)
    if !enabled {
      return LiveActivityGlobalSyncPlan(
        idsToEnd: Set(activities.map(\.id)),
        primary: nil,
        snapshotHostIdsToPrune: allSnapshotHosts)
    }

    var idsToEnd: Set<String> = []
    var primary: LiveActivityDescriptor?

    if let winningHostId {
      // Prefer reusing an existing activity already owned by `winningHostId` so its APNs update
      // token stays alive seamlessly across updates. End every other activity on the device.
      let matching = activities.filter { $0.owner == .host(winningHostId) }
      primary = matching.last
      for activity in activities where activity.id != primary?.id {
        idsToEnd.insert(activity.id)
      }
    } else {
      // No live host wants a Live Activity right now. End everything belonging to live hosts,
      // removed hosts, unowned activities, or expired/empty activities. If any temporarily offline
      // host still has a valid non-expired activity, keep at most the newest single one.
      var offlineValid: [LiveActivityDescriptor] = []
      for activity in activities {
        switch activity.owner {
        case .host(let hostId):
          if !activeHostIds.contains(hostId) || liveHostIds.contains(hostId) {
            idsToEnd.insert(activity.id)
          } else {
            let valid = hasValidContent(
              stateSealed: activity.stateSealed, staleDate: activity.staleDate,
              snapshot: snapshot, opener: opener, now: now)
            if valid == false {
              idsToEnd.insert(activity.id)
            } else {
              offlineValid.append(activity)
            }
          }
        case .nobody:
          idsToEnd.insert(activity.id)
        case .unknown:
          let valid = hasValidContent(
            stateSealed: activity.stateSealed, staleDate: activity.staleDate,
            snapshot: snapshot, opener: opener, now: now)
          if valid == false {
            idsToEnd.insert(activity.id)
          } else {
            offlineValid.append(activity)
          }
        }
      }
      if offlineValid.count > 1 {
        idsToEnd.formUnion(offlineValid.dropLast().map(\.id))
      }
    }

    var survivingLocalHosts: Set<String> = []
    for activity in activities where !idsToEnd.contains(activity.id) {
      if let marker = LocalActivitySnapshot.parseStateMarker(activity.stateSealed) {
        survivingLocalHosts.insert(marker.hostId)
      }
    }

    var snapshotHostIdsToPrune: Set<String> = []
    for hostId in allSnapshotHosts where hostId != winningHostId && !survivingLocalHosts.contains(hostId) {
      snapshotHostIdsToPrune.insert(hostId)
    }

    return LiveActivityGlobalSyncPlan(
      idsToEnd: idsToEnd, primary: primary, snapshotHostIdsToPrune: snapshotHostIdsToPrune)
  }

  /// Computes which activities to keep, update, or end and which local snapshot entries to prune
  /// once ending completes.
  public static func plan(
    activities: [LiveActivityDescriptor],
    draftHostIds: Set<String>,
    liveHostIds: Set<String>,
    activeHostIds: Set<String>,
    snapshot: LocalActivitySnapshot,
    opener: PushOpener?,
    enabled: Bool,
    now: Date = .now
  ) -> LiveActivitySyncPlan {
    let allSnapshotHosts = Set(snapshot.entries.keys).union(snapshot.previous.keys)
    if !enabled {
      return LiveActivitySyncPlan(
        idsToEnd: Set(activities.map(\.id)),
        primaryByHost: [:],
        snapshotHostIdsToPrune: allSnapshotHosts)
    }

    var byHost: [String: [LiveActivityDescriptor]] = [:]
    var idsToEnd: Set<String> = []

    for activity in activities {
      switch activity.owner {
      case .host(let hostId):
        if !activeHostIds.contains(hostId) {
          idsToEnd.insert(activity.id)
        } else {
          byHost[hostId, default: []].append(activity)
        }
      case .nobody:
        idsToEnd.insert(activity.id)
      case .unknown:
        // If the remote opener is available and the state itself is definitely empty/expired, end it.
        if hasValidContent(
          stateSealed: activity.stateSealed, staleDate: activity.staleDate, snapshot: snapshot, opener: opener, now: now
        ) == false {
          idsToEnd.insert(activity.id)
        }
      }
    }

    var primaryByHost: [String: LiveActivityDescriptor] = [:]

    for (hostId, list) in byHost {
      if draftHostIds.contains(hostId) {
        if let primary = list.last {
          primaryByHost[hostId] = primary
          if list.count > 1 {
            idsToEnd.formUnion(list.dropLast().map(\.id))
          }
        }
        continue
      }

      if liveHostIds.contains(hostId) {
        // The host is live and confirms nothing should be shown: end every activity for it.
        idsToEnd.formUnion(list.map(\.id))
        continue
      }

      // Host is temporarily offline or not yet live: keep at most one valid activity and end
      // duplicates, expired activities, empty count==0 activities, or orphaned local markers.
      var valid: [LiveActivityDescriptor] = []
      for activity in list {
        let stateValid = hasValidContent(
          stateSealed: activity.stateSealed, staleDate: activity.staleDate, snapshot: snapshot, opener: opener, now: now
        )
        if stateValid == false {
          idsToEnd.insert(activity.id)
        } else {
          valid.append(activity)
        }
      }
      if valid.count > 1 {
        idsToEnd.formUnion(valid.dropLast().map(\.id))
      }
    }

    // Track local snapshot host ids still referenced by any activity that is NOT being ended.
    var survivingLocalHosts: Set<String> = []
    for activity in activities where !idsToEnd.contains(activity.id) {
      if let marker = LocalActivitySnapshot.parseStateMarker(activity.stateSealed) {
        survivingLocalHosts.insert(marker.hostId)
      }
    }

    var snapshotHostIdsToPrune: Set<String> = []
    for hostId in allSnapshotHosts where !draftHostIds.contains(hostId) && !survivingLocalHosts.contains(hostId) {
      if !activeHostIds.contains(hostId) || liveHostIds.contains(hostId) || byHost[hostId] == nil
        || (byHost[hostId]?.allSatisfy { idsToEnd.contains($0.id) } == true)
      {
        snapshotHostIdsToPrune.insert(hostId)
      }
    }

    return LiveActivitySyncPlan(
      idsToEnd: idsToEnd, primaryByHost: primaryByHost, snapshotHostIdsToPrune: snapshotHostIdsToPrune)
  }
}

/// Tracks ActivityKit update push tokens per activity instance so ending a duplicate or stale
/// activity never clears a newer active activity's token for the same host.
public struct LiveActivityTokenTracker: Equatable, Sendable {
  private struct Entry: Equatable, Sendable {
    var hostId: String
    var token: String?
    var order: UInt64
  }

  private var entries: [String: Entry] = [:]
  private var nextOrder: UInt64 = 0

  public init() {}

  public mutating func register(activityId: String, hostId: String) {
    guard entries[activityId] == nil else { return }
    nextOrder += 1
    entries[activityId] = Entry(hostId: hostId, token: nil, order: nextOrder)
  }

  /// Stores an updated push token for `activityId`. Returns true if the host's effective token changed.
  @discardableResult
  public mutating func setToken(_ token: String, for activityId: String, hostId: String) -> Bool {
    let before = self.token(for: hostId)
    if var existing = entries[activityId] {
      existing.hostId = hostId
      existing.token = token
      entries[activityId] = existing
    } else {
      nextOrder += 1
      entries[activityId] = Entry(hostId: hostId, token: token, order: nextOrder)
    }
    return self.token(for: hostId) != before
  }

  /// Removes a finished activity and reports whether the host still has another active activity
  /// and whether its effective update token changed.
  @discardableResult
  public mutating func remove(activityId: String) -> (hostId: String, hostStillActive: Bool, tokenChanged: Bool)? {
    guard let existing = entries[activityId] else { return nil }
    let before = token(for: existing.hostId)
    entries.removeValue(forKey: activityId)
    let after = token(for: existing.hostId)
    let stillActive = entries.values.contains { $0.hostId == existing.hostId }
    return (existing.hostId, stillActive, before != after)
  }

  public func token(for hostId: String) -> String? {
    entries.values
      .filter { $0.hostId == hostId && $0.token != nil }
      .max(by: { $0.order < $1.order })?
      .token
  }

  public func hasActivity(for hostId: String) -> Bool {
    entries.values.contains { $0.hostId == hostId }
  }
}

/// Decision for whether a local Live Activity update should apply immediately, skip, or wait for
/// the running-state cooldown to expire.
public enum LiveActivityUpdateDecision: Equatable, Sendable {
  case skip
  case applyNow
  case deferFor(TimeInterval)
}

/// Coalesces minor in-flight `running` local Live Activity updates (such as tool `body`, `phase`,
/// or `activityKind` churn) so ActivityKit does not repeatedly bounce the Dynamic Island icon,
/// while applying urgent state transitions immediately.
public enum LiveActivityThrottle {
  /// Minimum interval between minor local `running` refreshes.
  public static let runningMinInterval: TimeInterval = 10

  public static func decision(
    previousFingerprint: JSONValue?,
    previousUrgentFingerprint: JSONValue?,
    previousAppliedAt: Date?,
    activeMatchesCurrentEntry: Bool,
    nextFingerprint: JSONValue,
    nextUrgentFingerprint: JSONValue,
    isRunning: Bool,
    force: Bool,
    now: Date,
    minInterval: TimeInterval = runningMinInterval
  ) -> LiveActivityUpdateDecision {
    if activeMatchesCurrentEntry, previousFingerprint == nextFingerprint {
      return .skip
    }
    guard !force, isRunning, activeMatchesCurrentEntry,
      previousUrgentFingerprint == nextUrgentFingerprint,
      let previousAppliedAt
    else {
      return .applyNow
    }
    let elapsed = now.timeIntervalSince(previousAppliedAt)
    if elapsed >= minInterval {
      return .applyNow
    }
    return .deferFor(max(0.25, minInterval - elapsed))
  }
}

/// Pure session selection and cross-host arbitration rules for Live Activities so the Dynamic Island
/// follows the session the user left the app from instead of always picking the first filtered item.
public enum LiveActivitySessionPicker {
  /// Picks the winning running session within a single host:
  /// 1. The focused session itself (even if it is a subagent or started earlier)
  /// 2. The most recently started running child of the focused session
  /// 3. Fallback: top-level sessions before subagents, newest `timestamp` first
  public static func pickRunning<S>(
    _ candidates: [S],
    focusedSessionId: String?,
    id: (S) -> String,
    parentId: (S) -> String?,
    timestamp: (S) -> Double
  ) -> (session: S, isFocused: Bool)? {
    if let focusedSessionId {
      if let exact = candidates.first(where: { id($0) == focusedSessionId }) {
        return (exact, true)
      }
      if let child =
        candidates
        .filter({ parentId($0) == focusedSessionId })
        .max(by: { timestamp($0) < timestamp($1) })
      {
        return (child, true)
      }
    }
    guard
      let fallback = candidates.max(by: { lhs, rhs in
        let lhsTop = parentId(lhs) == nil
        let rhsTop = parentId(rhs) == nil
        if lhsTop != rhsTop { return !lhsTop && rhsTop }
        return timestamp(lhs) < timestamp(rhs)
      })
    else { return nil }
    return (fallback, false)
  }

  /// Picks the winning session within a same-priority bucket (`waiting`, `error`, `turn-ended`),
  /// preferring the focused session over newer unfocused sessions.
  public static func pickByTimestamp<S>(
    _ candidates: [S],
    focusedSessionId: String?,
    id: (S) -> String,
    timestamp: (S) -> Double
  ) -> (session: S, isFocused: Bool)? {
    if let focusedSessionId, let exact = candidates.first(where: { id($0) == focusedSessionId }) {
      return (exact, true)
    }
    guard let fallback = candidates.max(by: { timestamp($0) < timestamp($1) }) else { return nil }
    return (fallback, false)
  }

  /// Whether a candidate host draft beats the current global winner across paired hosts.
  /// Lower priority number wins first; within the same tier, a focused draft beats unfocused drafts
  /// regardless of timestamp; otherwise the newer timestamp wins.
  public static func isPreferred(
    candidatePriority: Int,
    candidateFocused: Bool,
    candidateTimestamp: Double,
    overPriority currentPriority: Int,
    currentFocused: Bool,
    currentTimestamp: Double
  ) -> Bool {
    if candidatePriority != currentPriority {
      return candidatePriority < currentPriority
    }
    if candidateFocused != currentFocused {
      return candidateFocused
    }
    return candidateTimestamp > currentTimestamp
  }
}
