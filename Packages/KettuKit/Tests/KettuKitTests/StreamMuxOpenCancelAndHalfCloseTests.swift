import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// Controllable `StreamMuxTransport` for deterministic stream-lifecycle race tests.
private final class ScriptedMuxTransport: StreamMuxTransport {
  private struct State {
    var sent: [DataLaneControlMessage] = []
    var onSendJson: (@Sendable (DataLaneControlMessage) throws -> Void)?
  }

  private let state = Mutex(State())

  var sentMessages: [DataLaneControlMessage] { state.withLock { $0.sent } }

  func setOnSendJson(_ handler: (@Sendable (DataLaneControlMessage) throws -> Void)?) {
    state.withLock { $0.onSendJson = handler }
  }

  func sendJson(_ message: DataLaneControlMessage) throws {
    let handler = state.withLock { state -> (@Sendable (DataLaneControlMessage) throws -> Void)? in
      state.sent.append(message)
      return state.onSendJson
    }
    if let handler {
      try handler(message)
    }
  }

  func sendBytes(stream: UInt32, data: Data) throws {}
}

/// Wraps a `Transport` so a test can deterministically pause or fail a single outbound frame.
private final class InterceptingTransport: Transport {
  private let base: any Transport
  private let onNextSend = Mutex<(@Sendable () throws -> Void)?>(nil)

  init(_ base: any Transport) {
    self.base = base
  }

  func interceptNextSend(_ handler: @escaping @Sendable () throws -> Void) {
    onNextSend.withLock { $0 = handler }
  }

  func send(_ message: Data) throws {
    let handler = onNextSend.withLock { current -> (@Sendable () throws -> Void)? in
      let next = current
      current = nil
      return next
    }
    if let handler {
      try handler()
    }
    try base.send(message)
  }

  func receive() async throws -> Data { try await base.receive() }
  func close() { base.close() }
  func drained(below limit: Int) async { await base.drained(below: limit) }
}

private func makeNoiseChannelPair() throws -> (client: NoiseChannel, host: NoiseChannel) {
  let hostKey = NoiseKeyPair()
  let deviceKey = NoiseKeyPair()
  var clientHS = try NoiseHandshake(
    pattern: .ik, role: .initiator(remoteStaticKey: hostKey.publicKey), staticKey: deviceKey)
  var hostHS = try NoiseHandshake(pattern: .ik, role: .responder(accept: { _ in true }), staticKey: hostKey)
  let msg1 = try clientHS.writeMessage()
  _ = try hostHS.readMessage(msg1)
  let msg2 = try hostHS.writeMessage()
  _ = try clientHS.readMessage(msg2)
  return (NoiseChannel(ciphers: try clientHS.split()), NoiseChannel(ciphers: try hostHS.split()))
}

@Suite struct StreamMuxOpenCancelAndHalfCloseTests {
  private let target = LaneTarget.plugin(pluginId: "sh.kettu.remote-desktop", channel: "rd/control")

  /// Scenario 1: `openStream` called from an already-cancelled task allocates nothing, sends no
  /// `lane.open`, keeps `activeCount == 0`, and throws `CancellationError`.
  @Test func openStreamFromAlreadyCancelledTaskAllocatesNothing() async {
    let transport = ScriptedMuxTransport()
    let mux = StreamMux(role: .initiator, transport: transport, defaultWindowBytes: 4096)
    let target = self.target

    let task = Task<MuxStream, any Error> {
      // Wait until cancelled before entering openStream.
      while !Task.isCancelled {
        await Task.yield()
      }
      return try await mux.openStream(target: target, initWindow: 4096)
    }
    task.cancel()

    do {
      let stream = try await task.value
      stream.cancel()
      Issue.record("Expected CancellationError from already-cancelled openStream")
    } catch is CancellationError {
      // Expected.
    } catch {
      Issue.record("Expected CancellationError, got \(error)")
    }

    #expect(transport.sentMessages.isEmpty)
    #expect(mux.activeCount == 0)
  }

  /// Scenario 2: Cancelling `openStream` at the exact moment `lane.ack ok` promotes the stream
  /// cancels the promoted stream, sends `stream.cancel`, leaves `activeCount == 0`, and throws
  /// `CancellationError`.
  @Test func cancelOpenStreamRacingWithAckOkCleansUpPromotedStream() async {
    let transport = ScriptedMuxTransport()
    let mux = StreamMux(role: .initiator, transport: transport, defaultWindowBytes: 4096)
    let taskBox = Mutex<Task<MuxStream, any Error>?>(nil)
    let target = self.target

    transport.setOnSendJson { message in
      if case .open(let streamId, _, _, _) = message {
        // Peer ack wins first, promoting `pendingOpens[id]` into `streams[id]` and resuming the
        // continuation; caller cancellation lands immediately before the task resumes.
        mux.handleJson(DataLaneControlMessage.ackOk(stream: streamId, initWindow: 4096).json)
        taskBox.withLock { $0 }?.cancel()
      }
    }

    let task = Task<MuxStream, any Error> {
      try await mux.openStream(target: target, initWindow: 4096)
    }
    taskBox.withLock { $0 = task }

    do {
      let leaked = try await task.value
      leaked.cancel()
      Issue.record("Expected CancellationError when cancellation races with lane.ack ok")
    } catch is CancellationError {
      // Expected.
    } catch {
      Issue.record("Expected CancellationError, got \(error)")
    }

    #expect(mux.activeCount == 0)
    let sentCancel = transport.sentMessages.contains {
      if case .cancel(let streamId, _) = $0, streamId == 1 { return true }
      return false
    }
    #expect(sentCancel)
  }

  /// Scenario 3: When sending `stream.end` throws, `MuxStream.end()` throws and finalizes the
  /// stream so `activeCount` drops to 0 and no ghost stream remains in `streams`. Also verifies
  /// concurrent remote `stream.end` does not finalize with `nil` before local `stream.end` is sent.
  @Test func muxStreamEndFailureFinalizesStreamAndDropsActiveCount() async throws {
    let transport = ScriptedMuxTransport()
    let mux = StreamMux(role: .initiator, transport: transport, defaultWindowBytes: 4096)

    transport.setOnSendJson { message in
      switch message {
      case .open(let streamId, _, _, _):
        Task { mux.handleJson(DataLaneControlMessage.ackOk(stream: streamId, initWindow: 4096).json) }
      case .end(let streamId):
        // Simulate a peer `stream.end` arriving concurrently while local `stream.end` is failing.
        mux.handleJson(DataLaneControlMessage.end(stream: streamId).json)
        throw TransportError.closed
      default:
        break
      }
    }

    let stream = try await mux.openStream(target: target, initWindow: 4096)
    #expect(mux.activeCount == 1)

    do {
      try await stream.end()
      Issue.record("Expected HostRequestError when stream.end send fails")
    } catch let error as HostRequestError {
      #expect(error.code == "unavailable")
    } catch {
      Issue.record("Expected HostRequestError, got \(error)")
    }

    #expect(stream.isClosed)
    #expect(mux.activeCount == 0)

    // Verify the closed event carried the send-failure error rather than a clean nil close.
    var closeErr: HostRequestError?
    for await event in stream.events {
      if case .closed(let err) = event { closeErr = err }
    }
    #expect(closeErr?.code == "unavailable")
  }

  /// Scenario 4: A late `lane.ack ok` for a local stream ID with no pending open and no active
  /// stream triggers a `stream.cancel` reply to clean up the peer.
  @Test func staleAckOkForLocalStreamIdSendsCancel() {
    let transport = ScriptedMuxTransport()
    let mux = StreamMux(role: .initiator, transport: transport, defaultWindowBytes: 4096)

    mux.handleJson(DataLaneControlMessage.ackOk(stream: 1, initWindow: 4096).json)

    #expect(mux.activeCount == 0)
    let sentCancel = transport.sentMessages.contains {
      if case .cancel(let streamId, _) = $0, streamId == 1 { return true }
      return false
    }
    #expect(sentCancel)
  }

  /// Scenario 5: When accepting an incoming `lane.open` fails to transmit `lane.ack ok`, the
  /// newly accepted stream is finalized immediately and `activeCount` returns to 0.
  @Test func acceptedIncomingStreamFinalizesWhenAckOkSendFails() throws {
    let transport = ScriptedMuxTransport()
    transport.setOnSendJson { message in
      if case .ackOk = message { throw TransportError.closed }
    }

    let acceptedBox = Mutex<MuxStream?>(nil)
    let mux = StreamMux(
      role: .responder,
      transport: transport,
      defaultWindowBytes: 4096,
      onIncoming: { request in
        let stream = request.accept(initWindow: 4096)
        acceptedBox.withLock { $0 = stream }
      }
    )

    mux.handleJson(DataLaneControlMessage.open(stream: 1, target: target, initWindow: 4096, meta: nil).json)

    let accepted = try #require(acceptedBox.withLock { $0 })
    #expect(accepted.isClosed)
    #expect(mux.activeCount == 0)
  }

  /// Scenario 6: `onActiveCountChange` runs outside `StreamMux`'s lock in serialized live order
  /// (never delivering a stale `1` after `0`), and `ClientDataLane` reaches `isClosed` after its
  /// shortened `idleTimeout` even after open/cancel churn and an active-timer wake-up.
  @Test func serializedActiveCountAndClientDataLaneIdleClose() async throws {
    // Part A: Serialized live `onActiveCountChange` delivery outside the lock.
    let transport = ScriptedMuxTransport()
    let muxBox = Mutex<StreamMux?>(nil)
    let delivered = Mutex<[Int]>([])
    let enteredFirst = Mutex(false)
    let allowFirstToFinish = DispatchSemaphore(value: 0)
    let firstPaused = Mutex(false)

    let mux = StreamMux(
      role: .initiator,
      transport: transport,
      defaultWindowBytes: 4096,
      onActiveCountChange: { count in
        // Must not deadlock when reading `mux.activeCount` (proves callback runs outside lock).
        _ = muxBox.withLock { $0 }?.activeCount
        let shouldPause = firstPaused.withLock { done -> Bool in
          guard !done, count > 0 else { return false }
          done = true
          return true
        }
        if shouldPause {
          enteredFirst.withLock { $0 = true }
          _ = allowFirstToFinish.wait(timeout: .now() + .seconds(2))
        }
        delivered.withLock { $0.append(count) }
      }
    )
    muxBox.withLock { $0 = mux }

    transport.setOnSendJson { message in
      if case .open(let streamId, _, _, _) = message {
        Task { mux.handleJson(DataLaneControlMessage.ackOk(stream: streamId, initWindow: 4096).json) }
      }
    }

    // Open on a background queue so its first `onActiveCountChange(1)` pauses while we close it.
    let openTask = Task.detached { [target] in
      try await mux.openStream(target: target, initWindow: 4096)
    }
    try await waitFor { enteredFirst.withLock { $0 } }

    // Cancel the pending/active stream concurrently while callback #1 is still in flight.
    // Because callback #1 is serialized, the 0 transition cannot overtake 1 and be clobbered by 1.
    let closer = Task.detached {
      mux.handleJson(DataLaneControlMessage.cancel(stream: 1, error: nil).json)
    }
    try? await Task.sleep(for: .milliseconds(30))
    allowFirstToFinish.signal()

    _ = try? await openTask.value
    await closer.value

    let counts = delivered.withLock { $0 }
    #expect(mux.activeCount == 0)
    #expect(counts.last == 0)
    #expect(counts == [1, 0])

    // Part B: `ClientDataLane` with shortened `idleTimeout` re-arms cleanly after a stream opens
    // before the initial idle timer fires, and closes once the stream ends.
    let (clientTransport, hostTransport) = MemoryTransport.pair()
    let (clientChannel, hostChannel) = try makeNoiseChannelPair()
    let lane = ClientDataLane(
      transport: clientTransport,
      channel: clientChannel,
      routeKind: .lanDirect,
      welcomeVersion: 4,
      welcomeFeatures: [dataLaneFeature],
      idleTimeout: .milliseconds(80)
    )

    // Responder side answers `lane.open` with `lane.ack ok` over the encrypted peer transport.
    let hostReadTask = Task {
      var recv = hostChannel
      var send = hostChannel
      while let frame = try? await hostTransport.receive() {
        guard case .json(let json) = try? recv.open(frame),
          case .open(let streamId, _, _, _) = DataLaneControlMessage(json: json)
        else { continue }
        let ack = DataLaneControlMessage.ackOk(stream: streamId, initWindow: 4096).json
        if let frames = try? send.seal(.json(ack)) {
          for f in frames { try? hostTransport.send(f) }
        }
      }
    }
    defer {
      hostReadTask.cancel()
      hostTransport.close()
      lane.close()
    }

    // Open a stream before idleTimeout expires, hold it past idleTimeout, then cancel it.
    let stream = try await lane.openStream(target: target, initWindow: 4096)
    try? await Task.sleep(for: .milliseconds(110))
    #expect(!lane.isClosed)
    stream.cancel()

    // Once activeCount drops back to 0, ClientDataLane must idle-close promptly.
    try await waitFor { lane.isClosed }
    #expect(lane.isClosed)
  }

  /// Scenario 7: If a stream opens and fails back to 0 while `StreamMux.notifyActiveCount()` is
  /// delivering `0`, `StreamMux` must still deliver another notification after the callback
  /// finishes (even though the numeric count returned to `0`), and `ClientDataLane` must re-arm
  /// its idle timer and idle-close even when the first `0` delivery observed live `activeCount == 1`
  /// and cancelled the timer.
  @Test func renotifiesZeroAndArmsIdleTimerAfterFailingOpenDuringZeroDelivery() async throws {
    // Part A: Synchronous failing open inside `StreamMux`'s `0` callback triggers a follow-up `0`.
    let transport = ScriptedMuxTransport()
    let muxBox = Mutex<StreamMux?>(nil)
    let delivered = Mutex<[Int]>([])
    let injectedInMuxCallback = Mutex(false)
    let target = self.target

    let mux = StreamMux(
      role: .responder,
      transport: transport,
      defaultWindowBytes: 4096,
      onIncoming: { request in
        _ = request.accept(initWindow: 4096)
      },
      onActiveCountChange: { count in
        delivered.withLock { $0.append(count) }
        guard count == 0 else { return }
        let shouldInject = injectedInMuxCallback.withLock { done -> Bool in
          guard !done else { return false }
          done = true
          return true
        }
        guard shouldInject else { return }
        // Synchronously open a stream whose `lane.ack ok` send fails, bouncing activeCount 0 -> 1 -> 0
        // while `notifyActiveCount()` is already delivering `0`.
        transport.setOnSendJson { message in
          if case .ackOk(let streamId, _) = message, streamId == 3 {
            throw TransportError.closed
          }
        }
        muxBox.withLock { $0 }?.handleJson(
          DataLaneControlMessage.open(stream: 3, target: target, initWindow: 4096, meta: nil).json)
      }
    )
    muxBox.withLock { $0 = mux }

    mux.handleJson(DataLaneControlMessage.open(stream: 1, target: target, initWindow: 4096, meta: nil).json)
    #expect(mux.activeCount == 1)
    mux.handleJson(DataLaneControlMessage.cancel(stream: 1, error: nil).json)

    #expect(mux.activeCount == 0)
    #expect(delivered.withLock { $0 } == [1, 0, 0])

    // Part B: End-to-end `ClientDataLane` race where an open-and-fail during `handleActiveCountChange(0)`
    // causes the first delivery to read live `activeCount == 1` and cancel the idle timer.
    let (rawClientTransport, hostTransport) = MemoryTransport.pair()
    let clientTransport = InterceptingTransport(rawClientTransport)
    let (clientChannel, hostChannel) = try makeNoiseChannelPair()
    let lane = ClientDataLane(
      transport: clientTransport,
      channel: clientChannel,
      routeKind: .lanDirect,
      welcomeVersion: 4,
      welcomeFeatures: [dataLaneFeature],
      idleTimeout: .milliseconds(80),
      quietInterval: .seconds(60)
    )

    let hostReadTask = Task {
      var recv = hostChannel
      var send = hostChannel
      while let frame = try? await hostTransport.receive() {
        guard case .json(let json) = try? recv.open(frame),
          case .open(let streamId, _, _, _) = DataLaneControlMessage(json: json)
        else { continue }
        let ack = DataLaneControlMessage.ackOk(stream: streamId, initWindow: 4096).json
        if let frames = try? send.seal(.json(ack)) {
          for f in frames { try? hostTransport.send(f) }
        }
      }
    }
    defer {
      lane.setActiveCountChangeHookForTesting(nil)
      hostReadTask.cancel()
      hostTransport.close()
      lane.close()
    }

    let stream1 = try await lane.openStream(target: target, initWindow: 4096)
    #expect(lane.activeStreams == 1)
    #expect(!lane.hasIdleTimer)

    let zeroDeliveries = Mutex(0)
    let injectedInLaneCallback = Mutex(false)
    let observedDuringFirstZero = Mutex<Int?>(nil)

    lane.setActiveCountChangeHookForTesting { count, apply in
      if count == 0 {
        zeroDeliveries.withLock { $0 += 1 }
      }
      let shouldInject = injectedInLaneCallback.withLock { done -> Bool in
        guard count == 0, !done else { return false }
        done = true
        return true
      }
      guard shouldInject else {
        apply()
        return
      }

      let openInFlight = DispatchSemaphore(value: 0)
      let releaseFailingSend = DispatchSemaphore(value: 0)
      let openFinished = DispatchSemaphore(value: 0)

      clientTransport.interceptNextSend {
        openInFlight.signal()
        _ = releaseFailingSend.wait(timeout: .now() + .seconds(2))
        throw TransportError.closed
      }

      Task.detached { [target] in
        _ = try? await lane.openStream(target: target, initWindow: 4096)
        openFinished.signal()
      }

      // Hold the new stream open while `ClientDataLane.handleActiveCountChange` runs so it reads
      // live `activeCount == 1` and cancels its idle timer, then fail the send back to `0`.
      _ = openInFlight.wait(timeout: .now() + .seconds(2))
      observedDuringFirstZero.withLock { $0 = lane.activeStreams }
      apply()
      releaseFailingSend.signal()
      _ = openFinished.wait(timeout: .now() + .seconds(2))
    }

    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        stream1.cancel()
        continuation.resume()
      }
    }

    #expect(observedDuringFirstZero.withLock { $0 } == 1)
    #expect(lane.activeStreams == 0)
    #expect(zeroDeliveries.withLock { $0 } == 2)
    #expect(lane.hasIdleTimer)
    if lane.hasIdleTimer {
      try await waitFor { lane.isClosed }
    }
    #expect(lane.isClosed)
  }
}
