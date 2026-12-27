import Foundation
import Testing

@testable import KettuKit

@Suite struct OptimisticQueueTests {
  private let ownDevice = FromDevice(id: "dev-iphone", name: "My iPhone")
  private let otherDevice = FromDevice(id: "dev-ipad", name: "My iPad")

  private func makeSessionJSON(
    status: String = "running",
    queue: [JSONValue] = [],
    queuePaused: Bool = false
  ) -> JSONObject {
    [
      "id": "s1",
      "agentId": "claude-code",
      "projectPath": "/tmp/project",
      "acpSessionId": "acp-1",
      "status": .string(status),
      "title": nil,
      "config": [],
      "commands": [],
      "usage": nil,
      "error": nil,
      "turnStartedAt": 1_000,
      "turnStartUsed": nil,
      "createdAt": 1,
      "updatedAt": 1,
      "parentId": nil,
      "origin": "user",
      "subagent": nil,
      "routine": nil,
      "queue": .array(queue),
      "queuePaused": .bool(queuePaused),
    ]
  }

  private func makeThread(
    status: String = "running",
    queue: [JSONValue] = [],
    entries: [JSONObject] = [],
    seq: Int = 1
  ) throws -> ThreadState {
    try ThreadState(
      snapshot: SessionSnapshot(
        session: makeSessionJSON(status: status, queue: queue),
        entries: entries,
        seq: seq
      )
    )
  }

  private func userEntryJSON(
    id: String,
    text: String,
    at: Double = 10_000,
    device: FromDevice? = nil,
    steered: Bool = false
  ) -> JSONObject {
    var entry: JSONObject = [
      "kind": "user",
      "id": .string(id),
      "content": [["type": "text", "text": .string(text)]],
      "at": .double(at),
    ]
    if let device {
      entry["device"] = ["id": .string(device.id), "name": .string(device.name)]
    }
    if steered {
      entry["steered"] = .bool(true)
    }
    return entry
  }

  private func queuedPromptJSON(
    id: String,
    text: String,
    at: Double = 10_000,
    device: FromDevice? = nil,
    comments: QueuedComments? = nil,
    kettu: Bool? = nil
  ) -> JSONValue {
    var obj: JSONObject = [
      "id": .string(id),
      "content": [["type": "text", "text": .string(text)]],
      "at": .double(at),
    ]
    if let device {
      obj["device"] = ["id": .string(device.id), "name": .string(device.name)]
    }
    if let comments {
      obj["comments"] = ["count": .int(comments.count), "text": .string(comments.text)]
    }
    if let kettu {
      obj["kettu"] = .bool(kettu)
    }
    return .object(obj)
  }

  private func batch(_ seq: Int, _ patches: [Patch]) -> PatchBatch {
    PatchBatch(sessionId: "s1", seq: seq, patches: patches)
  }

  @Test func optimisticInsertPromotesOnConfirmAndControlsEnableSendQueuedHead() throws {
    let thread = try makeThread(status: "running", entries: [userEntryJSON(id: "u:1", text: "First turn", at: 1_000)])
    var queue = OptimisticQueue()

    // 1. Before `sessions.queue` responds, the card appears immediately as a pending placeholder.
    let pending = queue.enqueue(
      content: [.text("Follow-up during relay congestion")],
      in: thread,
      localId: "\(PendingQueuedPrompt.idPrefix)1",
      at: Date(timeIntervalSince1970: 10)
    )
    let pendingDisplayed = queue.merged(with: thread.session.queue)
    #expect(pendingDisplayed.count == 1)
    #expect(pendingDisplayed[0].id == pending.localId)
    #expect(pendingDisplayed[0].isOptimisticPending)
    #expect(!pendingDisplayed[0].isSendable)
    #expect(pendingDisplayed[0].previewSnippet == .text("Follow-up during relay congestion"))

    // Pending placeholder must not expose `.sendQueuedHead` with a local temporary ID.
    let pendingControls = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: pendingDisplayed,
        hasDraftContent: false,
        canSendDraft: false
      )
    )
    #expect(pendingControls.primary == .stop)
    #expect(!pendingControls.showsSeparateStop)

    // 2. When `sessions.queue` returns the host's `itemId`, the card promotes in place without
    // waiting for `session.patches`, enabling Send now / Edit / Remove with the real host ID.
    let promoted = queue.confirm(
      localId: pending.localId,
      itemId: "host-q-1",
      currentHostQueue: thread.session.queue
    )
    #expect(promoted)

    let confirmedDisplayed = queue.merged(with: thread.session.queue)
    #expect(confirmedDisplayed.count == 1)
    #expect(confirmedDisplayed[0].id == "host-q-1")
    #expect(!confirmedDisplayed[0].isOptimisticPending)
    #expect(confirmedDisplayed[0].isSendable)

    let confirmedControls = ComposerControlsState.resolve(
      ComposerControlsInput(
        status: .running,
        queue: confirmedDisplayed,
        hasDraftContent: false,
        canSendDraft: false
      )
    )
    #expect(confirmedControls.primary == .sendQueuedHead(itemId: "host-q-1"))
    #expect(confirmedControls.primaryEnabled)
    #expect(confirmedControls.showsSeparateStop)
  }

  @Test func immediateDispatchWithNilItemIdRemovesPendingItem() throws {
    let thread = try makeThread(status: "running")
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Just in time")], in: thread)
    #expect(queue.merged(with: thread.session.queue).count == 1)

    let changed = queue.confirm(localId: pending.localId, itemId: nil, currentHostQueue: thread.session.queue)
    #expect(changed)
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).isEmpty)
  }

  @Test func rpcFailureRollsBackPendingItemWithoutAffectingExistingQueue() throws {
    let existing = queuedPromptJSON(id: "host-existing", text: "Already queued", device: ownDevice)
    let thread = try makeThread(status: "running", queue: [existing])
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Will fail")], in: thread)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["host-existing", pending.localId])

    let rolledBack = queue.rollback(localId: pending.localId)
    #expect(rolledBack)
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["host-existing"])
    // Rolling back an already-removed localId is an idempotent no-op.
    let secondRollback = queue.rollback(localId: pending.localId)
    #expect(!secondRollback)
  }

  @Test func deduplicatesWhenHostPatchArrivesAfterConfirm() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Check relay logs")], in: thread)
    queue.confirm(localId: pending.localId, itemId: "q-406", currentHostQueue: thread.session.queue)

    // Unrelated streaming patch before the queue update arrives keeps the confirmed card visible.
    let previousBeforeUsage = thread.session.queue
    let usageBatch = batch(2, [.sessionUpdate(["turnStartUsed": 1200])])
    _ = try thread.apply([usageBatch], after: 1)
    queue.reconcilePatches(
      [usageBatch],
      after: 1,
      previousHostQueue: previousBeforeUsage,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.items.map(\.id) == ["q-406"])
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-406"])

    // Once the host patch delivers `q-406`, the optimistic overlay settles with zero duplicates.
    let previousBeforeQueue = thread.session.queue
    let hostQueuePatch = batch(
      3,
      [.sessionUpdate(["queue": [queuedPromptJSON(id: "q-406", text: "Check relay logs", device: ownDevice)]])]
    )
    _ = try thread.apply([hostQueuePatch], after: 2)
    let drained = queue.reconcilePatches(
      [hostQueuePatch],
      after: 2,
      previousHostQueue: previousBeforeQueue,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(drained.isEmpty)
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-406"])
  }

  @Test func deduplicatesWhenHostPatchArrivesBeforeConfirmAndIgnoresOtherDevices() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Deploy staging")], in: thread)

    // Another device or desktop window queueing identical text must NOT settle this device's pending item.
    let prev1 = thread.session.queue
    let otherDevicesBatch = batch(
      2,
      [
        .sessionUpdate([
          "queue": [
            queuedPromptJSON(id: "q-desktop", text: "Deploy staging", device: nil),
            queuedPromptJSON(id: "q-ipad", text: "Deploy staging", device: otherDevice),
          ]
        ])
      ]
    )
    _ = try thread.apply([otherDevicesBatch], after: 1)
    queue.reconcilePatches(
      [otherDevicesBatch],
      after: 1,
      previousHostQueue: prev1,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.items.map(\.localId) == [pending.localId])
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-desktop", "q-ipad", pending.localId])

    // Now this device's own host patch arrives BEFORE `sessions.queue` RPC returns.
    let prev2 = thread.session.queue
    let ownPatch = batch(
      3,
      [
        .sessionUpdate([
          "queue": [
            queuedPromptJSON(id: "q-desktop", text: "Deploy staging", device: nil),
            queuedPromptJSON(id: "q-ipad", text: "Deploy staging", device: otherDevice),
            queuedPromptJSON(id: "q-iphone", text: "Deploy staging", device: ownDevice),
          ]
        ])
      ]
    )
    _ = try thread.apply([ownPatch], after: 2)
    queue.reconcilePatches(
      [ownPatch],
      after: 2,
      previousHostQueue: prev2,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-desktop", "q-ipad", "q-iphone"])

    // Late RPC response carrying `q-iphone` is a no-op and creates no duplicate.
    let changed = queue.confirm(
      localId: pending.localId,
      itemId: "q-iphone",
      currentHostQueue: thread.session.queue
    )
    #expect(!changed)
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-desktop", "q-ipad", "q-iphone"])
  }

  @Test func settlesConfirmedItemWhenCoalescedPatchDrainsDirectlyIntoUserEntry() throws {
    // Reproduces the exact relay-congestion timeline:
    // 1. iOS queues a prompt and gets `itemId` immediately, showing the optimistic card.
    // 2. Host finishes the previous turn and drains the queued prompt before patches flush.
    // 3. Coalesced `session.patches` arrives with `queue: []` and `entry.add(.user)`.
    var thread = try makeThread(
      status: "running",
      entries: [userEntryJSON(id: "u:1", text: "Turn 1", at: 1_000, device: ownDevice)],
      seq: 1
    )
    var queue = OptimisticQueue()

    let pending = queue.enqueue(
      content: [.text("Run verification suite")],
      in: thread,
      at: Date(timeIntervalSince1970: 10)
    )
    queue.confirm(localId: pending.localId, itemId: "q-congested", currentHostQueue: thread.session.queue)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-congested"])

    let previousQueue = thread.session.queue
    let coalesced = batch(
      2,
      [
        .sessionUpdate(["queue": []]),
        .entryAdd(userEntryJSON(id: "u:2", text: "Run verification suite", at: 20_000, device: ownDevice)),
      ]
    )
    _ = try thread.apply([coalesced], after: 1)
    let drained = queue.reconcilePatches(
      [coalesced],
      after: 1,
      previousHostQueue: previousQueue,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )

    #expect(drained == ["q-congested"])
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).isEmpty)
  }

  @Test func settlesConfirmedItemObservedInIntermediatePatchAndRemovedInSameBatchRun() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Quick follow-up")], in: thread)
    queue.confirm(localId: pending.localId, itemId: "q-mid", currentHostQueue: thread.session.queue)

    let previousQueue = thread.session.queue
    let batches = [
      batch(
        2, [.sessionUpdate(["queue": [queuedPromptJSON(id: "q-mid", text: "Quick follow-up", device: ownDevice)]])]),
      batch(3, [.sessionUpdate(["queue": []])]),
    ]
    _ = try thread.apply(batches, after: 1)
    let drained = queue.reconcilePatches(
      batches,
      after: 1,
      previousHostQueue: previousQueue,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )

    #expect(drained == ["q-mid"])
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).isEmpty)
  }

  @Test func handlesIdenticalConcurrentQueueSendsAndOutOfOrderConfirmations() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let p1 = queue.enqueue(content: [.text("continue")], in: thread, localId: "\(PendingQueuedPrompt.idPrefix)1")
    let p2 = queue.enqueue(content: [.text("continue")], in: thread, localId: "\(PendingQueuedPrompt.idPrefix)2")
    #expect(queue.merged(with: thread.session.queue).map(\.id) == [p1.localId, p2.localId])

    // First host patch delivers one copy (`h1`) before either RPC responds -> settles `p1`, keeps `p2`.
    let prev1 = thread.session.queue
    let patch1 = batch(
      2,
      [.sessionUpdate(["queue": [queuedPromptJSON(id: "h1", text: "continue", device: ownDevice)]])]
    )
    _ = try thread.apply([patch1], after: 1)
    queue.reconcilePatches(
      [patch1],
      after: 1,
      previousHostQueue: prev1,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.items.map(\.localId) == [p2.localId])
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h1", p2.localId])

    // An intervening unrelated patch must NOT mistakenly collapse `p2` onto `h1`.
    let prev2 = thread.session.queue
    let unrelated = batch(3, [.sessionUpdate(["turnStartUsed": 999])])
    _ = try thread.apply([unrelated], after: 2)
    queue.reconcilePatches(
      [unrelated],
      after: 2,
      previousHostQueue: prev2,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.items.map(\.localId) == [p2.localId])
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h1", p2.localId])

    // Out-of-order RPC responses: `p2` receives `h1` (already on host), then `p1` receives `h2`
    // (not yet delivered by `session.patches`). `h2` must stay visible until its patch arrives.
    queue.confirm(localId: p2.localId, itemId: "h1", currentHostQueue: thread.session.queue)
    queue.confirm(localId: p1.localId, itemId: "h2", currentHostQueue: thread.session.queue)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h1", "h2"])

    // Final patch delivers both `h1` and `h2` -> optimistic overlay clears cleanly.
    let prev3 = thread.session.queue
    let patch2 = batch(
      4,
      [
        .sessionUpdate([
          "queue": [
            queuedPromptJSON(id: "h1", text: "continue", device: ownDevice),
            queuedPromptJSON(id: "h2", text: "continue", device: ownDevice),
          ]
        ])
      ]
    )
    _ = try thread.apply([patch2], after: 3)
    queue.reconcilePatches(
      [patch2],
      after: 3,
      previousHostQueue: prev3,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h1", "h2"])
  }

  @Test func drainingEarlierIdenticalHostQueueItemDoesNotConsumeNewerOptimisticItem() throws {
    let earlier = queuedPromptJSON(id: "h-old", text: "continue", at: 5_000, device: ownDevice)
    var thread = try makeThread(status: "running", queue: [earlier], seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("continue")], in: thread, at: Date(timeIntervalSince1970: 10))
    queue.confirm(localId: pending.localId, itemId: "h-new", currentHostQueue: thread.session.queue)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h-old", "h-new"])

    // Host drains `h-old` into the thread BEFORE emitting the patch that adds `h-new`.
    let previousQueue = thread.session.queue
    let drainOldBatch = batch(
      2,
      [
        .sessionUpdate(["queue": []]),
        .entryAdd(userEntryJSON(id: "u:2", text: "continue", at: 11_000, device: ownDevice)),
      ]
    )
    _ = try thread.apply([drainOldBatch], after: 1)
    let drained = queue.reconcilePatches(
      [drainOldBatch],
      after: 1,
      previousHostQueue: previousQueue,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )

    // The single `entry.add("continue")` belonged to `h-old`, so `h-new` MUST remain queued!
    #expect(drained.isEmpty)
    #expect(queue.items.map(\.id) == ["h-new"])
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["h-new"])
  }

  @Test func claimedOptimisticSendEchoAndHistoricalReplayDoNotFalselySettleQueuedItem() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var sends = OptimisticSendQueue()
    var queue = OptimisticQueue()

    // Steered send bubble + queued item with identical text.
    _ = try sends.enqueue(content: [.text("ping")], steered: true, into: &thread, at: Date(timeIntervalSince1970: 200))
    let queued = queue.enqueue(content: [.text("ping")], in: thread, at: Date(timeIntervalSince1970: 201))
    queue.confirm(localId: queued.localId, itemId: "q-ping", currentHostQueue: thread.session.queue)

    let previousQueue = thread.session.queue
    let steerEchoBatch = batch(
      2,
      [.entryAdd(userEntryJSON(id: "u:steer", text: "ping", at: 200_500, device: ownDevice, steered: true))]
    )
    let applyResult = try sends.apply(
      [steerEchoBatch],
      after: 1,
      ownDeviceId: ownDevice.id,
      to: &thread
    )
    #expect(applyResult.settledUserEntryIds == ["u:steer"])

    queue.reconcilePatches(
      [steerEchoBatch],
      after: 1,
      previousHostQueue: previousQueue,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id,
      claimedUserEntryIds: applyResult.settledUserEntryIds
    )
    // Because `u:steer` was already claimed by `OptimisticSendQueue`, `q-ping` must stay queued.
    #expect(queue.items.map(\.id) == ["q-ping"])

    // A `thread.reset` replay emitting an old historical "ping" entry (> 60s before `sentAtMs`)
    // must NOT settle `q-ping` either.
    let prevBeforeReplay = thread.session.queue
    let replayBatch = batch(
      3,
      [
        .threadReset,
        .entryAdd(userEntryJSON(id: "u:old", text: "ping", at: 1_000, device: ownDevice)),
      ]
    )
    _ = try thread.apply([replayBatch], after: 2)
    queue.reconcilePatches(
      [replayBatch],
      after: 2,
      previousHostQueue: prevBeforeReplay,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.items.map(\.id) == ["q-ping"])
  }

  @Test func snapshotReconciliationRespectsCausalOrderAndTailEchoes() throws {
    let baseThread = try makeThread(
      status: "running",
      entries: [userEntryJSON(id: "u:1", text: "Initial", at: 1_000, device: ownDevice)],
      seq: 1
    )
    var queue = OptimisticQueue()

    // Confirm `q-before` BEFORE starting snapshot.
    let beforePending = queue.enqueue(content: [.text("Before snapshot")], in: baseThread)
    queue.confirm(localId: beforePending.localId, itemId: "q-before", currentHostQueue: [])

    let snapshotStartTick = queue.currentTick

    // Confirm `q-after` AFTER starting snapshot (simulates queueing while `sessions.open` is in flight).
    let afterPending = queue.enqueue(content: [.text("After snapshot")], in: baseThread)
    queue.confirm(localId: afterPending.localId, itemId: "q-after", currentHostQueue: [])

    // Confirm `q-dispatched` AFTER starting snapshot, but its echo already appears in the snapshot tail.
    let dispatchedPending = queue.enqueue(
      content: [.text("Already dispatched")],
      in: baseThread,
      at: Date(timeIntervalSince1970: 20)
    )
    queue.confirm(localId: dispatchedPending.localId, itemId: "q-dispatched", currentHostQueue: [])

    // Snapshot has empty queue and tail user entry for "Already dispatched".
    let snapshotThread = try makeThread(
      status: "running",
      queue: [],
      entries: [
        userEntryJSON(id: "u:1", text: "Initial", at: 1_000, device: ownDevice),
        userEntryJSON(id: "u:2", text: "Already dispatched", at: 20_500, device: ownDevice),
      ],
      seq: 5
    )

    let drained = queue.reconcileSnapshot(
      snapshotThread,
      snapshotStartTick: snapshotStartTick,
      ownDeviceId: ownDevice.id
    )

    // `q-before` was causally pruned (absent from a snapshot requested after its confirmation).
    // `q-dispatched` was settled by its tail echo.
    // `q-after` remains visible because the snapshot predates its confirmation.
    #expect(drained == ["q-before", "q-dispatched"])
    #expect(queue.items.map(\.id) == ["q-after"])
    #expect(queue.merged(with: snapshotThread.session.queue).map(\.id) == ["q-after"])
  }

  @Test func localUnqueueAndNotFoundDiscardSuppressStaleCardsImmediately() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Typo message")], in: thread)
    queue.confirm(localId: pending.localId, itemId: "q-typo", currentHostQueue: thread.session.queue)

    // User removes/edits the confirmed optimistic card while `session.patches` is still congested.
    queue.markRemoved(hostId: "q-typo")
    #expect(queue.isEmpty)
    #expect(queue.merged(with: thread.session.queue).isEmpty)

    // Stale pre-unqueue patch arrives carrying `q-typo` -> suppressed so card never flashes back.
    let prev1 = thread.session.queue
    let staleAdd = batch(
      2,
      [.sessionUpdate(["queue": [queuedPromptJSON(id: "q-typo", text: "Typo message", device: ownDevice)]])]
    )
    _ = try thread.apply([staleAdd], after: 1)
    queue.reconcilePatches(
      [staleAdd],
      after: 1,
      previousHostQueue: prev1,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.merged(with: thread.session.queue).isEmpty)

    // Subsequent unqueue patch clears `q-typo` from host queue and prunes local removal record.
    let prev2 = thread.session.queue
    let removePatch = batch(3, [.sessionUpdate(["queue": []])])
    _ = try thread.apply([removePatch], after: 2)
    queue.reconcilePatches(
      [removePatch],
      after: 2,
      previousHostQueue: prev2,
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.merged(with: thread.session.queue).isEmpty)

    // `discardMissing` drops a confirmed optimistic item when host returns `not_found`.
    let second = queue.enqueue(content: [.text("Removed elsewhere")], in: thread)
    queue.confirm(localId: second.localId, itemId: "q-gone", currentHostQueue: thread.session.queue)
    let discarded = queue.discardMissing(hostId: "q-gone")
    #expect(discarded)
    #expect(queue.isEmpty)
    let discardedAgain = queue.discardMissing(hostId: "q-gone")
    #expect(!discardedAgain)
  }

  @Test func insertConfirmedHandlesFallbackPathsAndAvoidsDuplicatesOrDispatchedGhosts() throws {
    let thread = try makeThread(
      status: "running",
      entries: [userEntryJSON(id: "u:1", text: "Turn 1", at: 1_000, device: ownDevice)],
      seq: 1
    )
    var queue = OptimisticQueue()
    let comments = QueuedComments(count: 2, text: "Apply both notes")

    // Fallback insertion (e.g., idle commented send queued on host, Summarize-first follow-up,
    // failed steer, or offline held drain) displays immediately with comments metadata intact.
    let inserted = queue.insertConfirmed(
      hostId: "q-fallback",
      content: [.text("> quoted\n\nApply both notes")],
      comments: comments,
      afterEntryId: "u:1",
      wasEmpty: false,
      currentHostQueue: thread.session.queue,
      currentThread: thread,
      ownDeviceId: ownDevice.id,
      at: Date(timeIntervalSince1970: 10)
    )
    #expect(inserted)
    let displayed = queue.merged(with: thread.session.queue)
    #expect(displayed.count == 1)
    #expect(displayed[0].id == "q-fallback")
    #expect(displayed[0].comments == comments)
    #expect(displayed[0].previewSnippet == .text("Apply both notes"))

    // Duplicate `insertConfirmed` for the same hostId is ignored.
    let duplicateInsert = queue.insertConfirmed(
      hostId: "q-fallback",
      content: [.text("> quoted\n\nApply both notes")],
      comments: comments,
      afterEntryId: "u:1",
      wasEmpty: false,
      currentHostQueue: thread.session.queue
    )
    #expect(!duplicateInsert)

    // If the item already echoed into the thread before `insertConfirmed`, do not create a ghost card.
    let echoedThread = try makeThread(
      status: "running",
      entries: [
        userEntryJSON(id: "u:1", text: "Turn 1", at: 1_000, device: ownDevice),
        userEntryJSON(id: "u:2", text: "Already echoed", at: 10_500, device: ownDevice),
      ],
      seq: 2
    )
    let echoedInsert = queue.insertConfirmed(
      hostId: "q-already-echoed",
      content: [.text("Already echoed")],
      afterEntryId: "u:1",
      wasEmpty: false,
      currentHostQueue: echoedThread.session.queue,
      currentThread: echoedThread,
      ownDeviceId: ownDevice.id,
      at: Date(timeIntervalSince1970: 10)
    )
    #expect(!echoedInsert)
  }

  @Test func preservesHostOrderingAheadOfAutoReportsAndClearsOnSessionClose() throws {
    let autoReport = QueuedPrompt(
      id: "q-report",
      content: [.text("Subagent done")],
      at: 5_000,
      from: FromSession(
        sessionId: "sub-1",
        title: "Worker",
        ended: .init(agent: "claude-code", stopReason: .endTurn)
      ),
      kettu: true
    )
    let regular = QueuedPrompt(id: "q-user-1", content: [.text("First user")], at: 4_000, device: ownDevice)
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()

    let pending = queue.enqueue(content: [.text("Second user")], in: thread)
    let merged = queue.merged(with: [regular, autoReport])
    #expect(merged.map(\.id) == ["q-user-1", pending.localId, "q-report"])

    // Session closing clears optimistic queue and prevents late RPC responses from resurrecting items.
    let closeBatch = batch(2, [.sessionUpdate(["status": "closed", "queue": []])])
    _ = try thread.apply([closeBatch], after: 1)
    queue.reconcilePatches(
      [closeBatch],
      after: 1,
      previousHostQueue: [],
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.isEmpty)
    let lateConfirm = queue.confirm(localId: pending.localId, itemId: "q-late", currentHostQueue: [])
    #expect(!lateConfirm)
    #expect(queue.isEmpty)
  }

  @Test func matchesLegacyHostQueueItemsThatOmitQueuedCommentsMetadata() throws {
    var thread = try makeThread(status: "running", seq: 1)
    var queue = OptimisticQueue()
    let comments = [PassageComment(passage: "old code", note: "fix edge case")]
    let wireText = PassageComment.formatMessage(comments, text: "Please update")
    let marker = try #require(PassageComment.queuedMarker(comments, text: "Please update"))

    let pending = queue.enqueue(content: [.text(wireText)], comments: marker, in: thread)

    // Legacy host drops `comments` field on `QueuedPrompt`, keeping only the formatted text.
    let legacyPatch = batch(
      2,
      [.sessionUpdate(["queue": [queuedPromptJSON(id: "q-legacy", text: wireText, device: ownDevice, comments: nil)]])]
    )
    _ = try thread.apply([legacyPatch], after: 1)
    queue.reconcilePatches(
      [legacyPatch],
      after: 1,
      previousHostQueue: [],
      currentHostQueue: thread.session.queue,
      sessionStatus: thread.session.status,
      ownDeviceId: ownDevice.id
    )
    #expect(queue.isEmpty)
    let legacyConfirm = queue.confirm(
      localId: pending.localId, itemId: "q-legacy", currentHostQueue: thread.session.queue)
    #expect(!legacyConfirm)
    #expect(queue.merged(with: thread.session.queue).map(\.id) == ["q-legacy"])
  }
}
