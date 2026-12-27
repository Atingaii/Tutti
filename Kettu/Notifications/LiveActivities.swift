import ActivityKit
import Foundation
import KettuKit
import UIKit
import os

/// Desired global Live Activity state with stable full and urgent fingerprints to skip redundant
/// disk/ActivityKit writes and throttle minor in-flight running updates.
struct LocalActivityDraft: Equatable {
  /// Priority rank used for global cross-host arbitration (smaller = higher priority).
  var priority: Int
  /// Sort timestamp (ms) used to break ties within the same priority tier (newer wins).
  var sortTimestamp: Double
  /// Whether this draft represents the session the user currently has open in the app.
  var isFocused: Bool = false
  var appHostId: String
  var platform: String?
  /// Stable full payload fingerprint excluding volatile timestamps (`at`).
  var fingerprint: JSONValue
  /// High-priority semantic fingerprint used to bypass running-state throttling on key transitions.
  var urgentFingerprint: JSONValue
  /// Whether this draft represents an in-flight running state eligible for minor-churn throttling.
  var isRunning: Bool
  /// Full v=1 payload JSON written to the App Group container for the Widget Extension.
  var payload: JSONValue
  /// Explicit expiry date bounding the activity lifetime so stale cards never tick indefinitely.
  var staleDate: Date?
  /// Optional dismiss key for terminal states (`error`, `ended`, `limit`).
  var dismissKey: String?
  /// Normalized state descriptor used by `LiveActivitySoundGate` to trigger transition sounds.
  var soundState: LiveActivitySoundState
  /// Privacy-aware alert title and body used with `AlertConfiguration` on key state transitions.
  var alertTitle: String
  var alertBody: String
}

/// Coordinates a single global authoritative Kettu Live Activity on this iPhone:
/// - Enforces at most ONE active Live Activity across all paired hosts, always displaying the
///   highest-priority state globally (`waiting > error > running > ended > limit`).
/// - Uses `PushOpener.sharedForLiveActivity()` (backed by `LiveActivityKeyStore` in the App Group)
///   so reconciliation never touches `securityd` / Keychain.
/// - Hands off cleanly between foreground local writes and background APNs updates without
///   dual-write races, supports instant 1.2s optimistic feedback on interactive taps, and provides
///   one-tap immediate dismissal with suppression persistence.
@MainActor
final class LiveActivities {
  private typealias Waiting = Activity<WaitingRequestsAttributes>

  private struct AppliedState {
    var hostId: String
    var fingerprint: JSONValue
    var urgentFingerprint: JSONValue
    var appliedAt: Date
  }

  private(set) var startToken: String?
  private var tokenTracker = LiveActivityTokenTracker()
  /// The single host currently owning the active global Live Activity, if any.
  private var authoritativeHostId: String?
  private var followed: Set<String> = []
  /// Activity ids created locally by this process so `activityUpdates` does not double-reconcile them.
  private var localActivityIds: Set<String> = []
  private var changed: () -> Void = {}
  private var onActivityUpdate: () -> Void = {}
  /// Most recent local state applied to the global activity to deduplicate and throttle updates.
  private var lastApplied: AppliedState?
  /// Gates key Live Activity state-transition sounds so running progress stays strictly silent.
  private var soundGate = LiveActivitySoundGate()
  /// True once the app has written its final background handover state and yielded writes to APNs.
  private var backgroundHandoverActive = false
  /// Serializes local sync, feedback, and end operations so App Group writes and ActivityKit never race.
  private var syncTask: Task<Void, Never>?
  /// Wakes reconciliation when the earliest future `staleDate` passes.
  private var expiryTask: Task<Void, Never>?
  /// Flushes trailing-edge throttled local `running` updates once the cooldown elapses.
  private var throttleTask: Task<Void, Never>?

  /// Subscribes to push-to-start tokens and activity lifecycle updates.
  func start(changed: @escaping () -> Void, onActivityUpdate: @escaping () -> Void = {}) {
    self.changed = changed
    self.onActivityUpdate = onActivityUpdate
    if let token = Waiting.pushToStartToken {
      startToken = PushTarget.hex(token)
    }
    for activity in Waiting.activities { follow(activity) }
    cleanupInvalidNow()
    Task { [weak self] in
      for await token in Waiting.pushToStartTokenUpdates {
        guard let self else { return }
        let hex = PushTarget.hex(token)
        guard hex != self.startToken else { continue }
        self.startToken = hex
        self.changed()
      }
    }
    Task { [weak self] in
      for await activity in Waiting.activityUpdates {
        guard let self else { return }
        self.follow(activity)
        if !self.localActivityIds.contains(activity.id) {
          self.handleExternalActivity(activity)
        }
      }
    }
  }

  /// Returns the active update push token ONLY for the single host owning the current global
  /// Live Activity so secondary hosts never push competing updates to the same Dynamic Island.
  func updateToken(host: String) -> String? {
    if let authoritativeHostId, authoritativeHostId != host {
      return nil
    }
    return tokenTracker.token(for: host)
  }

  /// Whether at least one Live Activity is currently active.
  var hasActive: Bool { !Waiting.activities.isEmpty }

  /// Resumes foreground local ownership and sweeps any invalid/stale activities.
  func enterForeground() {
    backgroundHandoverActive = false
    soundGate.resetForForegroundHandover()
    cleanupInvalidNow()
  }

  /// Marks background handover active after the final local snapshot has been flushed, preventing
  /// subsequent background ticks from racing incoming APNs updates.
  func markBackgroundHandover() {
    backgroundHandoverActive = true
  }

  /// Immediately ends any Live Activity owned by `host` and prunes its local snapshot.
  func end(host: String) {
    enqueue {
      if self.lastApplied?.hostId == host { self.lastApplied = nil }
      if self.authoritativeHostId == host { self.authoritativeHostId = nil }
      await Self.end { Self.owner(of: $0) == .host(host) }
      self.pruneLocalEntries(hostIds: [host])
    }
  }

  /// Immediately ends all Live Activities and records an optional terminal `dismissKey` in the
  /// App Group snapshot so subsequent sync cycles do not re-open the dismissed card.
  func dismissCurrent(dismissKey: String?) async {
    let task = Task { @MainActor in
      self.lastApplied = nil
      self.authoritativeHostId = nil
      self.soundGate.resetAll()
      self.expiryTask?.cancel()
      self.expiryTask = nil
      self.throttleTask?.cancel()
      self.throttleTask = nil
      if let folder = AppGroup.container {
        let file = AppGroupFile.liveActivity(in: folder)
        var snapshot = file.read() ?? LocalActivitySnapshot()
        if let dismissKey, !dismissKey.isEmpty {
          snapshot.markDismissed(dismissKey)
        }
        snapshot.entries.removeAll()
        snapshot.previous.removeAll()
        try? file.write(snapshot)
      }
      await Self.end { _ in true }
      self.changed()
    }
    enqueue { await task.value }
    await task.value
  }

  /// Immediately updates the active Live Activity to a brief status or confirmation state (`.feedback`)
  /// so interactive taps give instant visual acknowledgement even on cold background launch.
  /// Returns the previous waiting count if available.
  func showOptimisticFeedback(
    signingHostId: String,
    hostName: String,
    agentId: String?,
    requestText: String? = nil,
    knownPreviousCount: Int? = nil,
    tone: String,
    heading: String,
    pill: String? = nil,
    showsRemainingSubnote: Bool = true
  ) async -> Int {
    guard let folder = AppGroup.container else { return 0 }
    let active = Waiting.activities
    guard let target = active.last else { return 0 }

    let file = AppGroupFile.liveActivity(in: folder)
    var snapshot = file.read() ?? LocalActivitySnapshot()
    let opener = PushOpener.sharedForLiveActivity()

    // Inspect current displayed request to carry forward the waiting count across sending and
    // settled states, while taking the body only from the answered request itself.
    let previousShown = Self.inspectShown(activity: target, snapshot: snapshot, opener: opener)
    let feedback = LiveActivityFeedback(
      requestText: requestText,
      knownPreviousCount: knownPreviousCount,
      previousShown: previousShown)
    let hostKey: String =
      if let localHost = LocalActivitySnapshot.parseAttributesHostId(target.attributes.sealed) {
        localHost
      } else if let marker = LocalActivitySnapshot.parseStateMarker(target.content.state.sealed) {
        marker.hostId
      } else {
        signingHostId
      }
    let platform =
      snapshot.entries[hostKey]?.platform
      ?? AppGroupFile.pushHosts(in: folder).read()?.host(signingHostId)?.platform

    let nowMs = Date.now.timeIntervalSince1970 * 1000
    var payload: [String: JSONValue] = [
      "v": 1,
      "host": .string(signingHostId),
      "hostName": .string(hostName),
      "at": .double(nowMs),
      "tag": "local-feedback",
      "kind": "feedback",
      "tone": .string(tone),
      "title": .string(heading),
      "feedbackRemaining": .int(feedback.remaining),
    ]
    if let pill, !pill.isEmpty {
      payload["feedbackPill"] = .string(pill)
    }
    if showsRemainingSubnote {
      let subnote =
        feedback.remaining > 0
        ? String(localized: "\(feedback.remaining) more waiting…")
        : String(localized: "Dismissing…")
      payload["feedbackSubnote"] = .string(subnote)
    }
    if let bodyText = feedback.bodyText {
      payload["body"] = .string(bodyText)
    }
    if let agentId {
      payload["agentId"] = .string(agentId)
    }

    let token = String(UUID().uuidString.prefix(8)).lowercased()
    let activeToken = LocalActivitySnapshot.parseStateMarker(target.content.state.sealed)?.token
    let entry = LocalActivityEntry(
      token: token, appHostId: hostKey, platform: platform, payload: .object(payload))
    snapshot.set(entry, for: hostKey, preservingToken: activeToken)
    try? file.write(snapshot)

    let state = WaitingRequestsAttributes.ContentState(
      sealed: LocalActivitySnapshot.stateMarker(hostId: hostKey, token: token))
    let content = ActivityContent(
      state: state, staleDate: Date.now.addingTimeInterval(30), relevanceScore: 100)
    await Self.update(id: target.id, content: content)
    lastApplied = nil
    return feedback.previousCount
  }

  /// Immediately sweeps any active Live Activities that are unowned, expired, or carry empty /
  /// undecodable content so stale placeholder islands never linger when the app wakes.
  func cleanupInvalidNow() {
    enqueue {
      #if DEBUG
        if SystemGallery.isOn { return }
      #endif
      let active = Waiting.activities
      guard !active.isEmpty else { return }
      let now = Date.now
      let opener = PushOpener.sharedForLiveActivity()
      let hosts = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }
      let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
      var idsToEnd: Set<String> = []
      var endedHosts: Set<String> = []
      for activity in active {
        let owner = Self.owner(of: activity, opener: opener, hosts: hosts)
        let invalid =
          owner == .nobody
          || LiveActivityReconciler.hasValidContent(
            stateSealed: activity.content.state.sealed, staleDate: activity.content.staleDate,
            snapshot: snapshot, opener: opener, now: now) == false
        if invalid {
          idsToEnd.insert(activity.id)
          if case .host(let hostId) = owner {
            endedHosts.insert(hostId)
          }
        }
      }
      guard !idsToEnd.isEmpty else { return }
      let ending = idsToEnd
      await Self.end { ending.contains($0.id) }
      if let appliedHost = self.lastApplied?.hostId, endedHosts.contains(appliedHost) {
        self.lastApplied = nil
      }
      if let authHost = self.authoritativeHostId, endedHosts.contains(authHost) {
        self.authoritativeHostId = nil
      }
    }
  }

  /// Ends an active waiting Live Activity when a background withdrawal clears its request(s).
  func endWaitingActivityIfWithdrawn(hostId: String, sessionId: String?) async -> Bool {
    #if DEBUG
      if SystemGallery.isOn { return false }
    #endif
    let opener = PushOpener.sharedForLiveActivity()
    let hosts = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }
    let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    var idsToEnd: Set<String> = []
    for activity in Waiting.activities {
      let descriptor = LiveActivityDescriptor(
        id: activity.id,
        owner: Self.owner(of: activity, opener: opener, hosts: hosts),
        stateSealed: activity.content.state.sealed,
        staleDate: activity.content.staleDate)
      if LiveActivityReconciler.shouldEndOnWithdraw(
        descriptor: descriptor, hostId: hostId, sessionId: sessionId, snapshot: snapshot, opener: opener)
      {
        idsToEnd.insert(activity.id)
      }
    }
    guard !idsToEnd.isEmpty else { return false }
    let ending = idsToEnd
    await Self.end { ending.contains($0.id) }
    if lastApplied?.hostId == hostId { lastApplied = nil }
    if authoritativeHostId == hostId { authoritativeHostId = nil }
    pruneLocalEntries(hostIds: [hostId])
    return true
  }

  /// Immediately ends all Live Activities, then clears local snapshots.
  func endAll() {
    enqueue {
      self.lastApplied = nil
      self.authoritativeHostId = nil
      self.soundGate.resetAll()
      self.expiryTask?.cancel()
      self.expiryTask = nil
      self.throttleTask?.cancel()
      self.throttleTask = nil
      await Self.end { _ in true }
      self.clearLocalEntriesSync()
    }
  }

  /// Reconciles the single global authoritative Live Activity against the globally highest-priority
  /// draft across all paired hosts.
  func syncGlobal(
    draft: LocalActivityDraft?,
    liveHostIds: Set<String>,
    activeHostIds: Set<String>,
    enabled: Bool,
    force: Bool = false
  ) {
    enqueue {
      await self.applyGlobalSync(
        draft: draft, liveHostIds: liveHostIds, activeHostIds: activeHostIds, enabled: enabled, force: force)
    }
  }

  /// Has the next sync write what already shows once more, after a change to how it looks.
  func redraw() {
    enqueue { self.lastApplied = nil }
  }

  private func enqueue(_ work: @escaping @MainActor () async -> Void) {
    let previous = syncTask
    syncTask = Task { [weak self] in
      _ = await previous?.value
      guard self != nil, !Task.isCancelled else { return }
      await work()
    }
  }

  private func handleExternalActivity(_ activity: Waiting) {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let now = Date.now
    let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    let opener = PushOpener.sharedForLiveActivity()
    if LiveActivityReconciler.hasValidContent(
      stateSealed: activity.content.state.sealed, staleDate: activity.content.staleDate,
      snapshot: snapshot, opener: opener, now: now
    ) == false {
      let id = activity.id
      enqueue {
        await Self.end { $0.id == id }
      }
      return
    }
    onActivityUpdate()
  }

  private func handleContentUpdate(
    activityId: String, content: ActivityContent<WaitingRequestsAttributes.ContentState>
  ) {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let snapshot = AppGroup.container.flatMap { AppGroupFile.liveActivity(in: $0).read() } ?? LocalActivitySnapshot()
    let opener = PushOpener.sharedForLiveActivity()
    if LiveActivityReconciler.hasValidContent(
      stateSealed: content.state.sealed, staleDate: content.staleDate,
      snapshot: snapshot, opener: opener, now: .now
    ) == false {
      enqueue {
        await Self.end { $0.id == activityId }
      }
    }
  }

  private func applyGlobalSync(
    draft: LocalActivityDraft?,
    liveHostIds: Set<String>,
    activeHostIds: Set<String>,
    enabled: Bool,
    force: Bool
  ) async {
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    // After handing off to APNs during background transition, avoid fighting APNs with stale local writes.
    if backgroundHandoverActive && !force && UIApplication.shared.applicationState == .background {
      return
    }
    let allowed = enabled && ActivityAuthorizationInfo().areActivitiesEnabled
    let now = Date.now
    let file = AppGroup.container.map { AppGroupFile.liveActivity(in: $0) }
    var snapshot = file?.read() ?? LocalActivitySnapshot()
    snapshot.pruneDismissed(now: now)
    let opener = PushOpener.sharedForLiveActivity()
    let hosts = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }

    let existing = Waiting.activities
    let descriptors = existing.map { activity in
      LiveActivityDescriptor(
        id: activity.id,
        owner: Self.owner(of: activity, opener: opener, hosts: hosts),
        stateSealed: activity.content.state.sealed,
        staleDate: activity.content.staleDate)
    }

    let plan = LiveActivityReconciler.planGlobal(
      activities: descriptors,
      winningHostId: draft?.appHostId,
      liveHostIds: liveHostIds,
      activeHostIds: activeHostIds,
      snapshot: snapshot,
      opener: opener,
      enabled: allowed,
      now: now)

    if !allowed {
      lastApplied = nil
      authoritativeHostId = nil
      soundGate.resetAll()
      expiryTask?.cancel()
      expiryTask = nil
      throttleTask?.cancel()
      throttleTask = nil
      if !plan.idsToEnd.isEmpty {
        let ending = plan.idsToEnd
        await Self.end { ending.contains($0.id) }
      }
      if !plan.snapshotHostIdsToPrune.isEmpty, let file {
        var cleared = snapshot
        cleared.entries.removeAll()
        cleared.previous.removeAll()
        try? file.write(cleared)
      }
      return
    }

    let canRequestNew = UIApplication.shared.applicationState != .background
    var nextStaleDates: [Date] = []
    var deferredDelay: TimeInterval?
    let previousAuthHost = authoritativeHostId

    // End duplicates, losing hosts, expired, empty, and unowned activities BEFORE starting a new one
    // so iOS never briefly stacks two Dynamic Island instances.
    if !plan.idsToEnd.isEmpty {
      let ending = plan.idsToEnd
      await Self.end { ending.contains($0.id) }
    }

    if let draft {
      let hostId = draft.appHostId
      authoritativeHostId = hostId
      if let stale = draft.staleDate, stale > now {
        nextStaleDates.append(stale)
      }
      let primary = plan.primary
      let existingDisplayed: LiveActivitySoundState? =
        if let primary, let live = existing.first(where: { $0.id == primary.id }) {
          LiveActivitySoundState(shown: Self.inspectShown(activity: live, snapshot: snapshot, opener: opener))
        } else {
          nil
        }
      let activeLocalToken: String? =
        primary.flatMap { LocalActivitySnapshot.parseStateMarker($0.stateSealed) }
        .flatMap { $0.hostId == hostId ? $0.token : nil }
      let activeMatchesCurrentEntry: Bool =
        if let primary, let entry = snapshot.entries[hostId] {
          primary.stateSealed == LocalActivitySnapshot.stateMarker(hostId: hostId, token: entry.token)
        } else {
          false
        }
      let skipForRemoteBackground =
        !canRequestNew && primary != nil && activeLocalToken == nil
        && LiveActivityReconciler.hasValidContent(
          stateSealed: primary!.stateSealed, staleDate: primary!.staleDate,
          snapshot: snapshot, opener: opener, now: now) == true

      if !skipForRemoteBackground {
        var shouldWrite = true
        if primary != nil {
          let previous = lastApplied?.hostId == hostId ? lastApplied : nil
          switch LiveActivityThrottle.decision(
            previousFingerprint: previous?.fingerprint,
            previousUrgentFingerprint: previous?.urgentFingerprint,
            previousAppliedAt: previous?.appliedAt,
            activeMatchesCurrentEntry: activeMatchesCurrentEntry,
            nextFingerprint: draft.fingerprint,
            nextUrgentFingerprint: draft.urgentFingerprint,
            isRunning: draft.isRunning,
            force: force,
            now: now
          ) {
          case .skip:
            shouldWrite = false
          case .deferFor(let wait):
            deferredDelay = wait
            shouldWrite = false
          case .applyNow:
            shouldWrite = true
          }
        }

        if shouldWrite {
          let soundPreferences = NotificationsModel.shared.soundPreferences
          let themeSounds = ThemeSoundManager.shared.currentSnapshot
          let ledger = NotificationsModel.shared.mergedSoundLedger(now: now)
          let soundDecision = soundGate.evaluate(
            next: draft.soundState,
            existingDisplayed: existingDisplayed,
            preferences: soundPreferences,
            themeSounds: themeSounds,
            ledger: ledger,
            isAppActive: UIApplication.shared.applicationState == .active,
            isFocusedSession: draft.isFocused,
            now: now)

          let token = String(UUID().uuidString.prefix(8)).lowercased()
          let entry = LocalActivityEntry(
            token: token, appHostId: hostId, platform: draft.platform, payload: draft.payload)
          snapshot.set(entry, for: hostId, preservingToken: activeLocalToken)

          var persisted = true
          if let file {
            do {
              try file.write(snapshot)
            } catch {
              Logger.notifications.error("Could not write local Live Activity state: \(error.localizedDescription)")
              persisted = false
            }
          }

          if persisted {
            let state = WaitingRequestsAttributes.ContentState(
              sealed: LocalActivitySnapshot.stateMarker(hostId: hostId, token: token))
            let content = ActivityContent(state: state, staleDate: draft.staleDate, relevanceScore: 100)
            if let primary {
              let alertConfiguration: AlertConfiguration?
              if case .alert(_, let resolvedSound, let dedupeKey) = soundDecision {
                let alertSound: AlertConfiguration.AlertSound =
                  switch resolvedSound {
                  case .systemDefault, .silent: .default
                  case .named(let filename): .named(filename)
                  }
                alertConfiguration = AlertConfiguration(
                  title: LocalizedStringResource(stringLiteral: draft.alertTitle),
                  body: LocalizedStringResource(stringLiteral: draft.alertBody),
                  sound: alertSound)
                NotificationsModel.shared.recordSounded(dedupeKey, source: .liveActivity, now: now)
              } else {
                alertConfiguration = nil
              }
              await Self.update(id: primary.id, content: content, alertConfiguration: alertConfiguration)
              lastApplied = AppliedState(
                hostId: hostId, fingerprint: draft.fingerprint,
                urgentFingerprint: draft.urgentFingerprint, appliedAt: now)
            } else if canRequestNew {
              do {
                let attributes = WaitingRequestsAttributes(
                  sealed: LocalActivitySnapshot.attributesMarker(hostId: hostId))
                let activity = try Waiting.request(attributes: attributes, content: content, pushType: .token)
                localActivityIds.insert(activity.id)
                follow(activity)
                lastApplied = AppliedState(
                  hostId: hostId, fingerprint: draft.fingerprint,
                  urgentFingerprint: draft.urgentFingerprint, appliedAt: now)
                if case .alert(let scenario, let resolvedSound, let dedupeKey) = soundDecision {
                  NotificationsModel.shared.recordSounded(dedupeKey, source: .liveActivity, now: now)
                  ThemeSoundManager.shared.playResolvedForegroundSound(
                    resolvedSound, scenario: scenario, preferences: soundPreferences)
                }
              } catch {
                Logger.notifications.error("Could not start local Live Activity: \(error.localizedDescription)")
              }
            }
          }
        }
      }
    } else {
      lastApplied = nil
      _ = soundGate.evaluate(
        next: nil,
        existingDisplayed: nil,
        preferences: NotificationsModel.shared.soundPreferences,
        themeSounds: ThemeSoundManager.shared.currentSnapshot,
        ledger: NotificationsModel.shared.mergedSoundLedger(now: now),
        isAppActive: UIApplication.shared.applicationState == .active,
        isFocusedSession: false,
        now: now)
      // Preserve authoritativeHostId only if a single valid offline-host activity survived.
      let surviving = descriptors.first { !plan.idsToEnd.contains($0.id) }
      if case .host(let survivingHost)? = surviving?.owner {
        authoritativeHostId = survivingHost
      } else {
        authoritativeHostId = nil
      }
    }

    if previousAuthHost != authoritativeHostId {
      changed()
    }

    if !plan.snapshotHostIdsToPrune.isEmpty, let file {
      var pruned = false
      for hostId in plan.snapshotHostIdsToPrune where snapshot.remove(hostId: hostId) {
        pruned = true
      }
      if pruned {
        try? file.write(snapshot)
      }
    }

    for descriptor in descriptors where !plan.idsToEnd.contains(descriptor.id) {
      if let stale = descriptor.staleDate, stale > now {
        nextStaleDates.append(stale)
      }
    }
    scheduleExpiry(nextDate: nextStaleDates.min(), now: now)
    scheduleThrottle(delay: deferredDelay)
  }

  private func scheduleThrottle(delay: TimeInterval?) {
    throttleTask?.cancel()
    throttleTask = nil
    guard let delay else { return }
    throttleTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0.25, delay)))
      guard let self, !Task.isCancelled else { return }
      self.onActivityUpdate()
    }
  }

  private func scheduleExpiry(nextDate: Date?, now: Date) {
    expiryTask?.cancel()
    expiryTask = nil
    guard let nextDate else { return }
    let delay = max(1, nextDate.timeIntervalSince(now) + 0.5)
    expiryTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard let self, !Task.isCancelled else { return }
      self.onActivityUpdate()
    }
  }

  private func pruneLocalEntries(hostIds: Set<String>) {
    guard let container = AppGroup.container else { return }
    let file = AppGroupFile.liveActivity(in: container)
    guard var snapshot = file.read() else { return }
    var changed = false
    for hostId in hostIds where snapshot.remove(hostId: hostId) {
      changed = true
    }
    if changed {
      try? file.write(snapshot)
    }
  }

  private func clearLocalEntriesSync() {
    guard let container = AppGroup.container else { return }
    let file = AppGroupFile.liveActivity(in: container)
    guard var snapshot = file.read(), !snapshot.entries.isEmpty || !snapshot.previous.isEmpty else { return }
    snapshot.entries.removeAll()
    snapshot.previous.removeAll()
    try? file.write(snapshot)
  }

  private nonisolated static func inspectShown(
    activity: Waiting, snapshot: LocalActivitySnapshot, opener: PushOpener?
  ) -> LiveActivityShown {
    let sealed = activity.content.state.sealed
    if let marker = LocalActivitySnapshot.parseStateMarker(sealed),
      let entry = snapshot.entry(hostId: marker.hostId, token: marker.token),
      let content = PushContent(localJSON: entry.payload)
    {
      return LiveActivityShown(content)
    }
    return LiveActivityShown(opener?.open(sealed))
  }

  private nonisolated static func update(
    id: String,
    content: ActivityContent<WaitingRequestsAttributes.ContentState>,
    alertConfiguration: AlertConfiguration? = nil
  ) async {
    guard let activity = Waiting.activities.first(where: { $0.id == id }) else { return }
    if let alertConfiguration {
      await activity.update(content, alertConfiguration: alertConfiguration)
    } else {
      await activity.update(content)
    }
  }

  private nonisolated static func end(where matches: (Waiting) -> Bool) async {
    let active = Waiting.activities
    guard !active.isEmpty else { return }
    for activity in active where matches(activity) {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// Re-checks activities that could not be followed earlier (for example before first unlock).
  func followAgain() {
    let active = Waiting.activities
    guard !active.isEmpty else { return }
    for activity in active { follow(activity) }
  }

  private func follow(_ activity: Waiting) {
    guard !followed.contains(activity.id) else { return }
    #if DEBUG
      if SystemGallery.isOn { return }
    #endif
    let host: String
    switch Self.owner(of: activity) {
    case .host(let id): host = id
    case .nobody:
      let id = activity.id
      enqueue { await Self.end { $0.id == id } }
      return
    case .unknown: return
    }
    let activityId = activity.id
    followed.insert(activityId)
    tokenTracker.register(activityId: activityId, hostId: host)
    if authoritativeHostId == nil {
      authoritativeHostId = host
    }
    if let token = activity.pushToken,
      tokenTracker.setToken(PushTarget.hex(token), for: activityId, hostId: host)
    {
      changed()
    }
    Task { [weak self] in
      for await token in activity.pushTokenUpdates {
        guard let self else { return }
        if self.tokenTracker.setToken(PushTarget.hex(token), for: activityId, hostId: host) {
          self.changed()
        }
      }
    }
    Task { [weak self] in
      for await content in activity.contentUpdates {
        guard let self else { return }
        self.handleContentUpdate(activityId: activityId, content: content)
      }
    }
    Task { [weak self] in
      for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
        guard let self else { return }
        self.followed.remove(activityId)
        self.localActivityIds.remove(activityId)
        if let result = self.tokenTracker.remove(activityId: activityId) {
          if !result.hostStillActive {
            if self.lastApplied?.hostId == result.hostId { self.lastApplied = nil }
            if self.authoritativeHostId == result.hostId { self.authoritativeHostId = nil }
          }
          if result.tokenChanged {
            self.changed()
          }
        }
        return
      }
    }
  }

  /// Resolves which app host owns a Live Activity from its local marker or sealed remote attributes.
  private nonisolated static func owner(
    of activity: Waiting, opener: PushOpener? = PushOpener.sharedForLiveActivity(),
    hosts: PushHosts? = AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read() }
  ) -> LiveActivityOwner {
    LiveActivityOwner(attributes: activity.attributes.sealed, opener: opener, hosts: hosts)
  }
}
