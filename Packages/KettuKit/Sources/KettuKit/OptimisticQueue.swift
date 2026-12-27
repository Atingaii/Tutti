import Foundation

/// A locally queued prompt held in `OptimisticQueue` while waiting for `sessions.queue`
/// acknowledgement and authoritative `session.patches` reconciliation.
public struct PendingQueuedPrompt: Hashable, Sendable, Identifiable {
  /// Prefix identifying locally inserted optimistic queue items before the host returns `itemId`.
  public static let idPrefix = "optimistic-queue:"

  /// Local identifier generated before `sessions.queue` returns, preserved across promotion so
  /// RPC callbacks can confirm or roll back the exact pending item even under concurrent sends.
  public let localId: String
  /// Authoritative host `itemId` once `sessions.queue` acknowledges the item; `nil` while the RPC
  /// is still in flight.
  public private(set) var hostId: String?
  /// Message content rendered in `ComposerQueue` and used for host-queue / echo deduplication.
  public let content: [UserContent]
  /// Optional passage-comment summary matching `sessions.queue`'s `comments` parameter.
  public let comments: QueuedComments?
  /// Client-side submission timestamp in milliseconds since 1970.
  public let sentAtMs: Double
  /// Last non-optimistic entry ID in the thread when queued, scoping snapshot echo reconciliation.
  public let afterEntryId: String?
  /// Whether the thread had no non-optimistic entries when queued.
  public let wasEmpty: Bool
  /// Host queue IDs already known before this pending send, preventing pending content matching
  /// from binding to an earlier identically worded queued item.
  public private(set) var knownHostQueueIds: Set<String>
  /// Monotonic local tick when `hostId` was confirmed, enabling causal pruning on snapshots
  /// requested after confirmation.
  public private(set) var confirmedTick: UInt64?

  public init(
    localId: String,
    hostId: String? = nil,
    content: [UserContent],
    comments: QueuedComments? = nil,
    sentAtMs: Double,
    afterEntryId: String?,
    wasEmpty: Bool,
    knownHostQueueIds: Set<String> = [],
    confirmedTick: UInt64? = nil
  ) {
    self.localId = localId
    self.hostId = hostId
    self.content = content
    self.comments = comments
    self.sentAtMs = sentAtMs
    self.afterEntryId = afterEntryId
    self.wasEmpty = wasEmpty
    self.knownHostQueueIds = knownHostQueueIds
    self.confirmedTick = confirmedTick
  }

  /// Effective `QueuedPrompt.id`: the real host `itemId` once acknowledged, otherwise `localId`.
  public var id: String { hostId ?? localId }

  /// True while `sessions.queue` is still in flight and no host `itemId` has been returned yet.
  public var isPending: Bool { hostId == nil }

  public static func isOptimistic(id: String) -> Bool {
    id.hasPrefix(idPrefix)
  }

  /// Materializes a `QueuedPrompt` suitable for rendering in `ComposerQueue`.
  public var prompt: QueuedPrompt {
    QueuedPrompt(
      id: id,
      content: content,
      at: sentAtMs,
      comments: comments
    )
  }

  mutating func confirm(hostId: String, tick: UInt64) {
    self.hostId = hostId
    self.confirmedTick = tick
  }

  mutating func noteKnownHostQueueId(_ id: String) {
    knownHostQueueIds.insert(id)
  }
}

/// Manages optimistic queued prompts for a single session so running-turn `sessions.queue` sends
/// appear immediately in `ComposerQueue` even when relay backpressure delays `session.patches`:
/// - Inserts a `.pending` placeholder before `sessions.queue` returns and rolls it back on RPC error.
/// - Promotes the placeholder in place to its authoritative host `itemId` upon RPC acknowledgement
///   (or removes it immediately when the host returns `itemId: nil` for immediate dispatch).
/// - Deduplicates against host `session.update` patches regardless of whether patches arrive before
///   or after the `sessions.queue` response, and settles items that drained into `entry.add(.user)`
///   during coalesced patch bursts or reconnect snapshots without leaving ghost cards behind.
public struct OptimisticQueue: Equatable, Sendable {
  private enum SettledPending: Equatable, Sendable {
    case matchedHostQueue(hostId: String, original: PendingQueuedPrompt)
    case dispatched
  }

  private static let maxObservedHostIds = 128
  private static let maxTrackedAuxIds = 64

  /// Optimistic queued prompts currently overlaid onto the host queue, in submission order.
  public private(set) var items: [PendingQueuedPrompt] = []

  /// Monotonic logical tick incremented on confirmation and local removal, used for causal
  /// snapshot reconciliation without relying on wall-clock alignment.
  public private(set) var currentTick: UInt64 = 0

  /// Bounded history of host queue IDs observed in `session.update` patches or snapshots,
  /// preventing stale late RPC callbacks from resurrecting items that already arrived and drained.
  private var observedHostQueueIds: Set<String> = []
  private var observedHostQueueOrder: [String] = []

  /// Host item IDs already confirmed removed via `sessions.unqueue` on this device, keyed by the
  /// local tick at removal so stale pre-unqueue patches cannot briefly flash the card back.
  private var locallyRemovedIds: [String: UInt64] = [:]
  private var locallyRemovedOrder: [String] = []

  /// Pending local IDs already settled by a host patch or snapshot before their `sessions.queue`
  /// RPC response arrived.
  private var settledPending: [String: SettledPending] = [:]
  private var settledPendingOrder: [String] = []

  public init() {}

  public var isEmpty: Bool { items.isEmpty }

  /// Appends a pending optimistic queued prompt before `sessions.queue` completes.
  @discardableResult
  public mutating func enqueue(
    content: [UserContent],
    comments: QueuedComments? = nil,
    in thread: ThreadState?,
    localId: String = "\(PendingQueuedPrompt.idPrefix)\(UUID().uuidString)",
    at date: Date = .now
  ) -> PendingQueuedPrompt {
    let ms = (date.timeIntervalSince1970 * 1000).rounded()
    let after = thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
    var knownIds = Set((thread?.session.queue ?? []).map(\.id))
    knownIds.formUnion(observedHostQueueIds)
    let item = PendingQueuedPrompt(
      localId: localId,
      hostId: nil,
      content: content,
      comments: comments,
      sentAtMs: ms,
      afterEntryId: after,
      wasEmpty: after == nil,
      knownHostQueueIds: knownIds,
      confirmedTick: nil
    )
    items.append(item)
    return item
  }

  /// Resolves a previously enqueued `localId` once `sessions.queue` responds.
  /// - When `itemId == nil`, the host dispatched the prompt immediately rather than queueing it,
  ///   so the optimistic queue item is removed.
  /// - When `itemId` is non-nil and not yet present in `currentHostQueue` or prior observations,
  ///   promotes the pending item in place to carry the real host `itemId`.
  /// - Returns `true` when `items` changed.
  @discardableResult
  public mutating func confirm(
    localId: String,
    itemId: String?,
    currentHostQueue: [QueuedPrompt]
  ) -> Bool {
    guard let hostId = itemId else {
      let removed = removeLocal(localId)
      removeSettledPending(localId)
      return removed
    }

    let alreadyKnownOnHost =
      currentHostQueue.contains { $0.id == hostId }
      || observedHostQueueIds.contains(hostId)
      || locallyRemovedIds[hostId] != nil

    if let index = items.firstIndex(where: { $0.localId == localId }) {
      if alreadyKnownOnHost {
        items.remove(at: index)
        return true
      }
      currentTick &+= 1
      items[index].confirm(hostId: hostId, tick: currentTick)
      return true
    }

    if let settled = removeSettledPending(localId) {
      switch settled {
      case .dispatched:
        return false
      case .matchedHostQueue(let matchedId, var original):
        if matchedId == hostId || alreadyKnownOnHost {
          return false
        }
        // Out-of-order concurrent identical RPCs: the earlier host patch matched another send and
        // this `hostId` has not yet appeared in host patches.
        currentTick &+= 1
        original.confirm(hostId: hostId, tick: currentTick)
        items.append(original)
        return true
      }
    }

    return false
  }

  /// Inserts an already-acknowledged host `itemId` when a non-queue-optimistic path (such as idle
  /// fallback to queue, Summarize-first follow-up, failed steer/sendNow, or held-queue drain)
  /// receives a queued `itemId` before its `session.patches` update arrives.
  @discardableResult
  public mutating func insertConfirmed(
    hostId: String,
    content: [UserContent],
    comments: QueuedComments? = nil,
    afterEntryId: String?,
    wasEmpty: Bool,
    currentHostQueue: [QueuedPrompt],
    currentThread: ThreadState? = nil,
    ownDeviceId: String? = nil,
    at date: Date = .now
  ) -> Bool {
    guard
      !currentHostQueue.contains(where: { $0.id == hostId }),
      !observedHostQueueIds.contains(hostId),
      locallyRemovedIds[hostId] == nil,
      !items.contains(where: { $0.hostId == hostId })
    else {
      return false
    }
    let ms = (date.timeIntervalSince1970 * 1000).rounded()
    if let currentThread,
      Self.hasMatchingDispatchedEcho(
        content: content,
        afterEntryId: afterEntryId,
        wasEmpty: wasEmpty,
        sentAtMs: ms,
        in: currentThread,
        ownDeviceId: ownDeviceId
      )
    {
      recordObservedHostQueueId(hostId)
      return false
    }
    currentTick &+= 1
    let item = PendingQueuedPrompt(
      localId: "\(PendingQueuedPrompt.idPrefix)confirmed:\(hostId)",
      hostId: hostId,
      content: content,
      comments: comments,
      sentAtMs: ms,
      afterEntryId: afterEntryId,
      wasEmpty: wasEmpty,
      knownHostQueueIds: [],
      confirmedTick: currentTick
    )
    items.append(item)
    return true
  }

  /// Removes a pending optimistic queue item after `sessions.queue` fails.
  @discardableResult
  public mutating func rollback(localId: String) -> Bool {
    removeSettledPending(localId)
    return removeLocal(localId)
  }

  /// Records that `hostId` was explicitly removed via `sessions.unqueue` on this device so it
  /// disappears immediately even if `session.patches` is delayed behind relay congestion.
  public mutating func markRemoved(hostId: String) {
    items.removeAll { $0.hostId == hostId }
    currentTick &+= 1
    recordLocallyRemoved(hostId, tick: currentTick)
  }

  /// Discards a stale confirmed optimistic item after the host rejects an action on it with
  /// `not_found`, proving it was already dispatched or removed on the host.
  @discardableResult
  public mutating func discardMissing(hostId: String) -> Bool {
    recordObservedHostQueueId(hostId)
    let before = items.count
    items.removeAll { $0.hostId == hostId }
    return items.count != before
  }

  /// Clears all optimistic queue state when the session is released, forgotten, or closed.
  public mutating func clear() {
    items.removeAll()
    observedHostQueueIds.removeAll()
    observedHostQueueOrder.removeAll()
    locallyRemovedIds.removeAll()
    locallyRemovedOrder.removeAll()
    settledPending.removeAll()
    settledPendingOrder.removeAll()
  }

  /// Returns the effective queue to display in `ComposerQueue`, overlaying pending and confirmed
  /// optimistic items onto `hostQueue` without duplicating any ID or showing locally unqueued IDs.
  public func merged(with hostQueue: [QueuedPrompt]) -> [QueuedPrompt] {
    var result: [QueuedPrompt] =
      locallyRemovedIds.isEmpty
      ? hostQueue
      : hostQueue.filter { locallyRemovedIds[$0.id] == nil }
    guard !items.isEmpty else { return result }

    let existingIds = Set(result.map(\.id))
    let extras = items.compactMap { item -> QueuedPrompt? in
      let prompt = item.prompt
      if existingIds.contains(prompt.id) || locallyRemovedIds[prompt.id] != nil {
        return nil
      }
      return prompt
    }
    guard !extras.isEmpty else { return result }

    // Match host insertion order: user prompts sit ahead of trailing legacy auto-report items.
    if let autoReportIndex = result.firstIndex(where: { $0.kettu == true && $0.from?.ended != nil }) {
      result.insert(contentsOf: extras, at: autoReportIndex)
    } else {
      result.append(contentsOf: extras)
    }
    return result
  }

  /// Reconciles optimistic queued items against incremental `PatchBatch`es after `ThreadState`
  /// has applied them.
  /// - Returns confirmed host item IDs that were observed to have drained/dispatched so callers
  ///   can prune any local queue-edit snapshots for them.
  @discardableResult
  public mutating func reconcilePatches(
    _ batches: [PatchBatch],
    after seq: Int,
    previousHostQueue: [QueuedPrompt],
    currentHostQueue: [QueuedPrompt],
    sessionStatus: SessionStatus,
    ownDeviceId: @autoclosure () -> String?,
    claimedUserEntryIds: Set<String> = []
  ) -> Set<String> {
    let relevant = batches.filter { $0.seq > seq }
    guard !relevant.isEmpty else { return [] }

    if sessionStatus == .closed {
      clear()
      return []
    }

    var hasReset = false
    var intermediateQueues: [[QueuedPrompt]] = []
    var addedUsers: [UserEntry] = []

    for batch in relevant {
      for patch in batch.patches {
        switch patch {
        case .threadReset:
          hasReset = true
        case .sessionUpdate(let changes):
          if let queueValue = changes["queue"],
            let decoded = try? queueValue.decode(as: [QueuedPrompt].self)
          {
            intermediateQueues.append(decoded)
          }
        case .entryAdd(let entryJSON):
          guard case .user(let user) = ThreadEntry(json: entryJSON),
            !claimedUserEntryIds.contains(user.id),
            OptimisticSendQueue.isOwnEcho(user, ownDeviceId: ownDeviceId())
          else { continue }
          addedUsers.append(user)
        default:
          continue
        }
      }
    }

    var allSeenHostQueueIds: Set<String> = []
    var candidateHostItems: [QueuedPrompt] = []
    var seenCandidateIds: Set<String> = []
    for queue in intermediateQueues + [currentHostQueue] {
      for prompt in queue {
        recordObservedHostQueueId(prompt.id)
        allSeenHostQueueIds.insert(prompt.id)
        if seenCandidateIds.insert(prompt.id).inserted {
          candidateHostItems.append(prompt)
        }
      }
    }

    let currentHostQueueIds = Set(currentHostQueue.map(\.id))
    pruneLocallyRemovedIds(currentHostQueueIds: currentHostQueueIds)

    guard !items.isEmpty else { return [] }

    var drainedHostIds: Set<String> = []
    var matchedCandidateIds: Set<String> = []

    // 1. Exact hostId reconciliation for confirmed items.
    var remaining: [PendingQueuedPrompt] = []
    remaining.reserveCapacity(items.count)
    for item in items {
      if let hostId = item.hostId, allSeenHostQueueIds.contains(hostId) {
        matchedCandidateIds.insert(hostId)
        if !currentHostQueueIds.contains(hostId) {
          drainedHostIds.insert(hostId)
        }
        continue
      }
      remaining.append(item)
    }

    // 2. Own-device content matching for pending items whose patch arrived before RPC return.
    var afterPendingMatch: [PendingQueuedPrompt] = []
    afterPendingMatch.reserveCapacity(remaining.count)
    var newlyMatchedPendingHostIds: [String] = []
    for item in remaining {
      if item.isPending,
        let candidate = candidateHostItems.first(where: { candidate in
          !matchedCandidateIds.contains(candidate.id)
            && !item.knownHostQueueIds.contains(candidate.id)
            && !newlyMatchedPendingHostIds.contains(candidate.id)
            && Self.isOwnQueuedPrompt(candidate, ownDeviceId: ownDeviceId())
            && Self.sameQueuedPayload(
              item.content,
              lhsComments: item.comments,
              candidate.content,
              rhsComments: candidate.comments
            )
        })
      {
        matchedCandidateIds.insert(candidate.id)
        newlyMatchedPendingHostIds.append(candidate.id)
        recordSettledPending(item.localId, .matchedHostQueue(hostId: candidate.id, original: item))
        if !currentHostQueueIds.contains(candidate.id) {
          drainedHostIds.insert(candidate.id)
        }
        continue
      }
      afterPendingMatch.append(item)
    }

    // Prevent any remaining pending item with identical text from matching a host item that just
    // settled an earlier pending item on subsequent unrelated patches.
    if !newlyMatchedPendingHostIds.isEmpty {
      for idx in afterPendingMatch.indices where afterPendingMatch[idx].isPending {
        for hostId in newlyMatchedPendingHostIds {
          afterPendingMatch[idx].noteKnownHostQueueId(hostId)
        }
      }
    }

    // 3. Unclaimed own-device `entry.add(.user)` echo reconciliation (handles coalesced batches
    // where `session.update` skipped straight to `queue: []` as the item drained into a turn).
    if !afterPendingMatch.isEmpty, !addedUsers.isEmpty {
      var unclaimedUsers = addedUsers
      let disappearedOwnHostItems = previousHostQueue.filter { item in
        !currentHostQueueIds.contains(item.id)
          && !matchedCandidateIds.contains(item.id)
          && Self.isOwnQueuedPrompt(item, ownDeviceId: ownDeviceId())
      }
      for drained in disappearedOwnHostItems {
        if let idx = unclaimedUsers.firstIndex(where: { user in
          (!hasReset || (user.at ?? 0) >= drained.at - PendingOptimisticSend.echoSkewMs)
            && OptimisticSendQueue.sameContent(drained.content, user.content)
        }) {
          unclaimedUsers.remove(at: idx)
        }
      }

      var finalRemaining: [PendingQueuedPrompt] = []
      finalRemaining.reserveCapacity(afterPendingMatch.count)
      for item in afterPendingMatch {
        if let idx = unclaimedUsers.firstIndex(where: { user in
          (!hasReset || (user.at ?? 0) >= item.sentAtMs - PendingOptimisticSend.echoSkewMs)
            && OptimisticSendQueue.sameContent(item.content, user.content)
        }) {
          unclaimedUsers.remove(at: idx)
          if item.isPending {
            recordSettledPending(item.localId, .dispatched)
          } else if let hostId = item.hostId {
            recordObservedHostQueueId(hostId)
            drainedHostIds.insert(hostId)
          }
          continue
        }
        finalRemaining.append(item)
      }
      items = finalRemaining
    } else {
      items = afterPendingMatch
    }

    return drainedHostIds
  }

  /// Reconciles optimistic queued items against an authoritative `sessions.open` snapshot (plus
  /// any buffered `earlyBatches` applied on top of it).
  /// - Parameter snapshotStartTick: `currentTick` captured before the snapshot request was sent;
  ///   confirmed items with `confirmedTick <= snapshotStartTick` that are absent from the snapshot's
  ///   queue are causally guaranteed to have already drained or been removed on the host.
  @discardableResult
  public mutating func reconcileSnapshot(
    _ thread: ThreadState,
    snapshotStartTick: UInt64,
    earlyBatches: [PatchBatch] = [],
    afterSeq: Int = 0,
    ownDeviceId: String?,
    claimedUserEntryIds: Set<String> = []
  ) -> Set<String> {
    if thread.session.status == .closed {
      clear()
      return []
    }

    var allSeenHostQueueIds: Set<String> = []
    var candidateHostItems: [QueuedPrompt] = []
    var seenCandidateIds: Set<String> = []

    for batch in earlyBatches where batch.seq > afterSeq {
      for patch in batch.patches {
        if case .sessionUpdate(let changes) = patch,
          let queueValue = changes["queue"],
          let decoded = try? queueValue.decode(as: [QueuedPrompt].self)
        {
          for prompt in decoded {
            recordObservedHostQueueId(prompt.id)
            allSeenHostQueueIds.insert(prompt.id)
            if seenCandidateIds.insert(prompt.id).inserted {
              candidateHostItems.append(prompt)
            }
          }
        }
      }
    }

    for prompt in thread.session.queue {
      recordObservedHostQueueId(prompt.id)
      allSeenHostQueueIds.insert(prompt.id)
      if seenCandidateIds.insert(prompt.id).inserted {
        candidateHostItems.append(prompt)
      }
    }

    let currentHostQueueIds = Set(thread.session.queue.map(\.id))
    pruneLocallyRemovedIds(currentHostQueueIds: currentHostQueueIds, snapshotStartTick: snapshotStartTick)

    guard !items.isEmpty else { return [] }

    var drainedHostIds: Set<String> = []
    var matchedCandidateIds: Set<String> = []

    // 1. Exact hostId match or causal pruning for confirmed items.
    var remaining: [PendingQueuedPrompt] = []
    remaining.reserveCapacity(items.count)
    for item in items {
      if let hostId = item.hostId {
        if allSeenHostQueueIds.contains(hostId) {
          matchedCandidateIds.insert(hostId)
          if !currentHostQueueIds.contains(hostId) {
            drainedHostIds.insert(hostId)
          }
          continue
        }
        if let confirmedTick = item.confirmedTick, confirmedTick <= snapshotStartTick {
          recordObservedHostQueueId(hostId)
          drainedHostIds.insert(hostId)
          continue
        }
      }
      remaining.append(item)
    }

    // 2. Own-device content matching for pending items against the snapshot's queue.
    var afterPendingMatch: [PendingQueuedPrompt] = []
    afterPendingMatch.reserveCapacity(remaining.count)
    var newlyMatchedPendingHostIds: [String] = []
    for item in remaining {
      if item.isPending,
        let candidate = candidateHostItems.first(where: { candidate in
          !matchedCandidateIds.contains(candidate.id)
            && !item.knownHostQueueIds.contains(candidate.id)
            && !newlyMatchedPendingHostIds.contains(candidate.id)
            && Self.isOwnQueuedPrompt(candidate, ownDeviceId: ownDeviceId)
            && Self.sameQueuedPayload(
              item.content,
              lhsComments: item.comments,
              candidate.content,
              rhsComments: candidate.comments
            )
        })
      {
        matchedCandidateIds.insert(candidate.id)
        newlyMatchedPendingHostIds.append(candidate.id)
        recordSettledPending(item.localId, .matchedHostQueue(hostId: candidate.id, original: item))
        if !currentHostQueueIds.contains(candidate.id) {
          drainedHostIds.insert(candidate.id)
        }
        continue
      }
      afterPendingMatch.append(item)
    }

    if !newlyMatchedPendingHostIds.isEmpty {
      for idx in afterPendingMatch.indices where afterPendingMatch[idx].isPending {
        for hostId in newlyMatchedPendingHostIds {
          afterPendingMatch[idx].noteKnownHostQueueId(hostId)
        }
      }
    }

    // 3. Tail user-entry echo check for items queued while the snapshot was in flight that were
    // already dispatched by the host before the snapshot was generated.
    var takenUserIds = claimedUserEntryIds
    var finalRemaining: [PendingQueuedPrompt] = []
    finalRemaining.reserveCapacity(afterPendingMatch.count)
    for item in afterPendingMatch {
      if let matchedEntryId = Self.findMatchingDispatchedEcho(
        content: item.content,
        afterEntryId: item.afterEntryId,
        wasEmpty: item.wasEmpty,
        sentAtMs: item.sentAtMs,
        in: thread,
        ownDeviceId: ownDeviceId,
        excluding: takenUserIds
      ) {
        takenUserIds.insert(matchedEntryId)
        if item.isPending {
          recordSettledPending(item.localId, .dispatched)
        } else if let hostId = item.hostId {
          recordObservedHostQueueId(hostId)
          drainedHostIds.insert(hostId)
        }
        continue
      }
      finalRemaining.append(item)
    }

    items = finalRemaining
    return drainedHostIds
  }

  // MARK: Pure matching helpers

  /// Returns whether a host `QueuedPrompt` originated from this paired device (excluding other
  /// sessions, Kettu notices, card approvals, desktop windows, and other paired devices).
  public static func isOwnQueuedPrompt(_ prompt: QueuedPrompt, ownDeviceId: String?) -> Bool {
    guard prompt.from == nil, prompt.approval != true, prompt.kettu != true else { return false }
    if let ownDeviceId, let device = prompt.device {
      return device.id == ownDeviceId
    }
    if ownDeviceId != nil && prompt.device == nil {
      return false
    }
    return true
  }

  /// Compares queued prompt payloads while remaining compatible with older hosts that drop
  /// `QueuedComments` metadata on the wire.
  public static func sameQueuedPayload(
    _ lhsContent: [UserContent],
    lhsComments: QueuedComments?,
    _ rhsContent: [UserContent],
    rhsComments: QueuedComments?
  ) -> Bool {
    guard OptimisticSendQueue.sameContent(lhsContent, rhsContent) else { return false }
    if let rhsComments {
      return lhsComments == rhsComments
    }
    return true
  }

  private static func hasMatchingDispatchedEcho(
    content: [UserContent],
    afterEntryId: String?,
    wasEmpty: Bool,
    sentAtMs: Double,
    in thread: ThreadState,
    ownDeviceId: String?
  ) -> Bool {
    findMatchingDispatchedEcho(
      content: content,
      afterEntryId: afterEntryId,
      wasEmpty: wasEmpty,
      sentAtMs: sentAtMs,
      in: thread,
      ownDeviceId: ownDeviceId,
      excluding: []
    ) != nil
  }

  private static func findMatchingDispatchedEcho(
    content: [UserContent],
    afterEntryId: String?,
    wasEmpty: Bool,
    sentAtMs: Double,
    in thread: ThreadState,
    ownDeviceId: String?,
    excluding taken: Set<String>
  ) -> String? {
    let startIndex: Int
    if let after = afterEntryId, let found = thread.order.firstIndex(of: after) {
      startIndex = found
    } else {
      startIndex = -1
    }
    guard startIndex + 1 < thread.order.count else { return nil }
    for index in (startIndex + 1)..<thread.order.count {
      let entryId = thread.order[index]
      guard !taken.contains(entryId),
        !PendingOptimisticSend.isOptimistic(id: entryId),
        case .user(let user)? = thread.byId[entryId],
        OptimisticSendQueue.isOwnEcho(user, ownDeviceId: ownDeviceId),
        OptimisticSendQueue.sameContent(content, user.content)
      else { continue }
      if startIndex < 0 && !wasEmpty && (user.at ?? 0) < sentAtMs - PendingOptimisticSend.echoSkewMs {
        continue
      }
      return entryId
    }
    return nil
  }

  // MARK: Bounded bookkeeping

  @discardableResult
  private mutating func removeLocal(_ localId: String) -> Bool {
    guard let index = items.firstIndex(where: { $0.localId == localId }) else { return false }
    items.remove(at: index)
    return true
  }

  private mutating func recordObservedHostQueueId(_ id: String) {
    if observedHostQueueIds.insert(id).inserted {
      observedHostQueueOrder.append(id)
      while observedHostQueueOrder.count > Self.maxObservedHostIds {
        let evicted = observedHostQueueOrder.removeFirst()
        observedHostQueueIds.remove(evicted)
      }
    }
  }

  private mutating func recordLocallyRemoved(_ hostId: String, tick: UInt64) {
    locallyRemovedIds[hostId] = tick
    locallyRemovedOrder.removeAll { $0 == hostId }
    locallyRemovedOrder.append(hostId)
    while locallyRemovedOrder.count > Self.maxTrackedAuxIds {
      let evicted = locallyRemovedOrder.removeFirst()
      locallyRemovedIds.removeValue(forKey: evicted)
    }
  }

  private mutating func pruneLocallyRemovedIds(
    currentHostQueueIds: Set<String>,
    snapshotStartTick: UInt64? = nil
  ) {
    guard !locallyRemovedIds.isEmpty else { return }
    var keepOrder: [String] = []
    keepOrder.reserveCapacity(locallyRemovedOrder.count)
    for hostId in locallyRemovedOrder {
      guard let removedTick = locallyRemovedIds[hostId] else { continue }
      let absentNow = !currentHostQueueIds.contains(hostId)
      let confirmedAbsentByPatch = absentNow && observedHostQueueIds.contains(hostId)
      let confirmedAbsentBySnapshot = absentNow && snapshotStartTick.map { removedTick <= $0 } == true
      if confirmedAbsentByPatch || confirmedAbsentBySnapshot {
        locallyRemovedIds.removeValue(forKey: hostId)
      } else {
        keepOrder.append(hostId)
      }
    }
    locallyRemovedOrder = keepOrder
  }

  private mutating func recordSettledPending(_ localId: String, _ settled: SettledPending) {
    settledPending[localId] = settled
    settledPendingOrder.removeAll { $0 == localId }
    settledPendingOrder.append(localId)
    while settledPendingOrder.count > Self.maxTrackedAuxIds {
      let evicted = settledPendingOrder.removeFirst()
      settledPending.removeValue(forKey: evicted)
    }
  }

  @discardableResult
  private mutating func removeSettledPending(_ localId: String) -> SettledPending? {
    settledPendingOrder.removeAll { $0 == localId }
    return settledPending.removeValue(forKey: localId)
  }
}
