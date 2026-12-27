import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("HeldMessageQueue")
@MainActor
struct HeldMessageQueueTests {
  private struct TestHeld: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let comments: [SessionDraft.Held.Comment]

    init(id: UUID = UUID(), text: String, comments: [SessionDraft.Held.Comment] = []) {
      self.id = id
      self.text = text
      self.comments = comments
    }

    var saved: SessionDraft.Held {
      SessionDraft.Held(text: text, comments: comments)
    }

    init(saved: SessionDraft.Held) {
      self.init(text: saved.text, comments: saved.comments)
    }
  }

  /// Controllable per-request gate so tests can deterministically pause an in-flight RPC or flush
  /// and assert exact in-memory and on-disk state before resuming or failing it.
  @MainActor
  private final class Gate {
    private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []
    private var arrivedCount = 0
    private var pending: [CheckedContinuation<Void, any Error>] = []

    func enter() async throws {
      arrivedCount += 1
      let waiters = arrivalWaiters
      arrivalWaiters = []
      for waiter in waiters { waiter.resume() }
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          pending.append(continuation)
        }
      } onCancel: {
        Task { @MainActor in
          self.cancelAll()
        }
      }
    }

    func waitForArrival(count: Int = 1) async {
      while arrivedCount < count {
        await withCheckedContinuation { continuation in
          arrivalWaiters.append(continuation)
        }
      }
    }

    func resumeNext(throwing error: (any Error)? = nil) {
      guard !pending.isEmpty else { return }
      let next = pending.removeFirst()
      if let error {
        next.resume(throwing: error)
      } else {
        next.resume()
      }
    }

    private func cancelAll() {
      let waiters = pending
      pending = []
      for waiter in waiters {
        waiter.resume(throwing: CancellationError())
      }
    }
  }

  /// Controllable `HostChannel` for exercising real `HostClient.queue` requests through
  /// `HeldMessageQueue` and `DraftStore`.
  private final class GatedQueueChannel: HostChannel, @unchecked Sendable {
    private struct State {
      var calls: [(method: String, params: JSONValue)] = []
      var results: [Result<JSONValue, any Error>] = []
    }

    private let state = Mutex(State())

    init(results: [Result<JSONValue, any Error>]) {
      state.withLock { $0.results = results }
    }

    var calls: [(method: String, params: JSONValue)] {
      state.withLock { $0.calls }
    }

    func enqueueResults(_ results: [Result<JSONValue, any Error>]) {
      state.withLock { $0.results.append(contentsOf: results) }
    }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      let result: Result<JSONValue, any Error> = state.withLock { state in
        state.calls.append((method, params))
        if state.results.isEmpty {
          return .success(["itemId": .string("q-\(state.calls.count)")])
        }
        return state.results.removeFirst()
      }
      return try result.get()
    }

    func messages() -> AsyncStream<ChannelMessage> {
      AsyncStream { $0.finish() }
    }
  }

  @MainActor
  private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
  }

  private func makeTempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appending(path: "kettu-held-queue-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func readFromDisk(folder: URL, sessionId: String, hostId: String) -> SessionDraft? {
    DraftStore(folder: folder, delay: 60).draft(sessionId, on: hostId)
  }

  @Test("Retains unconfirmed held messages on disk while in flight and persists removal after each ACK")
  func retainsUnsentMessagesOnDiskUntilConfirmedAndRecoversAfterRestart() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-373"
    let hostId = "host-1"
    let composerDraft = Box("draft text")

    let queue = HeldMessageQueue<TestHeld>()
    let msgA = TestHeld(text: "Message A")
    let msgB = TestHeld(text: "Message B")
    let msgC = TestHeld(text: "Message C")
    queue.append(msgA)
    queue.append(msgB)
    queue.append(msgC)

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(
        SessionDraft(text: composerDraft.value, held: queue.messages.map(\.saved)),
        for: sessionId,
        on: hostId)
    }
    await saveNow()

    let gate = Gate()
    var sent: [String] = []

    let started = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        try await gate.enter()
      },
      onPutBack: { _, _ in Issue.record("Unexpected putBack during happy-path drain") },
      persistAndFlush: saveNow
    )
    let task = try #require(started)

    // Step 1: Message A is in flight; B and C have not been sent yet.
    await gate.waitForArrival(count: 1)
    #expect(sent == ["Message A"])
    #expect(queue.inFlightId == msgA.id)
    #expect(queue.messages.map(\.text) == ["Message A", "Message B", "Message C"])

    // Simulate entering background / debounce flush before A returns, then reopening after crash.
    await store.flushAndWait()
    let diskWhileAInFlight = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskWhileAInFlight?.text == "draft text")
    #expect(diskWhileAInFlight?.held.map(\.text) == ["Message A", "Message B", "Message C"])

    // Step 2: Confirm A; before B returns, A must already be durably removed while B and C remain.
    gate.resumeNext()
    await gate.waitForArrival(count: 2)
    #expect(sent == ["Message A", "Message B"])
    #expect(queue.inFlightId == msgB.id)
    #expect(queue.messages.map(\.text) == ["Message B", "Message C"])
    let diskWhileBInFlight = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskWhileBInFlight?.held.map(\.text) == ["Message B", "Message C"])

    // Step 3: Confirm B; before C returns, only C remains on disk.
    gate.resumeNext()
    await gate.waitForArrival(count: 3)
    #expect(sent == ["Message A", "Message B", "Message C"])
    #expect(queue.inFlightId == msgC.id)
    let diskWhileCInFlight = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskWhileCInFlight?.held.map(\.text) == ["Message C"])

    // Step 4: Confirm C; held list is empty while unrelated composer draft survives.
    gate.resumeNext()
    await task.value
    #expect(!queue.isDraining)
    #expect(queue.inFlightId == nil)
    #expect(queue.messages.isEmpty)
    let diskAfterAll = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskAfterAll?.text == "draft text")
    #expect(diskAfterAll?.held.isEmpty == true)

    // When composer draft is also empty and the final held message is confirmed, the draft file is removed.
    composerDraft.value = ""
    let msgD = TestHeld(text: "Message D")
    queue.append(msgD)
    await saveNow()
    let cleanupStarted = queue.startDrain(
      canSend: { true },
      send: { _ in },
      onPutBack: { _, _ in Issue.record("Unexpected putBack") },
      persistAndFlush: saveNow
    )
    let cleanupTask = try #require(cleanupStarted)
    await cleanupTask.value
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId) == nil)
  }

  @Test("Coalesces concurrent and re-entrant drain triggers without duplicate delivery")
  func coalescesConcurrentAndReentrantDrainTriggersWithoutDuplicateDelivery() async throws {
    let queue = HeldMessageQueue<TestHeld>()
    // Identical texts with distinct IDs must each be delivered once and removed by ID.
    let first = TestHeld(text: "same text")
    let second = TestHeld(text: "same text")
    queue.append(first)
    queue.append(second)

    let gate = Gate()
    var sentIds: [UUID] = []

    let drain: @MainActor () -> Task<Void, Never>? = {
      queue.startDrain(
        canSend: { true },
        send: { message in
          sentIds.append(message.id)
          try await gate.enter()
        },
        onPutBack: { _, _ in Issue.record("Unexpected putBack") },
        persistAndFlush: {}
      )
    }

    let primaryStarted = drain()
    let primary = try #require(primaryStarted)
    // Synchronous re-entrant call before primary task even begins executing.
    #expect(drain() == nil)

    await gate.waitForArrival(count: 1)
    #expect(sentIds == [first.id])
    // Concurrent trigger while first RPC is in flight.
    #expect(drain() == nil)
    #expect(drain() == nil)

    gate.resumeNext()
    await gate.waitForArrival(count: 2)
    #expect(sentIds == [first.id, second.id])
    #expect(queue.messages == [second])
    #expect(drain() == nil)

    gate.resumeNext()
    await primary.value
    #expect(sentIds == [first.id, second.id])
    #expect(queue.messages.isEmpty)
  }

  @Test("Keeps remaining messages on offline failure and resumes in order after reconnect")
  func keepsRemainingMessagesOnOfflineFailureAndResumesAfterReconnect() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-offline"
    let hostId = "host-1"
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "A"))
    queue.append(TestHeld(text: "B"))
    queue.append(TestHeld(text: "C"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(SessionDraft(text: "", held: queue.messages.map(\.saved)), for: sessionId, on: hostId)
    }
    await saveNow()

    var sent: [String] = []
    var putBackMessages: [String] = []
    var shouldFailBOffline = true

    let firstStarted = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        if message.text == "B" && shouldFailBOffline {
          throw HostRequestError(code: "offline", message: "The host is offline.")
        }
      },
      onPutBack: { message, _ in putBackMessages.append(message.text) },
      persistAndFlush: saveNow
    )
    let firstAttempt = try #require(firstStarted)
    await firstAttempt.value

    // A succeeded and was persisted out; B failed offline without putBack; C was never attempted.
    #expect(sent == ["A", "B"])
    #expect(putBackMessages.isEmpty)
    #expect(queue.messages.map(\.text) == ["B", "C"])
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)?.held.map(\.text) == ["B", "C"])

    // Reconnect and resume: only B and C are delivered in order; A is never duplicated.
    shouldFailBOffline = false
    let secondStarted = queue.startDrain(
      canSend: { true },
      send: { message in sent.append(message.text) },
      onPutBack: { message, _ in putBackMessages.append(message.text) },
      persistAndFlush: saveNow
    )
    let secondAttempt = try #require(secondStarted)
    await secondAttempt.value

    #expect(sent == ["A", "B", "B", "C"])
    #expect(putBackMessages.isEmpty)
    #expect(queue.messages.isEmpty)
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId) == nil)
  }

  @Test("Preserves remaining messages on cancellation without calling putBack")
  func keepsRemainingMessagesOnCancellationWithoutPutBackAndResumesLater() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-cancel"
    let hostId = "host-1"
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "A"))
    queue.append(TestHeld(text: "B"))
    queue.append(TestHeld(text: "C"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(SessionDraft(text: "", held: queue.messages.map(\.saved)), for: sessionId, on: hostId)
    }
    await saveNow()

    let gate = Gate()
    var sent: [String] = []
    var putBackCount = 0

    let started = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        if message.text == "B" {
          try await gate.enter()
        }
      },
      onPutBack: { _, _ in putBackCount += 1 },
      persistAndFlush: saveNow
    )
    let task = try #require(started)

    await gate.waitForArrival(count: 1)
    #expect(sent == ["A", "B"])
    // Cancel while B is waiting; A is already removed on disk, B and C must stay intact.
    queue.cancelDrain()
    await task.value

    #expect(putBackCount == 0)
    #expect(!queue.isDraining)
    #expect(queue.messages.map(\.text) == ["B", "C"])
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)?.held.map(\.text) == ["B", "C"])

    let resumedStarted = queue.startDrain(
      canSend: { true },
      send: { message in sent.append(message.text) },
      onPutBack: { _, _ in putBackCount += 1 },
      persistAndFlush: saveNow
    )
    let resumed = try #require(resumedStarted)
    await resumed.value

    #expect(sent == ["A", "B", "B", "C"])
    #expect(queue.messages.isEmpty)
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId) == nil)
  }

  @Test("Puts back ambiguous mid-flight transport drop without auto-duplicating while keeping trailing messages")
  func putsBackAmbiguousTransportDropAndPreservesTrailingUnsentMessages() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-drop"
    let hostId = "host-1"
    var composerDraft = ""
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "A"))
    queue.append(TestHeld(text: "B"))
    queue.append(TestHeld(text: "C"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(
        SessionDraft(text: composerDraft, held: queue.messages.map(\.saved)),
        for: sessionId,
        on: hostId)
    }
    await saveNow()

    var sent: [String] = []
    let started = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        if message.text == "B" {
          throw HostRequestError(code: "host_restarted", message: "The connection to the host dropped.")
        }
      },
      onPutBack: { message, _ in
        composerDraft = composerDraft.isEmpty ? message.text : "\(message.text)\n\(composerDraft)"
      },
      persistAndFlush: saveNow
    )
    let task = try #require(started)
    await task.value

    // A succeeded, B went back to composer draft (never blindly auto-resent), and C stayed in held on disk.
    #expect(sent == ["A", "B"])
    #expect(composerDraft == "B")
    #expect(queue.messages.map(\.text) == ["C"])
    let diskAfterDrop = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskAfterDrop?.text == "B")
    #expect(diskAfterDrop?.held.map(\.text) == ["C"])

    // Subsequent reconnect drains only C; B stays safely in composer for manual inspection.
    let reconnectStarted = queue.startDrain(
      canSend: { true },
      send: { message in sent.append(message.text) },
      onPutBack: { _, _ in Issue.record("Unexpected putBack on reconnect") },
      persistAndFlush: saveNow
    )
    let reconnectTask = try #require(reconnectStarted)
    await reconnectTask.value

    #expect(sent == ["A", "B", "C"])
    #expect(queue.messages.isEmpty)
    let diskAfterReconnect = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(diskAfterReconnect?.text == "B")
    #expect(diskAfterReconnect?.held.isEmpty == true)
  }

  @Test("Puts back host-refused message and continues draining subsequent messages while connected")
  func putsBackHostRefusalAndContinuesDrainingRemainingMessagesWhileConnected() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-refused"
    let hostId = "host-1"
    var composerDraft = "existing"
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "Refused A"))
    queue.append(TestHeld(text: "Accepted B"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(
        SessionDraft(text: composerDraft, held: queue.messages.map(\.saved)),
        for: sessionId,
        on: hostId)
    }
    await saveNow()

    var sent: [String] = []
    let started = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        if message.text == "Refused A" {
          throw HostRequestError(code: "invalid_params", message: "The request is too long.")
        }
      },
      onPutBack: { message, _ in
        composerDraft = composerDraft.isEmpty ? message.text : "\(message.text)\n\(composerDraft)"
      },
      persistAndFlush: saveNow
    )
    let task = try #require(started)
    await task.value

    #expect(sent == ["Refused A", "Accepted B"])
    #expect(queue.messages.isEmpty)
    #expect(composerDraft == "Refused A\nexisting")
    let disk = readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)
    #expect(disk?.text == "Refused A\nexisting")
    #expect(disk?.held.isEmpty == true)
  }

  @Test("Stops cleanly between messages when session becomes unavailable after an in-flight ACK")
  func stopsBetweenMessagesWhenSessionBecomesUnavailable() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-switch"
    let hostId = "host-1"
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "A"))
    queue.append(TestHeld(text: "B"))
    queue.append(TestHeld(text: "C"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(SessionDraft(text: "", held: queue.messages.map(\.saved)), for: sessionId, on: hostId)
    }
    await saveNow()

    let gate = Gate()
    let canSend = Box(true)
    var sent: [String] = []

    let started = queue.startDrain(
      canSend: { canSend.value },
      send: { message in
        sent.append(message.text)
        try await gate.enter()
      },
      onPutBack: { _, _ in Issue.record("Unexpected putBack") },
      persistAndFlush: saveNow
    )
    let task = try #require(started)

    await gate.waitForArrival(count: 1)
    // Simulate session thread released or connection dropped while A is still in flight.
    canSend.value = false
    // A still completes cleanly on the wire; A must be removed on disk and B/C left for later.
    gate.resumeNext()
    await task.value

    #expect(sent == ["A"])
    #expect(!queue.isDraining)
    #expect(queue.messages.map(\.text) == ["B", "C"])
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)?.held.map(\.text) == ["B", "C"])

    // Returning to the session resumes with B and C only.
    canSend.value = true
    let secondStarted = queue.startDrain(
      canSend: { canSend.value },
      send: { message in sent.append(message.text) },
      onPutBack: { _, _ in Issue.record("Unexpected putBack") },
      persistAndFlush: saveNow
    )
    let secondTask = try #require(secondStarted)
    await secondTask.value

    #expect(sent == ["A", "B", "C"])
    #expect(queue.messages.isEmpty)
  }

  @Test("Drains messages concurrently appended during an in-flight RPC and during disk flush")
  func drainsMessagesConcurrentlyAppendedDuringInFlightSendAndFlush() async throws {
    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "A"))

    let sendGate = Gate()
    let flushGate = Gate()
    var sent: [String] = []
    var flushCount = 0

    let start: @MainActor () -> Task<Void, Never>? = {
      queue.startDrain(
        canSend: { true },
        send: { message in
          sent.append(message.text)
          if message.text == "A" {
            try await sendGate.enter()
          }
        },
        onPutBack: { _, _ in Issue.record("Unexpected putBack") },
        persistAndFlush: {
          flushCount += 1
          if flushCount == 2 {
            try? await flushGate.enter()
          }
        }
      )
    }

    let started = start()
    let task = try #require(started)
    await sendGate.waitForArrival(count: 1)

    // Append B while A is in flight; concurrent startDrain must coalesce into the running drain.
    queue.append(TestHeld(text: "B"))
    #expect(start() == nil)

    sendGate.resumeNext()
    // Wait until B has finished sending and entered its flush suspension point.
    await flushGate.waitForArrival(count: 1)
    #expect(sent == ["A", "B"])

    // Append C while B's disk flush is suspended; drain is still active so start() coalesces and
    // the active loop picks up C immediately after flush resumes.
    queue.append(TestHeld(text: "C"))
    #expect(start() == nil)

    flushGate.resumeNext()
    await task.value

    #expect(sent == ["A", "B", "C"])
    #expect(queue.messages.isEmpty)
    #expect(!queue.isDraining)
  }

  @Test("Protects in-flight message from manual removal while allowing trailing queued messages to be removed")
  func protectsInFlightMessageFromManualRemovalWhileAllowingTrailingRemoval() async throws {
    let queue = HeldMessageQueue<TestHeld>()
    let msgA = TestHeld(text: "A")
    let msgB = TestHeld(text: "B")
    let msgC = TestHeld(text: "C")
    queue.append(msgA)
    queue.append(msgB)
    queue.append(msgC)

    let gate = Gate()
    var sent: [String] = []

    let started = queue.startDrain(
      canSend: { true },
      send: { message in
        sent.append(message.text)
        if message.id == msgA.id {
          try await gate.enter()
        }
      },
      onPutBack: { _, _ in Issue.record("Unexpected putBack") },
      persistAndFlush: {}
    )
    let task = try #require(started)

    await gate.waitForArrival(count: 1)
    // In-flight A cannot be dropped mid-RPC; trailing B can be removed and must not be sent.
    #expect(queue.remove(id: msgA.id) == nil)
    #expect(queue.remove(id: msgB.id) == msgB)
    #expect(queue.messages == [msgA, msgC])

    gate.resumeNext()
    await task.value

    #expect(sent == ["A", "C"])
    #expect(queue.messages.isEmpty)
  }

  @Test("Delivers held messages through HostClient.queue RPC and persists per-message progress in DraftStore")
  func deliversThroughHostClientQueueRpcAndPersistsWithDraftStore() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let sessionId = "sess-rpc"
    let hostId = "host-rpc"
    let channel = GatedQueueChannel(results: [
      .success(["itemId": "q1"]),
      .failure(HostRequestError(code: "offline", message: "The host is offline.")),
    ])
    let client = HostClient(channel: channel)

    let queue = HeldMessageQueue<TestHeld>()
    queue.append(TestHeld(text: "First offline", comments: [.init(passage: "code", note: "check")]))
    queue.append(TestHeld(text: "Second offline"))

    let saveNow: @MainActor () async -> Void = {
      await store.saveAndFlush(SessionDraft(text: "", held: queue.messages.map(\.saved)), for: sessionId, on: hostId)
    }
    await saveNow()

    let sendViaClient: @MainActor (TestHeld) async throws -> Void = { message in
      let marker = message.comments.first.map {
        QueuedComments(count: message.comments.count, text: message.text.isEmpty ? $0.note : message.text)
      }
      _ = try await client.queue(sessionId, content: [.text(message.text)], comments: marker)
    }

    let firstStarted = queue.startDrain(
      canSend: { true },
      send: sendViaClient,
      onPutBack: { _, _ in Issue.record("Offline error must keep message in held queue") },
      persistAndFlush: saveNow
    )
    let firstTask = try #require(firstStarted)
    await firstTask.value

    #expect(channel.calls.count == 2)
    #expect(channel.calls[0].method == "sessions.queue")
    #expect(channel.calls[0].params["comments"] == ["count": 1, "text": "First offline"])
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId)?.held.map(\.text) == ["Second offline"])

    // Simulate process restart restoring from disk, then reconnecting.
    let restartedQueue = HeldMessageQueue<TestHeld>()
    let restored = try #require(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId))
    restartedQueue.restore(restored.held.map(TestHeld.init(saved:)))
    #expect(restartedQueue.messages.map(\.text) == ["Second offline"])

    channel.enqueueResults([.success(["itemId": "q2"])])
    let secondStarted = restartedQueue.startDrain(
      canSend: { true },
      send: sendViaClient,
      onPutBack: { _, _ in Issue.record("Unexpected putBack") },
      persistAndFlush: {
        await store.saveAndFlush(
          SessionDraft(text: "", held: restartedQueue.messages.map(\.saved)),
          for: sessionId,
          on: hostId)
      }
    )
    let secondTask = try #require(secondStarted)
    await secondTask.value

    #expect(channel.calls.count == 3)
    #expect(restartedQueue.messages.isEmpty)
    #expect(readFromDisk(folder: folder, sessionId: sessionId, hostId: hostId) == nil)
  }

  @Test("Classifies delivery failure dispositions across transport, cancellation, and host errors")
  func failureDispositionMatrix() {
    typealias Q = HeldMessageQueue<TestHeld>

    #expect(Q.failureDisposition(for: CancellationError(), canContinue: true) == .keepAndStop)
    #expect(Q.failureDisposition(for: CancellationError(), canContinue: false) == .keepAndStop)

    let offline = HostRequestError(code: "offline", message: "")
    #expect(Q.failureDisposition(for: offline, canContinue: true) == .keepAndStop)
    #expect(Q.failureDisposition(for: offline, canContinue: false) == .keepAndStop)

    let dropped = HostRequestError(code: "host_restarted", message: "")
    #expect(Q.failureDisposition(for: dropped, canContinue: true) == .putBackAndStop)
    #expect(Q.failureDisposition(for: dropped, canContinue: false) == .putBackAndStop)

    let timeout = HostRequestError(code: "timeout", message: "")
    #expect(Q.failureDisposition(for: timeout, canContinue: true) == .putBackAndStop)
    #expect(Q.failureDisposition(for: timeout, canContinue: false) == .putBackAndStop)

    let invalid = HostRequestError(code: "invalid_params", message: "Too long")
    #expect(Q.failureDisposition(for: invalid, canContinue: true) == .putBackAndContinue)
    #expect(Q.failureDisposition(for: invalid, canContinue: false) == .putBackAndStop)

    #expect(Q.failureDisposition(for: URLError(.notConnectedToInternet), canContinue: true) == .keepAndStop)
    #expect(Q.failureDisposition(for: URLError(.cannotConnectToHost), canContinue: true) == .keepAndStop)
    #expect(Q.failureDisposition(for: URLError(.networkConnectionLost), canContinue: true) == .putBackAndStop)
    #expect(Q.failureDisposition(for: URLError(.timedOut), canContinue: true) == .putBackAndStop)
  }

  @Test("DraftStore immediate save and saveAndFlush persist held queue without waiting for typing delay")
  func draftStoreImmediateSaveAndFlush() async throws {
    let folder = try makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    // Long debounce delay so only immediate saves / saveAndFlush land on disk promptly.
    let store = DraftStore(folder: folder, delay: 60)
    let draft = SessionDraft(text: "", held: [SessionDraft.Held(text: "Queued offline")])

    await store.saveAndFlush(draft, for: "sess-1", on: "host-1")
    #expect(readFromDisk(folder: folder, sessionId: "sess-1", hostId: "host-1") == draft)

    let updated = SessionDraft(text: "", held: [SessionDraft.Held(text: "Second offline")])
    store.save(updated, for: "sess-1", on: "host-1", immediate: true)
    await store.flushAndWait()
    #expect(readFromDisk(folder: folder, sessionId: "sess-1", hostId: "host-1") == updated)

    await store.saveAndFlush(SessionDraft(text: ""), for: "sess-1", on: "host-1")
    #expect(readFromDisk(folder: folder, sessionId: "sess-1", hostId: "host-1") == nil)
  }
}
